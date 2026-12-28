//! A small signal about a period at all frequencies of a sweep: the
//! conversion matrix of an orbit, the frequencies and one right-hand side in;
//! each frequency's answer out, handed to the caller as it comes. The matrix
//! is a straight line in the frequency, `J(w) = J0 + jw C`, so what a
//! solve at one frequency found, kept with its two images `J0 p` and `C p`,
//! has a residual at every other frequency by sums alone. A frequency first
//! asks the best answer in the span of what is kept (a small least-squares
//! problem on one orthonormal basis of all images); where that leaves too
//! much, GMRES solves for the rest, and that is kept in turn. The
//! frequencies go in rounds: a few spread over the band, each from nothing,
//! then those halfway between, and so on. What a round finds is kept once
//! the round has ended, so its frequencies do not wait for each other and an
//! answer does not hang on who found it when.
//! Cites: Telichevesky, Kundert and White, DAC 1996 (products at one
//! frequency used at the others); Gourary, Rusakov, Ulyanov, Zharov and
//! Mulvaney, DATE 2003 (the same behind any preconditioner);
//! docs/DECISIONS.md P19.
//!
//! Contents:
//! - `pub fn sweep(comptime T: type, gpa: Allocator, context: anytype, conversion: *const Conversion(T), omegas: []const f64, direction: Direction, rhs: []const f64, answers: anytype, comptime put: anytype) Allocator.Error!u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const solver = @import("solver");
const conversions = @import("conversion.zig");
const Conversion = conversions.Conversion;
const Behind = conversions.Behind;
const Solve = conversions.Solve;
const norm = conversions.norm;
const Direction = @import("march.zig").Direction;
const Lone = core.lanes.Lanes(f64, 1);
const Complex = std.math.Complex(f64);

/// The frequencies of the first round, at least, each solved from nothing: with fewer the next rounds do as much, one after the other.
const first_round = 8;

/// The most frequencies of one round.
const round_max = 16;

/// The most answers kept. Six circuits needed 7 to 18 for four decades.
const kept_max = 24;

/// The part of an answer at which a solve ends that others are to be made of: what it leaves, they leave.
const kept_share = 0.1 * conversions.share;

/// How much further off an answer is than what it leaves behind the preconditioners of the band's middle, before a solve elsewhere has told.
const unknown_factor = 10;

/// What the solves of a sweep have found: directions `p`, and an orthonormal basis of what one preconditioner makes of their images `J0 p` and `C p`.
const Space = struct {
    /// Room for this many directions, and how many there are, with how many vectors in the basis.
    most: u32,
    kept: u32 = 0,
    rank: u32 = 0,
    pump: f64,
    memory: []f64,
    directions: []f64,
    basis: []f64,
    /// What the basis does not reach of the right-hand side, behind the same preconditioner, and its share of each basis vector.
    rest: []f64,
    side: [2 * kept_max]Complex = undefined,
    /// Each image in the basis: `rows[2 i]` of `J0 p_i`, `rows[2 i + 1]` of `C p_i` times the pump's frequency.
    rows: [2 * kept_max][2 * kept_max]Complex = undefined,

    fn init(gpa: Allocator, size: usize, pump: f64, most: u32) Allocator.Error!Space {
        const memory = try gpa.alloc(f64, (1 + 3 * @as(usize, most)) * size);
        var rest = memory;
        return .{ .most = most, .pump = pump, .memory = memory, .directions = take(&rest, most * size), .basis = take(&rest, 2 * most * size), .rest = rest };
    }

    fn deinit(space: *Space, gpa: Allocator) void {
        gpa.free(space.memory);
        space.* = undefined;
    }

    fn vector(space: *const Space, plane: []f64, index: usize) []f64 {
        return plane[index * space.rest.len ..][0..space.rest.len];
    }

    /// Keeps the answers that a round `found` and laid behind the last kept, each at its place in the round, with its two images: whoever solved them, the basis is the same.
    fn keep(space: *Space, found: []const bool) void {
        const first = space.kept;
        for (found, first..) |is, at| if (is) {
            @memcpy(space.vector(space.directions, space.kept), space.vector(space.directions, at));
            for ([2]f64{ 1, space.pump }, 0..) |weight, part| {
                const image = space.vector(space.basis, 2 * at + part);
                for (image) |*value| value.* *= weight;
                space.enter(image, &space.rows[2 * space.kept + part]);
            }
            space.kept += 1;
        };
    }

    /// Takes `image` apart by the basis into `row`, and what is left of it in as one more vector where that is more than rounding.
    fn enter(space: *Space, image: []f64, row: *[2 * kept_max]Complex) void {
        @memset(row, .init(0, 0));
        const size = norm(image);
        // Twice, for what the first pass leaves of a vector near the span is rounding.
        for (0..2) |_| for (0..space.rank) |index| {
            const base = space.vector(space.basis, index);
            const part = product(base, image);
            row[index] = row[index].add(part);
            subtract(image, part, base);
        };
        const left = norm(image);
        if (left <= 1e-14 * size) return;
        const base = space.vector(space.basis, space.rank);
        for (base, image) |*into, value| into.* = value / left;
        row[space.rank] = .init(left, 0);
        space.side[space.rank] = product(base, space.rest);
        subtract(space.rest, space.side[space.rank], base);
        space.rank += 1;
    }

    /// The best answer at `omega` in the span of the directions, into `out`: least squares on the basis, a column a direction, by
    /// Gram and Schmidt. Returns the norm of what it leaves over the answer's.
    fn guess(space: *const Space, omega: f64, out: []f64) f64 {
        const count = space.kept;
        const turn: Complex = .init(0, omega / space.pump);
        var left = space.side;
        var columns: [kept_max][2 * kept_max]Complex = undefined;
        var upper: [kept_max][kept_max]Complex = @splat(@splat(.init(0, 0)));
        var shares: [kept_max]Complex = undefined;
        for (0..count) |j| {
            const column = columns[j][0..space.rank];
            for (column, space.rows[2 * j][0..space.rank], space.rows[2 * j + 1][0..space.rank]) |*into, still, charge| into.* = still.add(turn.mul(charge));
            const size = length(column);
            for (0..2) |_| for (0..j) |i| {
                const part = inner(columns[i][0..space.rank], column);
                upper[i][j] = upper[i][j].add(part);
                for (column, columns[i][0..space.rank]) |*into, value| into.* = into.sub(part.mul(value));
            };
            // One that the others span to rounding takes no share.
            const own = length(column);
            const stands = own > 1e-13 * size;
            upper[j][j] = .init(if (stands) own else 1, 0);
            for (column) |*value| value.* = if (stands) value.div(upper[j][j]) else .init(0, 0);
            shares[j] = inner(column, left[0..space.rank]);
            for (left[0..space.rank], column) |*into, value| into.* = into.sub(shares[j].mul(value));
        }
        @memset(out, 0);
        var j = count;
        while (j > 0) {
            j -= 1;
            for (j + 1..count) |k| shares[j] = shares[j].sub(upper[j][k].mul(shares[k]));
            shares[j] = shares[j].div(upper[j][j]);
            subtract(out, shares[j].neg(), space.vector(space.directions, j));
        }
        return std.math.hypot(norm(space.rest), length(left[0..space.rank])) / norm(out);
    }
};

/// Solves `J(w) p = rhs`, or `J(w)^T y = rhs`, at every angular frequency of
/// `omegas`, which ascend, and calls `put(answers, index, answer, scratch)`
/// once for each, in any order: both real equivalents, `scratch` as long and
/// free to write. Returns how many frequencies from the first on have an
/// answer: a solve that did not end ends the sweep there. Errors:
/// `OutOfMemory`. Asserts a frequency and the right-hand side's size.
pub fn sweep(comptime T: type, gpa: Allocator, context: anytype, conversion: *const Conversion(T), omegas: []const f64, direction: Direction, rhs: []const f64, answers: anytype, comptime put: anytype) Allocator.Error!u32 {
    const count: u32 = @intCast(omegas.len);
    assert(count >= 1);
    const widest = std.math.log2_int_ceil(u32, @divCeil(count, first_round));
    var work: Solve(T) = try .init(gpa, conversion);
    defer work.deinit(gpa);
    const answer = try gpa.alloc(f64, rhs.len);
    defer gpa.free(answer);
    var space: Space = try .init(gpa, rhs.len, conversion.omega_pump, if (widest == 0) 0 else @min(count, kept_max));
    defer space.deinit(gpa);
    // The images are read behind the preconditioners of the band's middle, where a residual is near to an error.
    var middle: Behind(T) = undefined;
    if (widest > 0) {
        middle = try .init(gpa, conversion);
        errdefer middle.deinit(gpa);
        try middle.factorAt(gpa, context, omegas[count / 2]);
        middle.answer(context, direction, rhs, space.rest);
    }
    defer if (widest > 0) middle.deinit(gpa);

    var ended = count;
    var factor: f64 = unknown_factor;
    for (0..widest + 1) |level| {
        const part: f64 = if (level == widest) conversions.share else kept_share;
        var next: u32 = 0;
        while (next < ended) {
            var round: [round_max]u32 = undefined;
            var found: [round_max]bool = @splat(false);
            var factors: [round_max]f64 = @splat(0);
            var filled: u32 = 0;
            while (next < ended and filled < round_max) : (next += 1) if (levelOf(next, count, widest) == level) {
                round[filled] = next;
                filled += 1;
            };
            for (round[0..filled], found[0..filled], factors[0..filled], 0..) |index, *is_found, *told, place| {
                const missing = if (space.kept == 0) 1 else space.guess(omegas[index], answer);
                if (!(factor * missing <= conversions.share)) {
                    if (!try work.run(gpa, context, omegas[index], direction, rhs, if (space.kept == 0) null else answer, part)) {
                        ended = @min(ended, index);
                        continue;
                    }
                    if (space.kept == 0) @memcpy(answer, work.result) else {
                        told.* = work.off / missing;
                        for (answer, work.result) |*x, more| x.* += more;
                    }
                    if (level < widest and space.kept + place < space.most) {
                        const at = space.kept + place;
                        @memcpy(space.vector(space.directions, at), work.result);
                        conversion.images(context, direction, work.result, work.rhs, work.image, middle.bins);
                        middle.answer(context, direction, work.rhs, space.vector(space.basis, 2 * at));
                        middle.answer(context, direction, work.image, space.vector(space.basis, 2 * at + 1));
                        is_found.* = true;
                    }
                }
                put(answers, index, answer, work.behind.bins);
            }
            space.keep(found[0..filled]);
            // What the solves of the round told, the worst of it; from the first that did.
            const worst = std.mem.max(f64, &factors);
            if (worst > 0) factor = if (factor == unknown_factor) worst else @max(factor, worst);
        }
    }
    return ended;
}

// ---- private ----

/// The round of frequency `index` of `count`: the first has every `2^widest`th and the last, each after it those halfway between.
fn levelOf(index: u32, count: u32, widest: u32) u32 {
    return if (index == count - 1) 0 else widest -| @ctz(index);
}

/// `a^H b` of two real equivalents.
fn product(a: []const f64, b: []const f64) Complex {
    const n = a.len / 2;
    const dot = solver.linear.gmres.dot;
    return .init(dot(Lone, a[0..n], b[0..n], n, 1, 0) + dot(Lone, a[n..], b[n..], n, 1, 0), dot(Lone, a[0..n], b[n..], n, 1, 0) - dot(Lone, a[n..], b[0..n], n, 1, 0));
}

/// `y -= s x` on real equivalents.
fn subtract(y: []f64, s: Complex, x: []const f64) void {
    const n = y.len / 2;
    for (y[0..n], y[n..], x[0..n], x[n..]) |*re, *im, a, b| {
        re.* -= s.re * a - s.im * b;
        im.* -= s.re * b + s.im * a;
    }
}

/// `a^H b`.
fn inner(a: []const Complex, b: []const Complex) Complex {
    var sum: Complex = .init(0, 0);
    for (a, b) |x, y| sum = sum.add(x.conjugate().mul(y));
    return sum;
}

fn length(a: []const Complex) f64 {
    return @sqrt(inner(a, a).re);
}
