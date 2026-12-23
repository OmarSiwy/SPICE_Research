//! Which point of a converged time step a transient publishes: what the row
//! asks for and how its steps are taken in; the point, or that no such run
//! publishes it, out. ngspice accepts a step when Newton's last update is
//! small and keeps the point before it, the one the last iteration was
//! linearised at; the point after it has an error of second order in that
//! update where ngspice's has one of first.
//! Cites: docs/DECISIONS.md SC7, L2 and TW10; ngspice `niiter.c`; the
//! campaign's `ce-publish`.
//!
//! Contents:
//! - `pub const Published = enum(u8)`: the two points.
//! - `pub fn publishedBy(asked: ?Published, steps_at_once: u32, own_stages: bool, replays: bool) ?Published`
//! - `pub fn stepsOf(update: []const f64, moves: []const bool, out: []f64) void`

const std = @import("std");
const assert = std.debug.assert;

/// The point of a converged step that is published: the one after Newton's
/// last update, its charges and their rates moved with it, or the one the
/// last iteration was linearised at, as ngspice publishes.
pub const Published = enum(u8) { updated, linearised };

/// The point a run publishes whose row asked for `asked`, or left it to the
/// run (null). `steps_at_once` steps iterated together publish the updated
/// point alone: the steps behind stand on it, and without it the window's
/// added error on 10,000 transistors of logic is 13.9 times the limit. So
/// does a run that `replays` linear models, whose budget was judged with it. An
/// integrator with `own_stages` publishes the point of its last stage
/// alone. Else ngspice's, unless the row asks for the other. Null: the run
/// does not publish the point asked for. Asserts at least one step.
pub fn publishedBy(asked: ?Published, steps_at_once: u32, own_stages: bool, replays: bool) ?Published {
    assert(steps_at_once >= 1);
    assert((steps_at_once == 1 and !replays) or !own_stages);
    const only: ?Published = if (steps_at_once > 1 or replays) .updated else if (own_stages) .linearised else null;
    const point = asked orelse return only orelse .linearised;
    return if (only == null or only == point) point else null;
}

/// Writes how far each lane's published point stands from the linearised
/// one: Newton's last `update` (lanes adjacent) on the lanes that `moves`
/// names, zero on the others and on ground, whose lanes end `out`.
/// Allocates nothing. Asserts the planes' sizes.
pub fn stepsOf(update: []const f64, moves: []const bool, out: []f64) void {
    assert(update.len % moves.len == 0);
    assert(out.len == update.len + moves.len);
    if (moves.len == 1 and moves[0]) {
        @memcpy(out[0..update.len], update);
        out[update.len] = 0;
        return;
    }
    for (out[0..update.len], update, 0..) |*step, by, at| step.* = if (moves[at % moves.len]) by else 0;
    @memset(out[update.len..], 0);
}

// ---- tests ----

const testing = std.testing;

test publishedBy {
    // Oracle: the rule as a table written by hand (DECISIONS TW10).
    const Case = struct { asked: ?Published, steps: u32 = 1, stages: bool = false, replays: bool = false, point: ?Published };
    for ([_]Case{
        .{ .asked = null, .point = .linearised },
        .{ .asked = .linearised, .point = .linearised },
        .{ .asked = .updated, .point = .updated },
        .{ .asked = null, .steps = 2, .point = .updated },
        .{ .asked = .updated, .steps = 16, .point = .updated },
        .{ .asked = .linearised, .steps = 2, .point = null },
        .{ .asked = null, .replays = true, .point = .updated },
        .{ .asked = .updated, .replays = true, .point = .updated },
        .{ .asked = .linearised, .replays = true, .point = null },
        .{ .asked = null, .stages = true, .point = .linearised },
        .{ .asked = .updated, .stages = true, .point = null },
    }) |case| try testing.expectEqual(case.point, publishedBy(case.asked, case.steps, case.stages, case.replays));
}

test stepsOf {
    // Oracle: the planes written by hand: two unknowns of three lanes, then ground.
    var out: [9]f64 = @splat(7);
    stepsOf(&.{ 1, 2, 3, 4, 5, std.math.nan(f64) }, &.{ true, true, false }, &out);
    try testing.expectEqualSlices(f64, &.{ 1, 2, 0, 4, 5, 0, 0, 0, 0 }, &out);
}
