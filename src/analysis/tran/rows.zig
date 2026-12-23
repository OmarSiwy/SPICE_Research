//! One transient's row as its lane reads it: what the clock is asked for,
//! the source it holds, and the unknowns it starts from.
//!
//! Contents:
//! - `pub fn laneOf(row: Params, kind: clock.Grid) clock.Lane`
//! - `pub fn heldRow(row: Params) u32`
//! - `pub fn startOf(n: usize, lanes: registry.analysis.Lanes, lane: usize, row: Params, outcome: registry.analysis.Outcome) []const f64`

const std = @import("std");
const registry = @import("registry");
const integrate = @import("solver").integrate;
const clock = integrate.clock;
const Params = @import("params.zig").Params;

/// What the clock is asked for by `row`, on the grid `kind`.
pub fn laneOf(row: Params, kind: clock.Grid) clock.Lane {
    const step_max = if (row.grid == .fixed) row.print_step else integrate.policy.stepMax(row.step_max, row.print_step, row.end);
    return .{ .end = row.end, .print_step = row.print_step, .grid = .of(step_max), .kind = kind, .method = row.method };
}

/// The source row `row` holds constant, `maxInt` for none.
pub fn heldRow(row: Params) u32 {
    return if (row.source == .none) std.math.maxInt(u32) else row.source.index();
}

/// Lane `lane`'s `n` start values: its operating point's row, or its own.
pub fn startOf(n: usize, lanes: registry.analysis.Lanes, lane: usize, row: Params, outcome: registry.analysis.Outcome) []const f64 {
    return switch (row.start) {
        .operating_point => outcome.values[lanes.prerequisite(lane, 0).index() * n ..][0..n],
        .initial => |values| values[0..n],
    };
}
