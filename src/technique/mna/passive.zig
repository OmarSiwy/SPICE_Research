//! The Newton matrix as if no device had a state: a linearised lane batch
//! in; per lane and step weight a symmetric matrix of branches out, for a
//! factor that is to outlive the iterates (`linear.system.Passive`). The
//! linear elements and the devices' capacitances are what they are at the
//! iterate it is asked at. A conductance is the mean of its output over the
//! instances of its batch, and between two unknowns only the smaller of the
//! two directions counts, so a transconductance leaves nothing and a channel
//! its output conductance. What is left of a row is its branch to ground, or
//! to a node that an ideal source holds.
//!
//! It never enters the system that is solved: the devices' part of every
//! system is read from each device's own cells, this once in a hundred
//! iterations, and only to be factored (owner's rule O-BA; DECISIONS HF2).
//! Cites: `research/testbed/ideas/a-timed.cpp` (`device_free`), by devices
//! there and by outputs of any model here.
//!
//! Contents:
//! - `pub fn Linearised(comptime System: type, comptime Planes: type) type`: a batch to be asked.
//!     - `pub fn passive(self: *const Self) solver.linear.system.Passive`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const device = @import("device");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;
const PullMap = device.staging.PullMap;
const none = @import("contributions.zig").none;

/// A conductance to ground on every unknown, in siemens: a node that only
/// gates and open switches touch has none at an infinite step.
const floor_siemens = 1e-12;

/// A lane batch linearised at its iterates, on a technique's system and planes.
pub fn Linearised(comptime System: type, comptime Planes: type) type {
    return struct {
        const Self = @This();

        circuit: *const Circuit,
        layout: assembly.Layout,
        system: *const System,
        stage: *const assembly.Stage,
        planes: *const Planes,

        /// The batch as the linear purpose asks it. Borrows `self`.
        pub fn passive(self: *const Self) solver.linear.system.Passive {
            return .{ .context = self, .fill = fill };
        }

        // ---- private ----

        fn fill(context: *const anyopaque, gpa: Allocator, lane: usize, weight: f64, out: []f64) Allocator.Error!void {
            const self: *const Self = @ptrCast(@alignCast(context));
            const system = self.system;
            const pattern = system.conductance.pattern;
            const lanes = self.planes.lane_count;
            const slots: usize = pattern.slotCount();
            const cells = self.stage.cells.len / lanes;
            const memory = try gpa.alloc(f64, 2 * slots + cells);
            defer gpa.free(memory);
            const conductance = memory[0..slots];
            const capacitance = memory[slots..][0..slots];
            const means = memory[2 * slots ..];
            meansInto(self, lane, means);
            for (conductance, 0..) |*value, slot| value.* = self.planes.conductance_step[laneIndex(slot, lane, lanes)];
            @memset(capacitance, 0);
            for (system.capacitance_slots, 0..) |slot, inner| capacitance[slot] = self.planes.capacitance_step[laneIndex(inner, lane, lanes)];
            for (system.jacobian.slots, 0..) |slot, segment| {
                for (termsOf(system.jacobian.conductance, segment)) |term| conductance[slot] += if (term.negate) -means[term.cell] else means[term.cell];
                for (termsOf(system.jacobian.capacitance, segment)) |term| {
                    const value = self.stage.cells[laneIndex(term.cell, lane, lanes)];
                    capacitance[slot] += if (term.negate) -value else value;
                }
            }
            const entry_of: ?[]const u32 = if (system.reduced) |*reduced| reduced.split.entry_of else null;
            try branches(gpa, pattern, system.voltage, conductance, capacitance, weight, entry_of, out);
        }

        /// Each conductance output's mean over its batch's instances, in every instance's cell.
        fn meansInto(self: *const Self, lane: usize, means: []f64) void {
            const lanes = self.planes.lane_count;
            for (self.circuit.batches, 0..) |batch, index| {
                if (batch.instance_count == 0) continue;
                for (self.layout.staged[index].outputs, 0..) |output, at| {
                    if (output.plane != .g) continue;
                    const first = self.layout.cell(.from(index), @intCast(at), 0);
                    var sum: f64 = 0;
                    for (first..first + batch.instance_count) |cell| sum += self.stage.cells[laneIndex(cell, lane, lanes)];
                    @memset(means[first..][0..batch.instance_count], sum / @as(f64, @floatFromInt(batch.instance_count)));
                }
            }
        }
    };
}

// ---- private ----

/// The matrix of branches behind `conductance` and `weight` times
/// `capacitance`, both on `pattern`, one value an entry of the matrix that
/// is factored into `out` (`entry_of` a slot, or the slot itself). Only node
/// voltages have branches; one whose other end is not in the matrix goes to its diagonal.
fn branches(gpa: Allocator, pattern: Pattern, voltage: []const bool, conductance: []const f64, capacitance: []const f64, weight: f64, entry_of: ?[]const u32, out: []f64) Allocator.Error!void {
    const n: usize = pattern.unknownCount();
    const sums = try gpa.alloc(f64, 5 * n);
    defer gpa.free(sums);
    @memset(sums, 0);
    const diagonal = sums[0..n];
    // What each row and each column leaves over: the branch to ground, by either direction.
    const row_sums = [2][]f64{ sums[n..][0..n], sums[2 * n ..][0..n] };
    const column_sums = [2][]f64{ sums[3 * n ..][0..n], sums[4 * n ..] };
    // The slot of (c, r) while the columns go by: `r`'s rows are met in the order of `c`.
    const cursors = try gpa.dupe(u32, pattern.column_starts[0..n]);
    defer gpa.free(cursors);
    @memset(out, 0);
    for (0..n) |column| {
        if (!voltage[column]) continue;
        for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            if (!voltage[row]) continue;
            for ([_][]const f64{ conductance, capacitance }, row_sums, column_sums) |values, by_row, by_column| {
                by_row[row] += values[slot];
                by_column[column] += values[slot];
            }
            if (row == column) continue;
            const cursor = &cursors[row];
            while (cursor.* < pattern.column_starts[row + 1] and pattern.row_of[cursor.*].index() < column) cursor.* += 1;
            const mirrored = cursor.* < pattern.column_starts[row + 1] and pattern.row_of[cursor.*].index() == column;
            const back: [2]f64 = if (mirrored) .{ conductance[cursor.*], capacitance[cursor.*] } else .{ 0, 0 };
            const branch = branchOf(.{ -conductance[slot], -back[0] }, .{ -capacitance[slot], -back[1] }, weight);
            diagonal[row] += branch;
            if (!mirrored) diagonal[column] += branch;
            const entry = if (entry_of) |entries| entries[slot] else slot;
            if (entry < out.len) out[entry] = -branch;
        }
    }
    for (0..n) |unknown| {
        if (!voltage[unknown]) continue;
        const own = diagonal[unknown] + floor_siemens + branchOf(.{ row_sums[0][unknown], column_sums[0][unknown] }, .{ row_sums[1][unknown], column_sums[1][unknown] }, weight);
        for (pattern.column_starts[unknown]..pattern.column_starts[unknown + 1]) |slot| {
            if (pattern.row_of[slot].index() != unknown) continue;
            const entry = if (entry_of) |entries| entries[slot] else slot;
            if (entry < out.len) out[entry] = own;
        }
    }
}

/// One branch by the two directions its ends give it: the smaller
/// conductance, and the mean capacitance at the step's weight.
fn branchOf(conductance: [2]f64, capacitance: [2]f64, weight: f64) f64 {
    return @max(0, @min(conductance[0], conductance[1])) + @max(0, weight * 0.5 * (capacitance[0] + capacitance[1]));
}

fn termsOf(map: PullMap, segment: usize) @TypeOf(map.terms) {
    return map.terms[map.segment_starts[segment]..map.segment_starts[segment + 1]];
}

comptime {
    // `entry_of` gives a branch's incidence no entry: past every plane.
    assert(none == std.math.maxInt(u32));
}

// ---- tests ----

const testing = std.testing;

test "a channel leaves its output conductance, a transconductance nothing, a held node a branch to ground" {
    // Oracle: by hand. Unknowns 0 (drain), 1 (gate), 2 (a held node), 3 (its source's
    // branch). A channel from drain to the held node: row 0 is (g + 0, 5, -(g + 5)) with
    // g = 2 S, its source's row the negative; the smaller direction between 0 and 2 is 2,
    // between 0 and 1 nothing. Capacitances of 3 F between 0 and 1 and 4 F from 1 to
    // ground at weight 10. A charge of the held node moves with 1 alone, 2 F with no entry
    // back: half of it is a branch, the rest column 1's to ground. Only 0 and 1 are factored.
    const gpa = testing.allocator;
    const rows = [_]core.UnknownId{ .from(0), .from(1), .from(2), .from(0), .from(1), .from(2), .from(0), .from(2), .from(3), .from(2) };
    const columns = [_]core.UnknownId{ .from(0), .from(0), .from(0), .from(1), .from(1), .from(1), .from(2), .from(2), .from(2), .from(3) };
    var built = try core.pattern.build(gpa, 4, &rows, &columns);
    defer built.deinit(gpa);
    const conductance = [_]f64{ 2, 0, -2, 5, 0, -5, -7, 7, 1, 1 };
    const capacitance = [_]f64{ 3, -3, 0, -3, 7, -2, 0, 0, 0, 0 };
    // Slots by column: 0: (0, 1, 2); 1: (0, 1, 2); 2: (0, 2, 3); 3: (2). Entries of 0 and 1's four slots first.
    const entry_of = [_]u32{ 0, 1, 4, 2, 3, 5, 6, 7, none, none };
    var out: [4]f64 = undefined;
    try branches(gpa, built.pattern, &.{ true, true, true, false }, &conductance, &capacitance, 10, &entry_of, &out);
    // Row 0: 2 to the held node, 30 to the gate. Row 1: 30, 10 to the held node, and to
    // ground the mean of its row's 4 F and its column's 2 F.
    const want = [4]f64{ 32 + floor_siemens, -30, -30, 70 + floor_siemens };
    for (want, out) |expected, value| try testing.expectApproxEqAbs(expected, value, 1e-12);
}
