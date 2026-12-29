//! Whether a period that solves its equations is one that a circuit keeps:
//! the factors of `G + w C` and the `C` at the points of a period in; what a
//! small push grows by in a period, and the nodes that it moves, out, or
//! nothing where the period lasts. A push goes from point to point by the
//! trapezoid, `x = (G + w C)^-1 b` and `b' = (w + w') C x - b`, where `b` is
//! `w q + q'` of the point before. One round is a product with the period's
//! map, a solve a point and no evaluation, and Arnoldi finds the map's largest
//! value from a few of them. The trapezoid shrinks what shrinks and grows
//! what grows whatever its step is, where backward Euler loses all that grows
//! faster than a step. But it makes little of a rate far over a step's: a
//! latch let go for one half of a period and reset in the other would be
//! weighed wrongly. So the vector found goes round once more, its rate `s` is
//! read at every point, and what the trapezoid made of it there,
//! `ln |(w' + s) / (w - s)|`, gives way to what it is, `s h`.
//! The points are a chain and the products are too, so one worker does them;
//! the factors that they read are made by all.
//! Cites: Aprille and Trick, Proc. IEEE 60(1), 1972 (the period's map and its
//! values); Saad, Numerical Methods for Large Eigenvalue Problems, 2nd ed.,
//! 6.2 (Arnoldi and what a value lacks); docs/DECISIONS.md P25.
//!
//! Contents:
//! - `pub const Growing = struct`: a push that grows.
//! - `pub const Points = struct`: the period, point by point.
//! - `pub fn growing(gpa: Allocator, context: anytype, points: Points, autonomous: bool) Allocator.Error!?Growing`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const solver = @import("solver");
const laneIndex = core.lanes.laneIndex;
const take = core.take;
const sparse_lu = solver.linear.sparse_lu;
const dense_eigen = solver.linear.dense_eigen;
const sparse_eigen = solver.linear.sparse_eigen;
const inner = sparse_eigen.inner;

/// A push of a period that does not last.
pub const Growing = struct {
    /// What it grows by in a period, as a natural logarithm.
    growth: f64,
    /// The unknown that it moves most of all volts, and the one that goes the other way by at least half of that; `.none` where there is none.
    moved: [2]core.UnknownId,
    /// Whether it comes back turned over: what repeats is then two periods long.
    doubles: bool,
};

/// The points of a period of equal steps, the first of which may be another. Point `k`'s place is `k`, or
/// `last` where that is less: the matrices of a linear circuit are all one.
pub const Points = struct {
    count: u32,
    last: u32,
    /// The factors of `G + w C`: place `p`'s is lane `lane + p * lane_stride` of all, `block` of them in each but the last.
    numerics: []const sparse_lu.Numeric,
    block: u32,
    lane: u32 = 0,
    lane_stride: u32 = 1,
    /// `C`: entry `e` at place `p` is `capacitance[e * entry_stride + p * place_stride]`.
    capacitance: []const f64,
    entry_stride: usize,
    place_stride: usize,
    /// `w`, two over the step into a point, and that of the first.
    weight: f64,
    opening: f64,

    fn weightOf(points: Points, point: usize) f64 {
        return if (point % points.count == 0) points.opening else points.weight;
    }

    /// The factor that holds `place`, and its lane there.
    fn factorOf(points: Points, place: usize) struct { *const sparse_lu.Numeric, u32 } {
        const lane = points.lane + place * points.lane_stride;
        return .{ &points.numerics[lane / points.block], @intCast(lane % points.block) };
    }
};

/// A growth over this a period is told: under it a slow state's own value is no surer than the samples are.
const told = 1e-3;

/// A value of the map is looked at from here on. A state much faster than a step comes out of the trapezoid barely over one.
const looked = told / 4.0;

/// The most products from one start. Circuits of 2 to 450 unknowns took 1 to 7; one of 845, most of them wires far faster than a step, whose
/// values crowd under one, does not end in 24.
const products_max = 16;

/// The share of a value's distance from one that may be open of it: of one that lasts, for which `looked` serves where it is nearer, and of one that grows.
const open = 0.1;
const open_growing = 1e-5;

/// Two starts that find one value agree to this share of its distance from one. In a row of stages that hear nothing of the next, what
/// comes through looks for a while as if it grew, and Arnoldi, which sees some directions of the row, gives values that are none: from
/// another start, others. Of 3,000 such rows drawn at random one start accuses 1,912, two none (`research/hb-lasting/twice.py`).
const agreed = 1e-4;

const Complex = std.math.Complex(f64);

/// The largest value of the period's map from one start.
const Search = struct {
    walk: Walk,
    /// Orthonormal pushes, one behind the other.
    basis: []f64,
    /// The rows that a push has.
    room: usize,
    products: u32,

    /// The largest value where it is over one by `looked` and settled, its vector's parts in `pushes`; else null. Asserts a row with a push.
    fn largest(search: *Search, seed: u64, autonomous: bool, pushes: [2][]f64) ?Complex {
        const m = products_max;
        const n = search.walk.kept.len;
        assert(search.room > 0);
        var h: [(m + 1) * m]f64 = @splat(0);
        var vector: [m]Complex = undefined;
        var random: std.Random.DefaultPrng = .init(seed);
        for (search.basis[0..n], search.walk.kept) |*value, holds| {
            const drawn = random.random().floatNorm(f64);
            value.* = if (holds) drawn else 0;
        }
        scale(search.basis[0..n], 1 / @sqrt(inner(search.basis[0..n], search.basis[0..n])));
        for (1..@min(m, search.room) + 1) |size| {
            const next = search.basis[size * n ..][0..n];
            @memcpy(next, search.basis[(size - 1) * n ..][0..n]);
            search.walk.round(1, .{next}, {});
            search.products += 1;
            // Twice, which is enough (Saad 6.2).
            for (0..2) |_| for (0..size) |row| {
                const direction = search.basis[row * n ..][0..n];
                const share = inner(next, direction);
                h[row * m + size - 1] += share;
                for (next, direction) |*value, other| value.* -= share * other;
            };
            const left = @sqrt(inner(next, next));
            // A push that outgrows a number in one period is none that the period in time (DECISIONS P15) lets pass.
            if (!std.math.isFinite(left)) return null;
            h[size * m + size - 1] = left;
            // The subspace closes on itself: what it holds is exact.
            const closed = left <= 1e-12 * @sqrt(inner(h[0 .. m * size], h[0 .. m * size]));
            if (largestOf(h[0 .. m * size], size, autonomous)) |value| {
                sparse_eigen.vectorOf(&h, m, size, value, null, vector[0..size]);
                const lacks = if (closed) 0 else left * vector[size - 1].magnitude();
                const over = value.magnitude() - 1;
                if (over <= looked and size > 1 and lacks <= open * @max(@abs(over), looked)) return null;
                if (over > looked and lacks <= open_growing * over) {
                    for (pushes, 0..) |push, part| {
                        @memset(push, 0);
                        for (vector[0..size], 0..) |share, row| {
                            const weight = if (part == 0) share.re else share.im;
                            for (push, search.basis[row * n ..][0..n]) |*sum, other| sum.* += weight * other;
                        }
                    }
                    return value;
                }
            }
            if (closed) return null;
            scale(next, 1 / left);
        }
        return null;
    }
};

/// One round of a push through the period.
const Walk = struct {
    points: Points,
    pattern: core.pattern.Pattern,
    /// The rows whose `b` the next point hangs on.
    kept: []const bool,
    /// Right-hand sides as `solveLane` reads them, each lane beside the others, and the charges, a part each.
    sides: [2][]f64,
    charges: [2][]f64,

    /// `pushes`, the state `b` into the first point, real and imaginary part, become that into the first of the next period.
    /// `rates` reads every point, or is `{}`.
    fn round(walk: Walk, comptime parts: usize, pushes: [parts][]f64, rates: anytype) void {
        const points = walk.points;
        const pattern = walk.pattern;
        for (0..points.count) |point| {
            const place = @min(point, points.last);
            const numeric, const lane = points.factorOf(place);
            const lanes: usize = numeric.lane_count;
            const weight, const following = .{ points.weightOf(point), points.weightOf(point + 1) };
            const capacitance = points.capacitance[place * points.place_stride ..];
            for (pushes, walk.sides[0..parts], walk.charges[0..parts]) |push, side, charge| {
                for (push, 0..) |value, row| side[laneIndex(row, lane, lanes)] = value;
                sparse_lu.solveLane(.direct, numeric, lane, side[0 .. push.len * lanes]);
                @memset(charge, 0);
                for (0..pattern.unknownCount()) |column| {
                    const x = side[laneIndex(column, lane, lanes)];
                    for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |entry| {
                        charge[pattern.row_of[entry].index()] += capacitance[entry * points.entry_stride] * x;
                    }
                }
            }
            if (@TypeOf(rates) != void) rates.read(parts, walk, pushes, lane, lanes, weight, following);
            for (pushes, walk.charges[0..parts]) |push, charge| for (push, charge, walk.kept) |*value, q, holds| {
                const after = (weight + following) * q - value.*;
                value.* = if (holds) after else 0;
            };
        }
    }
};

/// What is read along the push that grows.
const Rates = struct {
    voltage: []const bool,
    correction: f64 = 0,
    flipped: bool = false,
    furthest: f64 = 0,
    moved: [2]core.UnknownId = .{ .none, .none },

    /// The rate of the push at a point, `q' / q` over all rows, each by the volts or amperes of its unknown, so that all are energies: of one state
    /// it is the state's own, whatever the weights. And whether it has gone further here than at any point before.
    fn read(rates: *Rates, comptime parts: usize, walk: Walk, pushes: [parts][]f64, lane: u32, lanes: usize, weight: f64, following: f64) void {
        var moving: f64 = 0;
        var held: f64 = 0;
        for (walk.kept, 0..) |holds, row| if (holds) {
            var x: f64 = 0;
            var q: f64 = 0;
            var product: f64 = 0;
            for (pushes, walk.sides[0..parts], walk.charges[0..parts]) |push, side, charge| {
                x += side[laneIndex(row, lane, lanes)] * side[laneIndex(row, lane, lanes)];
                q += charge[row] * charge[row];
                product += charge[row] * (weight * charge[row] - push[row]);
            }
            if (q == 0) continue;
            moving += @sqrt(x / q) * product;
            held += @sqrt(x * q);
        };
        if (held > 0) {
            const rate = moving / held;
            const made = (following + rate) / (weight - rate);
            rates.correction += rate * 2 / walk.points.weight - @log(@abs(made) * weight / following);
            rates.flipped = rates.flipped != (made < 0);
        }
        var peak: f64 = 0;
        var most: [2]core.UnknownId = .{ .none, .none };
        const real = walk.sides[0];
        for (rates.voltage, 0..) |volts, unknown| if (volts and @abs(real[laneIndex(unknown, lane, lanes)]) > @abs(peak)) {
            peak = real[laneIndex(unknown, lane, lanes)];
            most[0] = .from(@intCast(unknown));
        };
        if (@abs(peak) <= rates.furthest) return;
        rates.furthest = @abs(peak);
        var against = @abs(peak) / 2;
        for (rates.voltage, 0..) |volts, unknown| {
            const other = -real[laneIndex(unknown, lane, lanes)] * std.math.sign(peak);
            if (volts and other >= against) {
                against = other;
                most[1] = .from(@intCast(unknown));
            }
        }
        rates.moved = most;
    }
};

/// The push that grows most in a period of `points`, or null where none is seen to grow: also where the matrices have no factor,
/// or `products_max` products do not decide. An `autonomous` circuit's own phase, the value nearest one, is not looked at.
/// `context` names the system and the site. Allocates scratch from `gpa` and frees it. Errors: `OutOfMemory`. Asserts a point.
pub fn growing(gpa: Allocator, context: anytype, points: Points, autonomous: bool) Allocator.Error!?Growing {
    assert(points.count >= 1 and points.last < points.count);
    assert(points.weight > 0 and points.opening > 0);
    const site = context.site;
    const looking = probe.begin(site.io, site.ledger);
    var search: Search = undefined;
    defer probe.end(looking, site.io, site.ledger, site.worker, site.query, .solve, @as(u64, search.products) * points.count);
    search.products = 0;
    for (0..points.last + 1) |place| {
        const numeric, const lane = points.factorOf(place);
        if (numeric.singular[lane]) return null;
    }

    const n: usize = context.system.unknown_count;
    const lanes: usize = points.block;
    const m = products_max;
    const memory = try gpa.alloc(f64, (m + 1) * n + 2 * n * lanes + 4 * n);
    defer gpa.free(memory);
    var rest = memory;
    const kept = try gpa.alloc(bool, n);
    defer gpa.free(kept);
    search.room = keep(context.system, kept);
    if (search.room == 0) return null;
    search.basis = take(&rest, (m + 1) * n);
    search.walk = .{ .points = points, .pattern = context.system.capacitance.pattern, .kept = kept, .sides = .{ take(&rest, n * lanes), take(&rest, n * lanes) }, .charges = .{ take(&rest, n), take(&rest, n) } };
    const pushes: [2][]f64 = .{ take(&rest, n), take(&rest, n) };
    assert(rest.len == 0);

    // The same starts for every circuit, and uneven: the sides of a latch part, and an even push would never tell.
    const once = search.largest(0x1a57, autonomous, pushes) orelse return null;
    const value = search.largest(0x1a58, autonomous, pushes) orelse return null;
    if (once.sub(value).magnitude() > agreed * (value.magnitude() - 1)) return null;

    var rates: Rates = .{ .voltage = context.system.voltage };
    if (value.im == 0) search.walk.round(1, .{pushes[0]}, &rates) else search.walk.round(2, pushes, &rates);
    const growth = @log(value.magnitude()) + rates.correction;
    if (!(growth > told)) return null;
    // Turned over by the circuit, and not by a trapezoid whose step is long for it.
    const turned = value.re < 0 and value.im == 0;
    return .{ .growth = growth, .moved = rates.moved, .doubles = turned != rates.flipped };
}

// ---- private ----

/// Marks the rows whose state goes from point to point, and counts them: those with a charge, but for one that says a single unknown which has no
/// charge and stands in no other row, as the current of a grounded source: what is pushed there comes back turned over for ever and moves nothing else.
fn keep(system: anytype, kept: []bool) usize {
    @memset(kept, false);
    for (system.capacitance.pattern.row_of) |row| kept[row.index()] = true;
    const pattern, const charges = .{ system.conductance.pattern, system.capacitance.pattern };
    for (0..pattern.unknownCount()) |column| {
        const first = pattern.column_starts[column];
        const stands = pattern.column_starts[column + 1] - first;
        if (stands == 1 and charges.column_starts[column + 1] == charges.column_starts[column]) kept[pattern.row_of[first].index()] = false;
    }
    return std.mem.countScalar(bool, kept, true);
}

/// The value of largest size of the leading `size` rows of `h`, the upper one of a pair; of an `autonomous` circuit without the one nearest one. Null for none.
fn largestOf(h: []const f64, size: usize, autonomous: bool) ?Complex {
    const m = products_max;
    var small: [m * m]f64 = undefined;
    var real: [m]f64 = undefined;
    var imaginary: [m]f64 = undefined;
    for (0..size) |row| @memcpy(small[row * size ..][0..size], h[row * m ..][0..size]);
    dense_eigen.ofHessenberg(small[0 .. size * size], size, real[0..size], imaginary[0..size]) catch return null;
    var phase = size;
    var nearest = std.math.inf(f64);
    if (autonomous) for (real[0..size], imaginary[0..size], 0..) |re, im, at| {
        const away = std.math.hypot(re - 1, im);
        if (away < nearest) {
            nearest = away;
            phase = at;
        }
    };
    var most: ?Complex = null;
    for (real[0..size], imaginary[0..size], 0..) |re, im, at| {
        if (at == phase or im < 0) continue;
        const value: Complex = .init(re, im);
        if (most == null or value.magnitude() > most.?.magnitude()) most = value;
    }
    return most;
}

fn scale(values: []f64, by: f64) void {
    for (values) |*value| value.* *= by;
}
