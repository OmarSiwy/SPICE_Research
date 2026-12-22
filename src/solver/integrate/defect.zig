//! The defect audit of accepted steps. The defect of a step at an interior
//! point is the ordinary residual at the dense output's state and slope,
//! `f(x~) + C(x~) x~'` per row: the device stage's residual mode at `x~`,
//! plus its charge Jacobian applied to `x~'` (`solver.linear.apply`). It
//! needs no reference simulator and no tolerance of its own to report. The
//! step machine runs it at the two Gauss points of each step; this file
//! holds what it reports from them: the largest defect of each lane,
//! published with the result as an audit, and the per-row charge ledger, the
//! integral of the defect carried across slabs, without which the audit's
//! charge resets at every slab and its error is 2.3 to 4.7 times worse.
//! Defects in (two planes per step, per row and lane), the worst defect per
//! lane and the ledger after the step out.
//! Cites: build brief 4.7 (the defect kernel and the per-row charge ledger
//! across slabs) and 2.5 item 2; round 2 `RESEARCH-challengers-v2.md` B5
//! ("Testable accuracy contract", the defect audit); round 3 `audit/AUDIT.md`
//! 5.2 item 2 (2.3 to 4.7 times, reproduced).
//!
//! Contents:
//! - `pub const samples: [2]f64`: where in a step the defect is sampled.
//! - `pub const Ledger = struct`: per row and lane, the charge the defect has moved since the run began.
//!     - `pub fn init(gpa: Allocator, row_count: u32, lane_count: u32) Allocator.Error!Ledger`
//!     - `pub fn deinit(ledger: *Ledger, gpa: Allocator) void`
//!     - `pub fn carry(ledger: *Ledger, step: []const f64, first: []const f64, second: []const f64) void`
//! - `pub fn worst(defects: []const f64, lane_count: u32, out: []f64) void`: the largest defect magnitude of each lane.
//! - `pub fn sum(static: []const f64, dynamic: []const f64, counted: []const bool, nodes: []const bool, out: []f64) void`: one sample's defect plane.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;

/// The two Gauss-Legendre points of a step, in normalised time. The
/// defect is zero at a step's ends by construction, and these two points
/// integrate a cubic defect exactly, which is what the ledger needs.
pub const samples = [2]f64{ 0.5 - @sqrt(3.0) / 6.0, 0.5 + @sqrt(3.0) / 6.0 };

/// Per row and lane, the charge the defect has moved since the run began:
/// the integral over every accepted step of `f(x~) + C(x~) x~'`, in coulombs
/// for a node row. Kept across slabs, never reset by one.
pub const Ledger = struct {
    /// `charge[laneIndex(row, lane, lane_count)]`.
    charge: []f64,
    lane_count: u32,

    /// A ledger of zero charge. Caller owns it and frees it with `deinit`.
    /// Asserts at least one lane.
    pub fn init(gpa: Allocator, row_count: u32, lane_count: u32) Allocator.Error!Ledger {
        assert(lane_count >= 1);
        const charge = try gpa.alloc(f64, @as(usize, row_count) * lane_count);
        @memset(charge, 0);
        assert(charge.len % lane_count == 0);
        return .{ .charge = charge, .lane_count = lane_count };
    }

    /// Frees the ledger.
    pub fn deinit(ledger: *Ledger, gpa: Allocator) void {
        assert(ledger.charge.len % ledger.lane_count == 0);
        gpa.free(ledger.charge);
        ledger.* = undefined;
    }

    /// Adds one accepted step's defect integral to every row: the Gauss rule
    /// `step * (first + second) / 2`, with `first` and `second` the defect
    /// planes at `samples`. Asserts one step per lane, positive, and planes
    /// as long as the ledger.
    pub fn carry(ledger: *Ledger, step: []const f64, first: []const f64, second: []const f64) void {
        assert(step.len == ledger.lane_count);
        assert(first.len == ledger.charge.len);
        assert(second.len == ledger.charge.len);
        if (std.debug.runtime_safety) for (step) |length| assert(length > 0);
        const lanes = ledger.lane_count;
        for (0..ledger.charge.len / lanes) |row| for (step, 0..) |length, lane| {
            const at = core.lanes.laneIndex(row, lane, lanes);
            ledger.charge[at] += length * (first[at] + second[at]) / 2;
        };
    }
};

/// Writes the largest defect magnitude of each lane over every row of
/// `defects` into `out`; NaN in any row of a lane makes that lane's audit
/// NaN, never a smaller number. Asserts one output per lane.
pub fn worst(defects: []const f64, lane_count: u32, out: []f64) void {
    assert(out.len == lane_count);
    assert(defects.len % lane_count == 0);
    @memset(out, 0);
    for (0..defects.len / lane_count) |row| for (out, 0..) |*largest, lane| {
        const magnitude = @abs(defects[core.lanes.laneIndex(row, lane, lane_count)]);
        // `@max` returns the number of a NaN pair; the select keeps the NaN.
        largest.* = if (std.math.isNan(magnitude) or std.math.isNan(largest.*)) std.math.nan(f64) else @max(largest.*, magnitude);
    };
}

/// One sample's defect plane: `static + dynamic` (the residual's `f` and
/// `C x'`) on every node row (`nodes[row]`) of every lane flagged in
/// `counted`, zero elsewhere, so the ledger and the audit read the
/// accepted steps' currents only. Asserts planes of one length.
pub fn sum(static: []const f64, dynamic: []const f64, counted: []const bool, nodes: []const bool, out: []f64) void {
    const lanes = counted.len;
    assert(static.len == out.len);
    assert(dynamic.len == out.len);
    assert(out.len == nodes.len * lanes);
    for (out, static, dynamic, 0..) |*defect, f, rate, index| {
        defect.* = if (counted[index % lanes] and nodes[index / lanes]) f + rate else 0;
    }
}

// ---- tests ----

const testing = std.testing;

test "the ledger carried across slabs of unequal steps is the defect's integral over the run" {
    // Oracle: closed-form integrals. Row 0's defect is d(t) = 3 t^2 - 2 t + 1 and row
    // 1's d(t) = t^3, on two lanes with different grids; over [0, 2] they integrate to
    // 2^3 - 2^2 + 2 = 6 and 2^4 / 4 = 4, whatever the slabs, because the Gauss rule
    // is exact on cubics.
    const gpa = testing.allocator;
    var ledger: Ledger = try .init(gpa, 2, 2);
    defer ledger.deinit(gpa);
    const defect = struct {
        fn at(row: usize, t: f64) f64 {
            return if (row == 0) 3 * t * t - 2 * t + 1 else t * t * t;
        }
    };
    const grids = [2][]const f64{ &.{ 0.5, 0.25, 1.25 }, &.{ 1, 0.125, 0.875 } };
    var now = [2]f64{ 0, 0 };
    for (0..3) |slab| {
        var step: [2]f64 = undefined;
        var first: [4]f64 = undefined;
        var second: [4]f64 = undefined;
        for (0..2) |lane| step[lane] = grids[lane][slab];
        for (0..2) |row| for (0..2) |lane| {
            const at = core.lanes.laneIndex(row, lane, 2);
            first[at] = defect.at(row, now[lane] + samples[0] * step[lane]);
            second[at] = defect.at(row, now[lane] + samples[1] * step[lane]);
        };
        ledger.carry(&step, &first, &second);
        for (&now, step) |*t, h| t.* += h;
    }
    for (0..2) |lane| {
        try testing.expectApproxEqRel(@as(f64, 6), ledger.charge[core.lanes.laneIndex(0, lane, 2)], 1e-14);
        try testing.expectApproxEqRel(@as(f64, 4), ledger.charge[core.lanes.laneIndex(1, lane, 2)], 1e-14);
    }
}

test "the audit is each lane's largest defect, and a NaN row poisons its lane only" {
    // Oracle: a hand-worked plane of three rows and two lanes.
    var out: [2]f64 = undefined;
    worst(&.{ 1e-6, -3e-6, -5e-6, 2e-6, 4e-6, 1e-7 }, 2, &out);
    try testing.expectEqualSlices(f64, &.{ 5e-6, 3e-6 }, &out);
    worst(&.{ 1e-6, std.math.nan(f64), -5e-6, 2e-6 }, 2, &out);
    try testing.expectEqual(@as(f64, 5e-6), out[0]);
    try testing.expect(std.math.isNan(out[1]));
}

test "a sample's defect counts the node rows of the counted lanes only" {
    // Oracle: a hand-worked plane of two rows (a node, then a branch) and two lanes,
    // lane 1 not counted.
    var out: [4]f64 = undefined;
    sum(&.{ 1, 2, 3, 4 }, &.{ 0.5, 0.5, 0.5, 0.5 }, &.{ true, false }, &.{ true, false }, &out);
    try testing.expectEqualSlices(f64, &.{ 1.5, 0, 0, 0 }, &out);
}
