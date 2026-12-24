//! The circuits of the comparison: the lines of `src/description.zig` and,
//! beside them, what a user's circuit has that those cannot say: sine and
//! piecewise-linear sources, and an instance of any model of the build. Text
//! in; the public builder's circuit, and the description that holds its
//! nodes, starts, analysis and watch list, out. `src/description.zig` stays
//! the plain dump it is; nothing here reaches the core but through
//! `core.circuit.Builder` and `device`, as a front end would.
//!
//! One element a line, whitespace between, SI units, beside the description's:
//!   vsine <plus> <minus> <offset> <amplitude> <hertz> <delay> <damping> <degrees>
//!   vexp <plus> <minus> <from> <to> <rise delay> <rise> <fall delay> <fall>
//!   vpwl <plus> <minus> <seconds> <volts> [<seconds> <volts>]...
//!   x <card> <mfactor> <node>...            (an instance of a `card` of any model, its terminals in the model's order)
//!   toggle <clock> <out>                    (the core's own divider by two, `device.card(.toggle)`)
//!   turn <node> <volts> <band>              (a level a transient ends a step at: `tran.Crossing`)
//! A `card` line may name any model of the build (`-Dmodels`); one that is not in it is `error.UnknownModel`.
//!
//! Contents:
//! - `pub const Deck = struct`: a circuit's text, read.
//! - `pub fn parse(arena: Allocator, text: []const u8) !Deck`
//! - `pub fn build(gpa: Allocator, deck: Deck) !Circuit`
//! - `pub fn turns(comptime Crossing: type, arena: Allocator, deck: Deck) ![]const Crossing`: the levels its transient watches.

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const description = @import("description");
const device = @import("device");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;

/// A circuit's text, read. It borrows the text.
pub const Deck = struct {
    text: []const u8,
    /// Its nodes, starts, analysis and watch list; no element.
    description: description.Description,
};

/// The heads of the lines that `src/description.zig` reads for a session.
const session_heads = [_][]const u8{ "node", "nodeset", "start", "op", "tran", "dc", "ac", "watch" };

/// Every line's head.
const Head = enum { node, nodeset, start, op, tran, dc, ac, watch, card, vdc, vpulse, vsine, vexp, vpwl, r, c, l, m, x, toggle, turn };

/// Reads one line's fields.
const Reader = struct {
    fields: *std.mem.TokenIterator(u8, .scalar),
    nodes: *const std.StringHashMapUnmanaged(NodeId),

    fn node(reader: Reader) !NodeId {
        return reader.nodes.get(reader.fields.next() orelse return error.BadLine) orelse error.UnknownNode;
    }

    fn number(reader: Reader) !f64 {
        return std.fmt.parseFloat(f64, reader.fields.next() orelse return error.BadLine);
    }
};

/// Reads `text`, which must outlive the result. Errors: the description's.
pub fn parse(arena: Allocator, text: []const u8) !Deck {
    var session: std.ArrayList(u8) = .empty;
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const head = line[0 .. std.mem.findScalar(u8, line, ' ') orelse line.len];
        for (session_heads) |known| if (std.mem.eql(u8, head, known)) {
            try session.appendSlice(arena, line);
            try session.append(arena, '\n');
        };
    }
    return .{ .text = text, .description = try description.parse(arena, session.items) };
}

/// The circuit of `deck`, through the core's public builder. Caller owns it
/// and must `deinit` it. Errors: `BadLine` and what a line gets wrong,
/// `UnknownModel`, a card its model refuses, `OutOfMemory`.
pub fn build(gpa: Allocator, deck: Deck) !Circuit {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const arena = scratch.allocator();
    const names = deck.description.names;
    var capacity: core.circuit.Capacity = .{ .nodes = @intCast(names.len), .name_bytes = 0 };
    for (names) |name| capacity.name_bytes += @intCast(name.len);
    var coils: u32 = 0;
    var toggles: u32 = 0;
    var card_count: u16 = 0;
    var lines = std.mem.tokenizeScalar(u8, deck.text, '\n');
    while (lines.next()) |line| switch (std.meta.stringToEnum(Head, headOf(line)) orelse return error.BadLine) {
        .vdc => capacity.voltage_sources += 1,
        .vpulse, .vsine, .vexp => {
            capacity.voltage_sources += 1;
            capacity.waveform_values += 7;
        },
        .vpwl => {
            capacity.voltage_sources += 1;
            capacity.waveform_values += @intCast(1 + std.mem.countScalar(u8, line, ' '));
        },
        .r => capacity.resistors += 1,
        .c => capacity.capacitors += 1,
        .l => coils += 1,
        .toggle => toggles += 1,
        .card => card_count += 1,
        else => {},
    };
    capacity.batches = card_count + @intFromBool(coils > 0) + @intFromBool(toggles > 0);
    var builder: core.circuit.Builder = try .init(gpa, capacity);
    errdefer builder.deinit();
    var nodes: std.StringHashMapUnmanaged(NodeId) = .empty;
    try nodes.put(arena, "0", core.circuit.ground);
    for (names) |name| try nodes.put(arena, name, builder.node(name));
    // The cards first, then the coils: the batches' order is the description's.
    var cards: std.StringHashMapUnmanaged(device.ProductionCard) = .empty;
    lines.reset();
    while (lines.next()) |line| if (std.mem.eql(u8, headOf(line), "card")) {
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        _ = fields.next();
        const name = fields.next() orelse return error.BadLine;
        try cards.put(arena, name, try cardOf(arena, &builder, &fields));
    };
    const coil = if (coils > 0) try device.card(&builder, .lrs, .{}, coils) else null;
    const toggle = if (toggles > 0) try device.card(&builder, .toggle, .{}, toggles) else null;
    lines.reset();
    while (lines.next()) |line| {
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        const head = std.meta.stringToEnum(Head, fields.next().?).?;
        const at: Reader = .{ .fields = &fields, .nodes = &nodes };
        switch (head) {
            .vdc => builder.voltageSource(try at.node(), try at.node(), try at.number()),
            .vpulse => {
                const ends = .{ try at.node(), try at.node() };
                builder.voltageWaveform(ends[0], ends[1], .{ .pulse = .{ .low = try at.number(), .high = try at.number(), .delay = try at.number(), .rise = try at.number(), .fall = try at.number(), .width = try at.number(), .period = try at.number() } });
            },
            .vsine => {
                const ends = .{ try at.node(), try at.node() };
                builder.voltageWaveform(ends[0], ends[1], .{ .sine = .{ .offset = try at.number(), .amplitude = try at.number(), .frequency = try at.number(), .delay = try at.number(), .damping = try at.number(), .phase = try at.number() } });
            },
            .vexp => {
                const ends = .{ try at.node(), try at.node() };
                builder.voltageWaveform(ends[0], ends[1], .{ .exponential = .{ .from = try at.number(), .to = try at.number(), .rise_delay = try at.number(), .rise = try at.number(), .fall_delay = try at.number(), .fall = try at.number() } });
            },
            .vpwl => {
                const ends = .{ try at.node(), try at.node() };
                var corners: std.ArrayList(core.circuit.waveform.Point) = .empty;
                while (fields.peek() != null) try corners.append(arena, .{ .time = try at.number(), .volts = try at.number() });
                if (corners.items.len == 0) return error.BadLine;
                builder.voltageWaveform(ends[0], ends[1], .{ .pwl = corners.items });
            },
            .r => builder.resistor(try at.node(), try at.node(), try at.number()),
            .c => builder.capacitor(try at.node(), try at.node(), try at.number()),
            .l => coil.?.instance(&builder, .{ try at.node(), try at.node() }, .{ .l = try at.number(), .rs = 0 }),
            .toggle => toggle.?.instance(&builder, .{ try at.node(), try at.node() }, .{}),
            .m => {
                const card = cards.get(fields.next() orelse return error.BadLine) orelse return error.UnknownCard;
                const terminals = [4]NodeId{ try at.node(), try at.node(), try at.node(), try at.node() };
                try card.instance(&builder, &terminals, &.{.{ .name = "mfactor", .value = if (fields.peek() != null) try at.number() else 1 }});
            },
            .x => {
                const card = cards.get(fields.next() orelse return error.BadLine) orelse return error.UnknownCard;
                const factor = try at.number();
                var terminals: [64]NodeId = undefined;
                var count: usize = 0;
                while (fields.peek() != null) : (count += 1) terminals[count] = try at.node();
                try card.instance(&builder, terminals[0..count], &.{.{ .name = "mfactor", .value = factor }});
            },
            else => {},
        }
    }
    return builder.finish();
}

/// The levels of the `turn` lines, in `arena`. Errors: `BadLine`, `UnknownNode`.
pub fn turns(comptime Crossing: type, arena: Allocator, deck: Deck) ![]const Crossing {
    var list: std.ArrayList(Crossing) = .empty;
    var lines = std.mem.tokenizeScalar(u8, deck.text, '\n');
    while (lines.next()) |line| if (std.mem.eql(u8, headOf(line), "turn")) {
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        _ = fields.next();
        const name = fields.next() orelse return error.BadLine;
        const node = for (deck.description.names, 0..) |known, row| {
            if (std.mem.eql(u8, known, name)) break row;
        } else return error.UnknownNode;
        const at: Reader = .{ .fields = &fields, .nodes = undefined };
        try list.append(arena, .{ .node = .from(@intCast(node)), .threshold = try at.number(), .band = try at.number() });
    };
    return list.items;
}

// ---- private ----

fn headOf(line: []const u8) []const u8 {
    return line[0 .. std.mem.findScalar(u8, line, ' ') orelse line.len];
}

/// A card line's fields after its name: `<model> <count> geometry k=v... parameters k=v...`.
fn cardOf(arena: Allocator, builder: *core.circuit.Builder, fields: *std.mem.TokenIterator(u8, .scalar)) !device.ProductionCard {
    const kind = std.meta.stringToEnum(device.Kind, fields.next() orelse return error.BadLine) orelse return error.UnknownModel;
    const count = try std.fmt.parseInt(u32, fields.next() orelse return error.BadLine, 10);
    var lists: [2]std.ArrayList(device.Parameter) = .{ .empty, .empty };
    var into: usize = 0;
    while (fields.next()) |field| {
        if (std.mem.eql(u8, field, "geometry")) continue;
        if (std.mem.eql(u8, field, "parameters")) {
            into = 1;
            continue;
        }
        const split = std.mem.findScalar(u8, field, '=') orelse return error.BadLine;
        try lists[into].append(arena, .{ .name = field[0..split], .value = try std.fmt.parseFloat(f64, field[split + 1 ..]) });
    }
    return device.productionCard(builder, kind, try device.prepare(arena, kind, lists[1].items, lists[0].items), count);
}
