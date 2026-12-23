//! The arithmetic of the thin factor, once for both ways it is run: one
//! row of A in its lane plan's order in (`lanes.zig`), its L, its pivot's
//! inverse and its U out; and its step of the two sweeps. `AlikeRows` runs
//! the alike rows of a group side by side, for one circuit; `Points` runs
//! one row at many lanes of a batch side by side. The operations on a value
//! and their order are the same text, so a circuit has the same bits alone
//! and as a lane of a batch (docs/DECISIONS.md SO7).
//!
//! Rule O-NV (docs/DECISIONS.md): a row is gathered into and eliminated in
//! a work buffer, and only its finished values are stored.
//!
//! Contents:
//! - `pub const block_lanes`: the batch lanes stored side by side.
//! - `pub const Shape = struct`: the counts one row's loops run to.
//! - `pub fn AlikeRows(comptime F: type) type`: rows of one circuit, one an SIMD lane.
//! - `pub fn Points(comptime F: type, comptime rows: comptime_int) type`: one row at the lanes of a batch.
//! - `pub fn Elimination(comptime Wide: type) type`: the pass that factors.
//!     - `pub fn join(pass: *Self, other: Self) void`
//!     - `pub inline fn eliminate(pass: *Self, at: anytype, shape: Shape, tape: [*]const u32, values: [*]const f64, plane: [*]const f64, stored: [*]f64, buffer: [*]f64) [*]const u32`
//! - `pub const Right = struct`: where a solve's right-hand side lies.
//! - `pub inline fn forward(at: anytype, shape: Shape, reads: [*]const u32, stored: [*]const f64, right: anytype, unknowns: [*]const f64, own: [*]f64) void`
//! - `pub fn Reader(comptime placed: bool, comptime negated: bool) type`: a right-hand side as a sweep reads it.
//! - `pub inline fn backward(at: anytype, shape: Shape, reads: [*]const u32, stored: [*]const f64, unknowns: [*]const f64, own: [*]f64) void`

const std = @import("std");
const assert = std.debug.assert;
const laneIndex = @import("core").lanes.laneIndex;

/// Batch lanes stored side by side: a cache line of doubles. A block of
/// lanes has its planes to itself, so a wide batch strides no further than
/// a narrow one.
pub const block_lanes = 8;

/// The counts one row's loops run to.
pub const Shape = struct {
    /// Entries of the row's A.
    fills: u32,
    /// Entries of L, and of U right of its unit diagonal.
    lower: u32,
    upper: u32,
};

/// The right-hand side of one circuit's solve: row `r`'s is `values[r]`, or
/// `values[places[r]]` where the system is part of a longer vector, or less that.
pub const Right = struct { values: []const f64, places: ?[]const u32 = null, negated: bool = false };

/// The least share of a diagonal entry its pivot may be, or of a pivot its
/// diagonal entry: under it the subtraction left fewer than four of a
/// double's sixteen digits, or kept that few of the entry. No threshold
/// test on U: stages of gain multiply along a chain under this order, and a
/// large U entry there is the circuit's own transfer, exact to rounding.
/// Newton solves for its update from a residual computed apart, so a
/// factor good to four digits moves no answer, only the next iterate.
const digits_kept: f64 = 1e-12;

/// The rows of a group of one circuit, a row an SIMD lane of `F`: every
/// index is one a row, and a stored entry is `F.width` rows long.
pub fn AlikeRows(comptime F: type) type {
    return struct {
        const Family = F;
        /// Indices the tapes hold for one entry, and values a stored entry spans.
        const indices = F.width;
        const stride = F.width;
        const At = @This();

        inline fn place(_: At, word: u32) usize {
            return word;
        }

        inline fn input(_: At, values: [*]const f64, reads: [*]const u32) F.V {
            return gather(F, values, reads);
        }

        inline fn inputAt(_: At, values: [*]const f64, places: [*]const u32, reads: [*]const u32) F.V {
            var found: [F.width]u32 = undefined;
            inline for (&found, 0..) |*index, lane| index.* = places[reads[lane]];
            return gather(F, values, &found);
        }

        inline fn read(_: At, plane: [*]const f64, reads: [*]const u32) F.V {
            return gather(F, plane, reads);
        }
    };
}

/// Row `row` of a group of `rows` at lanes `lane .. lane + F.width` of a
/// batch: of the indices the tapes hold for an entry it reads its row's, the
/// same for every lane. A stored value spans `block_lanes` lanes; `stored`
/// and `own` are passed from the row's and the lane's first on.
pub fn Points(comptime F: type, comptime rows: comptime_int) type {
    comptime assert(F.width <= block_lanes);
    return struct {
        row: usize,
        lane: usize,
        lane_count: usize,

        const Family = F;
        const indices = rows;
        const stride = rows * block_lanes;
        const At = @This();

        inline fn place(_: At, word: u32) usize {
            return word / rows * F.width;
        }

        inline fn input(at: At, values: [*]const f64, reads: [*]const u32) F.V {
            return F.load(values, laneIndex(reads[at.row], at.lane, at.lane_count));
        }

        /// A batch's right-hand sides lie by row.
        inline fn inputAt(_: At, _: [*]const f64, _: [*]const u32, _: [*]const u32) F.V {
            unreachable;
        }

        inline fn read(at: At, plane: [*]const f64, reads: [*]const u32) F.V {
            return F.load(plane, laneIndex(reads[at.row], at.lane % block_lanes, block_lanes));
        }
    };
}

/// A right-hand side as a sweep reads it, its form known to the compiler.
pub fn Reader(comptime placed: bool, comptime negated: bool) type {
    return struct {
        values: [*]const f64,
        places: if (placed) [*]const u32 else void,

        const in_places = placed;
        const is_negated = negated;
    };
}

/// The factor's pass over the rows and what it gathers on the way, a value
/// for every lane of `Wide`.
pub fn Elimination(comptime Wide: type) type {
    return struct {
        /// The magnitude a pivot must exceed.
        floor: f64,
        largest_input: Wide.V = Wide.splat(0),
        largest_factor: Wide.V = Wide.splat(0),
        /// The lanes in which a pivot or an entry failed its test.
        bad: Wide.Mask = Wide.none,

        const Self = @This();

        /// Takes in what a pass over other rows of the same matrix gathered.
        pub fn join(pass: *Self, other: Self) void {
            assert(pass.floor == other.floor);
            pass.largest_input = @max(pass.largest_input, other.largest_input);
            pass.largest_factor = @max(pass.largest_factor, other.largest_factor);
            pass.bad = Wide.either(pass.bad, other.bad);
        }

        /// One row a lane: gathered from `values` into `buffer`, its L
        /// entries' rows of `plane` subtracted in order, its pivot inverted,
        /// U scaled, and L, the inverse and U stored at `stored`. Returns
        /// the tape past the row. A NaN fails whichever test it meets:
        /// every comparison with one is false.
        pub inline fn eliminate(pass: *Self, at: anytype, shape: Shape, tape: [*]const u32, values: [*]const f64, plane: [*]const f64, stored: [*]f64, buffer: [*]f64) [*]const u32 {
            const At = @TypeOf(at);
            const F = At.Family;
            const W = F.width;
            const entries = shape.lower + 1 + shape.upper;
            // A word for the entry's place in the row, then where to read it.
            const words = 1 + At.indices;
            var next = tape;
            for (0..entries) |place| F.store(buffer, place * W, F.splat(0));
            var input = F.splat(0);
            for (0..shape.fills) |_| {
                const value = at.input(values, next + 1);
                input = @max(input, @abs(value));
                F.store(buffer, at.place(next[0]), value);
                next += words;
            }
            const unfinite = F.splat(std.math.inf(f64));
            const diagonal = @abs(F.load(buffer, shape.lower * W));
            var bad = F.none;
            var factored = F.splat(0);
            for (0..shape.lower) |term| {
                const x = F.load(buffer, term * W);
                bad = F.either(bad, F.not(F.cmp(.lt, @abs(x), unfinite)));
                factored = @max(factored, @abs(x));
                F.store(stored, term * At.stride, x);
                const updates = next[0];
                next += 1;
                for (0..updates) |_| {
                    const from = at.read(plane, next + 1);
                    const to = at.place(next[0]);
                    F.store(buffer, to, F.load(buffer, to) - from * x);
                    next += words;
                }
            }
            const pivot = F.load(buffer, shape.lower * W);
            const magnitude = @abs(pivot);
            bad = F.either(bad, F.not(F.both(F.cmp(.gt, magnitude, F.splat(pass.floor)), F.cmp(.lt, magnitude, unfinite))));
            const cancelled = F.cmp(.lt, magnitude, F.splat(digits_kept) * diagonal);
            const swamped = F.both(F.cmp(.lt, diagonal, F.splat(digits_kept) * magnitude), F.cmp(.gt, diagonal, F.splat(0)));
            bad = F.either(bad, F.either(cancelled, swamped));
            factored = @max(factored, magnitude);
            const inverse = F.splat(1) / pivot;
            F.store(stored, shape.lower * At.stride, inverse);
            for (shape.lower + 1..entries) |place| {
                const u = F.load(buffer, place * W) * inverse;
                bad = F.either(bad, F.not(F.cmp(.lt, @abs(u), unfinite)));
                F.store(stored, place * At.stride, u);
            }
            if (W == Wide.width) {
                pass.bad = Wide.either(pass.bad, bad);
                pass.largest_input = @max(pass.largest_input, input);
                pass.largest_factor = @max(pass.largest_factor, factored);
            } else {
                // A row alone in a pass of wide groups: its verdict is every lane's.
                comptime assert(W == 1);
                pass.bad = Wide.either(pass.bad, if (bad) Wide.every else Wide.none);
                pass.largest_input = @max(pass.largest_input, Wide.splat(input));
                pass.largest_factor = @max(pass.largest_factor, Wide.splat(factored));
            }
            return next;
        }
    };
}

/// One row a lane of the forward sweep: its right-hand side less what its L
/// entries read, times the pivot's inverse. `right` is a `Reader`.
pub inline fn forward(at: anytype, shape: Shape, reads: [*]const u32, stored: [*]const f64, right: anytype, unknowns: [*]const f64, own: [*]f64) void {
    const At = @TypeOf(at);
    const F = At.Family;
    const input = if (@TypeOf(right).in_places) at.inputAt(right.values, right.places, reads) else at.input(right.values, reads);
    var sum = if (@TypeOf(right).is_negated) -input else input;
    for (0..shape.lower) |term| sum -= F.load(stored, term * At.stride) * at.read(unknowns, reads + (1 + term) * At.indices);
    F.store(own, 0, sum * F.load(stored, shape.lower * At.stride));
}

/// One row a lane of the backward sweep: its unknown less what its U entries read.
pub inline fn backward(at: anytype, shape: Shape, reads: [*]const u32, stored: [*]const f64, unknowns: [*]const f64, own: [*]f64) void {
    const At = @TypeOf(at);
    const F = At.Family;
    var sum = F.load(own, 0);
    for (0..shape.upper) |term| sum -= F.load(stored, (shape.lower + 1 + term) * At.stride) * at.read(unknowns, reads + term * At.indices);
    F.store(own, 0, sum);
}

// ---- private ----

/// The values of `plane` at `indices`, one a lane of `F`.
inline fn gather(comptime F: type, plane: [*]const f64, indices: [*]const u32) F.V {
    if (F.width == 1) return plane[indices[0]];
    var values: [F.width]f64 = undefined;
    inline for (&values, 0..) |*value, lane| value.* = plane[indices[lane]];
    return values;
}
