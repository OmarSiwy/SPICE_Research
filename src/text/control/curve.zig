//! An answer that goes by one normal number t: the answers of some circuits and the t of each, in; the mean and the sigma that the answer has over
//! all t, how far that sigma may be off, and where more circuits would say most, out. Where the answer bends little it is a cubic in t, whose
//! variance is a sum of squares, and what scatters about it; where it jumps, the line from circuit to circuit; and where t does not order the answers,
//! each circuit counts by the part of the spread that it stands for.
//! Cites: M. H. Quenouille, "Approximate tests of correlation in time-series", J. R. Statist. Soc. B 11 (1949), 68-84 (the error by leaving one out).
//!
//! Contents:
//! - `pub const first`: where the first circuits stand.
//! - `pub const clear`: how much disorder a curve may have.
//! - `pub const Reading = struct`: what the circuits say.
//!     - `pub fn at(reading: *const Reading, t: f64) f64`
//! - `pub const Points = struct`: the circuits, in the order of t.
//!     - `pub fn of(arena: Allocator, t: []const f64, y: []const f64) Allocator.Error!Points`
//!     - `pub fn read(points: *const Points, arena: Allocator, told: f64, is_placed: bool) Allocator.Error!Reading`
//!     - `pub fn disorder(points: *const Points, arena: Allocator, weighs: bool) Allocator.Error!f64`
//!     - `pub fn next(points: *const Points, arena: Allocator, reading: *const Reading, chance: []const f64, into: []f64) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const below = @import("reader").dice.below;

/// The middle of the spread and both of its ends.
pub const first = [8]f64{ -3, -1.8, -1, -0.35, 0.35, 1, 1.8, 3 };

/// The part of the answers' squares that a rising or falling curve in t may leave, where t orders them.
pub const clear = 0.06;

/// What the answer comes to over all t.
pub const Reading = struct {
    mean: f64,
    sigma: f64,
    /// Of sigma, as a part of it.
    off: f64,
    /// By Hermite's polynomials, 1, t, t^2 - 1 and t^3 - 3 t; null where the line from point to point is taken.
    cubic: ?[4]f64,
    /// Per gap between two circuits, and before the first and behind the last, how unsure the answer is there.
    cost: []const f64,
    points: Points,

    /// The answer at `t`; of the line from point to point the last one's beyond its ends.
    pub fn at(reading: *const Reading, t: f64) f64 {
        if (reading.cubic) |a| return a[0] + a[1] * t + a[2] * (t * t - 1) + a[3] * (t * t - 3) * t;
        const points = &reading.points;
        if (t <= points.t[0]) return points.y[0];
        for (points.t[1..], points.y[1..], points.t[0 .. points.t.len - 1], points.y[0 .. points.t.len - 1]) |t1, y1, t0, y0| {
            if (t <= t1) return y0 + (y1 - y0) * (t - t0) / (t1 - t0);
        }
        return points.y[points.y.len - 1];
    }
};

/// Circuits by rising t, no two at one, and their answers.
pub const Points = struct {
    t: []f64,
    y: []f64,

    /// The circuits whose answer is a number, in order. In `arena`.
    pub fn of(arena: Allocator, t: []const f64, y: []const f64) Allocator.Error!Points {
        assert(t.len == y.len);
        const order = try arena.alloc(u32, t.len);
        var count: usize = 0;
        for (y, 0..) |value, k| if (std.math.isFinite(value)) {
            order[count] = @intCast(k);
            count += 1;
        };
        std.mem.sort(u32, order[0..count], t, struct {
            fn before(at: []const f64, a: u32, b: u32) bool {
                return if (at[a] != at[b]) at[a] < at[b] else a < b;
            }
        }.before);
        const points: Points = .{ .t = try arena.alloc(f64, count), .y = try arena.alloc(f64, count) };
        for (points.t, points.y, order[0..count]) |*at, *value, k| at.*, value.* = .{ t[k], y[k] };
        return points;
    }

    /// Mean and sigma. `told`: the slope that the moves foretold, zero where nothing holds by it: where the circuits do not contradict it by more than
    /// their scatter it is kept. `is_placed`: the circuits were put where they are for this answer; those that serve many are read by the cubic alone.
    pub fn read(points: *const Points, arena: Allocator, told: f64, is_placed: bool) Allocator.Error!Reading {
        const n = points.t.len;
        assert(n >= 6);
        var best: ?Reading = null;
        const fewer: Points = .{ .t = try arena.alloc(f64, n - 1), .y = try arena.alloc(f64, n - 1) };
        const is_ordered = try points.disorder(arena, true) <= clear;
        for (if (!is_placed) &[_]Way{.cubic} else if (is_ordered) &[_]Way{ .cubic, .line } else &[_]Way{.parts}) |way| {
            const whole = points.by(way, told);
            // One circuit left out after the other.
            var mean: f64 = 0;
            var squares: f64 = 0;
            for (0..n) |k| {
                for (0..n - 1) |into| {
                    const from = into + @intFromBool(into >= k);
                    fewer.t[into], fewer.y[into] = .{ points.t[from], points.y[from] };
                }
                const sigma = fewer.by(way, told).sigma;
                const step = sigma - mean;
                mean += step / @as(f64, @floatFromInt(k + 1));
                squares += step * (sigma - mean);
            }
            const count: f64 = @floatFromInt(n);
            const off = @sqrt((count - 1) / count * squares) / whole.sigma;
            if (best == null or off < best.?.off) best = .{ .mean = whole.mean, .sigma = whole.sigma, .off = off, .cubic = whole.cubic, .cost = &.{}, .points = points.* };
            if (way == .cubic and whole.left < left_max) break;
        }
        const cost = try arena.alloc(f64, n + 1);
        var largest: f64 = 0;
        for (cost, 0..) |*each, k| {
            const lo = if (k == 0) 0 else below(points.t[k - 1]);
            const hi = if (k == n) 1 else below(points.t[k]);
            var least = std.math.inf(f64);
            var most = -std.math.inf(f64);
            // Where what lies across t blurs a jump, its neighbours count.
            for (points.y[k -| 2..@min(n, k + 2)]) |y| {
                const square = (y - best.?.mean) * (y - best.?.mean);
                least, most = .{ @min(least, square), @max(most, square) };
            }
            each.* = (hi - lo) * (most - least);
            largest = @max(largest, each.*);
        }
        // A jump stands anywhere in the widest gap that has one.
        if (is_ordered and best.?.cubic == null) best.?.off = std.math.hypot(best.?.off, largest / @sqrt(12.0) / (2 * best.?.sigma * best.?.sigma));
        best.?.cost = cost;
        return best.?;
    }

    /// What is left of the answers' squares about their mean when the best rising or falling curve is taken out, as a part: 0 where t alone orders them.
    /// `weighs`: each counts by the part of the spread it stands for.
    pub fn disorder(points: *const Points, arena: Allocator, weighs: bool) Allocator.Error!f64 {
        const n = points.t.len;
        const weights = try arena.alloc(f64, n);
        for (weights, 0..) |*weight, k| weight.* = if (weighs) points.share(k) else 1;
        const Block = struct { value: f64, weight: f64, count: usize };
        const blocks = try arena.alloc(Block, n);
        var left = std.math.inf(f64);
        for ([_]f64{ 1, -1 }) |sign| {
            var count: usize = 0;
            for (points.y, weights) |y, weight| {
                blocks[count] = .{ .value = sign * y, .weight = weight, .count = 1 };
                count += 1;
                while (count > 1 and blocks[count - 2].value >= blocks[count - 1].value) {
                    const a, const b = .{ blocks[count - 2], blocks[count - 1] };
                    blocks[count - 2] = .{ .value = (a.value * a.weight + b.value * b.weight) / (a.weight + b.weight), .weight = a.weight + b.weight, .count = a.count + b.count };
                    count -= 1;
                }
            }
            var sum: f64 = 0;
            var k: usize = 0;
            for (blocks[0..count]) |block| for (0..block.count) |_| {
                sum += weights[k] * (sign * points.y[k] - block.value) * (sign * points.y[k] - block.value);
                k += 1;
            };
            left = @min(left, sum);
        }
        var mean: f64 = 0;
        var total: f64 = 0;
        for (points.y, weights) |y, weight| {
            total += weight;
            mean += weight / total * (y - mean);
        }
        var all: f64 = 0;
        for (points.y, weights) |y, weight| all += weight * (y - mean) * (y - mean);
        return left / @max(all, 1e-300);
    }

    /// Where the next circuits go: the gap that is least sure is cut in two, as often as `into` is long. Where t alone does not order the answers a jump is
    /// chance, and to look closer at chance would take its weight away: there it is the gap with the most of the spread. `chance`: a number from 0 to 1 each.
    pub fn next(points: *const Points, arena: Allocator, reading: *const Reading, chance: []const f64, into: []f64) Allocator.Error!void {
        const n = points.t.len;
        const is_clear = try points.disorder(arena, true) < clear;
        const Gap = struct { worth: f64, lo: f64, hi: f64 };
        var gaps: std.ArrayList(Gap) = .empty;
        for (0..n + 1) |k| {
            const lo = if (k == 0) 0 else below(points.t[k - 1]);
            const hi = if (k == n) 1 else below(points.t[k]);
            try gaps.append(arena, .{ .worth = if (is_clear) reading.cost[k] else hi - lo, .lo = lo, .hi = hi });
        }
        for (into, chance) |*t, random| {
            var most: usize = 0;
            for (gaps.items, 0..) |gap, k| if (gap.worth > gaps.items[most].worth) {
                most = k;
            };
            const gap = gaps.orderedRemove(most);
            const p = gap.lo + (gap.hi - gap.lo) * (0.5 + 0.3 * (random - 0.5));
            t.* = placeOf(std.math.clamp(p, 1e-9, 1 - 1e-9));
            const worth = gap.worth / @as(f64, if (is_clear) 2.8 else 2);
            try gaps.appendSlice(arena, &.{ .{ .worth = worth, .lo = gap.lo, .hi = p }, .{ .worth = worth, .lo = p, .hi = gap.hi } });
        }
    }

    // ---- private ----

    /// How the circuits are read: see the head of this file.
    const Way = enum { cubic, line, parts };

    /// What `by` came to; `left`: the part of the variance that scatters about the cubic.
    const Spread = struct { mean: f64, sigma: f64, cubic: ?[4]f64 = null, left: f64 = 0 };

    /// The part of the spread that the circuit in row `k` stands for: up to half the way to its neighbours.
    fn share(points: *const Points, k: usize) f64 {
        const n = points.t.len;
        const lo = if (k == 0) 0 else below((points.t[k - 1] + points.t[k]) / 2);
        const hi = if (k + 1 == n) 1 else below((points.t[k] + points.t[k + 1]) / 2);
        return hi - lo;
    }

    fn by(points: *const Points, way: Way, told: f64) Spread {
        switch (way) {
            .cubic => return points.byCubic(told),
            .line => {
                const mean = points.integral(0, false);
                return .{ .mean = mean, .sigma = @sqrt(@max(points.integral(mean, true), 1e-300)) };
            },
            .parts => {
                var mean: f64 = 0;
                for (points.y, 0..) |y, k| mean += points.share(k) * y;
                var squares: f64 = 0;
                for (points.y, 0..) |y, k| squares += points.share(k) * (y - mean) * (y - mean);
                // Not over one less than there are: circuits spread over t know the mean far better than as many drawn at random.
                return .{ .mean = mean, .sigma = @sqrt(@max(squares, 1e-300)) };
            },
        }
    }

    /// The line through the answers, or through their squares about `mean`, integrated with a normal's weight; level beyond its ends.
    fn integral(points: *const Points, mean: f64, squared: bool) f64 {
        const n = points.t.len;
        var sum: f64 = 0;
        var before: [4]f64 = undefined;
        for (points.t, points.y, 0..) |t, y, k| {
            const value = if (squared) (y - mean) * (y - mean) else y;
            const here = [4]f64{ t, value, below(t), density(t) };
            if (k == 0) sum += value * here[2] else {
                const slope = if (t > before[0]) (value - before[1]) / (t - before[0]) else 0;
                const part = here[2] - before[2];
                sum += before[1] * part + slope * (before[3] - here[3] - before[0] * part);
            }
            if (k + 1 == n) sum += value * (1 - here[2]);
            before = here;
        }
        return sum;
    }

    /// Least squares over Hermite's polynomials. Each coefficient is drawn back to what was foretold, `told` and no bend, by its own error.
    fn byCubic(points: *const Points, told: f64) Spread {
        const n: f64 = @floatFromInt(points.t.len);
        var system: [4][8]f64 = @splat(@splat(0));
        var right: [4]f64 = @splat(0);
        for (points.t, points.y) |t, y| {
            const row = hermite(t);
            for (&system, &right, row) |*line, *sum, h| {
                for (line[0..4], row) |*entry, other| entry.* += h * other;
                sum.* += h * (y - told * t);
            }
        }
        for (&system, 0..) |*line, k| line[4 + k] = 1;
        invert(&system);
        var a: [4]f64 = @splat(0);
        for (&a, &system) |*value, *line| for (line[4..], right) |entry, sum| {
            value.* += entry * sum;
        };
        var left: f64 = 0;
        for (points.t, points.y, 0..) |t, y, k| {
            var r = y - told * t;
            for (a, hermite(t)) |value, h| r -= value * h;
            left += points.share(k) * r * r;
        }
        left *= n / (n - 4);
        for (a[1..], 1..) |*value, k| value.* *= @max(0, 1 - left * system[k][4 + k] / @max(value.* * value.*, 1e-300));
        a[1] += told;
        const variance = a[1] * a[1] + 2 * a[2] * a[2] + 6 * a[3] * a[3] + left;
        return .{ .mean = a[0], .sigma = @sqrt(@max(variance, 1e-300)), .cubic = a, .left = left / @max(variance, 1e-300) };
    }
};

/// The cubic is taken where it leaves less than this part of the variance.
const left_max = 0.01;

// ---- private ----

fn hermite(t: f64) [4]f64 {
    return .{ 1, t, t * t - 1, (t * t - 3) * t };
}

fn density(t: f64) f64 {
    return @exp(-t * t / 2) / @sqrt(2 * std.math.pi);
}

/// Turns the left half of `system`, symmetric and above zero, into ones, and the right, which was ones, into its inverse.
fn invert(system: *[4][8]f64) void {
    for (0..4) |k| {
        const pivot = system[k][k];
        assert(pivot > 0);
        for (&system[k]) |*entry| entry.* /= pivot;
        for (system, 0..) |*line, row| if (row != k) {
            const factor = line[k];
            for (line, system[k]) |*entry, above| entry.* -= factor * above;
        };
    }
}

/// The t under which the part `p` of a normal spread lies, by halving: 60 halves of 16 are less than its rounding.
fn placeOf(p: f64) f64 {
    var lo: f64 = -8;
    var hi: f64 = 8;
    for (0..60) |_| {
        const middle = (lo + hi) / 2;
        if (below(middle) < p) lo = middle else hi = middle;
    }
    return (lo + hi) / 2;
}

// ---- tests ----

const testing = std.testing;

fn readOf(arena: Allocator, comptime f: fn (t: f64) f64, more: usize, told: f64) !Reading {
    var t: std.ArrayList(f64) = .empty;
    var y: std.ArrayList(f64) = .empty;
    try t.appendSlice(arena, &first);
    for (&first) |at| try y.append(arena, f(at));
    var random: std.Random.DefaultPrng = .init(1);
    for (0..more) |_| {
        const points: Points = try .of(arena, t.items, y.items);
        const reading = try points.read(arena, told, true);
        var chance: [8]f64 = undefined;
        for (&chance) |*one| one.* = random.random().float(f64);
        var places: [8]f64 = undefined;
        try points.next(arena, &reading, &chance, &places);
        for (places) |at| {
            try t.append(arena, at);
            try y.append(arena, f(at));
        }
    }
    const points: Points = try .of(arena, t.items, y.items);
    return points.read(arena, told, true);
}

test "a line, a cubic and a step have the mean and the sigma that are known" {
    // Oracle: closed forms. Of a line in a normal number the sigma is its slope; of 1 + 2 t + 0.3 t^2 - 0.1 t^3 mean 1.3 and variance
    // 4 - 1.2 + 15 * 0.01 + 0.18 (the moments 1, 3, 15 of a normal number); a step at t = 0.5 is a coin of Phi(0.5).
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const line = try readOf(arena.allocator(), struct {
        fn f(t: f64) f64 {
            return 3 - 2 * t;
        }
    }.f, 0, -2);
    try testing.expectApproxEqRel(2, line.sigma, 1e-12);
    try testing.expectApproxEqRel(3, line.mean, 1e-12);
    try testing.expectApproxEqRel(-3, line.at(3), 1e-12);
    const bent = try readOf(arena.allocator(), struct {
        fn f(t: f64) f64 {
            return 1 + 2 * t + 0.3 * t * t - 0.1 * t * t * t;
        }
    }.f, 0, 2);
    try testing.expectApproxEqRel(1.3, bent.mean, 1e-12);
    try testing.expectApproxEqRel(@sqrt(4 - 1.2 + 0.15 + 0.18), bent.sigma, 1e-12);
    const step = try readOf(arena.allocator(), struct {
        fn f(t: f64) f64 {
            return if (t < 0.5) 0 else 1;
        }
    }.f, 2, 0);
    const p = 0.691462461274013;
    try testing.expect(step.cubic == null);
    try testing.expectApproxEqRel(@sqrt(p * (1 - p)), step.sigma, 0.01);
    try testing.expect(@abs(step.sigma / @sqrt(p * (1 - p)) - 1) < 2 * step.off);
}

test "a coin that t loads and does not decide has its own sigma" {
    // Oracle: by hand. One of two values, 1 with the part Phi(2 t) of the circuits at t: over all t as often as not, so the sigma is a half.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var random: std.Random.DefaultPrng = .init(5);
    var t: [256]f64 = undefined;
    var y: [256]f64 = undefined;
    for (&t, &y, 0..) |*at, *value, k| {
        at.* = placeOf((@as(f64, @floatFromInt(k)) + 0.5) / 256);
        value.* = @floatFromInt(@intFromBool(random.random().float(f64) < below(2 * at.*)));
    }
    const points: Points = try .of(arena.allocator(), &t, &y);
    const reading = try points.read(arena.allocator(), 0, true);
    try testing.expectApproxEqRel(0.5, reading.sigma, 0.01);
    try testing.expectApproxEqAbs(0.5, reading.mean, 0.05);
    try testing.expectEqual(0, reading.at(-3));
    try testing.expectEqual(1, reading.at(3));
}
