//! B4's level on a shared factor (registered item 4): a batch of samples in; every lane solved from the nominal operating point on its one factor, or left at
//! zero for its own climb, and how many are, out.
//! Cites: build brief 2.5 item 4; docs/REQUESTS.md 19.
//!
//! Contents:
//! - `pub fn solve(gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const assembly = @import("assembly");
const newton = @import("solver").nonlinear.newton;
const laneIndex = core.lanes.laneIndex;

/// B4's level on a shared factor (request 19): solves the nominal
/// operating point (the circuit as built, one lane, the incumbent's
/// path), then `chord`s every lane from it for at most `itl1`
/// iterations. A lane that settles is recorded as plain Newton's;
/// every other restarts from zero on its own factors, the
/// incumbent's path. Returns how many lanes left the shared factor
/// (all of them when the nominal point fails or its factor is not
/// the sparse one on its planes).
pub fn solve(gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!u32 {
    const lanes = batch.lane_count;
    const n: usize = context.system.unknown_count;
    var nominal_context = context;
    nominal_context.estimator = .independent;
    var nominal: @TypeOf(batch.*) = try .init(gpa, nominal_context, 1);
    defer nominal.deinit(gpa);
    try nominal.prepare(gpa, nominal_context, &.{.{}});
    nominal.stampStepSize(nominal_context);
    try nominal.solve(gpa, nominal_context);
    if (nominal.state.verdicts[0] != .converged) return lanes;
    var chords: newton.State = try .init(gpa, lanes, context.accuracy.itl1);
    defer chords.deinit(gpa);
    if (!try batch.chord(gpa, context, &nominal, &chords)) return lanes;
    var left: u32 = 0;
    for (chords.verdicts, chords.iterations, 0..) |verdict, iterations, lane| {
        if (verdict == .converged) {
            batch.ladder.settle(lane, iterations);
            batch.state.verdicts[lane] = .converged;
            continue;
        }
        left += 1;
        for (0..n) |unknown| batch.x[laneIndex(unknown, lane, lanes)] = 0;
    }
    assembly.seedLimits(context.circuit, context.layout, &batch.stage, batch.x, context.pool);
    assert(left <= lanes);
    return left;
}
