//! The loops of coils and sources in a circuit at rest: a circuit in; per loop what it goes through out. At rest a coil is a wire, so around
//! such a loop the volts sum to what its sources give, whatever flows: one of its coils' equations says nothing that the others do not, and none says
//! what current goes round. Its flux does: no voltage is left that could change it, so it is what it was before the sources came on, none
//! (`charged.zig`). A transformer straight on its source is one, and so are two coils side by side.
//! It is a capacitors' island the other way round, a loop for a cut and flux for charge.
//! Cites: Chua and Lin 1975, chapter 3 (a tree and the loops its links close); docs/DECISIONS.md C23.
//!
//! Contents:
//! - `pub const Told = struct`: a loop whose current an operating point has by its flux.
//! - `pub fn of(gpa: Allocator, circuit: *const Circuit, steered: bool) Allocator.Error![]Kept`
//! - `pub fn howMany(loops: []const Kept) usize`
//! - `pub fn leftBy(loops: []const Kept, context: anytype, volts: []const f64, lane: usize, lanes: usize) ?Missing`
//! - `pub fn told(records: []const Record) ?Told`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const rootOf = @import("adrift.zig").rootOf;
const Kept = @import("charged.zig").Kept;
const laneIndex = core.lanes.laneIndex;
const Missing = @import("nonlinear").balance.Missing;
const Record = @import("nonlinear").continuation.Record;
const Circuit = core.circuit.Circuit;

/// A loop whose current an operating point has by its flux: the current of the coil that closes it, and whether any in the loop has one worth a word.
pub const Told = struct { coil: core.UnknownId, goes_round: bool };

/// What fixes the volts between two nodes at rest, whatever the unknown `current` is.
const Link = struct { ends: [2]u32, current: u32, is_coil: bool = false };

const resistance_field = std.meta.fieldIndex(device.Device(.lrs).Instance, "rs").?;

/// No link, coil or node.
const none = std.math.maxInt(u32);

/// Per loop of `circuit` the coils and sources on its way round, by their currents, each into the coil that closes the loop, which comes first: a source has no
/// flux to add. A tree of the sources, then the coils in their order, closes as many loops as there are. Where not `steered` the sources are those whose volts
/// nothing steers, ammeters among them: the matrix at rest is then singular for certain. The caller owns them. Errors: `OutOfMemory`.
// ponytail: each loop's way is listed whole, by a tree of least depth; a grid of ten thousand ideal coils would want loops that are short by themselves.
pub fn of(gpa: Allocator, circuit: *const Circuit, steered: bool) Allocator.Error![]Kept {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const links = try linksOf(arena, circuit, steered);
    const nodes: usize = circuit.nodeCount() + 1;
    var found: std.ArrayList(Kept) = .empty;
    errdefer found.deinit(gpa);

    // Who closes a loop; the others are the tree, listed at both their ends: a link's next at its first end, then at its second.
    const above = try arena.alloc(u32, nodes);
    for (above, 0..) |*parent, node| parent.* = @intCast(node);
    const closes = try arena.alloc(bool, links.len);
    for (links, closes) |link, *is| {
        const roots = [2]u32{ rootOf(above, link.ends[0]), rootOf(above, link.ends[1]) };
        is.* = roots[0] == roots[1];
        above[roots[0]] = roots[1];
    }
    if (for (links, closes) |link, is| {
        if (is and link.is_coil) break false;
    } else true) return found.toOwnedSlice(gpa);
    const words = try arena.alloc(u32, nodes + 2 * links.len);
    @memset(words, none);
    const first_at, const next_at = .{ words[0..nodes], words[nodes..] };
    for (links, closes, 0..) |link, is, at| if (!is) for (link.ends, 0..) |node, end| {
        next_at[2 * at + end] = first_at[node];
        first_at[node] = @intCast(2 * at + end);
    };

    // Each node's link towards the root of its tree, and how far it is.
    const up = try arena.alloc(u32, nodes);
    const depths = try arena.alloc(u32, nodes);
    @memset(depths, none);
    var queue: std.ArrayList(u32) = try .initCapacity(arena, nodes);
    for (0..nodes) |root| if (depths[root] == none) {
        depths[root] = 0;
        queue.clearRetainingCapacity();
        queue.appendAssumeCapacity(@intCast(root));
        var next: usize = 0;
        while (next < queue.items.len) : (next += 1) {
            const node = queue.items[next];
            var at = first_at[node];
            while (at != none) : (at = next_at[at]) {
                const other = links[at / 2].ends[1 - at % 2];
                if (depths[other] != none) continue;
                up[other], depths[other] = .{ at / 2, depths[node] + 1 };
                queue.appendAssumeCapacity(other);
            }
        }
    };

    // Through the coil that closes it from its plus to its minus, and by the tree back.
    for (links, closes) |closing, is| if (is and closing.is_coil) {
        try found.append(gpa, .{ .row = closing.current, .into = closing.current });
        var ends = closing.ends;
        while (ends[0] != ends[1]) {
            const back = depths[ends[1]] >= depths[ends[0]];
            const node = &ends[@intFromBool(back)];
            const link = links[up[node.*]];
            const leads_up = link.ends[0] == node.*;
            try found.append(gpa, .{ .row = link.current, .into = closing.current, .is_against = leads_up != back });
            node.* = link.ends[@intFromBool(leads_up)];
        }
    };
    return found.toOwnedSlice(gpa);
}

/// How many there are in the list that `of` gives: each begins with its closing coil.
pub fn howMany(loops: []const Kept) usize {
    var closing: usize = 0;
    for (loops) |one| closing += @intFromBool(one.row == one.into);
    return closing;
}

/// The loop of `loops`, closed by sources that nothing steers, in which those leave volts at their values `volts` in `lane` of `lanes`, by its closing coil, and
/// how many volts: no current takes them up. Null where they cancel in each.
pub fn leftBy(loops: []const Kept, context: anytype, volts: []const f64, lane: usize, lanes: usize) ?Missing {
    const sources: usize = context.circuit.nodeCount();
    var sum: f64 = 0;
    var size: f64 = 0;
    return for (loops, 1..) |one, next| {
        if (one.row >= sources and one.row - sources < volts.len / lanes) {
            sum += one.of(volts[laneIndex(one.row - sources, lane, lanes)]);
            size += @abs(volts[laneIndex(one.row - sources, lane, lanes)]);
        }
        if (next < loops.len and loops[next].into == one.into) continue;
        if (@abs(sum) > context.accuracy.vntol + 1e-12 * size) break .{ .unknown = one.into, .amount = @floatCast(sum) };
        sum, size = .{ 0, 0 };
    } else null;
}

/// The loop that the user of `records` is told of, one with a current before one without; null where no point needed any.
pub fn told(records: []const Record) ?Told {
    var found: ?Told = null;
    for (records) |record| if (record.loop != none and (found == null or record.goes_round)) {
        found = .{ .coil = .from(record.loop), .goes_round = record.goes_round };
    };
    return found;
}

// ---- private ----

/// The links of `circuit`, the coils last, and the outputs that something steers where `steered`. Lives in `arena`.
fn linksOf(arena: Allocator, circuit: *const Circuit, steered: bool) Allocator.Error![]const Link {
    const last = circuit.nodeCount();
    var links: std.ArrayList(Link) = .empty;
    for (circuit.voltage_sources.plus, circuit.voltage_sources.minus, last..) |plus, minus, current| try links.append(arena, .{ .ends = .{ indexOf(plus, last), indexOf(minus, last) }, .current = @intCast(current) });
    for ([_]bool{ false, true }) |coils| for (circuit.batches) |batch| if ((device.kindOf(batch) == .lrs) == coils) {
        const record = device.layoutOf(device.kindOf(batch));
        for (record.terminal_count..record.unknown_count) |current| if (record.flows >> @intCast(current) & 1 != 0) {
            const a, const b = branchOf(record, @intCast(current), steered) orelse continue;
            for (batch.terminal(a), batch.terminal(b), 0..) |plus, minus, instance| {
                if (coils and batch.field(resistance_field)[instance] != 0) continue;
                try links.append(arena, .{ .ends = .{ indexOf(plus, last), indexOf(minus, last) }, .current = batch.unknownOf(@intCast(current), @intCast(instance)).index(), .is_coil = coils });
            }
        };
    };
    return links.items;
}

/// The two terminals of a device that its branch current `current` enters and leaves by, and whose volts stand in the current's own row; null for a branch inside
/// the device, for one whose volts hang on its current, as a resistance's do, and where not `steered` for one whose volts hang on anything else.
fn branchOf(record: *const device.abi.Layout, current: u8, steered: bool) ?[2]u8 {
    var ends: [2]u8 = undefined;
    var count: usize = 0;
    for (0..record.terminal_count) |terminal| {
        const at: u8 = @intCast(terminal);
        if (!hasSlope(record, at, current) or !hasSlope(record, current, at)) continue;
        if (count < 2) ends[count] = at;
        count += 1;
    }
    if (count != 2 or record.q_stamp_count == 0 and hasSlope(record, current, current)) return null;
    for (0..record.unknown_count) |by| {
        if (!steered and by != current and by != ends[0] and by != ends[1] and hasSlope(record, current, @intCast(by))) return null;
    }
    return ends;
}

/// Whether row `row` of the device's currents reads its unknown `column`.
fn hasSlope(record: *const device.abi.Layout, row: u8, column: u8) bool {
    return for (record.outputs[0..record.linearize_count]) |output| {
        if (output.plane == .g and output.row == row and output.column == column) break true;
    } else false;
}

fn indexOf(node: core.circuit.NodeId, last: u32) u32 {
    return if (node == core.circuit.ground) last else node.index();
}

// ---- tests ----

test "each coil that closes a loop has what is on its way round, what it meets from behind against it" {
    // Oracle: by hand. `a` is a source's; the first coil goes from `a` to ground and comes back through the source from its minus. The next two in a row from `b`
    // to ground are in the tree; the one from ground to `b` closes their loop, and goes round as they do; the one from `b` to `c` goes against the first of them. The last hangs by one end.
    const gpa = std.testing.allocator;
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .voltage_sources = 1, .batches = 1 });
    errdefer builder.deinit();
    const a, const b, const c, const d = .{ builder.node("a"), builder.node("b"), builder.node("c"), builder.node("d") };
    const ground = core.circuit.ground;
    builder.voltageSource(a, ground, 0);
    const card = try device.card(&builder, .lrs, .{}, 6);
    for ([_][2]core.circuit.NodeId{ .{ a, ground }, .{ b, c }, .{ c, ground }, .{ ground, b }, .{ b, c }, .{ a, d } }) |ends| card.instance(&builder, ends, .{ .l = 1e-6 });
    var circuit = builder.finish();
    defer circuit.deinit();
    const found = try of(gpa, &circuit, false);
    defer gpa.free(found);
    try std.testing.expectEqual(3, howMany(found));
    // The source's current is the unknown before the coils'.
    const first = circuit.batches[0].internal(0, 0).index() - 1;
    const wanted = [_]struct { u32, u32, bool }{ .{ 1, 1, false }, .{ 0, 1, true }, .{ 4, 4, false }, .{ 2, 4, false }, .{ 3, 4, false }, .{ 5, 5, false }, .{ 2, 5, true } };
    try std.testing.expectEqual(wanted.len, found.len);
    for (wanted) |one| {
        const is_there = for (found) |kept| {
            if (kept.row == first + one[0] and kept.into == first + one[1]) break kept.is_against == one[2];
        } else false;
        try std.testing.expect(is_there);
    }
}
