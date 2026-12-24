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
//! - `pub fn parse(arena: Allocator, text: []const u8) !Description`
//! - `pub fn build(gpa: Allocator, parsed: Description) !Circuit`
//! - `pub fn sessionOf(arena: Allocator, circuit: *const Circuit, parsed: Description, machine: *const plan.machine.Machine) Allocator.Error!run.Session`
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

/// The node index that stands for ground.
const ground_index = std.math.maxInt(u32);

/// A production card as parsed: its model, its instance count, its geometry and its parameters.
const CardLine = struct {
    kind: device.Kind,
    instances: u32,
    geometry: []const device.Parameter,
    parameters: []const device.Parameter,
};

/// Reads the text of a description. Everything it returns lives in `arena`
/// and in `text`, which must outlive it. Errors: `BadLine` and the names of
/// what a line gets wrong, `OutOfMemory`.
pub fn parse(arena: Allocator, text: []const u8) !Description {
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
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    var line_count: u64 = 0;
    while (lines.next()) |line| : (line_count += 1) {
        assert(line_count < 1 << 32);
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        const head = fields.next() orelse continue;
        if (eql(head, "node")) {
            const name = fields.next().?;
            indices.putAssumeCapacityNoClobber(name, @intCast(names.items.len));
            names.appendAssumeCapacity(name);
        } else if (eql(head, "card")) {
            try card_names.put(arena, fields.next().?, @intCast(cards.items.len));
            cards.appendAssumeCapacity(try cardLine(arena, &fields));
        } else if (eql(head, "vdc")) {
            try elements.append(arena, .{ .vdc = .{ .plus = try node(indices, fields.next()), .minus = try node(indices, fields.next()), .volts = try number(fields.next()) } });
        } else if (eql(head, "vpulse")) {
            const plus = try node(indices, fields.next());
            const minus = try node(indices, fields.next());
            var values: [7]f64 = undefined;
            for (&values) |*value| value.* = try number(fields.next());
            try elements.append(arena, .{ .vpulse = .{ .plus = plus, .minus = minus, .values = values } });
        } else if (eql(head, "r")) {
            try elements.append(arena, .{ .resistor = .{ .a = try node(indices, fields.next()), .b = try node(indices, fields.next()), .ohms = try number(fields.next()) } });
        } else if (eql(head, "c")) {
            try elements.append(arena, .{ .capacitor = .{ .a = try node(indices, fields.next()), .b = try node(indices, fields.next()), .farads = try number(fields.next()) } });
        } else if (eql(head, "l")) {
            try elements.append(arena, .{ .inductor = .{ .a = try node(indices, fields.next()), .b = try node(indices, fields.next()), .henries = try number(fields.next()) } });
        } else if (eql(head, "m")) {
            const owner = card_names.get(fields.next().?) orelse return error.UnknownCard;
            var terminals: [4]u32 = undefined;
            for (&terminals) |*terminal| terminal.* = try node(indices, fields.next());
            try elements.append(arena, .{ .transistor = .{ .card = owner, .terminals = terminals, .parallel = if (fields.next()) |field| try number(field) else 1 } });
        } else if (eql(head, "nodeset")) {
            try nodesets.append(arena, .{ .node = .from(try node(indices, fields.next())), .volts = try number(fields.next()) });
        } else if (eql(head, "start")) {
            try starts.append(arena, .{ .node = .from(try node(indices, fields.next())), .volts = try number(fields.next()) });
        } else if (eql(head, "op")) {
            analysis = .op;
        } else if (eql(head, "tran")) {
            analysis = .{ .tran = .{ .print_step = try number(fields.next()), .end = try number(fields.next()), .step_max = if (fields.next()) |field| try number(field) else 0 } };
        } else if (eql(head, "dc")) {
            analysis = .{ .dc = .{ .source = try std.fmt.parseInt(u32, fields.next().?, 10), .start = try number(fields.next()), .stop = try number(fields.next()), .step = try number(fields.next()) } };
        } else if (eql(head, "ac")) {
            analysis = .{ .ac = .{ .source = try std.fmt.parseInt(u32, fields.next().?, 10), .per_decade = try std.fmt.parseInt(u32, fields.next().?, 10), .start = try number(fields.next()), .stop = try number(fields.next()) } };
        } else if (eql(head, "watch")) {
            while (fields.next()) |name| try watched.append(arena, name);
        } else return error.BadLine;
    }
    if (watched.items.len > watched_max) return error.TooManyWatched;
    assert(names.items.len == census.nodes);
    return .{ .names = names.items, .cards = cards.items, .elements = elements.items, .nodesets = nodesets.items, .starts = starts.items, .analysis = analysis, .watched = watched.items, .census = census };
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
/// Its tables live in `arena`; it borrows `circuit` and `machine`.
pub fn sessionOf(arena: Allocator, circuit: *const Circuit, parsed: Description, machine: *const plan.machine.Machine) Allocator.Error!run.Session {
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
            parameters.ac = try arena.dupe(@typeInfo(@TypeOf(parameters.ac)).pointer.child, &.{.{ .source = .from(row.source), .sweep = .{ .scale = .decade_to_stop, .points = row.per_decade, .start = row.start, .stop = row.stop } }});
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
            census.name_bytes += @intCast((fields.next() orelse return error.BadLine).len);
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
            census.cards += 1;
        }
    }
    assert(census.nodes > 0);
    return census;
}

/// A card line's fields after its name: `<model> <count> geometry k=v... parameters k=v...`.
fn cardLine(arena: Allocator, fields: *std.mem.TokenIterator(u8, .scalar)) !CardLine {
    const kind = std.meta.stringToEnum(device.Kind, fields.next().?) orelse return error.UnknownModel;
    const instances = try std.fmt.parseInt(u32, fields.next().?, 10);
    if (!eql(fields.next().?, "geometry")) return error.BadLine;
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
    return .{ .kind = kind, .instances = instances, .geometry = geometry.items, .parameters = parameters.items };
}

fn at(ids: []const NodeId, index: u32) NodeId {
    return if (index == ground_index) ground else ids[index];
}

fn node(indices: std.StringHashMapUnmanaged(u32), name: ?[]const u8) !u32 {
    const wanted = name orelse return error.BadLine;
    if (eql(wanted, "0")) return ground_index;
    return indices.get(wanted) orelse error.UnknownNode;
}

fn number(field: ?[]const u8) !f64 {
    return std.fmt.parseFloat(f64, field orelse return error.BadLine);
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
