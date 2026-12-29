//! The eigenvalues of a large sparse pencil that one shift sees: the pencil,
//! a shift and a number of vectors in; the values nearest the shift with what
//! each may be off by, the disc they fill, and the places beyond where more may
//! stand, out. `s = shift - 1 / mu` for the eigenvalues `mu` of
//! `M = (A + shift B)^-1 B`, whose largest Arnoldi's subspace finds first. Every
//! vector is orthogonal to all before it and there is no restart. A shift on the
//! real line is real arithmetic; one off it is complex, a vector its real
//! half and then its imaginary one, so that one body does both.
//! A value stands where its bound is a billionth of it, or what the last bit of
//! each conductance is worth to it, by its own vector: nodes of 1e13 radians a
//! second leave a root at 26 four digits, and no shift can know it better. The disc ends at
//! the last value before the first that does not stand.
//! Cites: Saad, Numerical Methods for Large Eigenvalue Problems, 2nd ed., 6.2
//! (Arnoldi), 3.1 (the condition of an eigenvalue), 8.1 (shift and invert); Ruhe,
//! LAA 58 (1984) 391; Golub and Van Loan, 4th ed., 7.5, 7.6 (the shifted QR,
//! inverse iteration); docs/DECISIONS.md PZ1.
//!
//! Contents:
//! - `pub const Pencil = struct`: a scaled block, ready to be factored.
//! - `pub const Value = struct`: an eigenvalue and its bound.
//! - `pub const Seen = struct`: what a shift saw.
//!     - `pub fn deinit(seen: *Seen, gpa: Allocator) void`
//! - `pub const Error`: why nothing came out.
//! - `pub fn look(gpa: Allocator, pencil: Pencil, shift: Complex, vectors: u32, reach: f64, solo: *exec.Pool) Error!Seen`
//! - `pub fn shifted(pencil: Pencil, at: Complex, out: sparse_lu.Split([]f64), lane: usize, lane_count: usize) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const sparse_lu = @import("../sparse_lu/root.zig");
const dense_eigen = @import("../dense_eigen.zig");
const laneIndex = core.lanes.laneIndex;

/// `A + s B` on one pattern, its rows and columns scaled so that a unit of every unknown holds about as much charge.
pub const Pencil = struct {
    pattern: core.pattern.Pattern,
    a: []const f64,
    b: []const f64,
    symbolic: *const sparse_lu.Symbolic,
    /// The unit each unknown is measured in, so that none weighs more on the others than they on it.
    units: []const f64,
    pivoting: sparse_lu.Pivoting,
    width: exec.Width,
};

/// An eigenvalue, the upper one of a pair, and the most that rounding and the search leave open.
pub const Value = struct { s: Complex, off: f64 };

/// What a shift saw.
pub const Seen = struct {
    /// Nearest first, all within `radius`, which none but these is.
    values: []Value,
    /// Eigenvalues of the subspace that do not stand: where to look next.
    beyond: []Complex,
    /// Of the disc about the shift; zero where not even the nearest stands.
    radius: f64,

    /// Frees both lists with the `gpa` that made them.
    pub fn deinit(seen: *Seen, gpa: Allocator) void {
        gpa.free(seen.values);
        gpa.free(seen.beyond);
        seen.* = undefined;
    }
};

/// Why nothing came out.
pub const Error = Allocator.Error || error{
    /// The small matrix's iteration did not settle.
    NoConvergence,
};

const Complex = std.math.Complex(f64);
const Eight = @Vector(8, f64);

/// A value this many times farther than the nearest may be infinity's: a chain of two comes out of rounding at 1.5e-8.
const sight = 1e6;
/// The bound a value stands at, over its size; and the one that is let pass right beside it, SPICE's `reltol`: four equal stages come
/// out of rounding a hundred-thousandth from their pole, and the ring that a chain of a hundred opens to is a tenth away from it.
const share_near = 1e-9;
const share_beside = 1e-3;
/// What is right beside, over the size.
const beside = 1e-5;
/// Half a unit in the last place.
const unit = std.math.floatEps(f64);

/// A small matrix, `room` wide: its real and its imaginary entries.
const Small = struct {
    re: []f64,
    im: []f64,
    room: usize,

    fn at(small: Small, row: usize, column: usize) Complex {
        return .init(small.re[row * small.room + column], small.im[row * small.room + column]);
    }

    fn set(small: Small, row: usize, column: usize, value: Complex) void {
        small.re[row * small.room + column] = value.re;
        small.im[row * small.room + column] = value.im;
    }
};

/// Looks from `shift`, whose imaginary part is none or positive, with at most `vectors` vectors, for what lies within about `reach` of it. The start vector is fixed, so a shift
/// has one answer. `solo` is a pool of one worker, for its shift runs on one. The caller owns it. Allocates from `gpa`; errors: `NoConvergence`, `OutOfMemory`.
pub fn look(gpa: Allocator, pencil: Pencil, shift: Complex, vectors: u32, reach: f64, solo: *exec.Pool) Error!Seen {
    assert(shift.im >= 0);
    assert(vectors >= 2);
    return if (shift.im == 0) lookOf(.real, gpa, pencil, shift, vectors, reach, solo) else lookOf(.complex, gpa, pencil, shift, vectors, reach, solo);
}

/// `A + at B` into lane `lane` of `out`.
pub fn shifted(pencil: Pencil, at: Complex, out: sparse_lu.Split([]f64), lane: usize, lane_count: usize) void {
    for (pencil.a, pencil.b, 0..) |a, b, slot| {
        out.re[laneIndex(slot, lane, lane_count)] = a + at.re * b;
        out.im[laneIndex(slot, lane, lane_count)] = at.im * b;
    }
}

// ---- private ----

fn lookOf(comptime kind: sparse_lu.Element, gpa: Allocator, pencil: Pencil, shift: Complex, vectors: u32, reach: f64, solo: *exec.Pool) Error!Seen {
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const arena = memory.allocator();
    const n: usize = pencil.pattern.unknownCount();
    const parts = if (kind == .real) 1 else 2;
    const length = parts * n;
    const room: usize = @min(vectors, n);
    var numeric: sparse_lu.NumericOf(kind) = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    const matrix = try arena.alloc(f64, 2 * pencil.a.len);
    const planes: sparse_lu.Split([]f64) = .{ .re = matrix[0..pencil.a.len], .im = matrix[pencil.a.len..] };
    shifted(pencil, shift, planes, 0, 1);
    _ = try sparse_lu.factor(pencil.symbolic, &numeric, if (kind == .real) planes.re else .{ .re = planes.re, .im = planes.im }, pencil.pivoting, gpa, solo, pencil.width);
    if (numeric.singular[0]) return .{ .values = &.{}, .beyond = &.{}, .radius = 0 };

    const basis = try arena.alloc(f64, (room + 1) * length);
    const small = try arena.alloc(f64, 2 * (room + 1) * room);
    @memset(small, 0);
    const h: Small = .{ .re = small[0 .. (room + 1) * room], .im = small[(room + 1) * room ..], .room = room };
    const scratch = try arena.alloc(f64, 2 * length + 2 * room);
    var random: std.Random.DefaultPrng = .init(0x5eed);
    var size: usize = 0;
    var open = true;
    while (size < room) {
        const next = basis[size * length ..][0..length];
        // At first, and where the subspace has closed on itself: a vector of chance, through M so that nothing of infinity's is in it.
        if (open) {
            for (next) |*value| value.* = random.random().floatNorm(f64);
            for (0..2) |_| apply(kind, pencil, &numeric, next, scratch[0..length], solo);
            for (0..2) |_| orthogonal(kind, basis[0 .. size * length], next, null, 0, scratch);
            const opening = norm(next);
            if (!(opening > 0 and std.math.isFinite(opening))) break;
            for (next) |*value| value.* /= opening;
        }
        const following = basis[(size + 1) * length ..][0..length];
        @memcpy(following, next);
        apply(kind, pencil, &numeric, following, scratch[0..length], solo);
        const before = norm(following);
        orthogonal(kind, basis[0 .. (size + 1) * length], following, h, size, scratch);
        // Once more where that took most of it, for what is left then is as large as its rounding (Saad 1.4).
        if (norm(following) < 0.7 * before) orthogonal(kind, basis[0 .. (size + 1) * length], following, h, size, scratch);
        const left = norm(following);
        size += 1;
        open = !(left > 1e-14 * before) or size == n;
        h.re[size * room + size - 1] = if (open) 0 else left;
        if (!open) for (following) |*value| {
            value.* /= left;
        };
    }
    if (size == 0) return .{ .values = &.{}, .beyond = &.{}, .radius = 0 };
    var seen = try settled(kind, gpa, arena, pencil, shift, h, size, size == n, basis, share_near, std.math.inf(f64));
    if (seen.radius > 0 or reach > beside * shift.magnitude()) return seen;
    // Right beside a chain of equal stages rounding leaves no more: that is let pass, but no farther than it was looked for.
    seen.deinit(gpa);
    return settled(kind, gpa, arena, pencil, shift, h, size, size == n, basis, share_beside, reach);
}

/// The eigenvalues of the subspace, and those of them that stand.
fn settled(comptime kind: sparse_lu.Element, gpa: Allocator, arena: Allocator, pencil: Pencil, shift: Complex, h: Small, size: usize, closed: bool, basis: []const f64, share: f64, reach: f64) Error!Seen {
    const n: usize = pencil.pattern.unknownCount();
    const ritz = try arena.alloc(Complex, size);
    try eigenvaluesOf(kind, arena, h, size, ritz);
    std.mem.sort(Complex, ritz, {}, larger);
    const work = try arena.alloc(Complex, size * (size + 3));
    const x = try arena.alloc(f64, 6 * n);
    const shares = try arena.alloc(f64, 2 * size);
    const standing = try arena.alloc(struct { value: Value, away: f64 }, size);
    var stand: usize = 0;
    const nearest = 1 / ritz[0].magnitude();
    const residual = if (closed) 0 else h.re[size * h.room + size - 1];
    var last: f64 = 0;
    const first = for (ritz, 0..) |mu, index| {
        const away = 1 / mu.magnitude();
        if (!(away <= sight * nearest)) break index;
        // Of a real matrix's pair the other half says the same.
        if (kind == .real and mu.im < 0) {
            last = away;
            continue;
        }
        const s = shift.sub(Complex.init(1, 0).div(mu));
        const y = work[size * size ..][0..size];
        const bend = vectorsOf(h, size, mu, work, y);
        // A value may be off by its residual, by rounding as often as it is sensitive, and by the last bit of every conductance.
        const floor = unit * bend * weighed(kind, pencil, basis, y, x, shares);
        const off = (residual * y[size - 1].magnitude() * @min(bend, 1e3) + 20 * unit * bend / nearest) * away * away + floor;
        // The last bits excuse a value, but not where it is they that make it: a chain of a thousand stages has no eigenvalues to rounding.
        if (!(off <= share * s.magnitude()) and !(off <= 3 * floor and (floor <= share_beside * s.magnitude() or bend <= 1e3))) break index;
        last = away;
        const flat = kind == .real and @abs(s.im) <= off;
        // Nor is one that rounding cannot tell from the origin anywhere else: charge that no conductance takes away.
        const own: Complex = if (s.magnitude() <= off) .init(0, 0) else if (flat) .init(s.re, 0) else s;
        standing[stand] = .{ .value = .{ .s = own, .off = off }, .away = away };
        stand += 1;
    } else size;
    // The disc ends at the last that stands: one beyond it may stand for a root this side of it.
    var radius = if (first == size) (if (closed) reach else last) else if (first == 0) 0 else last + 0.01 * (1 / ritz[first].magnitude() - last);
    radius = @min(radius, reach);
    if (kind == .complex) radius = @min(radius, shift.im);
    while (stand > 0 and standing[stand - 1].away > radius) stand -= 1;
    const values = try gpa.alloc(Value, stand);
    errdefer gpa.free(values);
    for (values, standing[0..stand]) |*value, own| value.* = own.value;
    var beyond: std.ArrayList(Complex) = .empty;
    errdefer beyond.deinit(gpa);
    for (ritz[first..]) |mu| {
        const s = shift.sub(Complex.init(1, 0).div(mu));
        if (s.im >= 0 and std.math.isFinite(s.re) and std.math.isFinite(s.im)) try beyond.append(gpa, s);
    }
    return .{ .values = values, .beyond = try beyond.toOwnedSlice(gpa), .radius = radius };
}

/// `x <- M x` in the pencil's units, `product` scratch of its length.
fn apply(comptime kind: sparse_lu.Element, pencil: Pencil, numeric: *sparse_lu.NumericOf(kind), x: []f64, product: []f64, pool: *exec.Pool) void {
    const n = pencil.pattern.unknownCount();
    for (0..x.len / n) |half| for (x[half * n ..][0..n], pencil.units) |*value, size| {
        value.* *= size;
    };
    @memset(product, 0);
    times(kind, pencil, pencil.b, x, product);
    @memcpy(x, product);
    sparse_lu.solve(numeric, if (kind == .real) x else .{ .re = x[0..n], .im = x[n..] }, pool, pencil.width);
    for (0..x.len / n) |half| for (x[half * n ..][0..n], pencil.units) |*value, size| {
        value.* /= size;
    };
}

/// `product <- product + values x`, by column. Scalar: a column has three entries or four.
fn times(comptime kind: sparse_lu.Element, pencil: Pencil, values: []const f64, x: []const f64, product: []f64) void {
    const n = pencil.pattern.unknownCount();
    const starts = pencil.pattern.column_starts;
    for (0..n) |column| for (starts[column]..starts[column + 1]) |slot| {
        const row = pencil.pattern.row_of[slot].index();
        product[row] += values[slot] * x[column];
        if (kind == .complex) product[n + row] += values[slot] * x[n + column];
    };
}

/// Takes the vectors of `basis` out of `next`, once, and adds what each held to column `column` of `h`, where there is one.
fn orthogonal(comptime kind: sparse_lu.Element, basis: []const f64, next: []f64, h: ?Small, column: usize, scratch: []f64) void {
    const length = next.len;
    const count = basis.len / length;
    const shares = scratch[2 * length ..][0 .. 2 * count];
    const re, const im = .{ shares[0..count], shares[count..] };
    inner(basis, next, re);
    if (kind == .real) {
        combine(basis, re, next, -1);
        if (h) |to| for (re, 0..) |share, row| {
            to.re[row * to.room + column] += share;
        };
        return;
    }
    // `v^H w` of vectors that are a real half and an imaginary one: `v . w`, and `v . (-i w)`.
    const n = length / 2;
    const turned = scratch[0..length];
    @memcpy(turned[0..n], next[n..]);
    for (turned[n..], next[0..n]) |*value, x| value.* = -x;
    inner(basis, turned, im);
    combine(basis, re, next, -1);
    @memset(turned, 0);
    combine(basis, im, turned, 1);
    for (next[0..n], next[n..], turned[0..n], turned[n..]) |*x, *y, p, q| {
        x.* += q;
        y.* -= p;
    }
    if (h) |to| for (re, im, 0..) |p, q, row| {
        to.re[row * to.room + column] += p;
        to.im[row * to.room + column] += q;
    };
}

/// `out[k] = v_k . x` for every vector of `basis`, four at a time in eights whatever the plan's width: one pencil, one
/// answer. With `combine` nearly all of a large pencil's time; `x` stays in L2, the basis streams past it.
fn inner(basis: []const f64, x: []const f64, out: []f64) void {
    const n = x.len;
    const whole = n - n % 8;
    var k: usize = 0;
    while (k < out.len) {
        const abreast: usize = if (k + 4 <= out.len) 4 else 1;
        switch (abreast) {
            inline 1, 4 => |width| {
                var sums: [width]Eight = @splat(@splat(0));
                var at: usize = 0;
                while (at < whole) : (at += 8) {
                    const piece: Eight = x[at..][0..8].*;
                    inline for (&sums, 0..) |*sum, v| sum.* += piece * @as(Eight, basis[(k + v) * n + at ..][0..8].*);
                }
                inline for (sums, 0..) |sum, v| {
                    var total = @reduce(.Add, sum);
                    for (x[whole..], basis[(k + v) * n + whole ..][0 .. n - whole]) |p, q| total += p * q;
                    out[k + v] = total;
                }
            },
            else => unreachable,
        }
        k += abreast;
    }
}

/// `x <- x + sign (shares[0] v_0 + shares[1] v_1 + ...)`, four vectors at a time.
fn combine(basis: []const f64, shares: []const f64, x: []f64, sign: f64) void {
    const n = x.len;
    const whole = n - n % 8;
    var k: usize = 0;
    while (k < shares.len) {
        const abreast: usize = if (k + 4 <= shares.len) 4 else 1;
        switch (abreast) {
            inline 1, 4 => |width| {
                var weights: [width]Eight = undefined;
                inline for (&weights, 0..) |*weight, v| weight.* = @splat(sign * shares[k + v]);
                var at: usize = 0;
                while (at < whole) : (at += 8) {
                    var piece: Eight = x[at..][0..8].*;
                    inline for (weights, 0..) |weight, v| piece += weight * @as(Eight, basis[(k + v) * n + at ..][0..8].*);
                    x[at..][0..8].* = piece;
                }
                for (whole..n) |rest| inline for (0..width) |v| {
                    x[rest] += sign * shares[k + v] * basis[(k + v) * n + rest];
                };
            },
            else => unreachable,
        }
        k += abreast;
    }
}

fn norm(x: []const f64) f64 {
    var square: [1]f64 = undefined;
    inner(x, x, &square);
    return @sqrt(square[0]);
}

/// How much charge moves in the eigenvector `y` of the subspace, against all currents that cancel in it: `| |A| |x| | / |B x|`.
/// `x` and `shares` are scratch, of six vectors and of two times the subspace.
fn weighed(comptime kind: sparse_lu.Element, pencil: Pencil, basis: []const f64, y: []const Complex, x: []f64, shares: []f64) f64 {
    const n: usize = pencil.pattern.unknownCount();
    const length = if (kind == .real) n else 2 * n;
    const re, const im, const sizes, const rows = .{ x[0..n], x[length..][0..n], x[4 * n ..][0..n], x[5 * n ..][0..n] };
    const held = basis[0 .. y.len * length];
    @memset(x[0 .. 2 * length], 0);
    for (y, shares[0..y.len], shares[y.len..]) |weight, *p, *q| {
        p.* = weight.re;
        q.* = weight.im;
    }
    combine(held, shares[0..y.len], x[0..length], 1);
    combine(held, shares[y.len..], x[length..][0..length], 1);
    // Of vectors in halves `V = P + iQ`: `V (a + ib) = (Pa - Qb) + i (Qa + Pb)`.
    if (kind == .complex) for (re, im, x[n..][0..n], x[length + n ..][0..n]) |*p, *q, own, other| {
        p.* -= other;
        q.* += own;
    };
    for (sizes, re, im, pencil.units) |*size, *p, *q, own| {
        p.* *= own;
        q.* *= own;
        size.* = @sqrt(p.* * p.* + q.* * q.*);
    }
    // In volts and in the pencil's units, the larger: what rounding does to a value asks for neither.
    var charges: [2]f64 = .{ 0, 0 };
    for ([_][]const f64{ re, im }) |part| {
        @memset(rows, 0);
        times(.real, pencil, pencil.b, part, rows);
        for (&charges) |*charge| {
            charge.* += norm(rows) * norm(rows);
            for (rows, pencil.units) |*row, own| row.* /= own;
        }
    }
    @memset(rows, 0);
    const starts = pencil.pattern.column_starts;
    for (0..n) |column| for (starts[column]..starts[column + 1]) |slot| {
        rows[pencil.pattern.row_of[slot].index()] += @abs(pencil.a[slot]) * sizes[column];
    };
    var most: f64 = 0;
    for (charges) |charge| {
        most = @max(most, norm(rows) / @sqrt(charge));
        for (rows, pencil.units) |*row, own| row.* /= own;
    }
    return most;
}

/// Larger first; a pair's halves together, the upper first.
fn larger(_: void, x: Complex, y: Complex) bool {
    const a = x.magnitude();
    const b = y.magnitude();
    if (a != b) return a > b;
    if (x.re != y.re) return x.re < y.re;
    return x.im > y.im;
}

/// The eigenvalues of the leading `size` rows of `h`, upper Hessenberg.
fn eigenvaluesOf(comptime kind: sparse_lu.Element, arena: Allocator, h: Small, size: usize, out: []Complex) Error!void {
    const copy = try arena.alloc(f64, 2 * size * size + 2 * size);
    const re, const im = .{ copy[0 .. size * size], copy[size * size ..][0 .. size * size] };
    for (0..size) |row| {
        @memcpy(re[row * size ..][0..size], h.re[row * h.room ..][0..size]);
        @memcpy(im[row * size ..][0..size], h.im[row * h.room ..][0..size]);
    }
    if (kind == .complex) return qr(.{ .re = re, .im = im, .room = size }, size, out);
    const real, const imaginary = .{ copy[2 * size * size ..][0..size], copy[2 * size * size + size ..][0..size] };
    dense_eigen.ofHessenberg(re, size, real, imaginary) catch return error.NoConvergence;
    for (out, real, imaginary) |*value, x, y| value.* = .init(x, y);
}

/// The eigenvalues of a complex upper Hessenberg matrix by the QR iteration with Wilkinson's shift. Destroys it.
fn qr(h: Small, size: usize, out: []Complex) Error!void {
    var turns_left = 30 * size;
    var end = size;
    while (end > 0) {
        var start = end - 1;
        while (start > 0) : (start -= 1) {
            const below = h.at(start, start - 1).magnitude();
            if (below > unit * (h.at(start, start).magnitude() + h.at(start - 1, start - 1).magnitude())) continue;
            h.set(start, start - 1, .init(0, 0));
            break;
        }
        if (start == end - 1) {
            out[start] = h.at(start, start);
            end -= 1;
            continue;
        }
        if (turns_left == 0) return error.NoConvergence;
        turns_left -= 1;
        // The eigenvalue of the last two rows nearer the last entry; one of its own at times, should they turn in a circle.
        const a, const b, const c, const d = .{ h.at(end - 2, end - 2), h.at(end - 2, end - 1), h.at(end - 1, end - 2), h.at(end - 1, end - 1) };
        const half = a.sub(d).mul(.init(0.5, 0));
        const root = std.math.complex.sqrt(half.mul(half).add(b.mul(c)));
        const sum = if (half.add(root).magnitude() > half.sub(root).magnitude()) half.add(root) else half.sub(root);
        const by = if (turns_left % 11 == 10) d.add(.init(c.magnitude(), 0)) else if (sum.magnitude() == 0) d else d.sub(b.mul(c).div(sum));
        turn(h, start, end, by);
    }
}

/// One sweep on rows and columns `start .. end`: `h - by = Q R`, then `R Q + by`, the turn of two rows following that of the two before.
fn turn(h: Small, start: usize, end: usize, by: Complex) void {
    for (start..end) |k| h.set(k, k, h.at(k, k).sub(by));
    var held: struct { c: f64, s: Complex } = undefined;
    for (start..end - 1) |k| {
        const p, const q = .{ h.at(k, k), h.at(k + 1, k) };
        const size = std.math.hypot(p.magnitude(), q.magnitude());
        const phase = if (p.magnitude() == 0) Complex.init(1, 0) else p.mul(.init(1 / p.magnitude(), 0));
        const c = if (size == 0) 1 else p.magnitude() / size;
        const s = if (size == 0) Complex.init(0, 0) else phase.mul(q.conjugate()).mul(.init(1 / size, 0));
        for (k..end) |column| {
            const x, const y = .{ h.at(k, column), h.at(k + 1, column) };
            h.set(k, column, x.mul(.init(c, 0)).add(s.mul(y)));
            h.set(k + 1, column, y.mul(.init(c, 0)).sub(s.conjugate().mul(x)));
        }
        if (k > start) columns(h, start, k + 1, k - 1, held.c, held.s);
        held = .{ .c = c, .s = s };
    }
    columns(h, start, end, end - 2, held.c, held.s);
    for (start..end) |k| h.set(k, k, h.at(k, k).add(by));
}

/// The turn of columns `k` and `k + 1`, in rows `start .. end`.
fn columns(h: Small, start: usize, end: usize, k: usize, c: f64, s: Complex) void {
    for (start..end) |row| {
        const x, const y = .{ h.at(row, k), h.at(row, k + 1) };
        h.set(row, k, x.mul(.init(c, 0)).add(s.conjugate().mul(y)));
        h.set(row, k + 1, y.mul(.init(c, 0)).sub(s.mul(x)));
    }
}

/// The unit eigenvector `y` of `h` for its eigenvalue `mu`, and how sensitive that is: one over the cosine between
/// `y` and the left one, both by one step of inverse iteration on `h - mu` factored with its rows exchanged.
fn vectorsOf(h: Small, size: usize, mu: Complex, work: []Complex, y: []Complex) f64 {
    const u = work[0 .. size * size];
    const factors, const left = .{ work[size * (size + 1) ..][0..size], work[size * (size + 2) ..][0..size] };
    for (0..size) |row| for (0..size) |column| {
        u[row * size + column] = if (column + 1 < row) .init(0, 0) else h.at(row, column);
    };
    var most: f64 = 0;
    for (0..size) |k| {
        u[k * size + k] = u[k * size + k].sub(mu);
        for (u[k * size ..][0..size]) |entry| most = @max(most, @abs(entry.re) + @abs(entry.im));
    }
    const least = Complex.init(unit * most, 0);
    var exchanged: std.StaticBitSet(1024) = .empty;
    assert(size <= 1024);
    for (0..size) |k| {
        const own = u[k * size ..][0..size];
        if (k + 1 < size) {
            const below = u[(k + 1) * size ..][0..size];
            if (below[k].magnitude() > own[k].magnitude()) {
                exchanged.set(k);
                for (own[k..], below[k..]) |*p, *q| std.mem.swap(Complex, p, q);
            }
        }
        if (own[k].magnitude() < least.re) own[k] = least;
        if (k + 1 == size) break;
        const below = u[(k + 1) * size ..][0..size];
        factors[k] = below[k].div(own[k]);
        for (own[k + 1 ..], below[k + 1 ..]) |p, *q| q.* = q.sub(factors[k].mul(p));
    }
    // `U y = 1`, from the last up; `U^H t = 1` from the first down, and the exchanges and factors back.
    var row = size;
    while (row > 0) {
        row -= 1;
        var sum = Complex.init(1, 0);
        for (u[row * size ..][0..size][row + 1 ..], y[row + 1 ..]) |entry, value| sum = sum.sub(entry.mul(value));
        y[row] = sum.div(u[row * size + row]);
        if (y[row].magnitude() > 1e100) for (y[row..]) |*value| {
            value.* = value.mul(.init(1e-100, 0));
        };
    }
    @memset(left, .init(1, 0));
    for (0..size) |k| {
        left[k] = left[k].div(u[k * size + k].conjugate());
        if (left[k].magnitude() > 1e100) for (left) |*value| {
            value.* = value.mul(.init(1e-100, 0));
        };
        for (u[k * size ..][0..size][k + 1 ..], left[k + 1 ..]) |entry, *value| value.* = value.sub(entry.conjugate().mul(left[k]));
    }
    var k = size - 1;
    while (k > 0) {
        k -= 1;
        left[k] = left[k].sub(factors[k].conjugate().mul(left[k + 1]));
        if (exchanged.isSet(k)) std.mem.swap(Complex, &left[k], &left[k + 1]);
    }
    var sizes: [2]f64 = .{ 0, 0 };
    var together = Complex.init(0, 0);
    for (y, left) |p, q| {
        sizes[0] += p.re * p.re + p.im * p.im;
        sizes[1] += q.re * q.re + q.im * q.im;
        together = together.add(q.conjugate().mul(p));
    }
    const scale = 1 / @sqrt(sizes[0]);
    for (y) |*value| value.* = value.mul(.init(scale, 0));
    return @sqrt(sizes[0]) * @sqrt(sizes[1]) / together.magnitude();
}
