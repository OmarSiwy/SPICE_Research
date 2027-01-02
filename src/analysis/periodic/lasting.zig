//! Whether a period that solves its equations is one that a circuit keeps: `G` and `C` along it in; what a small push grows by in a period and the nodes
//! that it moves out. A push goes by the trapezoid from point to point, `x = (G + w C)^-1 b` and `b' = (w + w') C x - b`, where `b` is `w q + q'` of the point
//! before. A round is a product with the period's map, whose largest value Arnoldi finds from a few. The trapezoid shrinks what shrinks and grows what grows at
//! any step, so a few points serve; but it makes little of a rate far over a step's. So the push found goes round once more, its rate `s` is read at every
//! point, and `ln |(w' + s) / (w - s)|` gives way to `s h`. The equal parts of a folded circuit are pushed apart too (`core.quotient.nest`).
//! Cites: Aprille and Trick, Proc. IEEE 60(1), 1972 (the period's map); Saad, Numerical Methods for Large Eigenvalue Problems, 2nd ed., 6.2; docs/DECISIONS.md P25.
//!
//! Contents:
//! - `pub const Plane = struct`: a value an entry and sample.
//! - `pub const Period = struct`: the circuit along a period.
//! - `pub fn growing(gpa: Allocator, context: anytype, period: Period, autonomous: bool) Allocator.Error!registry.analysis.Push`

const std = @import("std");
const eigen = @import("eigen");
const gmres = @import("matrix").gmres;
const sparse_lu = @import("sparse_lu");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const oneway = @import("oneway.zig");
const take = core.take;

/// Entry `e` of a matrix at sample `s` is `values[e * entry_stride + s * sample_stride]`.
pub const Plane = struct { values: []const f64, entry_stride: usize, sample_stride: usize };

/// A period of `steps` equal steps, `per_second` of them a second, and the circuit at `samples` of its points in a row: `G + held C` and `C`. A push goes through
/// `points` of them at the most, or `points_min`: as many as cost a twenty-fifth of what the period cost to find, which is all where it was hard to find.
/// `free` is memory that nobody reads any more, the last of it taken first. Where the steps are not equal, `unlike` has for each sample its time in seconds
/// and what holds `C` in its matrix, and `length` the period's.
pub const Period = struct {
    samples: usize,
    points: usize,
    steps: usize,
    per_second: f64,
    conductance: Plane,
    held: f64 = 0,
    capacitance: Plane,
    free: []const []f64,
    unlike: []const [2]f64 = &.{},
    length: f64 = 0,

    fn heldAt(period: Period, sample: usize) f64 {
        return if (period.unlike.len == 0) period.held else period.unlike[sample][1];
    }
};

const Complex = std.math.Complex(f64);

/// A growth over this a period is told, and a value of the map over one by this is looked at: a state far faster than a step comes barely over one.
const told = 1e-3;
const looked = 2e-6;

/// The fewest points that a push goes through where there are as many samples.
const points_min = 11;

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
    /// The points' factors, a batch of one each, and `C`, all of one point in a row.
    points: []sparse_lu.Numeric,
    farads: []f64,
    /// The rows whose `b` the next point hangs on.
    kept: []bool,
    /// The solutions, point by point, of an imaginary part the last point's alone, and a point's charges.
    sides: [2][]f64,
    charges: [2][]f64,
    /// What the rates add to the logarithm of a round, and whether the trapezoid turned the push over an odd number of times.
    correction: f64 = 0,
    flipped: bool = false,

    /// `w` into point `point`; the first step takes up what the stride leaves of the period.
    fn weightOf(walk: Walk, point: usize) f64 {
        const unlike = walk.period.unlike;
        if (unlike.len != 0) {
            const own = point % walk.points.len;
            const before = if (own == 0) unlike[(walk.points.len - 1) * walk.stride][0] - walk.period.length else unlike[(own - 1) * walk.stride][0];
            return 2 / (unlike[own * walk.stride][0] - before);
        }
        const steps = if (point % walk.points.len == 0) walk.period.steps - (walk.points.len - 1) * walk.stride else walk.stride;
        return 2 * walk.period.per_second / @as(f64, @floatFromInt(steps));
    }

    /// One period: the state `b` into the first point, by its `parts`, becomes that into the first of the next. With `reads` the rates are read.
    fn round(walk: *Walk, pushes: []const []f64, reads: bool) void {
        const n = walk.kept.len;
        const slots = walk.pattern.row_of.len;
        for (walk.points, 0..) |*factors, point| {
            const weight, const following = .{ walk.weightOf(point), walk.weightOf(point + 1) };
            for (pushes, walk.sides[0..pushes.len], walk.charges[0..pushes.len]) |push, side, charge| {
                const x = side[if (side.len > n) point * n else 0..][0..n];
                @memcpy(x, push);
                sparse_lu.solveLane(.direct, factors, 0, x);
                @memset(charge, 0);
                for (x, 0..) |volts, column| for (walk.pattern.column_starts[column]..walk.pattern.column_starts[column + 1]) |slot| {
                    charge[walk.pattern.row_of[slot].index()] += walk.farads[point * slots + slot] * volts;
                };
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
                const own = side[if (side.len > walk.kept.len) point * walk.kept.len + row else row];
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
        const drawn = @sqrt(inner(basis[0..n], basis[0..n]));
        for (basis[0..n]) |*value| value.* /= drawn;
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
            eigen.dense_eigen.ofHessenberg(small[0 .. size * size], size, values[0][0..size], values[1][0..size]) catch return null;
            var phase = size;
            if (autonomous) for (0..size) |place| {
                if (phase == size or std.math.hypot(values[0][place] - 1, values[1][place]) < std.math.hypot(values[0][phase] - 1, values[1][phase])) phase = place;
            };
            var found: Complex = .init(0, 0);
            // A value of size one, of which the start held one, would have come out of the polynomial at least so long.
            var beyond: f64 = 1;
            for (values[0][0..size], values[1][0..size], 0..) |re, im, place| {
                const value: Complex = .init(re, im);
                beyond *= @max(1 - value.magnitude(), looked);
                if (place != phase and im >= 0 and value.magnitude() > found.magnitude()) found = value;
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
            for (next) |*value| value.* /= left;
        }
        return null;
    }

    /// The push that grows most, by the factors as they are: asked of two starts, the same for every circuit, and uneven, for the sides of a latch part.
    fn fastest(walk: *Walk, basis: []f64, pushes: [2][]f64, voltage: []const bool, autonomous: bool) registry.analysis.Push {
        const once = walk.largest(basis, 0x1a57, autonomous, pushes) orelse return .{};
        const value = walk.largest(basis, 0x1a58, autonomous, pushes) orelse return .{};
        if (once.sub(value).magnitude() > agreed * (value.magnitude() - 1)) return .{};
        walk.correction, walk.flipped = .{ 0, false };
        walk.round(if (value.im == 0) pushes[0..1] else &pushes, true);
        const growth = @log(value.magnitude()) + walk.correction;
        if (!(growth > told)) return .{};
        // Where the push goes furthest, and what goes the other way there.
        const n = voltage.len;
        var peak: usize = 0;
        for (walk.sides[0], 0..) |x, place| if (voltage[place % n] and @abs(x) > @abs(walk.sides[0][peak])) {
            peak = place;
        };
        var moved: [2]core.UnknownId = .{ .from(@intCast(peak % n)), .none };
        var against = @abs(walk.sides[0][peak]) / 2;
        for (voltage, 0..) |volts, unknown| {
            const other = -walk.sides[0][peak / n * n + unknown] * std.math.sign(walk.sides[0][peak]);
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
/// It is worked out in `period.free`, and where that is full in scratch from `gpa`, which it frees. `context` names the circuit, the
/// system, the linear solver's symbolic part, the accuracy options, the pool, the width and the site. Errors: `OutOfMemory`.
pub fn growing(gpa: Allocator, context: anytype, period: Period, autonomous: bool) Allocator.Error!registry.analysis.Push {
    const push = try look(gpa, context, period, autonomous);
    if (push.growth == 0 or period.points >= period.samples) return push;
    // Edges that lie between two of a few points are steps of another circuit: what grows there is told only where it grows through all of them.
    var all = period;
    all.points = period.samples;
    return look(gpa, context, all, autonomous);
}

// ---- private ----

/// `growing` through `period.points` alone.
fn look(gpa: Allocator, context: anytype, period: Period, autonomous: bool) Allocator.Error!registry.analysis.Push {
    const system = context.system;
    const looking = probe.begin(context.site.io, context.site.ledger);
    defer probe.end(looking, context.site.io, context.site.ledger, context.site.worker, context.site.query, .solve, period.samples);
    var rooms: [5]std.heap.BufferFirstAllocator = undefined;
    var room = gpa;
    for (rooms[0..period.free.len], period.free) |*own, plane| {
        own.* = .init(std.mem.sliceAsBytes(plane), room);
        room = own.allocator();
    }
    const n: usize, const slots, const pattern = .{ system.unknown_count, system.capacitance_slots.len, system.conductance.pattern };
    if (period.samples == 0) return .{};
    const stride = @divCeil(period.samples, @max(period.points, points_min));
    const count = @divCeil(period.samples, stride);
    assert(count <= period.samples and count * stride >= period.samples);
    const kept = try room.alloc(bool, n);
    defer room.free(kept);
    const sizes = try room.alloc(u32, n);
    defer room.free(sizes);
    const farads = try room.alloc(f64, slots * count);
    defer room.free(farads);
    const all = try room.alloc(f64, pattern.slotCount() + slots + n * (count + products_max + 6));
    defer room.free(all);
    var rest = all;
    // The mean of the points first, then the matrix of one after the other.
    const matrix, const mean = .{ take(&rest, pattern.slotCount()), take(&rest, slots) };
    const pushes = [2][]f64{ take(&rest, n), take(&rest, n) };
    const points = try room.alloc(sparse_lu.Numeric, count);
    defer room.free(points);
    // One piece for the factors, however many points there are.
    const symbolic = context.linear.member.sparse_lu.symbolic;
    const shelf = try room.alloc(f64, count * (symbolic.lower_steps.len + symbolic.upper_steps.len + 2 * n + 16));
    defer room.free(shelf);
    var walk: Walk = .{ .period = period, .stride = stride, .pattern = system.capacitance.pattern, .points = points, .farads = farads, .kept = kept, .sides = .{ take(&rest, n * count), take(&rest, n) }, .charges = .{ take(&rest, n), take(&rest, n) } };

    const share = 1 / @as(f64, @floatFromInt(count));
    var largest: f64 = 0;
    for (matrix, 0..) |*siemens, entry| {
        siemens.* = 0;
        for (0..count) |point| {
            const value = at(period.conductance, entry, point * stride);
            siemens.* += share * value;
            largest = @max(largest, @abs(value));
        }
    }
    for (system.capacitance_slots, mean, 0..) |slot, *across, entry| {
        across.* = 0;
        var held: f64 = 0;
        for (0..count) |point| {
            farads[point * slots + entry] = at(period.capacitance, entry, point * stride);
            across.* += share * farads[point * slots + entry];
            held += share * period.heldAt(point * stride) * farads[point * slots + entry];
        }
        // Of an entry that is `C` alone only the last digits are left.
        const left = matrix[slot] - held;
        matrix[slot] = if (@abs(left) <= 1e-12 * @abs(held)) 0 else left;
        largest = @max(largest, walk.weightOf(1) * @abs(across.*));
    }
    if (!try oneway.returns(room, system, .{ matrix, mean })) return .{};

    const nests = if (context.circuit.copies) |copies| try core.quotient.nest(room, copies, sizes) else false;
    if (!nests) @memset(sizes, 1);
    // First everything moves. Then what the copies share rests: the nodes of a class of one, then those of the next size too, and so on.
    const most = std.mem.max(u32, sizes);
    var resting: u32 = 0;
    var push: registry.analysis.Push = .{};
    while (push.growth == 0 and resting < most) {
        var made: usize = 0;
        var pieces: std.heap.BufferFirstAllocator = .init(std.mem.sliceAsBytes(shelf), room);
        defer for (points[0..made]) |*factors| factors.deinit(pieces.allocator());
        for (points, 0..) |*factors, point| {
            factors.* = try .init(pieces.allocator(), 1);
            factors.is_tiled = false;
            made += 1;
            for (matrix, 0..) |*value, entry| value.* = at(period.conductance, entry, point * stride);
            for (system.capacitance_slots, farads[point * slots ..][0..slots]) |slot, held| matrix[slot] += (walk.weightOf(point) - period.heldAt(point * stride)) * held;
            // Held by an entry on the diagonal beside which the others are none; a source's current has none.
            for (sizes, 0..) |size, unknown| if (size <= resting) for (pattern.column_starts[unknown]..pattern.column_starts[unknown + 1]) |entry| {
                if (pattern.row_of[entry].index() == unknown) matrix[entry] += stiff * largest;
            };
            // On the pivots that the first point chose, where they hold.
            const ordered = if (point == 0) symbolic else points[0].structure().?;
            _ = try sparse_lu.factor(ordered, factors, matrix, .of(context.accuracy), pieces.allocator(), context.pool, context.width);
            if (factors.singular[0]) return .{};
        }
        keep(system, kept);
        for (kept, sizes) |*holds, size| holds.* = holds.* and size > resting;
        push = walk.fastest(rest, pushes, system.voltage, autonomous and resting == 0);
        push.apart = resting > 0;
        var next = most;
        for (sizes) |size| next = if (size > resting) @min(next, size) else next;
        resting = next;
    }
    push.partly = push.growth == 0 and context.circuit.copies != null and !nests;
    return push;
}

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

/// Entry `entry` of a matrix at sample `sample`.
fn at(plane: Plane, entry: usize, sample: usize) f64 {
    return plane.values[entry * plane.entry_stride + sample * plane.sample_stride];
}

fn inner(a: []const f64, b: []const f64) f64 {
    return gmres.dot(core.lanes.Lanes(f64, 1), a, b, a.len, 1, 0);
}
