//! Whether a push of a circuit has a way back to where it began: its mean `G` and `C` over a period in, yes or no out. Where it has none, a period lasts and
//! nobody need send a push through it (`lasting.zig`). Two nodes that hear each other alike, by a conductance or a capacitance between them, are one
//! mesh, and a mesh of such alone gives no energy. A node that hears another which does not hear it is a transistor's drain, its source on a rail: one
//! way, from mesh to mesh. Where these ways go round nowhere, what a push does it does downhill. The transistor's own capacitance from drain to gate is a
//! way back, but no round: behind a mesh of conductances and capacitances it is to the gate what a conductance and a capacitance above zero are (Miller).
//! Whatever else there is may go round: a mesh that hears itself through a transistor, two nodes that hear each other unlike, a conductance below zero, an
//! unknown current but a source's. A yes is then no verdict, only a reason to look.
//! Cites: Miller, Scientific Papers of the Bureau of Standards 15, 1920 (the input admittance of a stage); docs/DECISIONS.md P25.
//!
//! Contents:
//! - `pub fn returns(gpa: Allocator, system: anytype, conductance: []const f64, capacitance: []const f64) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Pattern = core.pattern.Pattern;
const UnknownId = core.UnknownId;

/// What two sums of the same stamps may lie apart, as a share of them.
const rounding = 1e-9;

/// Whether some push of `system` may come back to where it began, by a value a slot of `G` and one a slot of `C`. One worker: a walk over a million entries
/// is a few milliseconds. Allocates scratch from `gpa` and frees it. Errors: `OutOfMemory`. Asserts the sizes.
pub fn returns(gpa: Allocator, system: anytype, conductance: []const f64, capacitance: []const f64) Allocator.Error!bool {
    const pattern: Pattern = system.conductance.pattern;
    const n: usize = system.unknown_count;
    assert(conductance.len == pattern.slotCount() and capacitance.len == system.capacitance_slots.len);
    if (system.delays.len > 0) return true;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const memory = arena.allocator();
    const charge = try memory.alloc(f64, conductance.len);
    @memset(charge, 0);
    for (system.capacitance_slots, capacitance) |slot, farads| charge[slot] = farads;
    const mesh = try memory.alloc(u32, n);
    for (mesh, 0..) |*own, unknown| own.* = @intCast(unknown);
    // A source joins its ends, or holds the one that is not ground, which then stands still and is nobody's way.
    const still = try memory.alloc(bool, n);
    for (still, system.voltage) |*is, volts| is.* = !volts;
    var branches: usize = 0;
    for (system.source_rows) |branch| {
        const ends = pattern.row_of[pattern.column_starts[branch]..pattern.column_starts[branch + 1]];
        if (ends.len == 1) still[ends[0].index()] = true else for (ends[1..]) |end| join(mesh, ends[0].index(), end.index());
        branches += 1;
    }
    // A current that is no source's is a coil's, or one that a controlled source gives.
    if (std.mem.countScalar(bool, system.voltage, false) != branches) return true;

    // What is left of each node's own conductance and capacitance for ground.
    const to_ground = try memory.alloc([2]f64, n);
    for (to_ground, 0..) |*left, column| left.* = if (find(pattern, column, column)) |slot| .{ conductance[slot], charge[slot] } else .{ 0, 0 };
    var ways: [2]std.ArrayList(UnknownId) = .{ .empty, .empty };
    for (0..n) |column| {
        if (still[column]) continue;
        for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            if (row == column or still[row]) continue;
            const mirror = find(pattern, column, row);
            if (row < column and mirror != null) continue; // met from the other side
            const heard: [2]f64 = .{ conductance[slot], if (mirror) |other| conductance[other] else 0 };
            const shared: [2]f64 = .{ charge[slot], if (mirror) |other| charge[other] else 0 };
            if (shared[0] > 0 or shared[1] > 0) return true;
            if (isAlike(heard) and heard[0] <= 0 and isAlike(shared)) {
                for ([_]usize{ row, column }) |node| {
                    to_ground[node][0] += heard[0];
                    to_ground[node][1] += shared[0];
                }
                if (heard[0] != 0 or shared[0] != 0) join(mesh, row, column);
            } else if (heard[0] == 0 or heard[1] == 0) {
                if (isAlike(heard)) return true; // a capacitance that is no transistor's, and not the same both ways
                const from, const into = if (heard[0] != 0) .{ column, row } else .{ row, column };
                try ways[0].append(memory, .from(@intCast(into)));
                try ways[1].append(memory, .from(@intCast(from)));
            } else return true;
        }
    }
    for (to_ground, still, 0..) |left, is_still, node| if (!is_still) {
        const slot = find(pattern, node, node) orelse continue;
        if (left[0] < -rounding * @abs(conductance[slot]) or left[1] < -rounding * @abs(charge[slot])) return true;
    };
    for (&ways) |ends| for (ends.items) |*end| {
        end.* = .from(meshOf(mesh, end.index()));
    };
    for (ways[0].items, ways[1].items) |into, from| if (into == from) return true;
    const empty: core.pattern.Ends = .{ .rows = &.{}, .columns = &.{} };
    const located = try core.pattern.locate(memory, memory, @intCast(n), .{ .{ .rows = ways[0].items, .columns = ways[1].items }, empty });
    const rounds = try core.classes.stronglyConnected(memory, located.pattern);
    return rounds.count() < n;
}

// ---- private ----

/// The slot of `row` in `column`, or null.
fn find(pattern: Pattern, row: usize, column: usize) ?usize {
    const first = pattern.column_starts[column];
    const rows = pattern.row_of[first..pattern.column_starts[column + 1]];
    const at = std.sort.lowerBound(UnknownId, rows, row, struct {
        fn order(wanted: usize, one: UnknownId) std.math.Order {
            return std.math.order(wanted, one.index());
        }
    }.order);
    return if (at < rows.len and rows[at].index() == row) first + at else null;
}

fn isAlike(values: [2]f64) bool {
    return @abs(values[0] - values[1]) <= rounding * @max(@abs(values[0]), @abs(values[1]));
}

fn meshOf(mesh: []u32, node: usize) u32 {
    var at: u32 = @intCast(node);
    while (mesh[at] != at) {
        mesh[at] = mesh[mesh[at]];
        at = mesh[at];
    }
    return at;
}

fn join(mesh: []u32, one: usize, other: usize) void {
    const a, const b = .{ meshOf(mesh, one), meshOf(mesh, other) };
    mesh[@max(a, b)] = @min(a, b);
}
