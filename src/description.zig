//! A plain dump of one circuit of the core and one analysis of it, for tests
//! and tools: text in; the public builder's circuit and the session that
//! asks for the analysis out. It is not a netlist: one element a line, SI
//! units, no dialect, no expression, no include, and it is never grown into
//! one. A front end that reads a netlist builds its circuits through
//! `core.circuit.Builder` itself (docs/EXTENDING.md, "A front end").
//!
//! One element per line, whitespace-separated:
//!   node <name>                                     (every node, in order, before any element)
//!   card <name> <model> <count> geometry <k=v>... parameters <k=v>...
//!   vdc <plus> <minus> <volts>
//!   vpulse <plus> <minus> <low> <high> <delay> <rise> <fall> <width> <period>
//!   r <a> <b> <ohms>          c <a> <b> <farads>          l <a> <b> <henries>
//!   m <card> <d> <g> <s> <b> [<parallel devices>]
//!   nodeset <node> <volts>                          (held in the operating point's first solve)
//!   start <node> <volts>                            (a transient starts at these, at rest, every other unknown zero, and solves no operating point)
//!   op | tran <print_step> <end> [<longest step>] | dc <source row> <start> <stop> <step>
//!   ac <source row> <per decade> <start> <stop>
//!   watch <node>...                                 (the nodes whose waveform is written)
//!
//! Contents:
//! - `pub const watched_max`: the most nodes a description may watch.
//! - `pub const Analysis = union(enum)`: the analysis asked for.
//! - `pub const Description = struct`: a description parsed.
//! - `pub const Fault = struct`: what a text gets wrong, and in which line.
//! - `pub fn parse(arena: Allocator, text: []const u8) !Description`
//! - `pub fn read(arena: Allocator, text: []const u8, fault: *Fault) !Description`: `parse`, and what was wrong.
//! - `pub fn build(gpa: Allocator, parsed: Description) !Circuit`
//! - `pub fn sessionOf(arena: Allocator, circuit: *const Circuit, parsed: Description, machine: *const plan.machine.Machine) (Allocator.Error || error{NoSource})!run.Session`
//! - `pub fn setting(arena: Allocator, session: *run.Session, argument: []const u8) Allocator.Error!bool`
//! - `pub fn pin(overrides: *plan.Overrides, argument: []const u8) bool`
//! - `pub fn option(accuracy: *core.Accuracy, argument: []const u8) !bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const plan = @import("plan");
const run = @import("run");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// The most nodes a description may watch.
pub const watched_max = 64;

/// The analysis a description asks for, with its row of parameters.
pub const Analysis = union(enum) {
    op,
    /// `step_max` 0 leaves ngspice's own bound.
    tran: struct { print_step: f64, end: f64, step_max: f64 = 0 },
    dc: struct { source: u32, start: f64, stop: f64, step: f64 },
    ac: struct { source: u32, per_decade: u32, start: f64, stop: f64 },
};

/// A description parsed: its nodes, cards and elements, the analysis and the
/// watched nodes. Its slices live in the arena `parse` was given and in its text.
pub const Description = struct {
    names: []const []const u8,
    cards: []const CardLine,
    elements: []const Element,
    nodesets: []const Nodeset,
    /// The nodes a transient starts from; none, and it starts at its operating point.
    starts: []const Nodeset,
    analysis: Analysis,
    /// The nodes whose waveform a tool prints; empty for every one.
    watched: []const []const u8,
    /// What the circuit's builder must hold.
    census: Census,
    /// The line that asks for the analysis, counted from one; 0 where none does.
    analysis_line: u32,
};

/// What a text gets wrong, for one that came from outside.
pub const Fault = struct {
    /// Counted from one; 0 where no single line is to blame.
    line: u32 = 0,
    why: []const u8 = "",
};

/// What the first pass over a description counts, to size the builder once.
const Census = struct {
    nodes: u32 = 0,
    name_bytes: u32 = 0,
    sources: u32 = 0,
    waveform_values: u32 = 0,
    resistors: u32 = 0,
    capacitors: u32 = 0,
    inductors: u32 = 0,
    cards: u16 = 0,
};

/// One element of a description, its nodes as indices into the node list
/// (`ground_index` for ground).
const Element = union(enum) {
    vdc: struct { plus: u32, minus: u32, volts: f64 },
    vpulse: struct { plus: u32, minus: u32, values: [7]f64 },
    resistor: struct { a: u32, b: u32, ohms: f64 },
    capacitor: struct { a: u32, b: u32, farads: f64 },
    inductor: struct { a: u32, b: u32, henries: f64 },
    transistor: struct { card: u16, terminals: [4]u32, parallel: f64 },
};

/// A node the operating point's first solve holds near a value.
const Nodeset = @typeInfo(@FieldType(@typeInfo(@FieldType(run.Parameters, "op")).pointer.child, "nodesets")).pointer.child;

/// The words of a line.
const Fields = std.mem.TokenIterator(u8, .scalar);

/// The node index that stands for ground.
const ground_index = std.math.maxInt(u32);

/// The steps of a sweep stay below it, for both sweeps count their points as a `u32`; and a transient's, whose points the forecast counts one by one.
const points_max = std.math.maxInt(u32) - 1;

/// A production card as parsed: its name and line, its model, its instance count and how many followed, its geometry and its parameters.
const CardLine = struct {
    name: []const u8,
    line: u32,
    made: u32 = 0,
    kind: device.Kind,
    instances: u32,
    geometry: []const device.Parameter,
    parameters: []const device.Parameter,
};

/// Reads the text of a description. Everything it returns lives in `arena`
/// and in `text`, which must outlive it. Errors: `BadLine` and the names of
/// what a line gets wrong, `OutOfMemory`.
pub fn parse(arena: Allocator, text: []const u8) !Description {
    var unheard: Fault = .{};
    return read(arena, text, &unheard);
}

/// `parse`; where it fails `fault` says in words what is wrong and in which line, but of `OutOfMemory`. What it returns can be
/// built: every condition of `core.circuit.Builder` that a text can break is asked here, for a fast build asks none.
pub fn read(arena: Allocator, text: []const u8, fault: *Fault) !Description {
    fault.* = .{};
    return linesOf(arena, text, fault) catch |failure| {
        if (fault.why.len == 0) fault.why = whyOf(failure);
        return failure;
    };
}

/// The circuit of `parsed`, through the core's public builder. Caller owns
/// it and must `deinit` it. Errors: `OutOfMemory`, and a card VerA's set-up refuses.
pub fn build(gpa: Allocator, parsed: Description) !Circuit {
    const census = parsed.census;
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = census.nodes,
        .name_bytes = census.name_bytes,
        .voltage_sources = census.sources,
        .waveform_values = census.waveform_values,
        .resistors = census.resistors,
        .capacitors = census.capacitors,
        .batches = census.cards + @intFromBool(census.inductors > 0),
    });
    errdefer builder.deinit();
    const ids = try gpa.alloc(NodeId, parsed.names.len);
    defer gpa.free(ids);
    for (parsed.names, ids) |name, *id| id.* = builder.node(name);
    const cards = try gpa.alloc(device.ProductionCard, parsed.cards.len);
    defer gpa.free(cards);
    for (parsed.cards, cards) |line, *made| {
        const prepared = try device.prepare(gpa, line.kind, line.parameters, line.geometry);
        defer gpa.free(prepared);
        made.* = try device.productionCard(&builder, line.kind, prepared, line.instances);
    }
    const coils = if (census.inductors > 0) try device.card(&builder, .lrs, .{}, census.inductors) else null;
    for (parsed.elements) |element| switch (element) {
        .vdc => |v| builder.voltageSource(at(ids, v.plus), at(ids, v.minus), v.volts),
        .vpulse => |v| builder.voltageWaveform(at(ids, v.plus), at(ids, v.minus), .{ .pulse = .{ .low = v.values[0], .high = v.values[1], .delay = v.values[2], .rise = v.values[3], .fall = v.values[4], .width = v.values[5], .period = v.values[6] } }),
        .resistor => |r| builder.resistor(at(ids, r.a), at(ids, r.b), r.ohms),
        .capacitor => |c| builder.capacitor(at(ids, c.a), at(ids, c.b), c.farads),
        .inductor => |l| coils.?.instance(&builder, .{ at(ids, l.a), at(ids, l.b) }, .{ .l = l.henries, .rs = 0 }),
        .transistor => |m| {
            var terminals: [4]NodeId = undefined;
            for (&terminals, m.terminals) |*terminal, index| terminal.* = at(ids, index);
            try cards[m.card].instance(&builder, &terminals, &.{.{ .name = "mfactor", .value = m.parallel }});
        },
    };
    return builder.finish();
}

/// The session of one query of `analysis` on `circuit`, as the bench asks one:
/// row 0 of the `op` table is the circuit as built with its nodesets, the start of a transient
/// and the linearisation of an AC sweep, as ngspice's own `tran` and `ac` do.
/// Its tables live in `arena`; it borrows `circuit` and `machine`. Errors: `NoSource` where a sweep names a source row that `circuit` has not, `OutOfMemory`.
pub fn sessionOf(arena: Allocator, circuit: *const Circuit, parsed: Description, machine: *const plan.machine.Machine) (Allocator.Error || error{NoSource})!run.Session {
    switch (parsed.analysis) {
        inline .dc, .ac => |row| if (row.source >= circuit.voltage_sources.volts.len) return error.NoSource,
        else => {},
    }
    var parameters: run.Parameters = undefined;
    inline for (@typeInfo(run.Parameters).@"struct".field_names) |field| @field(parameters, field) = &.{};
    parameters.op = try arena.dupe(@typeInfo(@TypeOf(parameters.op)).pointer.child, &.{.{ .nodesets = parsed.nodesets }});
    const tag: u16 = switch (parsed.analysis) {
        .op => run.tagOf("op"),
        .tran => |row| tag: {
            var asked: @typeInfo(@TypeOf(parameters.tran)).pointer.child = .{ .end = row.end, .print_step = row.print_step, .step_max = row.step_max };
            if (parsed.starts.len != 0) {
                const values = try arena.alloc(f64, circuit.unknown_count);
                @memset(values, 0);
                for (parsed.starts) |given| values[given.node.index()] = given.volts;
                asked.start = .{ .initial = values };
            }
            parameters.tran = try arena.dupe(@TypeOf(asked), &.{asked});
            break :tag run.tagOf("tran");
        },
        .dc => |row| tag: {
            parameters.dc = try arena.dupe(@typeInfo(@TypeOf(parameters.dc)).pointer.child, &.{.{ .swept = .{ .source = .from(row.source) }, .start = row.start, .stop = row.stop, .step = row.step }});
            break :tag run.tagOf("dc");
        },
        .ac => |row| tag: {
            parameters.ac = try arena.dupe(@typeInfo(@TypeOf(parameters.ac)).pointer.child, &.{.{ .drives = try arena.dupe(std.meta.Child(@FieldType(@TypeOf(parameters.ac[0]), "drives")), &.{.{ .source = .from(row.source) }}), .sweep = .{ .scale = .decade_to_stop, .points = row.per_decade, .start = row.start, .stop = row.stop } }});
            break :tag run.tagOf("ac");
        },
    };
    const queries = try arena.dupe(core.Query, &.{.{ .analysis = tag, .params = 0 }});
    return .{ .circuit = circuit, .queries = queries, .parameters = parameters, .machine = machine };
}

/// Sets what no planner chooses of the transient's row: the point it publishes
/// (`published=updated` or `published=linearised`), its method
/// (`method=trapezoid` or `method=gear2`), or where it starts (`start=rest`:
/// every unknown given and zero, in place of the operating point). False when
/// `argument` is something else, or the session asks no transient. The new
/// row lives in `arena`.
pub fn setting(arena: Allocator, session: *run.Session, argument: []const u8) Allocator.Error!bool {
    if (session.parameters.tran.len == 0) return false;
    const rows = try arena.dupe(@typeInfo(@TypeOf(session.parameters.tran)).pointer.child, session.parameters.tran);
    const Row = @TypeOf(rows[0]);
    const equals = std.mem.findScalar(u8, argument, '=') orelse return false;
    const key, const value = .{ argument[0..equals], argument[equals + 1 ..] };
    if (std.mem.eql(u8, key, "published")) {
        const point = std.meta.stringToEnum(@typeInfo(@FieldType(Row, "published")).optional.child, value) orelse return false;
        for (rows) |*row| row.published = point;
    } else if (std.mem.eql(u8, key, "method")) {
        const method = std.meta.stringToEnum(@FieldType(Row, "method"), value) orelse return false;
        for (rows) |*row| row.method = method;
    } else if (std.mem.eql(u8, argument, "start=rest")) {
        const zeros = try arena.alloc(f64, session.circuit.unknown_count);
        @memset(zeros, 0);
        for (rows) |*row| row.start = .{ .initial = zeros };
    } else return false;
    session.parameters.tran = rows;
    return true;
}

/// Pins the plan field `argument` names (`<field>=<value>`, any field of
/// `plan.Overrides`); false when it names none.
pub fn pin(overrides: *plan.Overrides, argument: []const u8) bool {
    const Overrides = plan.Overrides;
    inline for (@typeInfo(Overrides).@"struct".field_names) |name| {
        const Value = @typeInfo(@FieldType(Overrides, name)).optional.child;
        if (std.mem.startsWith(u8, argument, name ++ "=")) {
            const text = argument[name.len + 1 ..];
            @field(overrides, name) = if (@typeInfo(Value) == .@"enum")
                std.meta.stringToEnum(Value, text) orelse return false
            else
                std.fmt.parseInt(Value, text, 10) catch return false;
            return true;
        }
    }
    return false;
}

/// Sets the option of `core.Accuracy` that `argument` names
/// (`accuracy.<option>=<number>`); false when it names none.
pub fn option(accuracy: *core.Accuracy, argument: []const u8) !bool {
    if (!std.mem.startsWith(u8, argument, "accuracy.")) return false;
    const value = argument["accuracy.".len..];
    inline for (@typeInfo(core.Accuracy).@"struct".field_names) |name| {
        if (std.mem.startsWith(u8, value, name ++ "=")) {
            const text = value[name.len + 1 ..];
            @field(accuracy, name) = switch (@typeInfo(@FieldType(core.Accuracy, name))) {
                .float => try std.fmt.parseFloat(f64, text),
                .int => try std.fmt.parseInt(@FieldType(core.Accuracy, name), text, 10),
                else => return false,
            };
            return true;
        }
    }
    return false;
}

// ---- private ----

/// The second pass: every line read, its number kept in `fault`, and what a card announces held against what followed.
fn linesOf(arena: Allocator, text: []const u8, fault: *Fault) !Description {
    const census = try count(text);
    var names: std.ArrayList([]const u8) = try .initCapacity(arena, census.nodes);
    var cards: std.ArrayList(CardLine) = try .initCapacity(arena, census.cards);
    var card_names: std.StringHashMapUnmanaged(u16) = .empty;
    var indices: std.StringHashMapUnmanaged(u32) = .empty;
    try indices.ensureTotalCapacity(arena, census.nodes);
    var elements: std.ArrayList(Element) = .empty;
    var nodesets: std.ArrayList(Nodeset) = .empty;
    var starts: std.ArrayList(Nodeset) = .empty;
    var watched: std.ArrayList([]const u8) = .empty;
    var analysis: Analysis = .op;
    var analysis_line: u32 = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        fault.line += 1;
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        const head = fields.next() orelse continue;
        if (eql(head, "node")) {
            const name = fields.next() orelse return error.BadLine;
            const slot = indices.getOrPutAssumeCapacity(name);
            if (slot.found_existing) return error.NodeTwice;
            slot.value_ptr.* = @intCast(names.items.len);
            names.appendAssumeCapacity(name);
        } else if (eql(head, "card")) {
            const name = fields.next() orelse return error.BadLine;
            try card_names.put(arena, name, @intCast(cards.items.len));
            cards.appendAssumeCapacity(try cardLine(arena, name, fault.line, &fields));
        } else if (eql(head, "vdc")) {
            const plus, const minus = try ends(indices, &fields);
            try elements.append(arena, .{ .vdc = .{ .plus = plus, .minus = minus, .volts = try number(fields.next()) } });
        } else if (eql(head, "vpulse")) {
            const plus, const minus = try ends(indices, &fields);
            var values: [7]f64 = undefined;
            for (&values) |*value| value.* = try number(fields.next());
            const rise, const fall, const width, const period = values[3..7].*;
            if (!(rise > 0 and fall > 0 and width >= 0 and (period == 0 or rise + width + fall <= period))) return error.BadPulse;
            try elements.append(arena, .{ .vpulse = .{ .plus = plus, .minus = minus, .values = values } });
        } else if (eql(head, "r")) {
            const a, const b = try ends(indices, &fields);
            const ohms = try number(fields.next());
            if (ohms <= 0) return error.NotAboveZero;
            try elements.append(arena, .{ .resistor = .{ .a = a, .b = b, .ohms = ohms } });
        } else if (eql(head, "c")) {
            const a, const b = try ends(indices, &fields);
            try elements.append(arena, .{ .capacitor = .{ .a = a, .b = b, .farads = try number(fields.next()) } });
        } else if (eql(head, "l")) {
            try elements.append(arena, .{ .inductor = .{ .a = try node(indices, fields.next()), .b = try node(indices, fields.next()), .henries = try number(fields.next()) } });
        } else if (eql(head, "m")) {
            const owner = card_names.get(fields.next() orelse return error.BadLine) orelse return error.UnknownCard;
            cards.items[owner].made += 1;
            var terminals: [4]u32 = undefined;
            for (&terminals) |*terminal| terminal.* = try node(indices, fields.next());
            const parallel = if (fields.next()) |field| try number(field) else 1;
            if (parallel <= 0) return error.NotAboveZero;
            try elements.append(arena, .{ .transistor = .{ .card = owner, .terminals = terminals, .parallel = parallel } });
        } else if (eql(head, "nodeset")) {
            try nodesets.append(arena, .{ .node = try started(indices, fields.next()), .volts = try number(fields.next()) });
        } else if (eql(head, "start")) {
            try starts.append(arena, .{ .node = try started(indices, fields.next()), .volts = try number(fields.next()) });
        } else if (eql(head, "op") or eql(head, "tran") or eql(head, "dc") or eql(head, "ac")) {
            analysis = try analysisOf(head, &fields);
            analysis_line = fault.line;
        } else if (eql(head, "watch")) {
            while (fields.next()) |name| try watched.append(arena, if (indices.contains(name)) name else return error.UnknownNode);
        } else return error.BadLine;
    }
    fault.line = 0;
    if (names.items.len == 0) return error.NoNodes;
    if (watched.items.len > watched_max) return error.TooManyWatched;
    for (cards.items) |card| if (card.made != card.instances) {
        fault.* = .{ .line = card.line, .why = try std.fmt.allocPrint(arena, "card {s} announces {d} device{s}, and {d} follow{s}", .{ card.name, card.instances, if (card.instances == 1) "" else "s", card.made, if (card.made == 1) "s" else "" }) };
        return error.CardCount;
    };
    return .{ .names = names.items, .cards = cards.items, .elements = elements.items, .nodesets = nodesets.items, .starts = starts.items, .analysis = analysis, .watched = watched.items, .census = census, .analysis_line = analysis_line };
}

/// The first pass: what the builder must hold.
fn count(text: []const u8) !Census {
    var census: Census = .{};
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    var line_count: u64 = 0;
    while (lines.next()) |line| : (line_count += 1) {
        assert(line_count < 1 << 32);
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        const head = fields.next() orelse continue;
        if (eql(head, "node")) {
            census.nodes += 1;
            if (fields.next()) |name| census.name_bytes += @intCast(name.len); // one without a name is told by the second pass, with its line
        } else if (eql(head, "vdc")) {
            census.sources += 1;
        } else if (eql(head, "vpulse")) {
            census.sources += 1;
            census.waveform_values += 7;
        } else if (eql(head, "r")) {
            census.resistors += 1;
        } else if (eql(head, "c")) {
            census.capacitors += 1;
        } else if (eql(head, "l")) {
            census.inductors += 1;
        } else if (eql(head, "card")) {
            if (census.cards == std.math.maxInt(u16)) return error.TooManyCards;
            census.cards += 1;
        }
    }
    return census;
}

/// A card line's fields after its name: `<model> <count> geometry k=v... parameters k=v...`.
fn cardLine(arena: Allocator, name: []const u8, line: u32, fields: *Fields) !CardLine {
    const kind = std.meta.stringToEnum(device.Kind, fields.next() orelse return error.BadLine) orelse return error.UnknownModel;
    const instances = try std.fmt.parseInt(u32, fields.next() orelse return error.BadLine, 10);
    if (!eql(fields.next() orelse return error.BadLine, "geometry")) return error.BadLine;
    var geometry: std.ArrayList(device.Parameter) = .empty;
    var parameters: std.ArrayList(device.Parameter) = .empty;
    var into = &geometry;
    while (fields.next()) |field| {
        if (eql(field, "parameters")) {
            into = &parameters;
            continue;
        }
        const split = std.mem.findScalar(u8, field, '=') orelse return error.BadLine;
        try into.append(arena, .{ .name = field[0..split], .value = try number(field[split + 1 ..]) });
    }
    if (parameters.items.len == 0) return error.BadLine;
    return .{ .name = name, .line = line, .kind = kind, .instances = instances, .geometry = geometry.items, .parameters = parameters.items };
}

/// The analysis that the line beginning with `head` asks for. A sweep must lead from its start to its stop, in fewer points than 32 bits count; a transient must have an end.
fn analysisOf(head: []const u8, fields: *Fields) !Analysis {
    if (eql(head, "op")) return .op;
    if (eql(head, "tran")) {
        const print_step, const end = .{ try number(fields.next()), try number(fields.next()) };
        if (print_step <= 0 or end <= 0) return error.NotAboveZero;
        if (end / print_step >= points_max) return error.TooManyPoints;
        return .{ .tran = .{ .print_step = print_step, .end = end, .step_max = if (fields.next()) |field| try number(field) else 0 } };
    }
    const source = try std.fmt.parseInt(u32, fields.next() orelse return error.BadLine, 10);
    if (eql(head, "dc")) {
        const start, const stop, const step = .{ try number(fields.next()), try number(fields.next()), try number(fields.next()) };
        if (step == 0 or (stop - start) / step < 0) return error.BadSweep;
        if ((stop - start) / step >= points_max) return error.TooManyPoints;
        return .{ .dc = .{ .source = source, .start = start, .stop = stop, .step = step } };
    }
    assert(eql(head, "ac"));
    const per_decade = try std.fmt.parseInt(u32, fields.next() orelse return error.BadLine, 10);
    const start, const stop = .{ try number(fields.next()), try number(fields.next()) };
    if (per_decade == 0 or !(start > 0 and start <= stop)) return error.BadSweep;
    if (@log10(stop / start) * @as(f64, @floatFromInt(per_decade)) >= points_max) return error.TooManyPoints;
    return .{ .ac = .{ .source = source, .per_decade = per_decade, .start = start, .stop = stop } };
}

/// The words for a line that failed with `failure`.
fn whyOf(failure: anyerror) []const u8 {
    return switch (failure) {
        error.BadLine => "no line of a dump, or a word of it is missing",
        error.InvalidCharacter, error.Overflow => "a word that should be a number is none, or none that can be used",
        error.UnknownNode => "it names a node that no line before it has",
        error.NodeTwice => "this node is named already",
        error.NoNodes => "it has no node",
        error.OneNode => "both ends are one node",
        error.GroundStarts => "ground is at 0 V and starts nowhere else",
        error.NotAboveZero => "a resistor's ohms, a number of devices, a print step and a transient's end are above 0",
        error.BadPulse => "a pulse takes time to rise and to fall, and both and its width fit in its period",
        error.BadSweep => "this sweep does not lead from its start to its stop",
        error.TooManyPoints => "it asks for more points than 32 bits count",
        error.UnknownCard => "it names a card that no line before it has",
        error.UnknownModel => "this build has no such model",
        error.TooManyCards => "it has more than 65,535 cards",
        error.TooManyWatched => std.fmt.comptimePrint("it watches more than {d} nodes", .{watched_max}),
        else => @errorName(failure),
    };
}

fn at(ids: []const NodeId, index: u32) NodeId {
    return if (index == ground_index) ground else ids[index];
}

fn node(indices: std.StringHashMapUnmanaged(u32), name: ?[]const u8) !u32 {
    const wanted = name orelse return error.BadLine;
    if (eql(wanted, "0")) return ground_index;
    return indices.get(wanted) orelse error.UnknownNode;
}

/// The two nodes of an element, which must differ.
fn ends(indices: std.StringHashMapUnmanaged(u32), fields: *Fields) ![2]u32 {
    const both: [2]u32 = .{ try node(indices, fields.next()), try node(indices, fields.next()) };
    return if (both[0] == both[1]) error.OneNode else both;
}

/// A node that can be given a volt to start from: any but ground.
fn started(indices: std.StringHashMapUnmanaged(u32), name: ?[]const u8) !NodeId {
    const index = try node(indices, name);
    return if (index == ground_index) error.GroundStarts else .from(index);
}

/// A finite number.
fn number(field: ?[]const u8) !f64 {
    const value = try std.fmt.parseFloat(f64, field orelse return error.BadLine);
    return if (std.math.isFinite(value)) value else error.InvalidCharacter;
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

// ---- tests ----

const testing = std.testing;

test "a dump builds the circuit it describes and the session that asks its analysis" {
    // Oracle: a divider and its transient written by hand, counted by hand: two nodes and one
    // source are three unknowns; the run ends at 2 ns.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const text = "node in\nnode out\nvpulse in 0 0 1 1e-10 1e-11 1e-11 1e-9 2e-9\nr in out 1e3\nc out 0 1e-15\ntran 1e-11 2e-9\nwatch out\n";
    const parsed = try parse(arena.allocator(), text);
    var circuit = try build(gpa, parsed);
    defer circuit.deinit();
    try testing.expectEqual(@as(u32, 3), circuit.unknown_count);
    try testing.expectEqual(@as(f64, 1e-3), circuit.resistors.siemens[0]);
    try testing.expectEqualStrings("out", parsed.watched[0]);
    const machine: plan.machine.Machine = .{ .host = .{ .name = "none" } };
    var session = try sessionOf(arena.allocator(), &circuit, parsed, &machine);
    try testing.expectEqual(run.tagOf("tran"), session.queries[0].analysis);
    try testing.expectEqual(@as(f64, 2e-9), session.parameters.tran[0].end);
    // A row's own setting is set by name; an unknown point is refused.
    try testing.expect(try setting(arena.allocator(), &session, "published=updated"));
    try testing.expectEqual(.updated, session.parameters.tran[0].published.?);
    try testing.expect(!try setting(arena.allocator(), &session, "published=neither"));
    try testing.expect(try setting(arena.allocator(), &session, "method=gear2"));
    try testing.expect(try setting(arena.allocator(), &session, "start=rest"));
    try testing.expectEqual(.gear2, session.parameters.tran[0].method);
    try testing.expectEqualSlices(f64, &.{ 0, 0, 0 }, session.parameters.tran[0].start.initial);
    try testing.expect(!try setting(arena.allocator(), &session, "start=rest2"));
    // A start is every unknown's: the ones not named are zero.
    const begun = try parse(arena.allocator(), text ++ "start out 0.25\n");
    const from = try sessionOf(arena.allocator(), &circuit, begun, &machine);
    try testing.expectEqualSlices(f64, &.{ 0, 0.25, 0 }, from.parameters.tran[0].start.initial);
    // What it does not know is an error, never skipped.
    try testing.expectError(error.BadLine, parse(arena.allocator(), "node a\n.include models\n"));
    try testing.expectError(error.UnknownNode, parse(arena.allocator(), "node a\nr a b 1\n"));
}

test "a coil adds its current as an unknown, and a transient's third number caps its step" {
    // Oracle: counted by hand: two nodes, the source's current and the coil's.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const parsed = try parse(arena.allocator(), "node in\nnode out\nvdc in 0 1\nl in out 1e-9\nc out 0 1e-15\ntran 1e-11 2e-9 5e-13\n");
    var circuit = try build(gpa, parsed);
    defer circuit.deinit();
    try testing.expectEqual(@as(u32, 4), circuit.unknown_count);
    const machine: plan.machine.Machine = .{ .host = .{ .name = "none" } };
    const session = try sessionOf(arena.allocator(), &circuit, parsed, &machine);
    try testing.expectEqual(@as(f64, 5e-13), session.parameters.tran[0].step_max);
}

test "what a dump gets wrong is said with its line, before anything is built of it" {
    // Oracle: by hand, the line counted from one, empty ones too, and the numbers of the sentence. Before this check each of them ended a fast build
    // by a signal, ran without end, or gave an answer made of memory that was not the dump's.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const nodes = "node a\n\nnode b\n";
    const card = "card nch bsim4va 2 geometry w=4e-07 l=1e-07 parameters type=1.0\n";
    const cases = [_]struct { []const u8, u32, []const u8 }{
        .{ nodes ++ card ++ "m nch b a 0 0\nm nch b a 0 0\nm nch b a 0 0\nop\n", 4, "card nch announces 2 devices, and 3 follow" },
        .{ nodes ++ card ++ "m nch b a 0 0\nop\n", 4, "card nch announces 2 devices, and 1 follows" },
        .{ nodes ++ "node a\n", 4, "named already" },
        .{ "op\n", 0, "no node" },
        .{ nodes ++ "m\n", 4, "missing" },
        .{ nodes ++ "card nch bsim4va\n", 4, "missing" },
        .{ nodes ++ "ac\n", 4, "missing" },
        .{ nodes ++ "r a b nan\n", 4, "number" },
        .{ nodes ++ "r a b 1\nr a b 0\n", 5, "above 0" },
        .{ nodes ++ "c b b 1\n", 4, "one node" },
        .{ nodes ++ "vpulse a 0 0 1 0 0 1e-12 1e-9 2e-9\n", 4, "pulse" },
        .{ nodes ++ "start 0 1\n", 4, "ground" },
        .{ nodes ++ "nodeset 0 1\n", 4, "ground" },
        .{ nodes ++ "vdc a 0 1\ndc 0 0 1 -0.1\n", 5, "sweep" },
        .{ nodes ++ "vdc a 0 1\ndc 0 0 1 0\n", 5, "sweep" },
        .{ nodes ++ "vdc a 0 1\nac 0 0 1e3 1e9\n", 5, "sweep" },
        .{ nodes ++ "vdc a 0 1\nac 0 5 1e9 1e3\n", 5, "sweep" },
        .{ nodes ++ "r a zz 1\n", 4, "node" },
        // A sweep counts its points in 32 bits: 1e12 steps, and six decades of 4e9, are more.
        .{ nodes ++ "vdc a 0 1\ndc 0 0 1 1e-12\n", 5, "points" },
        .{ nodes ++ "vdc a 0 1\nac 0 4000000000 1e3 1e9\n", 5, "points" },
        .{ nodes ++ "watch a zz\n", 4, "node" },
        // 1.5 s at 10 ps are 1.5e11 points, which the forecast counted one by one; and no transistor stands a negative number of times.
        .{ nodes ++ "tran 1e-11 1.5\n", 4, "points" },
        .{ nodes ++ "tran 0 1e-9\n", 4, "above 0" },
        .{ nodes ++ "tran 1e-11 -1\n", 4, "above 0" },
        .{ nodes ++ card ++ "m nch b a 0 0 -1\nm nch b a 0 0\n", 5, "above 0" },
        .{ nodes ++ card ++ "m nch b a 0 0\nm nch b a 0 0 0\n", 6, "above 0" },
    };
    for (cases) |case| {
        const text, const line, const words = case;
        errdefer std.debug.print("{s}\n", .{text});
        var fault: Fault = .{};
        if (read(arena.allocator(), text, &fault)) |_| return error.NotRefused else |_| {}
        errdefer std.debug.print("said: {d}: {s}\n", .{ fault.line, fault.why });
        try testing.expectEqual(line, fault.line);
        try testing.expect(std.mem.find(u8, fault.why, words) != null);
    }
    // The source rows are the circuit's: a transient's pulse is one, and the first is 0.
    const machine: plan.machine.Machine = .{ .host = .{ .name = "none" } };
    for ([_]struct { []const u8, bool }{ .{ "ac 0 5 1e3 1e9\n", true }, .{ "dc 1 0 1 0.1\n", true }, .{ "ac 2 5 1e3 1e9\n", false }, .{ "dc 2 0 1 0.1\n", false } }) |case| {
        const parsed = try parse(arena.allocator(), try std.mem.concat(arena.allocator(), u8, &.{ nodes, "vdc a 0 1\nvpulse b 0 0 1 0 1e-12 1e-12 1e-9 2e-9\n", case[0] }));
        try testing.expectEqual(6, parsed.analysis_line);
        var circuit = try build(gpa, parsed);
        defer circuit.deinit();
        if (sessionOf(arena.allocator(), &circuit, parsed, &machine)) |_| try testing.expect(case[1]) else |failure| {
            try testing.expectEqual(error.NoSource, failure);
            try testing.expect(!case[1]);
        }
    }
}

test "pin and option set the field they name and refuse what they do not know" {
    // Oracle: the fields read back.
    var overrides: plan.Overrides = .{};
    try testing.expect(pin(&overrides, "threads=4"));
    try testing.expect(pin(&overrides, "initialiser=continuation"));
    try testing.expectEqual(@as(?u32, 4), overrides.threads);
    try testing.expectEqual(@as(?plan.Initialiser, .continuation), overrides.initialiser);
    try testing.expect(!pin(&overrides, "threads=many"));
    try testing.expect(!pin(&overrides, "color=red"));
    var accuracy: core.Accuracy = .{};
    try testing.expect(try option(&accuracy, "accuracy.reltol=1e-4"));
    try testing.expectEqual(@as(f64, 1e-4), accuracy.reltol);
    try testing.expect(!try option(&accuracy, "accuracy.nothing=1"));
}
