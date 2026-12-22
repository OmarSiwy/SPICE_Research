//! The circuit description `compare.py` writes for the core, the one it
//! writes the ngspice deck from: its text in; the circuit through the core's
//! public builder, the analysis and the watched nodes out. Read by the
//! driver and by `planes.zig`.
//!
//! The description, one element per line, whitespace-separated, SI units:
//!   node <name>                                     (every node, in order, before any element)
//!   card <name> <model> <count> geometry <k=v>... parameters <k=v>...
//!   vdc <plus> <minus> <volts>
//!   vpulse <plus> <minus> <low> <high> <delay> <rise> <fall> <width> <period>
//!   r <a> <b> <ohms>          c <a> <b> <farads>          l <a> <b> <henries>
//!   m <card> <d> <g> <s> <b> [<parallel devices>]
//!   nodeset <node> <volts>                          (held in the operating point's first solve)
//!   op | tran <print_step> <end> [<largest step>] | dc <source row> <start> <stop> <step>
//!   ac <source row> <per decade> <start> <stop>
//!   watch <node>...                                 (the nodes whose waveform is written)
//!
//! Contents:
//! - `pub const watched_max`: the most nodes a description may watch.
//! - `pub const Analysis = union(enum)`: the analysis asked for.
//! - `pub const Nodeset`: a node the operating point's first solve holds.
//! - `pub const Parsed = struct`: a description as plain data.
//! - `pub fn parse(arena: Allocator, text: []const u8) !Parsed`
//! - `pub fn build(gpa: Allocator, parsed: Parsed) !Circuit`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const run = @import("run");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// The most nodes a description may watch.
pub const watched_max = 64;

/// The analysis a description asks for, with its row of parameters.
pub const Analysis = union(enum) {
    op,
    /// `step_max` 0: ngspice's own bound.
    tran: struct { print_step: f64, end: f64, step_max: f64 },
    dc: struct { source: u32, start: f64, stop: f64, step: f64 },
    ac: struct { source: u32, per_decade: u32, start: f64, stop: f64 },
};

/// A node the operating point's first solve holds near a value.
pub const Nodeset = @typeInfo(@FieldType(@typeInfo(@FieldType(run.Parameters, "op")).pointer.child, "nodesets")).pointer.child;

/// A description parsed: its nodes, cards and elements, the analysis and the watched nodes.
pub const Parsed = struct {
    census: Census,
    names: []const []const u8,
    cards: []const CardLine,
    elements: []const Element,
    nodesets: []const Nodeset,
    analysis: Analysis,
    watched: []const []const u8,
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

/// A production card as parsed: its model, its instance count, its geometry and its parameters.
const CardLine = struct {
    kind: device.Kind,
    instances: u32,
    geometry: []const device.Parameter,
    parameters: []const device.Parameter,
};

/// The node index that stands for ground.
const ground_index = std.math.maxInt(u32);

/// The second pass: every line into plain data, node names resolved to indices.
pub fn parse(arena: Allocator, text: []const u8) !Parsed {
    const census = try count(text);
    var names: std.ArrayList([]const u8) = try .initCapacity(arena, census.nodes);
    var cards: std.ArrayList(CardLine) = try .initCapacity(arena, census.cards);
    var card_names: std.StringHashMapUnmanaged(u16) = .empty;
    var indices: std.StringHashMapUnmanaged(u32) = .empty;
    try indices.ensureTotalCapacity(arena, census.nodes);
    var elements: std.ArrayList(Element) = .empty;
    var nodesets: std.ArrayList(Nodeset) = .empty;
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
    return .{ .census = census, .names = names.items, .cards = cards.items, .elements = elements.items, .nodesets = nodesets.items, .analysis = analysis, .watched = watched.items };
}

/// The circuit of `parsed`, through the core's builder: what a caller of the core does.
pub fn build(gpa: Allocator, parsed: Parsed) !Circuit {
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
