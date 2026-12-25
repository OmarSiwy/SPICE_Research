//! The admittance of each frequency lane: `G` and `C` at a lane batch of
//! operating points and, per frequency lane, its operating point and its
//! angular frequency in; `Y = G + jwC` on `G`'s pattern out, as a complex
//! plane whose lanes are frequencies (`laneIndex(entry, lane, lane_count)`), ready
//! for a complex factor on the order the operating point's symbolic step
//! chose. `C`'s pattern lies inside `G`'s (DECISIONS T2), so `jwC` lands
//! on the slots `capacitance_slots` names and every other imaginary part is zero.
//! Cites: circuit-sim-by-hand `analyses/04-ac-polezero-sparameters.md`
//! section 1 (step 3: solve `(G + jwC) X = B` per frequency); build brief
//! 4.2 (the lanes of one entry adjacent).
//!
//! Contents:
//! - `pub const Points = struct`: `G` and `C` at the operating points, and their slot map.
//! - `pub fn fill(points: Points, point_of_lane: []const u32, omega: []const f64, out: solver.linear.sparse_lu.Split([]f64)) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const solver = @import("solver");
const laneIndex = core.lanes.laneIndex;
const Split = solver.linear.sparse_lu.Split;

/// `G` and `C` at `point_count` operating points: `conductance[slot *
/// point_count + point]` on `G`'s pattern of `conductance_slots` slots,
/// `capacitance[slot * point_count + point]` on `C`'s, and the slot of
/// `G`'s pattern each slot of `C`'s lies at.
pub const Points = struct {
    point_count: u32,
    conductance_slots: u32,
    conductance: []const f64,
    capacitance: []const f64,
    capacitance_slots: []const u32,
    /// What the ends of a line without loss read of each other, which turns with the frequency (`assembly.delaysOf`).
    delays: []const @import("assembly").Delay = &.{},
};

/// Writes `Y = G + jwC` of every frequency lane into `out`: lane `l` is
/// operating point `point_of_lane[l]` at angular frequency `omega[l]`, in
/// radians per second. Allocates nothing.
/// Asserts the planes' sizes and that every lane names a point.
pub fn fill(points: Points, point_of_lane: []const u32, omega: []const f64, out: Split([]f64)) void {
    const lanes = point_of_lane.len;
    const point_count: usize = points.point_count;
    assert(omega.len == lanes);
    assert(out.re.len == @as(usize, points.conductance_slots) * lanes);
    assert(out.im.len == out.re.len);
    assert(points.conductance.len == @as(usize, points.conductance_slots) * point_count);
    assert(points.capacitance.len == points.capacitance_slots.len * point_count);
    if (std.debug.runtime_safety) for (point_of_lane) |point| assert(point < point_count);
    for (0..points.conductance_slots) |slot| for (point_of_lane, 0..) |point, lane| {
        out.re[laneIndex(slot, lane, lanes)] = points.conductance[laneIndex(slot, point, point_count)];
    };
    @memset(out.im, 0);
    for (points.capacitance_slots, 0..) |slot, from| for (point_of_lane, omega, 0..) |point, w, lane| {
        out.im[laneIndex(slot, lane, lanes)] = w * points.capacitance[laneIndex(from, point, point_count)];
    };
    for (points.delays) |delay| for (omega, 0..) |w, lane| {
        const at = laneIndex(delay.slot, lane, lanes);
        const share = delay.share orelse out.re[at];
        out.re[at] = out.re[at] - share + share * @cos(w * delay.seconds);
        out.im[at] -= share * @sin(w * delay.seconds);
    };
}

// ---- tests ----

test fill {
    // Oracle: a two-slot G and a one-slot C worked by hand: C's slot lies at G's slot 1,
    // lane 0 is point 1 at w = 2, lane 1 point 0 at w = 3.
    const re: [4]f64 = @splat(0);
    const im: [4]f64 = @splat(9);
    var out_re = re;
    var out_im = im;
    fill(.{
        .point_count = 2,
        .conductance_slots = 2,
        .conductance = &.{ 1, 2, 3, 4 },
        .capacitance = &.{ 5, 6 },
        .capacitance_slots = &.{1},
    }, &.{ 1, 0 }, &.{ 2, 3 }, .{ .re = &out_re, .im = &out_im });
    try std.testing.expectEqualSlices(f64, &.{ 2, 1, 4, 3 }, &out_re);
    try std.testing.expectEqualSlices(f64, &.{ 0, 0, 12, 15 }, &out_im);
}
