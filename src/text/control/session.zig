//! What a deck asks of its circuit: its initial conditions and analysis
//! cards in; the core's session out. Its options were read before
//! (`options.zig`), because a scale or a temperature changes the circuit,
//! and an analysis names its nodes and sources.
//! Cites: ngspice 47 `spicelib/parser/inp2dot.c` (the analysis cards),
//! `spicelib/analysis/traninit.c` (the longest step: the print step or a
//! fiftieth of what is printed), `dcpss.c`; the manual's 11.1.1 for `uic`.
//!
//! Contents:
//! - `pub const Asker = struct`: turns analysis cards into rows and queries.
//!     - `pub fn last(asker: *Asker) *Ask`, `pub fn query(asker: *Asker, comptime analysis: []const u8, row: usize) Allocator.Error!void`
//!     - `pub fn sweepOf(asker: *Asker, control: Control, cursor: *Cursor)`, `pub fn source(asker: *Asker, cursor: *Cursor)`, `pub fn quantity(asker: *Asker, cursor: *Cursor)`
//! - `pub const Ask = struct`: a query's card.
//! - `pub fn session(evaluator: *Evaluator, asked: *const Asked, built: *const Built, machine: *const plan.machine.Machine, pass: Pass, shown_from: u32) Error!struct { run.Session, []const Ask, []const Nodeset }`
//! - `pub fn asksAny(evaluator: *Evaluator) Error!void`
//! - `pub fn Row(comptime name: []const u8) type`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const plan = @import("plan");
const run = @import("run");
const small_signal = @import("small_signal");
const expression = @import("reader").expression;
const measure = @import("measure.zig");
const names = @import("reader").names;
const naming = @import("netlist").naming;
const number = @import("reader").number;
const outlines = @import("reader").outline;
const passes = @import("reader").passes;
const periodic = @import("periodic.zig");
const savings = @import("saved.zig");
const place = @import("netlist").place;
const ports_module = @import("netlist").ports;
const search = @import("search.zig");
const spectra = @import("spectra.zig");
const moments = @import("moments.zig");
const plots = @import("plots.zig");
const starts = @import("netlist").starts;
const varied = @import("varied.zig");
const Built = place.Built;
const Code = @import("reader").notes.Code;
const Cursor = @import("reader").cursor.Cursor;
const Evaluator = expression.Evaluator;
const Notes = @import("reader").notes.Notes;
const unlessRefused = @import("reader").notes.unlessRefused;
const Pass = passes.Pass;
const Asked = @import("options.zig").Asked;
const Place = @import("reader").cursor.Place;
const Error = Notes.Error;
const Control = outlines.Control;

/// A query's card, a row of `Outline.controls`; the first time a transient
/// prints; how far a small signal is turned, in degrees; what the axis of a
/// sweep is called; what the names of columns nobody asked for start with;
/// whether every point of its result is one the circuit was solved at; and of
/// a run that drives one port the circuit's ports, in the order of their runs;
/// what the core's result becomes; whether its period was an unknown;
/// whether a transient starts from given volts and not from rest;
/// and which parts of a noise are given, null for all.
pub const Ask = struct { control: u32, solves: bool, from: f64 = 0, phase: f64 = 0, scale: []const u8 = "", without: []const u8 = "", ports: []const ports_module.Port = &.{}, shape: periodic.Shape = .as_it_is, oscillates: bool = false, starts_given: bool = false, parts: ?naming.Asked = null };

/// Turns analysis cards into rows and queries.
pub const Asker = struct {
    evaluator: *Evaluator,
    asked: *const Asked,
    built: *const Built,
    arena: Allocator,
    /// Whether the pass runs every card, not one sweep's.
    whole: bool,
    queries: std.ArrayList(core.Query) = .empty,
    asks: std.ArrayList(Ask) = .empty,
    /// The row of the card at hand.
    control: u32 = 0,
    /// Whether every transient starts from given volts (`passes.Pass.starts_given`).
    starts_given: bool = false,
    /// Of a point of a search the frequencies of each card (`passes.Trial.rows`).
    rows: []const []const u32 = &.{},
    nodesets: std.ArrayList(Nodeset) = .empty,
    initial: std.ArrayList(Nodeset) = .empty,
    /// The last .ic card; asked for where there is one.
    initial_card: Place = undefined,
    /// What the `.nodeset` cards of subcircuits say of a node, and what their `.ic` cards do.
    inner: [2]std.AutoHashMapUnmanaged(core.circuit.NodeId, f64) = @splat(.empty),
    /// The circuit's nodes by name, filled when one is first looked up.
    nodes: std.AutoHashMapUnmanaged(names.Key, u32) = .empty,
    op: std.ArrayList(Row("op")) = .empty,
    dc: std.ArrayList(Row("dc")) = .empty,
    ac: std.ArrayList(Row("ac")) = .empty,
    tran: std.ArrayList(Row("tran")) = .empty,
    noise: std.ArrayList(Row("noise")) = .empty,
    tf: std.ArrayList(Row("tf")) = .empty,
    sens: std.ArrayList(Row("sens")) = .empty,
    pz: std.ArrayList(Row("pz")) = .empty,
    pss: std.ArrayList(Row("pss")) = .empty,
    pac: std.ArrayList(Row("pac")) = .empty,
    pnoise: std.ArrayList(Row("pnoise")) = .empty,
    tnoise: std.ArrayList(Row("tnoise")) = .empty,
    /// The solver of the periods, once a card asked for one, and the last `.hb`.
    steady: ?plan.Steady = null,
    balance: ?periodic.Orbit = null,

    fn ask(asker: *Asker, control: Control, cursor: *Cursor) Error!void {
        const evaluator = asker.evaluator;
        const arena = asker.arena;
        if (asker.initial.items.len != 0 and (control.kind == .op or control.kind == .dc)) {
            try evaluator.notes.warn(&evaluator.outline.files, .ignored, asker.initial_card, "an .ic is where a transient starts: .op and .dc are solved without it, as in ngspice", .{});
        }
        switch (control.kind) {
            .op => try asker.query("op", 0),
            .dc => {
                const sweep = try passes.sweepOf(evaluator, control);
                // What the core cannot sweep has passes of its own, and this may be one.
                if (!sweep.isPlain() and asker.whole) return;
                const swept = try asker.source(cursor);
                try asker.dc.append(arena, .{ .swept = .{ .source = swept }, .start = sweep.inner.start, .stop = sweep.inner.stop, .step = sweep.inner.step, .nodesets = asker.nodesets.items });
                try asker.query("dc", asker.dc.items.len - 1);
                asker.last().scale = try asker.scaleOf(sweep);
            },
            .ac => {
                var sweep = try asker.sweepOf(control, cursor);
                if (sweep.scale == .decade) sweep.scale = .decade_to_stop;
                const before = asker.ac.items.len;
                // Small signals add: each source is asked alone, and `Answers` turns and sums them.
                for (asker.built.signals, 0..) |signal, row| if (signal.magnitude != 0) {
                    try asker.ac.append(arena, .{ .source = .from(row), .magnitude = signal.magnitude, .sweep = sweep });
                    try asker.query("ac", asker.ac.items.len - 1);
                    asker.last().phase = signal.phase;
                };
                if (asker.ac.items.len == before) {
                    if (asker.built.signals.len == 0) return asker.refuse(.form, control.card, "no source has a small signal ('ac 1')", .{});
                    try evaluator.notes.warn(&evaluator.outline.files, .ignored, control.card, "no source has a small signal ('ac 1'): every value is zero", .{});
                    try asker.ac.append(arena, .{ .source = .from(0), .magnitude = 0, .sweep = sweep });
                    try asker.query("ac", asker.ac.items.len - 1);
                }
            },
            .tran => try asker.transient(control, cursor),
            .noise => {
                const output, const against = try asker.quantity(cursor);
                const from = try asker.source(cursor);
                // HSPICE's, without one of its own: that of the `.ac`.
                const sweep = if (std.ascii.isAlphabetic(cursor.peek())) try asker.sweepOf(control, cursor) else sweep: {
                    const other = evaluator.outline.about(.ac, asker.control) orelse return asker.refuse(.form, control.card, "a '.noise' without a sweep goes by the '.ac' of the deck, and there is none: '.noise v(out) source dec 20 1 1g'", .{});
                    var there = evaluator.outline.files.at(evaluator.outline.controls.items[other].rest);
                    break :sweep try asker.sweepOf(control, &there);
                };
                // ngspice's points a summary, whose own rule this is: with a number there every part is given, here at every frequency.
                const all = std.ascii.isDigit(cursor.peek()) and try evaluator.value(cursor) != 0;
                const parts = try @import("saved.zig").parts(evaluator, arena);
                try asker.noise.append(arena, .{ .output = output, .against = against, .source = from, .sweep = sweep, .contributions = all or parts.rows.count() > 0 });
                try asker.query("noise", asker.noise.items.len - 1);
                if (!all) asker.last().parts = parts;
            },
            .tf => {
                const output, const against = try asker.quantity(cursor);
                const from = try asker.source(cursor);
                try asker.tf.append(arena, .{ .output = output, .against = against, .source = from, .drive = driveOf(asker.built, from.index()) });
                try asker.query("tf", asker.tf.items.len - 1);
            },
            .sens => {
                const output, const against = try asker.quantity(cursor);
                if (cursor.peek() != 0) return asker.refuse(.unsupported, cursor.place(), "the sensitivity of a small signal is not built", .{});
                const gains = try varied.gainsOf(arena, asker.built);
                if (small_signal.parameters.count(&asker.built.circuit, gains) == 0) return asker.refuse(.form, control.card, "nothing in this circuit can be varied: a sensitivity is by the value of an R, C, L, V, I, E, F, G or H", .{});
                if (try varied.leftOut(arena, asker.built)) |named| try evaluator.notes.warn(&evaluator.outline.files, .ignored, control.card, "the sensitivity to what the card of{s} says is not given: none of a transistor, a diode, a switch or a formula is built", .{named});
                try asker.sens.append(arena, .{ .output = output, .against = against, .devices = gains });
                try asker.query("sens", asker.sens.items.len - 1);
            },
            .pz => {
                const without = try asker.poles(control, cursor);
                asker.pz.items[asker.pz.items.len - 1].nearest = try asker.nearestOf(cursor);
                try asker.query("pz", asker.pz.items.len - 1);
                asker.last().without = without;
            },
            .sp => {
                const ports = try asker.portsOf(control);
                const sweep = try asker.sweepOf(control, cursor);
                const at = cursor.place();
                if (cursor.peek() != 0 and try evaluator.value(cursor) != 0) return asker.refuse(.unsupported, at, "the noise of ports is not built", .{});
                for (ports) |port| {
                    try asker.ac.append(arena, .{ .source = .from(port.source), .sweep = sweep });
                    try asker.query("ac", asker.ac.items.len - 1);
                    asker.last().ports = ports;
                }
            },
            .pss, .hb, .pac, .hbac, .pnoise, .hbnoise => try periodic.ask(asker, control, cursor),
            .trannoise => try asker.noiseInTime(control, cursor),
            // `Answers` works them out; what is wrong with one is said before anything runs.
            .four, .fft => _ = try spectra.read(evaluator, arena, asker.control),
            .moments => _ = try moments.read(evaluator, arena, asker.control),
            .optimize => _ = try search.read(evaluator, arena, asker.control),
            .option, .temperature, .initial, .nodeset, .save, .probe, .print, .measure, .step, .scatter => {},
        }
        const reads_all = switch (control.kind) {
            .op, .ac, .noise, .tf, .pz, .sp, .pss, .hb, .pac, .hbac, .pnoise, .hbnoise, .trannoise => false,
            // They look at the rest of their card themselves, or in a place of their own.
            .dc, .tran, .sens, .option, .temperature, .initial, .nodeset, .save, .probe, .print, .measure, .step, .four, .fft, .moments, .scatter, .optimize => true,
        };
        if (reads_all or cursor.peek() == 0) return;
        return asker.refuse(.unsupported, cursor.place(), "what stands from here on this card is not read", .{});
    }

    /// The circuit's ports by number: 1, 2 and so on, each once.
    fn portsOf(asker: *Asker, control: Control) Error![]const ports_module.Port {
        const ports = try asker.arena.dupe(ports_module.Port, asker.built.ports);
        std.mem.sort(ports_module.Port, ports, {}, ports_module.before);
        if (ports.len == 0) return asker.refuse(.form, control.card, "no source is a port ('v1 in 0 portnum 1 z0 50')", .{});
        for (ports, 1..) |port, due| {
            if (port.number == due) continue;
            const place_of = asker.built.names.sources[port.source].place;
            if (port.number < due) return asker.refuse(.form, place_of, "port {d} is there twice", .{port.number});
            return asker.refuse(.form, place_of, "a circuit with a port {d} has no port {d}", .{ port.number, due });
        }
        return ports;
    }

    /// `.pz in+ in- out 0 vol pol|zer|pz`; `.pz v(out) source`; or `.pz`
    /// alone, the circuit's poles. What the names of the columns not asked
    /// for start with, out.
    fn poles(asker: *Asker, control: Control, cursor: *Cursor) Error![]const u8 {
        const sources = asker.built.circuit.voltage_sources;
        const unknownOf = core.circuit.Circuit.unknownOf;
        var ahead = cursor.*;
        if (if (ahead.item()) |item| item.key != 0 else true) {
            if (sources.plus.len == 0) return asker.refuse(.unsupported, control.card, "the poles of a circuit without a source are not built", .{});
            // No input and no output has a say in them: what the first source drives stands for both.
            const driven = if (sources.plus[0] != core.circuit.ground) sources.plus[0] else sources.minus[0];
            try asker.pz.append(asker.arena, .{ .source = .from(0), .output = unknownOf(driven) });
            return "zero(";
        }
        _ = ahead.word();
        if (ahead.take('(')) {
            const output, const against = try asker.quantity(cursor);
            try asker.pz.append(asker.arena, .{ .output = output, .against = against, .source = try asker.source(cursor) });
            return "";
        }
        const ends = [2]core.circuit.NodeId{ try asker.nodeOrGround(cursor), try asker.nodeOrGround(cursor) };
        const output = try asker.node(cursor);
        const against = try asker.nodeOrGround(cursor);
        if (against == output) return asker.refuse(.value, control.card, "both nodes of this output are one", .{});
        if (cursor.name() != comptime names.of("vol")) return asker.refuse(.unsupported, control.card, "the input is a voltage: '.pz in 0 out 0 vol pz'", .{});
        const row = for (asker.built.names.sources, 0..) |source_of, row| {
            // Which way round moves no root.
            if (!source_of.drives and (std.meta.eql(source_of.ends, ends) or std.meta.eql(source_of.ends, .{ ends[1], ends[0] }))) break row;
        } else return asker.refuse(.unknown, control.card, "no voltage source stands between the input's nodes", .{});
        for (asker.built.ports) |port| if (port.source == row) return asker.refuse(.unsupported, control.card, "the source between the input's nodes is a port and stands behind its {d} ohms, so its volts are not theirs: '.pz v(out) {s}' goes from the source itself", .{ port.ohms, asker.built.names.sources[row].name });
        try asker.pz.append(asker.arena, .{ .source = .from(row), .output = unknownOf(output), .against = unknownOf(against) });
        return switch (cursor.name()) {
            names.of("pol") => "zero(",
            names.of("zer") => "pole(",
            names.of("pz") => "",
            else => asker.refuse(.form, control.card, "what is asked for is 'pol', 'zer' or 'pz'", .{}),
        };
    }

    /// `nearest=40` at a card's end: so many poles and so many zeros, the slowest; null for all of them.
    fn nearestOf(asker: *Asker, cursor: *Cursor) Error!?u32 {
        const item = cursor.item() orelse return null;
        if (item.key != comptime names.of("nearest")) return asker.refuse(.form, item.place, "behind what a '.pz' asks for stands 'nearest=' and a number, or nothing", .{});
        const count = try asker.evaluator.value(cursor);
        if (!(count >= 1 and count <= 1e9 and count == @round(count))) return asker.refuse(.value, item.place, "'nearest' is a whole number from one on", .{});
        return @intFromFloat(count);
    }

    /// `.tran step end [from [longest]] [uic]`.
    fn transient(asker: *Asker, control: Control, cursor: *Cursor) Error!void {
        const evaluator = asker.evaluator;
        const step = try evaluator.value(cursor);
        const end = try evaluator.value(cursor);
        var rest: [2]f64 = .{ 0, 0 };
        var count: usize = 0;
        var given = asker.starts_given;
        while (cursor.item()) |item| {
            if (std.ascii.isAlphabetic(cursor.peek())) {
                const word = cursor.name();
                if (word != comptime names.of("uic")) return asker.refuse(.unsupported, item.place, "'{s}' on a transient is not read", .{names.spelled(&word)});
                given = true;
                continue;
            }
            if (item.key != 0 or count == rest.len) return asker.refuse(.form, item.place, "a transient is '.tran step end [from [longest step]] [uic]'", .{});
            rest[count] = try evaluator.value(cursor);
            count += 1;
        }
        const from, var longest = rest;
        if (longest == 0) longest = asker.asked.longest;
        if (!(from >= 0) or !(from < end) or !(longest >= 0)) return asker.refuse(.value, control.card, "a transient from {e} to {e} by {e} at most", .{ from, end, longest });
        // Only what the card itself says: an `.option delmax` may be for another.
        if (rest[1] > end) try evaluator.notes.warn(&evaluator.outline.files, .ignored, control.card, "the longest step is longer than the run and bounds nothing: the card is '.tran step end [from [longest step]]', and a second pair of step and end, as in HSPICE, is not read", .{});
        var row: Row("tran") = .{ .end = end, .print_step = step, .step_max = longest, .method = asker.asked.method, .damping = asker.asked.damping };
        // ngspice's own bound rests on what is printed, the core's on the whole run.
        if (from > 0 and longest == 0) row.step_max = @min(step, (end - from) / 50);
        if (given) {
            const values = try asker.arena.alloc(f64, asker.built.circuit.unknown_count);
            @memset(values, 0);
            // Every node starts at zero but those an .ic names, a source's too, so that its step at time zero goes through
            // the capacitors behind it (ngspice 47 `traninit.c`, `dctran.c`).
            for (asker.built.turns) |turn| values[turn.node.index()] = turn.start;
            for (asker.initial.items) |told_node| values[told_node.node.index()] = told_node.volts;
            for (asker.built.flows) |flow| values[flow.unknown.index()] = flow.value;
            const charges = asker.built.charges;
            if (charges.len > 0 and !try starts.settle(asker.arena, &asker.built.circuit, charges, values)) return asker.refuse(.unsettled, control.card, "no volts were found that give the nodes the charge of the capacitors' 'ic', as with hundreds in series of very unlike sizes: give the nodes with .ic", .{});
            row.start, row.charged = .{ .{ .initial = values }, charges.len > 0 };
        } else if (asker.initial.items.len != 0) {
            const held = try starts.last(asker.arena, asker.initial.items);
            row.start = .{ .operating_point = @intCast(asker.op.items.len) };
            try asker.op.append(asker.arena, .{ .nodesets = try starts.others(asker.arena, asker.nodesets.items, held), .held = held });
        }
        const crossings = try asker.arena.alloc(@typeInfo(@FieldType(Row("tran"), "crossings")).pointer.child, asker.built.turns.len);
        for (crossings, asker.built.turns) |*crossing, turn| crossing.* = .{ .node = turn.node, .threshold = turn.volts, .band = turn.band };
        row.crossings = crossings;
        try asker.tran.append(asker.arena, row);
        try asker.query("tran", asker.tran.items.len - 1);
        if (std.ascii.eqlIgnoreCase(evaluator.outline.files.wordAt(control.card), ".matex")) {
            asker.last().shape = .{ .named = plots.exponential_plot };
            try evaluator.notes.once(&evaluator.outline.files, .ignored, control.card, "'.matex' runs as the '.tran' of its step and end, by steps and not by a matrix exponential");
        }
        asker.last().from = from;
        asker.last().starts_given = given;
    }

    /// `Params.kept` of the deck's transients: the nodes and sources that its `.save`, `.four`, `.fft` and `.meas` cards name. Every unknown where they ask for
    /// all, where nothing is saved by name and the deck has under `shown_from` nodes, and where a name is no node's and no source's: what is inside a device
    /// is worked out from all of them, a coil's current is found by its neighbours, and what nobody has is told from the names there are. `evaluator` says nothing.
    fn keptOf(asker: *const Asker, evaluator: *Evaluator, shown_from: u32) Error![]const core.UnknownId {
        const arena = asker.arena;
        const circuit = &asker.built.circuit;
        const saved, const all = try savings.read(evaluator, arena);
        if (all and circuit.nodeCount() < shown_from) return &.{};
        // What is asked of the nodes and of the sources, by their bare names.
        var asked: [2]naming.Asked = .{ .{}, .{} };
        for (saved) |one| if (!try wants(&asked, arena, one.column)) return &.{};
        for (evaluator.outline.controls.items, 0..) |control, row| switch (control.kind) {
            .trannoise => return &.{}, // it goes by the whole circuit at every point
            .moments => if (all) return &.{}, // it gives out what there is
            .four, .fft => for ((try spectra.read(evaluator, arena, @intCast(row))).outputs) |output| for (output.columns) |column| {
                if (!try wants(&asked, arena, column)) return &.{};
            },
            else => {},
        };
        for (try measure.list(evaluator, arena)) |card| if (card.analysis == .tran) for ([_]core.MeasureClause{ card.first, card.second }) |clause| {
            for ([_]struct { []const u8, []const core.MeasureOp }{ .{ clause.vec, clause.ops }, .{ clause.vec2, clause.ops2 } }) |side| {
                if (side[1].len == 0 and !try wants(&asked, arena, side[0])) return &.{};
                for (side[1]) |operation| if (operation == .vector) for ([_][]const u8{ operation.vector.name, operation.vector.minus }) |column| {
                    if (!try wants(&asked, arena, column)) return &.{};
                };
            }
        };
        var kept: std.ArrayList(core.UnknownId) = .empty;
        var shown: u32 = 0;
        for (0..circuit.nodeCount()) |row| {
            const name = circuit.nodeName(.from(row));
            shown += @intFromBool(name[0] != place.hidden);
            if (asked[0].get(name) != null) try kept.append(arena, .from(row));
        }
        if (all and shown < shown_from) return &.{};
        for (asker.built.names.sources, 0..) |named, row| {
            if (!named.drives and asked[1].get(named.name) != null) try kept.append(arena, .from(circuit.voltage_sources.first_branch.index() + row));
        }
        return if (kept.items.len == asked[0].rows.count() + asked[1].rows.count()) kept.items else &.{};
    }

    fn scaleOf(asker: *Asker, sweep: passes.Sweep) Allocator.Error![]const u8 {
        const name = try asker.arena.dupe(u8, sweep.scale());
        return std.ascii.lowerString(name, name);
    }

    /// The query asked last.
    pub fn last(asker: *Asker) *Ask {
        return &asker.asks.items[asker.asks.items.len - 1];
    }

    /// `.trannoise output [points=n|time=t]`: how far noise scatters an
    /// output at `n` moments of the transient above, or at one.
    fn noiseInTime(asker: *Asker, control: Control, cursor: *Cursor) Error!void {
        if (asker.tran.items.len == 0) return asker.refuse(.form, control.card, "this card is about the '.tran' above it, and there is none", .{});
        const end = asker.tran.items[asker.tran.items.len - 1].end;
        const output, const against = try asker.quantity(cursor);
        var instants: []f64 = &.{};
        while (cursor.item()) |item| {
            const Key = enum { points, time };
            const key = std.meta.stringToEnum(Key, names.spelled(&item.key)) orelse return asker.refuse(.unsupported, item.place, "'{s}' is not read: the noise is worked out, no sample of it drawn", .{if (item.key != 0) names.spelled(&item.key) else cursor.word()});
            const value = try asker.evaluator.value(cursor);
            const most: f64 = if (key == .time) end else 1e6;
            if (!(value > 0 and value <= most * (1 + 1e-9))) return asker.refuse(.value, item.place, "'{t}' is above zero and at most {e}", .{ key, most });
            instants = try asker.arena.alloc(f64, if (key == .time) 1 else @intFromFloat(@ceil(value)));
            if (key == .time) instants[0] = @min(value, end);
        }
        if (instants.len == 0) instants = try asker.arena.alloc(f64, 20);
        if (instants.len > 1) for (instants, 1..) |*instant, at| {
            instant.* = @min(end, end * @as(f64, @floatFromInt(at)) / @as(f64, @floatFromInt(instants.len)));
        };
        try asker.tnoise.append(asker.arena, .{ .transient = @intCast(asker.tran.items.len - 1), .output = output, .against = against, .instants = instants });
        try asker.query("tnoise", asker.tnoise.items.len - 1);
        asker.last().shape = .{ .named = "Transient Noise Analysis" };
    }

    pub fn query(asker: *Asker, comptime analysis: []const u8, row: usize) Allocator.Error!void {
        try asker.queries.append(asker.arena, .{ .analysis = run.tagOf(analysis), .params = @intCast(row) });
        const solves = comptime for ([_][]const u8{ "op", "dc", "tran" }) |one| {
            if (std.mem.eql(u8, one, analysis)) break true;
        } else false;
        try asker.asks.append(asker.arena, .{ .control = asker.control, .solves = solves });
    }

    /// `dec|oct|lin points from to`.
    pub fn sweepOf(asker: *Asker, control: Control, cursor: *Cursor) Error!@FieldType(Row("ac"), "sweep") {
        const evaluator = asker.evaluator;
        const word = cursor.name();
        const Sweep = @FieldType(Row("ac"), "sweep");
        const points = try evaluator.value(cursor);
        const from = try evaluator.value(cursor);
        const to = try evaluator.value(cursor);
        var sweep: Sweep = .{ .points = 0, .start = from, .stop = to };
        sweep.scale = switch (word) {
            names.of("dec") => .decade,
            names.of("oct") => .octave,
            names.of("lin") => .linear,
            else => return asker.refuse(.form, control.card, "a sweep is 'dec', 'oct' or 'lin', its points, and two frequencies", .{}),
        };
        // A whole number, halves up, as ngspice reads one (`inpgval.c`).
        if (points >= 0.5 and points <= 1e8) sweep.points = @intFromFloat(@floor(points + 0.5));
        if (!sweep.valid()) return asker.refuse(.value, control.card, "a sweep of {d} points from {e} to {e}", .{ points, from, to });
        if (asker.rows.len > 0) sweep.rows = asker.rows[asker.control];
        return sweep;
    }

    /// The row of the source called next: a current source's is the voltage that drives it.
    pub fn source(asker: *Asker, cursor: *Cursor) Error!@FieldType(Row("ac"), "source") {
        return asker.sourceCalled(cursor.called());
    }

    fn sourceCalled(asker: *Asker, called: @import("reader").cursor.Called) Error!@FieldType(Row("ac"), "source") {
        for (asker.built.names.sources, 0..) |named, row| if (std.ascii.eqlIgnoreCase(named.name, called.word)) return .from(row);
        return asker.refuse(.unknown, called.at, "no source is called '{s}'", .{called.word});
    }

    /// `v(node)`, `v(node,node)` or `i(source)`: the unknown it is, and the one it is measured against, `.none` for ground.
    pub fn quantity(asker: *Asker, cursor: *Cursor) Error![2]core.UnknownId {
        const at = cursor.nextPlace();
        const word = cursor.word();
        const letter = if (word.len == 1) std.ascii.toLower(word[0]) else 0;
        const one, const other = try plots.outputNames(asker.evaluator, cursor, at, letter);
        if (letter == 'i') {
            if (other.word.len != 0) return asker.refuse(.form, at, "an output 'i(source)' names one source", .{});
            const row = (try asker.sourceCalled(one)).index();
            if (asker.built.names.sources[row].drives) return asker.refuse(.unsupported, at, "the current of a current source is no unknown", .{});
            return .{ .from(asker.built.circuit.voltage_sources.first_branch.index() + row), .none };
        }
        const unknownOf = core.circuit.Circuit.unknownOf;
        const found = unknownOf(try asker.nodeCalled(one.word, one.at));
        const against: core.UnknownId = if (other.word.len == 0 or names.isGround(names.of(other.word))) .none else unknownOf(try asker.nodeCalled(other.word, other.at));
        if (against == found) return asker.refuse(.value, at, "both nodes of this output are one", .{});
        return .{ found, against };
    }

    /// The node called next, or ground.
    fn nodeOrGround(asker: *Asker, cursor: *Cursor) Error!core.circuit.NodeId {
        const before = cursor.*;
        const name = cursor.name();
        if (names.isGround(name)) return core.circuit.ground;
        cursor.* = before;
        return asker.node(cursor);
    }

    /// The node called next; ground is refused.
    fn node(asker: *Asker, cursor: *Cursor) Error!core.circuit.NodeId {
        const at = cursor.nextPlace();
        return asker.nodeCalled(cursor.word(), at);
    }

    fn nodeCalled(asker: *Asker, word: []const u8, at: Place) Error!core.circuit.NodeId {
        const circuit = &asker.built.circuit;
        if (asker.nodes.count() == 0) {
            try asker.nodes.ensureTotalCapacity(asker.arena, circuit.nodeCount());
            for (0..circuit.nodeCount()) |row| asker.nodes.putAssumeCapacity(names.of(circuit.nodeName(.from(row))), @intCast(row));
        }
        if (word.len != 0) if (asker.nodes.get(names.of(word))) |row| return .from(row);
        return asker.refuse(.unknown, at, "no node of the circuit is called '{s}'", .{word});
    }

    /// `v(node)=value ...` of an .ic or a .nodeset into `list`. A node the circuit does not have is named and set aside.
    fn told(asker: *Asker, control: Control, list: *std.ArrayList(Nodeset)) Error!void {
        var cursor = asker.evaluator.outline.files.at(control.rest);
        while (starts.next(asker.evaluator, &cursor) catch |err| if (err == error.OutOfMemory) return err else null) |pair| {
            const id = asker.nodeCalled(pair.word, pair.at) catch |err| if (err == error.OutOfMemory) return err else continue;
            try asker.agrees(control.kind == .initial, .{ .node = id, .volts = pair.volts }, control.card);
            try list.append(asker.arena, .{ .node = id, .volts = pair.volts });
        }
    }

    /// Tells where `card` gives a node other volts than a card inside a subcircuit did.
    fn agrees(asker: *Asker, is_held: bool, given: Nodeset, card: Place) Error!void {
        const before = asker.inner[@intFromBool(is_held)].get(given.node) orelse return;
        if (before != given.volts) try asker.evaluator.notes.once(&asker.evaluator.outline.files, .ignored, card, "a card inside a subcircuit and one of what calls it give a node two voltages: the outer one holds, in ngspice whichever comes later in the deck with its calls written out");
    }

    fn refuse(asker: *Asker, code: Code, at: Place, comptime format: []const u8, arguments: anytype) Error {
        return asker.evaluator.refuse(code, at, format, arguments);
    }

    fn fault(asker: *Asker, code: Code, at: Place, comptime format: []const u8, arguments: anytype) Error!void {
        return asker.evaluator.notes.fault(&asker.evaluator.outline.files, code, at, format, arguments);
    }
};

pub const Nodeset = starts.Nodeset;

/// The session of the analysis cards `pass` runs, in the deck's order, per
/// query its card, and what the `.ic` cards hold. Its tables live in the evaluator's arena; it borrows
/// the circuit and `machine`. `shown_from` is `Deck.shown_from`.
pub fn session(evaluator: *Evaluator, asked: *const Asked, built: *const Built, machine: *const plan.machine.Machine, pass: Pass, shown_from: u32) Error!struct { run.Session, []const Ask, []const Nodeset } {
    var asker: Asker = .{ .evaluator = evaluator, .asked = asked, .built = built, .arena = evaluator.arena, .whole = pass.control == outlines.none, .starts_given = pass.starts_given, .rows = if (pass.trial) |trial| trial.rows else &.{} };
    const controls = evaluator.outline.controls.items;
    for (built.stands) |one| {
        try (if (one.is_held) &asker.initial else &asker.nodesets).append(asker.arena, one.given);
        if (one.is_held) asker.initial_card = one.card;
        try asker.agrees(one.is_held, one.given, one.card);
        try asker.inner[@intFromBool(one.is_held)].put(asker.arena, one.given.node, one.given.volts);
    }
    for (controls) |control| {
        if (control.kind == .nodeset) try asker.told(control, &asker.nodesets);
        if (control.kind == .initial) {
            try asker.told(control, &asker.initial);
            asker.initial_card = control.card;
        }
    }
    try asker.op.append(asker.arena, .{ .nodesets = asker.nodesets.items });
    for (controls, 0..) |control, row| {
        asker.control = @intCast(row);
        if (pass.control != outlines.none and pass.control != row or !pass.asks(control.kind)) continue;
        if (pass.point) {
            try asker.query("op", 0);
            asker.asks.items[0].scale = try asker.scaleOf(try passes.sweepOf(evaluator, control));
            break;
        }
        if (pass.part != .all and (control.kind == .tran or control.kind == .trannoise or periodic.is(control.kind)) != (pass.part == .moving)) continue;
        var cursor = evaluator.outline.files.at(control.rest);
        try unlessRefused(asker.ask(control, &cursor), {});
    }
    // A Monte Carlo of a deck that asks nothing is of its operating point.
    if (asker.queries.items.len == 0 and pass.scatter != outlines.none and pass.part != .moving and pass.control == outlines.none and for (controls) |control| {
        if (asks(control.kind)) break false;
    } else true) {
        asker.control = pass.scatter;
        try asker.query("op", 0);
    }
    try evaluator.notes.settled();
    if (asker.tran.items.len > 0) {
        // Whoever works these cards out says what is wrong with them, and draws what they draw.
        var unheard: Notes = .init(asker.arena);
        var again = evaluator.*;
        again.notes, again.dice = .{ &unheard, null };
        const kept = try unlessRefused(asker.keptOf(&again, shown_from), &.{});
        for (asker.tran.items) |*row| row.kept = kept;
    }
    var parameters: run.Parameters = undefined;
    inline for (@typeInfo(run.Parameters).@"struct".field_names) |field| {
        @field(parameters, field) = if (@hasField(Asker, field)) @field(asker, field).items else &.{};
    }
    return .{ .{ .circuit = &built.circuit, .queries = asker.queries.items, .parameters = parameters, .accuracy = asked.accuracy, .machine = machine, .overrides = .{ .steady = asker.steady, .evaluate = asked.evaluate, .linear = if ((asked.evaluate orelse .cpu) != .cpu) .held_factor else null }, .title = evaluator.outline.title, .folds = asked.folds, .shows_currents = !asked.saves or asked.currents }, asker.asks.items, asker.initial.items };
}

/// Whether any card asks for an analysis; refused where none does.
pub fn asksAny(evaluator: *Evaluator) Error!void {
    for (evaluator.outline.controls.items) |control| if (control.kind == .scatter or asks(control.kind)) return;
    return evaluator.refuse(.form, .{ .at = 0, .file = evaluator.outline.scopes.items[0].place.file }, "the deck asks for no analysis (.op, .dc, .ac, .tran, ...; a control block is not run)", .{});
}

/// The row type of the analysis `name`.
pub fn Row(comptime name: []const u8) type {
    return @typeInfo(@FieldType(run.Parameters, name)).pointer.child;
}

// ---- private ----

/// Puts the node or source of `column`, `v(a)` or `i(v1)`, among those `asked` for, and nothing for no name; false where it is the column of neither.
fn wants(asked: *[2]naming.Asked, arena: Allocator, column: []const u8) Allocator.Error!bool {
    if (column.len == 0) return true;
    const kind = std.mem.findScalar(u8, "vi", column[0]) orelse return false;
    if (column.len < 4 or column[1] != '(') return false;
    _ = try asked[kind].put(arena, column[2 .. column.len - 1], 0);
    return true;
}

/// The device behind the current source whose voltage is row `row` of the circuit's sources; null for a voltage source.
fn driveOf(built: *const Built, row: usize) @FieldType(Row("tf"), "drive") {
    if (!built.names.sources[row].drives) return null;
    const control = built.circuit.voltage_sources.plus[row];
    for (built.circuit.batches) |batch| {
        if (!isOf(batch, "vccs")) continue;
        for (batch.terminal(0), batch.terminal(1), batch.terminal(2)) |from, into, felt| {
            if (felt == control) return .{ .from = from, .into = into, .siemens = device.parameterOf(batch, "gain") catch unreachable };
        }
    } else unreachable;
}

/// Whether `batch` is of the model called `model`.
fn isOf(batch: core.circuit.Batch, model: []const u8) bool {
    return std.mem.eql(u8, @tagName(device.modelOfKernel(device.kindOf(batch))), model);
}

/// Whether a card of this kind asks for an analysis; one of a Monte Carlo's scatter asks of its runs alone.
fn asks(kind: Control.Kind) bool {
    return switch (kind) {
        .op, .dc, .ac, .tran, .noise, .tf, .sens, .pz, .sp, .pss, .hb, .pac, .hbac, .pnoise, .hbnoise, .trannoise, .moments => true,
        .option, .temperature, .initial, .nodeset, .save, .probe, .print, .measure, .step, .four, .fft, .scatter, .optimize => false,
    };
}
