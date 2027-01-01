//! The arithmetic one lane does as the sweep passes it, and the guesses its
//! next iterate starts from: vectors of one time step in, one value an
//! unknown, `width` at a time. With `S` a step's residual but for its
//! dynamic part, `q` its charges, `w` its weight and `H` what the steps
//! before it give of `dq/dt` once their own updates are in, the Newton
//! update of the step within its whole window solves
//! `J dx = -(S + (w q + H))`; the charges it hands on are `q + C dx`, their
//! rate `w (q + C dx) + H`. Every sum keeps the order of the step solved
//! alone (`integrate.companion`, `newton.accept`), so a window of one lane
//! has its bits.
//! Cites: round 5 `window`, sections 3, 6 and 8 (the exact sweep; no clip
//! near the rails); ngspice `niconv.c` through `newton.rowWithin`.
//!
//! Contents:
//! - `pub fn rightSide(pool: *exec.Pool, width: exec.Width, fixed: []const f64, weight: f64, charge: []const f64, history: []const f64, out: []f64) void`
//! - `pub fn handOn(pool: *exec.Pool, width: exec.Width, charge: []const f64, moved: []const f64, weight: f64, history: []const f64, carried: []f64, rate: []f64) void`
//! - `pub const Moved = struct`: how far a Newton update moved a lane.
//! - `pub fn advance(width: exec.Width, x: []const f64, step: []const f64, floors: []const f64, reltol: f64, out: []f64) Moved`
//! - `pub fn extrapolate(pool: *exec.Pool, width: exec.Width, last: []const f64, before: []const f64, factor: f64, out: []f64) void`
//! - `pub fn leaps(width: exec.Width, x: []const f64, last: []const f64, before: []const f64) bool`
//! - `pub const points_max`: the points a trajectory is read through.
//! - `pub const Trajectory = struct`: a window's points in time, for a lane that moved.
//!     - `pub fn append(trajectory: *Trajectory, time: f64, values: []const f64) void`
//!     - `pub fn through(trajectory: *const Trajectory, time: f64, out: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const layout = @import("card/view.zig");
const Lanes = core.lanes.Lanes;
const elements = @import("integrate").elements;
const rowWithin = @import("nonlinear").newton.rowWithin;

/// How far a Newton update moved a lane.
pub const Moved = struct {
    /// Every unknown within ngspice's tolerance: the step may be accepted.
    within: bool,
    /// Every unknown within `near_tolerances` of it: the lane's bounds mean something.
    near: bool,
    /// No unknown is NaN or infinite.
    finite: bool,
};

/// The points a trajectory is read through: the cubic of the four nearest.
pub const points_max = 4;

/// A window's points in time, ascending, as a lane that moved reads them:
/// the cubic through the two points on each side of its new time, or the
/// line through the last two past the last. Views of the lanes' planes.
pub const Trajectory = struct {
    /// The last points appended, the newest last.
    times: [points_max]f64 = undefined,
    values: [points_max][]const f64 = undefined,
    count: usize = 0,

    /// Adds a point after the last, dropping the first when it holds
    /// `points_max`; one that is not later than the last is left out.
    pub fn append(trajectory: *Trajectory, time: f64, values: []const f64) void {
        assert(trajectory.count <= points_max);
        if (trajectory.count > 0 and !(time > trajectory.times[trajectory.count - 1])) return;
        if (trajectory.count == points_max) {
            std.mem.copyForwards(f64, trajectory.times[0 .. points_max - 1], trajectory.times[1..]);
            std.mem.copyForwards([]const f64, trajectory.values[0 .. points_max - 1], trajectory.values[1..]);
            trajectory.count -= 1;
        }
        trajectory.times[trajectory.count] = time;
        trajectory.values[trajectory.count] = values;
        trajectory.count += 1;
    }

    /// Writes the values at `time`. Allocates nothing. Asserts a point and
    /// planes of `out`'s length.
    pub fn through(trajectory: *const Trajectory, time: f64, out: []f64) void {
        const count = trajectory.count;
        assert(count >= 1);
        for (trajectory.values[0..count]) |values| assert(values.len == out.len);
        // Past the last point a cubic runs away: the line of the last two.
        const past = time > trajectory.times[count - 1];
        const first = if (past) count -| 2 else 0;
        var weights: [points_max]f64 = @splat(0);
        for (first..count) |k| {
            weights[k] = 1;
            for (first..count) |other| {
                if (other != k) weights[k] *= (time - trajectory.times[other]) / (trajectory.times[k] - trajectory.times[other]);
            }
        }
        @memset(out, 0);
        for (weights[first..count], trajectory.values[first..count]) |weight, values| {
            for (out, values) |*value, point| value.* += weight * point;
        }
    }
};

/// How many tolerances from its answer a lane's truncation bounds are
/// trusted to move the lanes after it (round 5 `window`, `win.cpp`).
const near_tolerances = 30;

/// Writes `-(fixed + (weight * charge + history))`, the right-hand side of
/// a lane's Newton update within its window. Allocates nothing. Asserts
/// planes of one length.
pub fn rightSide(pool: *exec.Pool, width: exec.Width, fixed: []const f64, weight: f64, charge: []const f64, history: []const f64, out: []f64) void {
    for ([_][]const f64{ fixed, charge, history }) |plane| assert(plane.len == out.len);
    const Context = struct { fixed: []const f64, weight: f64, charge: []const f64, history: []const f64, out: []f64 };
    const context: Context = .{ .fixed = fixed, .weight = weight, .charge = charge, .history = history, .out = out };
    elements.run(pool, width, 1, out.len, &context, struct {
        fn pass(comptime G: type, shared: *const Context, _: usize, first: usize, end: usize) void {
            const F = G.F;
            const w = F.splat(shared.weight);
            var row = first;
            while (row < end) : (row += G.step) {
                const dynamic = w * F.load(shared.charge, row) + F.load(shared.history, row);
                F.store(shared.out, row, -(F.load(shared.fixed, row) + dynamic));
            }
        }
    }.pass);
}

/// What a lane hands to the next: its charges after its update, `charge +
/// moved` with `moved = C dx`, and their rate `weight * carried + history`.
/// Allocates nothing. Asserts planes of one length.
pub fn handOn(pool: *exec.Pool, width: exec.Width, charge: []const f64, moved: []const f64, weight: f64, history: []const f64, carried: []f64, rate: []f64) void {
    for ([_][]const f64{ charge, moved, history, carried }) |plane| assert(plane.len == rate.len);
    const Context = struct { charge: []const f64, moved: []const f64, weight: f64, history: []const f64, carried: []f64, rate: []f64 };
    const context: Context = .{ .charge = charge, .moved = moved, .weight = weight, .history = history, .carried = carried, .rate = rate };
    elements.run(pool, width, 1, rate.len, &context, struct {
        fn pass(comptime G: type, shared: *const Context, _: usize, first: usize, end: usize) void {
            const F = G.F;
            var row = first;
            while (row < end) : (row += G.step) {
                const carried_row = F.load(shared.charge, row) + F.load(shared.moved, row);
                F.store(shared.carried, row, carried_row);
                F.store(shared.rate, row, F.splat(shared.weight) * carried_row + F.load(shared.history, row));
            }
        }
    }.pass);
}

/// Writes `x + step` into `out` and says how far that is: ngspice's row
/// test on every unknown (`floors` holds each one's `vntol` or `abstol`).
/// Allocates nothing. Asserts planes of one length.
pub fn advance(width: exec.Width, x: []const f64, step: []const f64, floors: []const f64, reltol: f64, out: []f64) Moved {
    for ([_][]const f64{ step, floors, out }) |plane| assert(plane.len == x.len);
    return switch (width.built()) {
        inline else => |w| advanceAt(comptime w.lanes(), x, step, floors, reltol, out),
    };
}

/// Writes `last + factor * (last - before)`: the first iterate of a step
/// that follows two points, `factor` its length over the one before
/// (ngspice's MODEINITPRED, `integrate.past.Past.predict`). Allocates
/// nothing. Asserts planes of one length.
pub fn extrapolate(pool: *exec.Pool, width: exec.Width, last: []const f64, before: []const f64, factor: f64, out: []f64) void {
    assert(last.len == out.len);
    assert(before.len == out.len);
    const Context = struct { last: []const f64, before: []const f64, factor: f64, out: []f64 };
    const context: Context = .{ .last = last, .before = before, .factor = factor, .out = out };
    elements.run(pool, width, 1, out.len, &context, struct {
        fn pass(comptime G: type, shared: *const Context, _: usize, first: usize, end: usize) void {
            var row = first;
            while (row < end) : (row += G.step) {
                const from = G.F.load(shared.last, row);
                G.F.store(shared.out, row, from + G.F.splat(shared.factor) * (from - G.F.load(shared.before, row)));
            }
        }
    }.pass);
}

/// Whether some unknown of `x` stands half a volt from `last`, the published point before it, and that is over four times as far as `last` stands from the one `before` (`card.view.leap`,
/// `sharper`). Nothing foretold that: it is an edge, or another solution of the step's equations (docs/DECISIONS.md TW15). Allocates nothing. Asserts planes of one length.
pub fn leaps(width: exec.Width, x: []const f64, last: []const f64, before: []const f64) bool {
    assert(last.len == x.len and before.len == x.len);
    return switch (width.built()) {
        inline else => |w| {
            const W = comptime w.lanes();
            const wide_end = x.len / W * W;
            return leapsRows(Lanes(f64, W), x, last, before, 0, wide_end) or leapsRows(Lanes(f64, 1), x, last, before, wide_end, x.len);
        },
    };
}

// ---- private ----

/// `leaps` over the rows `first .. end`, `F.width` at a time.
fn leapsRows(comptime F: type, x: []const f64, last: []const f64, before: []const f64, first: usize, end: usize) bool {
    var any = F.none;
    var row = first;
    while (row < end) : (row += F.width) {
        const from = F.load(last, row);
        const way = @abs(F.load(x, row) - from);
        any = F.either(any, F.cmp(.gt, way, @max(F.splat(layout.leap), F.splat(layout.sharper) * @abs(from - F.load(before, row)))));
    }
    return F.any(any);
}

/// `advance` at width `W`, one at a time past the last full vector.
fn advanceAt(comptime W: usize, x: []const f64, step: []const f64, floors: []const f64, reltol: f64, out: []f64) Moved {
    const wide_end = x.len / W * W;
    const wide = advanceRows(Lanes(f64, W), x, step, floors, reltol, out, 0, wide_end);
    const rest = advanceRows(Lanes(f64, 1), x, step, floors, reltol, out, wide_end, x.len);
    return .{ .within = wide.within and rest.within, .near = wide.near and rest.near, .finite = wide.finite and rest.finite };
}

/// `advance` over the rows `first .. end`, `F.width` at a time.
fn advanceRows(comptime F: type, x: []const f64, step: []const f64, floors: []const f64, reltol: f64, out: []f64, first: usize, end: usize) Moved {
    var within = F.every;
    var near = F.every;
    var finite = F.every;
    var row = first;
    while (row < end) : (row += F.width) {
        const old = F.load(x, row);
        const new = old + F.load(step, row);
        const floor = F.load(floors, row);
        within = F.both(within, rowWithin(F, old, new, floor, reltol));
        near = F.both(near, rowWithin(F, old, new, F.splat(near_tolerances) * floor, near_tolerances * reltol));
        finite = F.both(finite, F.cmp(.eq, new - new, F.splat(0)));
        F.store(out, row, new);
    }
    return .{ .within = F.all(within), .near = F.all(near), .finite = F.all(finite) };
}

// ---- tests ----

const testing = std.testing;

test "a trajectory gives back a cubic between its points and a line past them" {
    // Oracle: closed forms. Through any four points of t^3 - 2 t the interpolant is that
    // cubic; past the last point the line through the last two, worked by hand.
    const Cubic = struct {
        fn at(t: f64) f64 {
            return t * t * t - 2 * t;
        }
    };
    const times = [_]f64{ 0, 0, 0.5, 0.75, 1.5, 2 };
    var values: [times.len][1]f64 = undefined;
    var trajectory: Trajectory = .{};
    for (times, &values) |time, *value| {
        value.* = .{Cubic.at(time)};
        // The repeated point at 0 is left out, and the first is dropped by the fifth.
        trajectory.append(time, value);
    }
    var out: [1]f64 = undefined;
    trajectory.through(1.1, &out);
    try testing.expectApproxEqRel(Cubic.at(1.1), out[0], 1e-14);
    trajectory.through(2.5, &out);
    // (1.5, 0.375) and (2, 4): slope 7.25.
    try testing.expectApproxEqRel(@as(f64, 4 + 0.5 * 7.25), out[0], 1e-14);
}

test advance {
    // Oracle: the row test by hand at reltol 1e-3 and a floor of 1e-6: a move of 1e-3 from 1
    // is within, 2e-2 only near, 1 neither; NaN is nothing. Every width gives width 1's.
    const x: [9]f64 = @splat(1);
    const floors: [9]f64 = @splat(1e-6);
    var out: [9]f64 = undefined;
    for ([_]exec.Width{ .w1, .w4, .w8 }) |width| for ([_]f64{ 1e-3, 2e-2, 1, std.math.nan(f64) }, [_]Moved{
        .{ .within = true, .near = true, .finite = true },
        .{ .within = false, .near = true, .finite = true },
        .{ .within = false, .near = false, .finite = true },
        .{ .within = false, .near = false, .finite = false },
    }) |move, want| for (0..9) |row| {
        var step: [9]f64 = @splat(0);
        step[row] = move;
        try testing.expectEqual(want, advance(width, &x, &step, &floors, 1e-3, &out));
        if (want.finite) try testing.expectEqual(1 + move, out[row]);
    };
}
