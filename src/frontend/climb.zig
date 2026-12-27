//! The numbers of a search, which knows no circuit: ranges and goals in; the points to try out, and with what is measured
//! there the next ones. A `Climb` asks for a point and one beside it along each range, so that a generation is one list of
//! runs side by side and gives the misses there with their slopes. It keeps a model of every miss, by its value, its slopes
//! and its bends, and its next point is where the model's score is least. The model knows which goals count only while they
//! are missed (`goal<v`), and its bends are why: two goals that pull against each other leave a narrow, curved valley, along
//! which a step on slopes alone goes a little way at a time (docs/DECISIONS.md NL42 has the numbers).
//! Cites: K. Levenberg, Quart. Appl. Math. 2 (1944), 164-168, and D. W. Marquardt, J. SIAM 11 (1963), 431-441 (the damped
//! least-squares step); M. J. D. Powell, "A new algorithm for unconstrained optimization" (1970), the symmetric form of
//! Broyden's update; M. Roberts, "The unreasonable effectiveness of quasirandom sequences" (2018), the spread; ESpice
//! `src/core/lm.zig`, a point that brings its slopes along.
//!
//! Contents:
//! - `pub const Range = struct`: where one parameter may go.
//!     - `pub fn within(range: Range, x: f64) f64`
//! - `pub const Aim = struct`: what is searched, and when it is good enough.
//!     - `pub fn scoreOf(aim: *const Aim, values: []const f64) f64`
//! - `pub const Stop = enum`: why a search ended.
//! - `pub const Climb = struct`: a way down from one start.
//!     - `pub fn init(arena: Allocator, aim: *const Aim, at: []const f64, values: []const f64) Allocator.Error!Climb`
//!     - `pub fn before(_: void, one: Climb, other: Climb) bool`
//!     - `pub fn ask(climb: *Climb, arena: Allocator, points: *std.ArrayList(f64)) Allocator.Error!void`
//!     - `pub fn told(climb: *Climb, values: []const f64) void`
//! - `pub fn spreadOver(arena: Allocator, ranges: []const Range) Allocator.Error![]const f64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Goal = @import("measure.zig").Goal;

/// Where one parameter may go. A range above zero is walked by shares of the value, `x e^by`, for sizes go by factors; one
/// with a zero in it by shares of its width.
pub const Range = struct {
    guess: f64,
    least: f64,
    most: f64,
    /// How far beside a point its slope is taken; 0 for a thousandth of its value.
    step: f64,
    /// What every value tried is a multiple of; 0 for none.
    grid: f64,

    /// `x` put onto the grid and into the range.
    pub fn within(range: Range, x: f64) f64 {
        const there = if (range.grid > 0) range.grid * @round(x / range.grid) else x;
        return std.math.clamp(there, range.least, range.most);
    }

    fn moved(range: Range, x: f64, by: f64) f64 {
        return range.within(if (range.least > 0) x * @exp(by) else x + by * (range.most - range.least));
    }

    /// What `moved` takes to come from `from` to `to`.
    fn between(range: Range, from: f64, to: f64) f64 {
        return if (range.least > 0) @log(to / from) else (to - from) / (range.most - range.least);
    }

    /// The point beside `x` its slope is taken with: above it, or below where the range ends.
    fn beside(range: Range, x: f64) f64 {
        const step = @max(range.step, range.grid);
        const above = if (step > 0) range.within(x + step) else range.moved(x, 1e-3);
        if (above != x) return above;
        return if (step > 0) range.within(x - step) else range.moved(x, -1e-3);
    }
};

/// What is searched: values in `ranges` whose results are nearest to `goals`. A way ends with a step shorter than `relin`,
/// or with one that takes less than `relout` off the score.
pub const Aim = struct {
    ranges: []const Range,
    goals: []const Goal,
    relin: f64,
    relout: f64,

    /// The sum of the squared misses of `values` that count; infinite where one of them is no number.
    pub fn scoreOf(aim: *const Aim, values: []const f64) f64 {
        var score: f64 = 0;
        for (aim.goals, values) |goal, value| {
            if (std.math.isNan(value)) return std.math.inf(f64);
            const miss = goal.miss(value);
            if (goal.counts(miss)) score += miss * miss;
        }
        return score;
    }
};

/// Why a search ended: every goal met; nothing left to gain; at an end of a range; `itropt`; a section whose ends do not
/// differ; or no point at which every result had a value.
pub const Stop = enum { met, settled, limit, itropt, no_change, nowhere };

/// A way down from one start. Tables of a result and a range go by the result first.
pub const Climb = struct {
    aim: *const Aim,
    /// The best point so far, what the results measure there, how far each misses, and the score that makes.
    at: []f64,
    values: []f64,
    misses: []f64,
    score: f64,
    /// How each miss changes with what `Range.moved` takes, and how that changes along each range.
    slopes: []f64,
    bends: []f64,
    /// The next point, the points beside it, and how far it is from `at` along each range and at the most.
    next: []f64,
    beside: []f64,
    by: []f64,
    length: f64 = std.math.inf(f64),
    damping: f64 = 1e-2,
    /// What `foretold` says of a point, and what `told` was told of the last one: its misses and their slopes.
    there: []f64,
    tilts: []f64,
    /// Room for `step`: its equations, their answer and a trial of it.
    normal: []f64,
    move: []f64,
    trial: []f64,
    stop: ?Stop,

    /// A way that begins at `at`, whose results measured `values`.
    pub fn init(arena: Allocator, aim: *const Aim, at: []const f64, values: []const f64) Allocator.Error!Climb {
        const n, const m = .{ aim.ranges.len, aim.goals.len };
        const score = aim.scoreOf(values);
        const bends = try arena.alloc(f64, m * n * n);
        // Until two points were tried nothing bends.
        @memset(bends, 0);
        return .{
            .aim = aim,
            .at = try arena.dupe(f64, at),
            .values = try arena.dupe(f64, values),
            .misses = try arena.alloc(f64, m),
            .score = score,
            .slopes = try arena.alloc(f64, m * n),
            .bends = bends,
            .next = try arena.dupe(f64, at),
            .beside = try arena.alloc(f64, n),
            .by = try arena.alloc(f64, n),
            .there = try arena.alloc(f64, m),
            .tilts = try arena.alloc(f64, m * n),
            .normal = try arena.alloc(f64, n * n),
            .move = try arena.alloc(f64, n),
            .trial = try arena.alloc(f64, n),
            .stop = if (score == std.math.inf(f64)) .nowhere else null,
        };
    }

    /// The better one first, for a sort.
    pub fn before(_: void, one: Climb, other: Climb) bool {
        return one.score < other.score;
    }

    /// Puts the next point behind `points`, and the one beside it along each range.
    pub fn ask(climb: *Climb, arena: Allocator, points: *std.ArrayList(f64)) Allocator.Error!void {
        try points.appendSlice(arena, climb.next);
        for (climb.aim.ranges, climb.next, climb.beside, 0..) |range, x, *beside, j| {
            beside.* = range.beside(x);
            try points.appendSlice(arena, climb.next);
            points.items[points.items.len - climb.next.len + j] = beside.*;
        }
    }

    /// Takes what the results measure at the points of `ask`, a point after the other, and has the next one or the end.
    pub fn told(climb: *Climb, values: []const f64) void {
        const aim = climb.aim;
        const n, const m = .{ aim.ranges.len, aim.goals.len };
        assert(values.len == (n + 1) * m);
        assert(climb.stop == null);
        const score = aim.scoreOf(values[0..m]);
        // The first point is the start, and only its slopes are new.
        const is_first = climb.length == std.math.inf(f64);
        const is_better = is_first or score < climb.score;
        if (score < std.math.inf(f64)) {
            for (aim.goals, 0..) |goal, i| {
                climb.there[i] = goal.miss(values[i]);
                for (climb.next, climb.beside, aim.ranges, 0..) |x, beside, range, j| {
                    const by = range.between(x, beside);
                    // Half way to the point beside it is where this is the slope; the bend known so far says how it is at `x`.
                    const slope = (goal.miss(values[(j + 1) * m + i]) - climb.there[i]) / by - climb.bends[(i * n + j) * n + j] * by / 2;
                    // Beside a point that is right one may measure nothing.
                    climb.tilts[i * n + j] = if (std.math.isFinite(slope)) slope else 0;
                }
            }
            if (!is_first) climb.bend();
        }
        if (is_better) {
            if (!is_first and !(score < climb.score * (1 - aim.relout))) climb.stop = .settled;
            climb.score = score;
            @memcpy(climb.at, climb.next);
            @memcpy(climb.values, values[0..m]);
            @memcpy(climb.misses, climb.there);
            @memcpy(climb.slopes, climb.tilts);
        }
        climb.damping *= if (is_better) 0.1 else 10;
        if (climb.length < aim.relin) climb.stop = .settled;
        if (climb.stop == null) climb.step();
        // Nothing moves it any more, on a grid or at its limits.
        if (climb.length == 0) climb.stop = .settled;
        if (climb.stop == null) return;
        if (climb.score < met) climb.stop = .met else for (aim.ranges, climb.at) |range, x| {
            if (x == range.least or x == range.most) climb.stop = .limit;
        }
    }

    // ---- private ----

    /// Changes the bends as little as makes them say how the slopes changed on the last move.
    fn bend(climb: *Climb) void {
        const n = climb.by.len;
        var length: f64 = 0;
        for (climb.by) |by| length += by * by;
        assert(length > 0);
        for (0..climb.misses.len) |i| {
            const bends = climb.bends[i * n * n ..][0 .. n * n];
            var along: f64 = 0;
            for (climb.move, climb.by, 0..) |*off, move, j| {
                off.* = climb.tilts[i * n + j] - climb.slopes[i * n + j];
                for (climb.by, bends[j * n ..][0..n]) |by, known| off.* -= known * by;
                along += off.* * move;
            }
            for (0..n) |j| for (0..n) |k| {
                bends[j * n + k] += (climb.move[j] * climb.by[k] + climb.by[j] * climb.move[k] - along / length * climb.by[j] * climb.by[k]) / length;
            };
        }
    }

    /// The score the model has at `by` from the best point, its misses and slopes there into `there` and `tilts`. The
    /// damping is a price on the way.
    fn foretold(climb: *Climb, by: []const f64) f64 {
        const n = by.len;
        var score: f64 = 0;
        for (climb.aim.goals, climb.misses, climb.there, 0..) |goal, miss, *there, i| {
            there.* = miss;
            for (by, climb.slopes[i * n ..][0..n], climb.tilts[i * n ..][0..n], 0..) |move, slope, *tilt, j| {
                var turn: f64 = 0;
                for (by, climb.bends[(i * n + j) * n ..][0..n]) |other, known| turn += known * other;
                there.* += move * (slope + turn / 2);
                tilt.* = slope + turn;
                score += climb.damping * slope * slope * move * move;
            }
            if (goal.counts(there.*)) score += there.* * there.*;
        }
        return score;
    }

    /// The next point: where the model's score is least within the ranges, by Newton's steps, each cut until it falls.
    fn step(climb: *Climb) void {
        const ranges = climb.aim.ranges;
        const n = ranges.len;
        const a, const by, const move = .{ climb.normal, climb.by, climb.move };
        @memset(by, 0);
        var score = climb.foretold(by);
        for (0..rounds_max) |_| {
            // With the bends the equations may have no least point; without them they always do.
            for ([_]f64{ 1, 0 }) |bent| {
                @memset(a, 0);
                @memset(move, 0);
                for (climb.aim.goals, climb.there, 0..) |goal, miss, i| for (0..n) |j| {
                    const price = climb.damping * climb.slopes[i * n + j] * climb.slopes[i * n + j];
                    a[j * n + j] += price;
                    move[j] -= price * by[j];
                    if (!goal.counts(miss)) continue;
                    move[j] -= climb.tilts[i * n + j] * miss;
                    for (0..n) |k| a[j * n + k] += climb.tilts[i * n + j] * climb.tilts[i * n + k] + bent * miss * climb.bends[(i * n + j) * n + k];
                };
                // What stands at an end of its range and is pulled further out stays.
                for (ranges, climb.at, by, move, climb.trial) |range, x, there, pull, *held| {
                    const is_held = (pull < 0 and there <= range.between(x, range.least)) or (pull > 0 and there >= range.between(x, range.most));
                    held.* = @floatFromInt(@intFromBool(is_held));
                }
                if (solve(a, move, climb.trial)) break;
            }
            var share: f64 = 1;
            const lower = while (share > 1e-6) : (share /= 2) {
                for (climb.trial, by, move, ranges, climb.at) |*trial, there, whole, range, x| trial.* = std.math.clamp(there + share * whole, range.between(x, range.least), range.between(x, range.most));
                const found = climb.foretold(climb.trial);
                if (found < score) break found;
            } else break;
            const is_last = !(lower < score * (1 - 1e-9));
            score = lower;
            @memcpy(by, climb.trial);
            if (is_last) break;
        }
        climb.length = 0;
        for (climb.next, climb.at, by, ranges) |*next, x, *move_there, range| {
            // An end is met to the last digit.
            next.* = if (move_there.* <= range.between(x, range.least)) range.least else if (move_there.* >= range.between(x, range.most)) range.most else range.moved(x, move_there.*);
            // On a grid it went another way than it was sent.
            move_there.* = range.between(x, next.*);
            climb.length = @max(climb.length, @abs(move_there.*));
        }
    }
};

/// The score under which nobody asks for more: every goal within a thousandth.
const met = 1e-6;

/// The most of Newton's steps on one model.
const rounds_max = 100;

/// Points spread over `ranges`, a value a range each: the guesses, and behind them eight a range, evenly in as many
/// dimensions. Along range `j` the share grows by the root of `x^(n+1) = x + 1` to the power `-j`, whole numbers left out.
pub fn spreadOver(arena: Allocator, ranges: []const Range) Allocator.Error![]const f64 {
    const n = ranges.len;
    const points = try arena.alloc(f64, (1 + 8 * n) * n);
    var root: f64 = 2;
    for (0..50) |_| root = std.math.pow(f64, 1 + root, 1 / @as(f64, @floatFromInt(n + 1)));
    for (points, 0..) |*point, at| {
        const range = ranges[at % n];
        const share = @mod(0.5 + @as(f64, @floatFromInt(at / n)) * std.math.pow(f64, root, -@as(f64, @floatFromInt(at % n + 1))), 1);
        point.* = if (at < n) range.guess else range.moved(range.least, share * range.between(range.least, range.most));
    }
    return points;
}

// ---- private ----

/// Solves the symmetric equations `a` of `right` into it, 0 for each row with a 1 in `held`; false where they are not positive.
fn solve(a: []f64, right: []f64, held: []const f64) bool {
    const n = right.len;
    for (0..n) |j| {
        // It stays, or nothing hangs on it.
        if (held[j] == 0 and a[j * n + j] != 0) continue;
        for (0..n) |k| a[j * n + k], a[k * n + j] = .{ 0, 0 };
        a[j * n + j], right[j] = .{ 1, 0 };
    }
    for (0..n) |j| {
        if (!(a[j * n + j] > 0)) return false;
        for (j + 1..n) |row| {
            const share = a[row * n + j] / a[j * n + j];
            for (j..n) |k| a[row * n + k] -= share * a[j * n + k];
            right[row] -= share * right[j];
        }
    }
    var j = n;
    while (j > 0) {
        j -= 1;
        for (j + 1..n) |k| right[j] -= a[j * n + k] * right[k];
        right[j] /= a[j * n + j];
    }
    return true;
}
