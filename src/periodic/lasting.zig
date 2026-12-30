//! Whether a period that solves its equations is one that a circuit keeps: `G` and `C` along it in; what a small push grows by in a period and the nodes
//! that it moves, or nothing, out. A push goes by the trapezoid from point to point, `x = (G + w C)^-1 b` and `b' = (w + w') C x - b`, where `b` is
//! `w q + q'` of the point before. A round is a product with the period's map, and Arnoldi finds the map's largest value from a few. The trapezoid
//! shrinks what shrinks and grows what grows whatever its step is, so seventeen points of the period serve a large circuit. But it makes little of a rate far over a
//! step's. So the push found goes round once more, its rate `s` is read at every point, and `ln |(w' + s) / (w - s)|` gives way to `s h`.
//! Nothing is sent through a circuit that leaves a push no way back (`oneway.zig`). A folded one moves its equal parts alike: how they part from each other is
//! asked beside it, with what they share at rest (`core.quotient.nest`).
//! Cites: Aprille and Trick, Proc. IEEE 60(1), 1972 (the period's map); Saad, Numerical Methods for Large Eigenvalue Problems, 2nd ed., 6.2; docs/DECISIONS.md P25.
//!
//! Contents:
//! - `pub const Plane = struct`: a value an entry and sample.
//! - `pub const Period = struct`: the circuit along a period.
//! - `pub fn growing(gpa: Allocator, context: anytype, period: Period, place: ?[]f64, autonomous: bool) Allocator.Error!registry.analysis.Push`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const linear = @import("solver").linear;
const registry = @import("registry");
const oneway = @import("oneway.zig");
const laneIndex = core.lanes.laneIndex;
const take = core.take;

/// Entry `e` of a matrix at sample `s` is `values[e * entry_stride + s * sample_stride]`.
pub const Plane = struct { values: []const f64, entry_stride: usize, sample_stride: usize };

/// A period of `steps` equal steps, `per_second` of them a second, and the circuit at `samples` of its points in a row: `G + held C` and `C`. A push goes through
/// `points` of them at the most, or `points_min`: as many as cost a twenty-fifth of what the period cost to find, which is all where it was hard to find.
pub const Period = struct { samples: usize, points: usize, steps: usize, per_second: f64, conductance: Plane, held: f64 = 0, capacitance: Plane };

const Complex = std.math.Complex(f64);

/// A growth over this a period is told, and a value of the map over one by this is looked at: a state far faster than a step comes barely over one.
const told = 1e-3;
const looked = 2e-6;

/// The fewest points that a push goes through where there are as many samples.
const points_min = 17;

/// The most products from one start: circuits of 2 to 450 unknowns took 1 to 8.
const products_max = 16;

/// A period lasts once a value over one would have been seen, of which the start held this share of what it holds of a state on the average.
/// To end where the largest value was settled to a tenth let 217 of 6,000 maps pass whose growing state it hid; this lets 2 (`research/hb-lasting/early.py`).
const hidden = 1e-4;

/// The share of its distance from one that may be open of a value that grows, and the share to which two starts have to agree on it: in a row of stages that
/// hear nothing of the next Arnoldi gives values that are none, from another start others. One start accuses 1,912 of 3,000 such rows, two none of 9,000.
const open = 1e-6;
const agreed = 1e-3;

/// What stiffens a node that rests, over the largest entry of the matrices.
const stiff = 1e6;

/// A push on its way: the points and their factors, and where it is held.
const Walk = struct {
    period: Period,
    stride: usize,
    pattern: core.pattern.Pattern,
    numeric: *const linear.sparse_lu.Numeric,
    /// The rows whose `b` the next point hangs on.
    kept: []bool,
    /// Per point the solutions, as `solveLane` reads its right-hand sides, and a point's charges; a real part and an imaginary one.
    sides: [2][]f64,
    charges: [2][]f64,
    /// What the rates add to the logarithm of a round, and whether the trapezoid turned the push over an odd number of times.
    correction: f64 = 0,
    flipped: bool = false,

    /// `w` into point `point`; the first step takes up what the stride leaves of the period.
    fn weightOf(walk: Walk, point: usize) f64 {
        const count: usize = walk.numeric.lane_count;
        const steps = if (point % count == 0) walk.period.steps - (count - 1) * walk.stride else walk.stride;
        return 2 * walk.period.per_second / @as(f64, @floatFromInt(steps));
    }

    /// One period: the state `b` into the first point, by its `parts`, becomes that into the first of the next. With `reads` the rates are read.
    fn round(walk: *Walk, pushes: []const []f64, reads: bool) void {
        const count: usize = walk.numeric.lane_count;
        const plane = walk.period.capacitance;
        for (0..count) |point| {
            const weight, const following = .{ walk.weightOf(point), walk.weightOf(point + 1) };
            const farads = plane.values[point * walk.stride * plane.sample_stride ..];
            for (pushes, walk.sides[0..pushes.len], walk.charges[0..pushes.len]) |push, side, charge| {
                for (push, 0..) |value, row| side[laneIndex(row, point, count)] = value;
                linear.sparse_lu.solveLane(.direct, walk.numeric, @intCast(point), side);
                @memset(charge, 0);
                for (0..push.len) |column| {
                    const x = side[laneIndex(column, point, count)];
                    for (walk.pattern.column_starts[column]..walk.pattern.column_starts[column + 1]) |entry| charge[walk.pattern.row_of[entry].index()] += farads[entry * plane.entry_stride] * x;
                }
            }
            if (reads) walk.read(pushes, point, weight, following);
            for (pushes, walk.charges[0..pushes.len]) |push, charge| for (push, charge, walk.kept) |*value, q, holds| {
                value.* = if (holds) (weight + following) * q - value.* else 0;
            };
        }
    }

    /// The rate at a point, `q' / q` over all rows, each by the volts or amperes of its unknown, so that all are energies: of one state it is the state's
    /// own, whatever the weights. That of a push with an imaginary part has one too, which it turns by, as a tank's.
    fn read(walk: *Walk, pushes: []const []f64, point: usize, weight: f64, following: f64) void {
        var held: f64, var moving: f64, var turning: f64 = .{ 0, 0, 0 };
        for (walk.kept, 0..) |holds, row| if (holds) {
            var x: f64, var q: f64, var product: f64 = .{ 0, 0, 0 };
            for (pushes, walk.sides[0..pushes.len], walk.charges[0..pushes.len]) |push, side, charge| {
                const own = side[laneIndex(row, point, walk.numeric.lane_count)];
                x += own * own;
                q += charge[row] * charge[row];
                product += charge[row] * (weight * charge[row] - push[row]);
            }
            if (q == 0) continue;
            held += @sqrt(x * q);
            moving += @sqrt(x / q) * product;
            if (pushes.len == 2) turning += @sqrt(x / q) * (walk.charges[1][row] * pushes[0][row] - walk.charges[0][row] * pushes[1][row]);
        };
        if (held == 0) return;
        const rate = moving / held;
        const above, const below, const around = .{ following + rate, weight - rate, turning / held };
        walk.correction += rate * (1 / weight + 1 / following) - @log(std.math.hypot(above, around) / std.math.hypot(below, around)) - @log(weight / following);
        walk.flipped = walk.flipped != (above * below < 0);
    }

    /// The largest value of the map from the start that `seed` draws, where it is over one and settled, and its vector's parts in `pushes`; else null.
    /// An `autonomous` circuit's value nearest one is its phase and is left out. `basis` holds orthonormal pushes, one behind the other.
    fn largest(walk: *Walk, basis: []f64, seed: u64, autonomous: bool, pushes: [2][]f64) ?Complex {
        const m = products_max;
        const n = walk.kept.len;
        const room = std.mem.countScalar(bool, walk.kept, true);
        var h: [(m + 1) * m]f64 = @splat(0);
        var random: std.Random.DefaultPrng = .init(seed);
        for (basis[0..n], walk.kept) |*value, holds| value.* = if (holds) random.random().floatNorm(f64) else 0;
        scale(basis[0..n], 1 / @sqrt(inner(basis[0..n], basis[0..n])));
        // What is left of the start behind the polynomial with the values found for zeros: the remainders multiplied.
        var length: f64 = 1;
        for (1..@min(m, room) + 1) |size| {
            const next = basis[size * n ..][0..n];
            @memcpy(next, basis[(size - 1) * n ..][0..n]);
            walk.round(&.{next}, false);
            for (0..2) |_| for (0..size) |row| {
                const direction = basis[row * n ..][0..n];
                const share = inner(next, direction);
                h[row * m + size - 1] += share;
                for (next, direction) |*value, other| value.* -= share * other;
            };
            const left = @sqrt(inner(next, next));
            // A push that outgrows a number in one period is none that the period in time (P15) lets pass.
            if (!std.math.isFinite(left)) return null;
            h[size * m + size - 1] = left;
            length *= left;
            const closed = left <= 1e-12 * @sqrt(inner(h[0 .. m * size], h[0 .. m * size]));

            var small: [m * m]f64 = undefined;
            var values: [2][m]f64 = undefined;
            for (0..size) |row| @memcpy(small[row * size ..][0..size], h[row * m ..][0..size]);
            linear.dense_eigen.ofHessenberg(small[0 .. size * size], size, values[0][0..size], values[1][0..size]) catch return null;
            var phase = size;
            if (autonomous) for (0..size) |at| {
                if (phase == size or std.math.hypot(values[0][at] - 1, values[1][at]) < std.math.hypot(values[0][phase] - 1, values[1][phase])) phase = at;
            };
            var found: Complex = .init(0, 0);
            // A value of size one, of which the start held one, would have come out of the polynomial at least so long.
            var beyond: f64 = 1;
            for (values[0][0..size], values[1][0..size], 0..) |re, im, at| {
                const value: Complex = .init(re, im);
                beyond *= @max(1 - value.magnitude(), looked);
                if (at != phase and im >= 0 and value.magnitude() > found.magnitude()) found = value;
            }
            const over = found.magnitude() - 1;
            if (over > looked) {
                var vector: [m]Complex = undefined;
                vectorOf(&h, found, vector[0..size]);
                if (closed or left * vector[size - 1].magnitude() <= open * over) {
                    for (pushes) |push| @memset(push, 0);
                    for (vector[0..size], 0..) |share, row| for (pushes[0], pushes[1], basis[row * n ..][0..n]) |*re, *im, other| {
                        re.* += share.re * other;
                        im.* += share.im * other;
                    };
                    return found;
                }
            } else if (length * @sqrt(@as(f64, @floatFromInt(room))) <= hidden * beyond) return null;
            if (closed) return null;
            scale(next, 1 / left);
        }
        return null;
    }

    /// The push that grows most, by the factors as they are: asked of two starts, the same for every circuit, and uneven, for the sides of a latch part.
    fn fastest(walk: *Walk, basis: []f64, pushes: [2][]f64, voltage: []const bool, autonomous: bool) registry.analysis.Push {
        if (std.mem.findScalar(bool, walk.numeric.singular, true) != null) return .{};
        const once = walk.largest(basis, 0x1a57, autonomous, pushes) orelse return .{};
        const value = walk.largest(basis, 0x1a58, autonomous, pushes) orelse return .{};
        if (once.sub(value).magnitude() > agreed * (value.magnitude() - 1)) return .{};
        walk.correction, walk.flipped = .{ 0, false };
        walk.round(if (value.im == 0) pushes[0..1] else &pushes, true);
        const growth = @log(value.magnitude()) + walk.correction;
        if (!(growth > told)) return .{};
        // Where the push goes furthest, and what goes the other way there.
        const count: usize = walk.numeric.lane_count;
        var peak: struct { size: f64 = 0, unknown: usize = 0, point: usize = 0 } = .{};
        for (walk.sides[0], 0..) |x, at| if (voltage[at / count] and @abs(x) > @abs(peak.size)) {
            peak = .{ .size = x, .unknown = at / count, .point = at % count };
        };
        var moved: [2]core.UnknownId = .{ .from(@intCast(peak.unknown)), .none };
        var against = @abs(peak.size) / 2;
        for (voltage, 0..) |volts, unknown| {
            const other = -walk.sides[0][laneIndex(unknown, peak.point, count)] * std.math.sign(peak.size);
            if (volts and other >= against) {
                against = other;
                moved[1] = .from(@intCast(unknown));
            }
        }
        // Turned over by the circuit, and not by a trapezoid whose step is long for it.
        return .{ .growth = growth, .moved = moved, .doubles = value.im == 0 and (value.re < 0) != walk.flipped };
    }
};

/// The push that grows most in `period`, if one is seen to grow: none is where a matrix has no factor, or `products_max` products do not decide.
/// The matrices are made in `place`, which may be the conductances' own plane and is then their end, or in room of their own. `context` names the circuit, the
/// system, the linear solver's symbolic part, the accuracy options, the pool, the width and the site. Allocates scratch from `gpa` and frees it. Errors: `OutOfMemory`.
pub fn growing(gpa: Allocator, context: anytype, period: Period, place: ?[]f64, autonomous: bool) Allocator.Error!registry.analysis.Push {
    const system = context.system;
    const site = context.site;
    const looking = probe.begin(site.io, site.ledger);
    defer probe.end(looking, site.io, site.ledger, site.worker, site.query, .solve, period.samples);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const memory = arena.allocator();
    const n: usize = system.unknown_count;
    const pattern = system.conductance.pattern;
    const entries: usize = pattern.slotCount();
    const stride = @divCeil(period.samples, @max(period.points, points_min));
    const count = @divCeil(period.samples, stride);
    assert(period.samples > 0);
    const made: []f64 = if (place == null) try gpa.alloc(f64, entries * count) else &.{};
    defer gpa.free(made);
    const own = (place orelse made)[0 .. entries * count];
    var numeric: linear.sparse_lu.Numeric = try .init(gpa, @intCast(count));
    defer numeric.deinit(gpa);
    var walk: Walk = .{ .period = period, .stride = stride, .pattern = system.capacitance.pattern, .numeric = &numeric, .kept = try memory.alloc(bool, n), .sides = undefined, .charges = undefined };

    // Entry by entry and point by point, never ahead of what is still to be read.
    const mean = [2][]f64{ try memory.alloc(f64, entries), try memory.alloc(f64, system.capacitance_slots.len) };
    const conductance, const capacitance = .{ period.conductance, period.capacitance };
    const share = 1 / @as(f64, @floatFromInt(count));
    var largest: f64 = 0;
    for (mean[0], 0..) |*siemens, entry| {
        siemens.* = 0;
        for (own[entry * count ..][0..count], 0..) |*value, point| {
            value.* = conductance.values[entry * conductance.entry_stride + point * stride * conductance.sample_stride];
            siemens.* += share * value.*;
            largest = @max(largest, @abs(value.*));
        }
    }
    for (system.capacitance_slots, mean[1], 0..) |slot, *farads, entry| {
        farads.* = 0;
        for (own[slot * count ..][0..count], 0..) |*value, point| {
            const held = capacitance.values[entry * capacitance.entry_stride + point * stride * capacitance.sample_stride];
            farads.* += share * held;
            value.* += (walk.weightOf(point) - period.held) * held;
            largest = @max(largest, @abs(value.*));
        }
        // Of an entry that is `C` alone only the last digits are left.
        const left = mean[0][slot] - period.held * farads.*;
        mean[0][slot] = if (@abs(left) <= 1e-12 * @abs(period.held * farads.*)) 0 else left;
    }
    if (!try oneway.returns(gpa, system, mean)) return .{};

    var rest = try memory.alloc(f64, (products_max + 1) * n + 2 * n * count + 4 * n);
    walk.sides = .{ take(&rest, n * count), take(&rest, n * count) };
    walk.charges = .{ take(&rest, n), take(&rest, n) };
    const pushes: [2][]f64 = .{ take(&rest, n), take(&rest, n) };
    const sizes = try memory.alloc(u32, n);
    const nests = if (context.circuit.copies) |copies| try core.quotient.nest(gpa, copies, sizes) else false;
    if (!nests) @memset(sizes, 1);
    // First everything moves. Then what the copies share rests: the nodes of a class of one, then those of the next size too, and so on.
    const most = std.mem.max(u32, sizes);
    var resting: u32 = 0;
    var push: registry.analysis.Push = .{};
    while (true) {
        _ = try linear.sparse_lu.factor(context.linear.member.sparse_lu.symbolic, &numeric, own, .of(context.accuracy), gpa, context.pool, context.width);
        keep(system, walk.kept);
        for (walk.kept, sizes) |*holds, size| holds.* = holds.* and size > resting;
        push = walk.fastest(rest, pushes, system.voltage, autonomous and resting == 0);
        push.apart = resting > 0;
        var next = most;
        for (sizes) |size| next = if (size > resting) @min(next, size) else next;
        if (push.growth > 0 or next == most) break;
        // Held by an entry on the diagonal beside which the others are none. One without a diagonal is a source's current, or its node.
        for (sizes, 0..) |size, unknown| if (size > resting and size <= next) {
            const first = pattern.column_starts[unknown];
            for (pattern.row_of[first..pattern.column_starts[unknown + 1]], first..) |row, entry| if (row.index() == unknown) for (own[entry * count ..][0..count]) |*value| {
                value.* += stiff * largest;
            };
        };
        resting = next;
    }
    push.partly = push.growth == 0 and context.circuit.copies != null and !nests;
    return push;
}

// ---- private ----

/// Marks the rows whose state goes from point to point: those with a charge, but for one that says a single unknown which has no charge and stands in no
/// other row, as the current of a grounded source. What is pushed there comes back turned over for ever and moves nothing else.
fn keep(system: anytype, kept: []bool) void {
    const pattern, const charges = .{ system.conductance.pattern, system.capacitance.pattern };
    @memset(kept, false);
    for (charges.row_of) |row| kept[row.index()] = true;
    for (0..pattern.unknownCount()) |column| {
        const first = pattern.column_starts[column];
        if (pattern.column_starts[column + 1] - first == 1 and charges.column_starts[column + 1] == charges.column_starts[column]) kept[pattern.row_of[first].index()] = false;
    }
}

/// The unit vector of `value` in the leading rows of `h`, by Hyman's recurrence from its last entry up.
fn vectorOf(h: *const [(products_max + 1) * products_max]f64, value: Complex, out: []Complex) void {
    out[out.len - 1] = .init(1, 0);
    var total: f64 = 1;
    var row = out.len - 1;
    while (row > 0) : (row -= 1) {
        var sum = value.mul(out[row]);
        for (out[row..], row..) |share, column| sum = sum.sub(share.mul(.init(h[row * products_max + column], 0)));
        out[row - 1] = sum.div(.init(h[row * products_max + row - 1], 0));
        total += out[row - 1].re * out[row - 1].re + out[row - 1].im * out[row - 1].im;
    }
    for (out) |*share| share.* = share.mul(.init(1 / @sqrt(total), 0));
}

fn inner(a: []const f64, b: []const f64) f64 {
    return linear.gmres.dot(core.lanes.Lanes(f64, 1), a, b, a.len, 1, 0);
}

fn scale(values: []f64, by: f64) void {
    for (values) |*value| value.* *= by;
}
