//! What a deck asks of its circuit: its options, initial conditions and
//! analysis cards in; the settings the circuit is made under, and then the
//! core's session, out. In two steps, because a scale or a temperature
//! changes the circuit, and an analysis names its nodes and sources.
//! Cites: ngspice 47 `spicelib/parser/inp2dot.c` (the analysis cards),
//! `spicelib/analysis/traninit.c` (the longest step: the print step or a
//! fiftieth of what is printed), `dcpss.c`; the manual's 11.1.1 for `uic`.
//!
//! Contents:
//! - `pub const Asked = struct`: what the options say.
//! - `pub const Asker = struct`: turns analysis cards into rows and queries.
//!     - `pub fn last(asker: *Asker) *Ask`, `pub fn query(asker: *Asker, comptime analysis: []const u8, row: usize) Allocator.Error!void`
//!     - `pub fn sweepOf(asker: *Asker, control: Control, cursor: *Cursor)`, `pub fn source(asker: *Asker, cursor: *Cursor)`, `pub fn quantity(asker: *Asker, cursor: *Cursor)`
//! - `pub fn options(evaluator: *Evaluator) Error!Asked`
//! - `pub const Ask = struct`: a query's card.
//! - `pub fn session(evaluator: *Evaluator, asked: *const Asked, built: *const Built, machine: *const plan.machine.Machine, pass: Pass) Error!struct { run.Session, []const Ask, []const Nodeset }`
//! - `pub fn asksAny(evaluator: *Evaluator) Error!void`
//! - `pub fn Row(comptime name: []const u8) type`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const plan = @import("plan");
const run = @import("run");
const expression = @import("expression.zig");
const names = @import("names.zig");
const number = @import("number.zig");
const outlines = @import("outline.zig");
const passes = @import("passes.zig");
const periodic = @import("periodic.zig");
const place = @import("place.zig");
const ports_module = @import("ports.zig");
const spectra = @import("spectra.zig");
const Built = place.Built;
const Code = @import("notes.zig").Code;
const Cursor = @import("cursor.zig").Cursor;
const Evaluator = expression.Evaluator;
const Notes = @import("notes.zig").Notes;
const Pass = passes.Pass;
const Place = @import("cursor.zig").Place;
const Settings = @import("elaborate.zig").Settings;
const Error = Notes.Error;
const Control = outlines.Control;

/// What the options say, before there is a circuit.
pub const Asked = struct {
    settings: Settings = .{},
    accuracy: core.Accuracy = .{},
    method: @FieldType(Row("tran"), "method") = .trapezoid,
    /// The longest step of a transient that names none; 0 for ngspice's own bound.
    longest: f64 = 0,
};

/// A query's card, a row of `Outline.controls`; the first time a transient
/// prints; how far a small signal is turned, in degrees; what the axis of a
/// sweep is called; what the names of columns nobody asked for start with;
/// whether every point of its result is one the circuit was solved at; and of
/// a run that drives one port the circuit's ports, in the order of their runs;
/// and what the core's result becomes.
pub const Ask = struct { control: u32, solves: bool, from: f64 = 0, phase: f64 = 0, scale: []const u8 = "", without: []const u8 = "", ports: []const ports_module.Port = &.{}, shape: periodic.Shape = .as_it_is };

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
    nodesets: std.ArrayList(Nodeset) = .empty,
    initial: std.ArrayList(Nodeset) = .empty,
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
    /// The solver of the periods, once a card asked for one, and the row of the last `.hb`.
    steady: ?plan.Steady = null,
    balance: ?u32 = null,

    fn ask(asker: *Asker, control: Control, cursor: *Cursor) Error!void {
        const evaluator = asker.evaluator;
        const arena = asker.arena;
        switch (control.kind) {
            .op => try asker.query("op", 0),
            .dc => {
                const sweep = try passes.sweepOf(evaluator, control);
                // What the core cannot sweep has passes of its own, and this may be one.
                if (!sweep.isPlain() and asker.whole) return;
                const swept = try asker.source(cursor);
                try asker.dc.append(arena, .{ .swept = .{ .source = swept }, .start = sweep.inner.start, .stop = sweep.inner.stop, .step = sweep.inner.step });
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
                if (asker.ac.items.len == before) return asker.refuse(.form, control.card, "no source has a small signal ('ac 1')", .{});
            },
            .tran => try asker.transient(control, cursor),
            .noise => {
                const settings = &asker.asked.settings;
                // The core's resistors make their noise at 27 degrees.
                if (settings.temperature != 27) return asker.refuse(.unsupported, control.card, "noise at {d} degrees is not built, only at 27", .{settings.temperature});
                const output = try asker.quantity(cursor);
                const from = try asker.source(cursor);
                try asker.noise.append(arena, .{ .output = output, .source = from, .sweep = try asker.sweepOf(control, cursor) });
                try asker.query("noise", asker.noise.items.len - 1);
            },
            .tf => {
                const output = try asker.quantity(cursor);
                try asker.tf.append(arena, .{ .output = output, .source = try asker.source(cursor) });
                try asker.query("tf", asker.tf.items.len - 1);
            },
            .sens => {
                const output = try asker.quantity(cursor);
                if (cursor.peek() != 0) return asker.refuse(.unsupported, cursor.place(), "the sensitivity of a small signal is not built", .{});
                // What has charges is a transistor or a diode; the linear sources and the coils have none.
                for (asker.built.circuit.batches) |batch| if (device.productionOf(device.kindOf(batch)) != null and device.layoutOf(device.kindOf(batch)).site_count > 0) break try evaluator.notes.warn(&evaluator.outline.files, .ignored, control.card, "the sensitivity to what a transistor's or a diode's card says is not given", .{});
                try asker.sens.append(arena, .{ .output = output });
                try asker.query("sens", asker.sens.items.len - 1);
            },
            .pz => {
                const without = try asker.poles(control, cursor);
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
            // `Answers` works them out; what is wrong with one is said before anything runs.
            .four, .fft => _ = try spectra.read(evaluator, arena, asker.control),
            .option, .temperature, .initial, .nodeset, .save, .print, .measure, .step => {},
        }
        const reads_all = switch (control.kind) {
            .op, .ac, .noise, .tf, .pz, .sp, .pss, .hb, .pac, .hbac, .pnoise, .hbnoise => false,
            // They look at the rest of their card themselves, or in a place of their own.
            .dc, .tran, .sens, .option, .temperature, .initial, .nodeset, .save, .print, .measure, .step, .four, .fft => true,
        };
        const left = cursor.peek();
        if (reads_all or left == 0) return;
        const at = cursor.place();
        // How often a noise prints what each part gives: the parts are not told.
        if (control.kind == .noise and std.ascii.isDigit(left)) {
            _ = try evaluator.value(cursor);
            if (cursor.peek() == 0) return evaluator.notes.warn(&evaluator.outline.files, .ignored, at, "the noise of each element is not given, only the sum", .{});
        }
        return asker.refuse(.unsupported, at, "what stands from here on this card is not read", .{});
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
        if (cursor.peek() == 0) {
            if (sources.plus.len == 0) return asker.refuse(.unsupported, control.card, "the poles of a circuit without a source are not built", .{});
            // No input and no output has a say in them: what the first source drives stands for both.
            const driven = if (sources.plus[0] != core.circuit.ground) sources.plus[0] else sources.minus[0];
            try asker.pz.append(asker.arena, .{ .source = .from(0), .output = unknownOf(driven) });
            return "zero(";
        }
        var ahead = cursor.*;
        _ = ahead.word();
        if (ahead.take('(')) {
            const output = try asker.quantity(cursor);
            try asker.pz.append(asker.arena, .{ .output = output, .source = try asker.source(cursor) });
            return "";
        }
        const ends = [2]core.circuit.NodeId{ try asker.nodeOrGround(cursor), try asker.nodeOrGround(cursor) };
        const output = try asker.node(cursor);
        const against = try asker.nodeOrGround(cursor);
        if (against != core.circuit.ground) return asker.refuse(.unsupported, control.card, "an output between two nodes is not built", .{});
        if (cursor.name() != comptime names.of("vol")) return asker.refuse(.unsupported, control.card, "the input is a voltage: '.pz in 0 out 0 vol pz'", .{});
        const row = for (sources.plus, sources.minus, 0..) |plus, minus, row| {
            if (plus == ends[0] and minus == ends[1] and !asker.built.names.sources[row].drives) break row;
        } else return asker.refuse(.unknown, control.card, "no voltage source stands between the input's nodes", .{});
        try asker.pz.append(asker.arena, .{ .source = .from(row), .output = unknownOf(output) });
        return switch (cursor.name()) {
            names.of("pol") => "zero(",
            names.of("zer") => "pole(",
            names.of("pz") => "",
            else => asker.refuse(.form, control.card, "what is asked for is 'pol', 'zer' or 'pz'", .{}),
        };
    }

    /// `.tran step end [from [longest]] [uic]`.
    fn transient(asker: *Asker, control: Control, cursor: *Cursor) Error!void {
        const evaluator = asker.evaluator;
        const step = try evaluator.value(cursor);
        const end = try evaluator.value(cursor);
        var rest: [2]f64 = .{ 0, 0 };
        var count: usize = 0;
        var given = false;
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
        var row: Row("tran") = .{ .end = end, .print_step = step, .step_max = longest, .method = asker.asked.method };
        // ngspice's own bound rests on what is printed, the core's on the whole run.
        if (from > 0 and longest == 0) row.step_max = @min(step, (end - from) / 50);
        if (given) {
            const values = try asker.arena.alloc(f64, asker.built.circuit.unknown_count);
            @memset(values, 0);
            // A node a source holds against ground starts where the source does.
            const circuit = &asker.built.circuit;
            const sources = &circuit.voltage_sources;
            for (sources.plus, sources.minus, sources.shapes, sources.parameter_starts[0..sources.plus.len]) |plus, minus, shape, first| {
                const volts = core.circuit.waveform.value(shape, sources.parameters[first..], 0);
                if (minus == core.circuit.ground) values[plus.index()] = volts;
                if (plus == core.circuit.ground) values[minus.index()] = -volts;
            }
            for (asker.built.turns) |turn| values[turn.node.index()] = turn.start;
            for (asker.initial.items) |told_node| values[told_node.node.index()] = told_node.volts;
            row.start = .{ .initial = values };
        } else if (asker.initial.items.len != 0) {
            return asker.refuse(.unsupported, control.card, "an .ic without 'uic' on this card holds the nodes while the start is solved, which is not built", .{});
        }
        const crossings = try asker.arena.alloc(@typeInfo(@FieldType(Row("tran"), "crossings")).pointer.child, asker.built.turns.len);
        for (crossings, asker.built.turns) |*crossing, turn| crossing.* = .{ .node = turn.node, .threshold = turn.volts, .band = turn.band };
        row.crossings = crossings;
        try asker.tran.append(asker.arena, row);
        try asker.query("tran", asker.tran.items.len - 1);
        asker.last().from = from;
    }

    fn scaleOf(asker: *Asker, sweep: passes.Sweep) Allocator.Error![]const u8 {
        const name = try asker.arena.dupe(u8, sweep.scale());
        return std.ascii.lowerString(name, name);
    }

    /// The query asked last.
    pub fn last(asker: *Asker) *Ask {
        return &asker.asks.items[asker.asks.items.len - 1];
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
        if (points >= 1 and points <= 1e8) sweep.points = @intFromFloat(points);
        if (!sweep.valid()) return asker.refuse(.value, control.card, "a sweep of {d} points from {e} to {e}", .{ points, from, to });
        return sweep;
    }

    /// The row of the source called next: a current source's is the voltage that drives it.
    pub fn source(asker: *Asker, cursor: *Cursor) Error!@FieldType(Row("ac"), "source") {
        _ = cursor.peek();
        const at = cursor.place();
        const word = cursor.word();
        for (asker.built.names.sources, 0..) |named, row| if (std.ascii.eqlIgnoreCase(named.name, word)) return .from(row);
        return asker.refuse(.unknown, at, "no source is called '{s}'", .{word});
    }

    /// `v(node)` or `i(source)`: the unknown it is.
    pub fn quantity(asker: *Asker, cursor: *Cursor) Error!core.UnknownId {
        _ = cursor.peek();
        const at = cursor.place();
        const what = cursor.name();
        if (!cursor.take('(')) return asker.refuse(.form, at, "an output is 'v(node)' or 'i(source)'", .{});
        const found: core.UnknownId = switch (what) {
            names.of("v") => core.circuit.Circuit.unknownOf(try asker.node(cursor)),
            names.of("i") => current: {
                const row = (try asker.source(cursor)).index();
                if (asker.built.names.sources[row].drives) return asker.refuse(.unsupported, at, "the current of a current source is no unknown", .{});
                break :current .from(asker.built.circuit.voltage_sources.first_branch.index() + row);
            },
            else => return asker.refuse(.form, at, "an output is 'v(node)' or 'i(source)'", .{}),
        };
        if (!cursor.take(')')) return asker.refuse(.unsupported, at, "an output between two nodes is not built", .{});
        return found;
    }

    /// The node called next, or ground.
    fn nodeOrGround(asker: *Asker, cursor: *Cursor) Error!core.circuit.NodeId {
        const before = cursor.*;
        const name = cursor.name();
        for ([_][]const u8{ "0", "gnd", "ground" }) |ground| if (name == names.of(ground)) return core.circuit.ground;
        cursor.* = before;
        return asker.node(cursor);
    }

    /// The node called next; ground is refused.
    fn node(asker: *Asker, cursor: *Cursor) Error!core.circuit.NodeId {
        const circuit = &asker.built.circuit;
        if (asker.nodes.count() == 0) {
            try asker.nodes.ensureTotalCapacity(asker.arena, circuit.nodeCount());
            for (0..circuit.nodeCount()) |row| asker.nodes.putAssumeCapacity(names.of(circuit.nodeName(.from(row))), @intCast(row));
        }
        _ = cursor.peek();
        const at = cursor.place();
        const word = cursor.word();
        if (word.len != 0) if (asker.nodes.get(names.of(word))) |row| return .from(row);
        return asker.refuse(.unknown, at, "no node of the circuit is called '{s}'", .{word});
    }

    /// `v(node)=value ...` of an .ic or a .nodeset into `list`. A node the circuit does not have is named and set aside.
    fn told(asker: *Asker, control: Control, list: *std.ArrayList(Nodeset)) Error!void {
        var cursor = asker.evaluator.outline.files.at(control.rest);
        while (cursor.peek() != 0) {
            if (cursor.take(',')) continue;
            const at = cursor.place();
            if (cursor.name() != (comptime names.of("v")) or !cursor.take('(')) return asker.fault(.form, at, "this card is 'v(node)=value ...'", .{});
            const found = asker.node(&cursor);
            if (!cursor.take(')') or !cursor.take('=')) return asker.fault(.form, at, "this card is 'v(node)=value ...'", .{});
            const volts = asker.evaluator.value(&cursor) catch |err| return if (err == error.OutOfMemory) err else {};
            const id = found catch |err| if (err == error.OutOfMemory) return err else continue;
            try list.append(asker.arena, .{ .node = id, .volts = volts });
        }
    }

    fn refuse(asker: *Asker, code: Code, at: Place, comptime format: []const u8, arguments: anytype) Error {
        return asker.evaluator.notes.refuse(&asker.evaluator.outline.files, code, at, format, arguments);
    }

    fn fault(asker: *Asker, code: Code, at: Place, comptime format: []const u8, arguments: anytype) Error!void {
        return asker.evaluator.notes.fault(&asker.evaluator.outline.files, code, at, format, arguments);
    }
};

/// A node and the volts a card gives it.
pub const Nodeset = @typeInfo(@FieldType(Row("op"), "nodesets")).pointer.child;

/// The options this reader looks at itself; the core's own are the fields of `core.Accuracy`.
const Option = enum { scale, temp, tnom, wnflag, rshunt, gshunt, cshunt, delmax, maxord, xmu };

/// Reads the option and temperature cards, and the step and end of the first
/// transient. An option nothing here reads is named once and set aside.
pub fn options(evaluator: *Evaluator) Error!Asked {
    var asked: Asked = .{};
    var rests = false;
    for (evaluator.outline.controls.items) |control| {
        var cursor = evaluator.outline.files.at(control.rest);
        option(evaluator, control, &cursor, &asked, &rests) catch |err| switch (err) {
            error.Refused => {}, // it is in the notes
            error.OutOfMemory => return err,
        };
    }
    asked.settings.rests = rests;
    asked.settings.gmin = asked.accuracy.gmin;
    if (core.accuracy.invalidOption(asked.accuracy)) |name| {
        for (evaluator.outline.controls.items) |control| if (control.kind == .option) {
            try evaluator.notes.fault(&evaluator.outline.files, .value, control.card, "'{t}' is out of its range", .{name});
            break;
        };
    }
    try evaluator.notes.settled();
    return asked;
}

/// The session of the analysis cards `pass` runs, in the deck's order, per
/// query its card, and what the `.ic` cards hold. Its tables live in the evaluator's arena; it borrows
/// the circuit and `machine`.
pub fn session(evaluator: *Evaluator, asked: *const Asked, built: *const Built, machine: *const plan.machine.Machine, pass: Pass) Error!struct { run.Session, []const Ask, []const Nodeset } {
    var asker: Asker = .{ .evaluator = evaluator, .asked = asked, .built = built, .arena = evaluator.arena, .whole = pass.control == outlines.none };
    const controls = evaluator.outline.controls.items;
    for (controls) |control| {
        if (control.kind == .nodeset) try asker.told(control, &asker.nodesets);
        if (control.kind == .initial) try asker.told(control, &asker.initial);
    }
    try asker.op.append(asker.arena, .{ .nodesets = asker.nodesets.items });
    for (controls, 0..) |control, row| {
        asker.control = @intCast(row);
        if (pass.control != outlines.none and pass.control != row) continue;
        if (pass.point) {
            try asker.query("op", 0);
            asker.asks.items[0].scale = try asker.scaleOf(try passes.sweepOf(evaluator, control));
            break;
        }
        if (pass.part != .all and (control.kind == .tran or periodic.is(control.kind)) != (pass.part == .moving)) continue;
        var cursor = evaluator.outline.files.at(control.rest);
        asker.ask(control, &cursor) catch |err| switch (err) {
            error.Refused => {}, // it is in the notes, and the next card may have more to say
            error.OutOfMemory => return err,
        };
    }
    try evaluator.notes.settled();
    var parameters: run.Parameters = undefined;
    inline for (@typeInfo(run.Parameters).@"struct".field_names) |field| {
        @field(parameters, field) = if (@hasField(Asker, field)) @field(asker, field).items else &.{};
    }
    return .{ .{ .circuit = &built.circuit, .queries = asker.queries.items, .parameters = parameters, .accuracy = asked.accuracy, .machine = machine, .overrides = .{ .steady = asker.steady }, .title = evaluator.outline.title }, asker.asks.items, asker.initial.items };
}

/// Whether any card asks for an analysis; refused where none does.
pub fn asksAny(evaluator: *Evaluator) Error!void {
    for (evaluator.outline.controls.items) |control| switch (control.kind) {
        .op, .dc, .ac, .tran, .noise, .tf, .sens, .pz, .sp, .pss, .hb, .pac, .hbac, .pnoise, .hbnoise => return,
        .option, .temperature, .initial, .nodeset, .save, .print, .measure, .step, .four, .fft => {},
    };
    return refuse(evaluator, .form, .{ .at = 0, .file = evaluator.outline.scopes.items[0].place.file }, "the deck asks for no analysis (.op, .dc, .ac, .tran, ...; a control block is not run)", .{});
}

/// The row type of the analysis `name`.
pub fn Row(comptime name: []const u8) type {
    return @typeInfo(@FieldType(run.Parameters, name)).pointer.child;
}

// ---- private ----

fn refuse(evaluator: *Evaluator, code: Code, at: Place, comptime format: []const u8, arguments: anytype) Error {
    return evaluator.notes.refuse(&evaluator.outline.files, code, at, format, arguments);
}

fn option(evaluator: *Evaluator, control: Control, cursor: *Cursor, asked: *Asked, rests: *bool) Error!void {
    switch (control.kind) {
        .op, .dc, .ac, .noise, .tf, .sens, .pz, .sp => {
            rests.* = true;
            asked.settings.noise = asked.settings.noise or control.kind == .noise;
            asked.settings.names = asked.settings.names or control.kind == .noise or control.kind == .sens;
            asked.settings.moves = asked.settings.moves or control.kind == .ac or control.kind == .noise or control.kind == .pz or control.kind == .sp;
        },
        // The sources move as in a transient of one period.
        .pss, .hb, .pac, .hbac, .pnoise, .hbnoise => {
            asked.settings.moves = true;
            asked.settings.noise = asked.settings.noise or control.kind == .pnoise or control.kind == .hbnoise;
            asked.settings.names = asked.settings.names or asked.settings.noise;
            const tone = try periodic.toneOf(evaluator, control) orelse return;
            if (asked.settings.clock == null) asked.settings.clock = .{ .step = 1 / (100 * tone), .end = 1 / tone };
        },
        .temperature => asked.settings.temperature = try evaluator.value(cursor),
        .tran => {
            asked.settings.moves = true;
            const step = try evaluator.value(cursor);
            const end = try evaluator.value(cursor);
            if (!(step > 0) or !(end > 0) or !std.math.isFinite(end)) return refuse(evaluator, .value, control.card, "a transient's step and end are positive", .{});
            if (asked.settings.clock == null) asked.settings.clock = .{ .step = step, .end = end };
            while (cursor.item()) |item| {
                if (std.ascii.isAlphabetic(cursor.peek())) {
                    asked.settings.starts = asked.settings.starts or cursor.name() == comptime names.of("uic");
                } else cursor.skipValue();
                _ = item;
            }
        },
        .option => while (cursor.item()) |item| {
            // An option without a value is a switch.
            const key = if (item.key != 0) item.key else cursor.name();
            const name = names.spelled(&key);
            if (item.key != 0 and std.mem.eql(u8, name, "method")) {
                const word = cursor.word();
                if (std.ascii.startsWithIgnoreCase(word, "gear")) asked.method = .gear2 else if (!std.ascii.startsWithIgnoreCase(word, "trap")) return refuse(evaluator, .unsupported, item.place, "no method is called '{s}'", .{word});
                continue;
            }
            const settings = &asked.settings;
            if (item.key != 0) {
                if (std.meta.stringToEnum(Option, name)) |known| {
                    const value = try evaluator.value(cursor);
                    switch (known) {
                        .scale => settings.scale = value,
                        .temp => settings.temperature = value,
                        .tnom => settings.nominal = value,
                        .wnflag => settings.by_finger = value != 0,
                        .rshunt => settings.shunt = 1 / value,
                        .gshunt => settings.shunt = value,
                        .cshunt => settings.shunt_farads = value,
                        .delmax => asked.longest = value,
                        .maxord => if (value != 2) return refuse(evaluator, .unsupported, item.place, "an order of {d} is not built: a transient runs at order two", .{value}),
                        .xmu => if (value != 0.5) return refuse(evaluator, .unsupported, item.place, "a damped trapezoid is not built", .{}),
                    }
                    continue;
                }
                if (try accuracy(evaluator, cursor, &asked.accuracy, name)) continue;
                cursor.skipValue();
            }
            if (!isSettled(name)) try evaluator.notes.warn(&evaluator.outline.files, .ignored, item.place, "option '{s}' is not read", .{evaluator.outline.files.wordAt(item.place)});
        },
        // A value inside a device is asked for by the device's name.
        .save, .print, .measure => while (cursor.peek() != 0) : (cursor.at += 1) {
            asked.settings.names = asked.settings.names or cursor.text[cursor.at] == '@';
        },
        .initial, .nodeset, .step, .four, .fft => {},
    }
}

/// Sets the field of the core's options called `name`; false when there is none.
fn accuracy(evaluator: *Evaluator, cursor: *Cursor, into: *core.Accuracy, written: []const u8) Error!bool {
    // HSPICE's names for four of them.
    const others: std.StaticStringMap([]const u8) = .initComptime(.{ .{ "relv", "reltol" }, .{ "absv", "vntol" }, .{ "absi", "abstol" }, .{ "gmindc", "gmin" } });
    const name = others.get(written) orelse written;
    inline for (@typeInfo(core.Accuracy).@"struct".field_names) |field| if (std.mem.eql(u8, name, field)) {
        const at = cursor.place();
        const value = try evaluator.value(cursor);
        const Field = @FieldType(core.Accuracy, field);
        if (Field == f64) {
            @field(into, field) = value;
        } else {
            if (!(value >= 0 and value <= std.math.maxInt(Field)) or value != @trunc(value)) return refuse(evaluator, .value, at, "'{s}' is a count", .{name});
            @field(into, field) = @intFromFloat(value);
        }
        return true;
    };
    return false;
}

/// Options that change no answer here: the solver ngspice is told to use, what it prints.
fn isSettled(name: []const u8) bool {
    for ([_][]const u8{ "klu", "sparse", "numdgt", "nopage", "noacct", "acct", "list", "node", "nomod", "opts", "post", "probe", "ingold", "filetype" }) |known| {
        if (std.mem.eql(u8, known, name)) return true;
    }
    return false;
}
