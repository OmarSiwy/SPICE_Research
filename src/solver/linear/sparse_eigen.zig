//! The finite eigenvalues of a large sparse pencil nearest a point: a factor
//! of `K = A + sigma B` and `B` on its own pattern in; the `s` nearest `sigma`
//! with `det(A + s B) = 0`, nearest first, out. `s = sigma - 1 / mu` for the
//! eigenvalues `mu` of `M = K^-1 B`, so the nearest are the largest `mu`, which
//! is what Arnoldi's subspace finds first; an infinite `s` is `mu = 0` and is
//! never sought. The subspace grows, every vector orthogonal to all before it,
//! until the wanted values stand (`Settings.tolerance`), with no restart. One
//! start sees one copy of a repeated value, and a circuit of equal cells has
//! many: so the values found are deflated and a new start is taken, until one
//! finds nothing nearer than what is kept. What is deflated is the subspace of the
//! values, not their vectors, which for equal stages in a row are all but one. *It is for a pencil without long
//! chains at infinity:* `eps^(1/k)` of a chain of `k` is a ring of values that
//! are none. `pencil.zig` cuts them off first and tests what comes out.
//! Cites: Saad, Numerical Methods for Large Eigenvalue Problems, 2nd ed., 6.2
//! (Arnoldi), 5.2 and 6.2.3 (deflation), 8.1 (shift and invert); Wilkinson, The
//! Algebraic Eigenvalue Problem, 7.11 (Hyman's recurrence); docs/DECISIONS.md
//! SS13.
//!
//! Contents:
//! - `pub const Pencil = struct`: what the shifted pencil is applied by.
//! - `pub const Settings = struct`: how many, and how well.
//! - `pub const Error`: why no eigenvalues came out.
//! - `pub const infinite_share`: how far beyond the nearest a shift sees.
//! - `pub fn nearest(gpa: Allocator, pencil: Pencil, settings: Settings, out: []std.math.Complex(f64), pool: *exec.Pool, width: exec.Width) Error!usize`
//! - `pub fn inner(a: []const f64, b: []const f64) f64`
//! - `pub fn vectorOf(h: []const f64, room: usize, size: usize, mu: Complex, before: ?[]Complex, y: []Complex) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const sparse_lu = @import("sparse_lu/root.zig");
const dense_eigen = @import("dense_eigen.zig");
const apply = @import("apply.zig").apply;

/// The shifted pencil as its inverse is applied.
pub const Pencil = struct {
    /// A factor of `A + shift B`, one lane.
    factor: *sparse_lu.Numeric,
    shift: f64,
    pattern: core.pattern.Pattern,
    /// `B`'s values on `pattern`.
    values: []const f64,
};

/// How many eigenvalues are wanted, and how well.
pub const Settings = struct {
    wanted: u32,
    /// The residual a value may have, over its size.
    tolerance: f64 = 1e-11,
    /// The most vectors one start may take.
    vectors_max: u32 = 600,
};

/// Why no eigenvalues came out.
pub const Error = Allocator.Error || error{
    /// The wanted values did not settle within `Settings.vectors_max`.
    NoConvergence,
};

/// A `mu` under this share of the largest is taken for infinity's: an
/// infinite eigenvalue on a chain of two comes out of rounding at about
/// 1.5e-8. What is farther `pencil.zig` asks another shift for (DECISIONS SS15).
pub const infinite_share = 1e-6;

/// A complex number.
const Complex = std.math.Complex(f64);
const Eight = @Vector(8, f64);

/// One pencil's search: its operator, and the basis of what is deflated.
const Search = struct {
    gpa: Allocator,
    pencil: Pencil,
    n: usize,
    pool: *exec.Pool,
    width: exec.Width,
    /// `B x`, scratch of the operator.
    product: []f64,
    /// Orthonormal vectors that span the values kept, `n` each.
    locked: std.ArrayList(f64) = .empty,

    fn deinit(search: *Search) void {
        search.gpa.free(search.product);
        search.locked.deinit(search.gpa);
    }

    /// `x <- M x`, then without what is locked.
    fn step(search: *Search, x: []f64) void {
        apply(search.pencil.pattern, search.pencil.values, x, search.product, 1, search.pool, search.width);
        @memcpy(x, search.product);
        sparse_lu.solve(search.pencil.factor, x, search.pool, search.width);
        search.unlock(x);
    }

    /// Takes the locked vectors out of `x`, twice, which is enough (Saad 1.4).
    fn unlock(search: *Search, x: []f64) void {
        for (0..2) |_| {
            var first: usize = 0;
            while (first < search.locked.items.len) : (first += search.n) _ = remove(x, search.locked.items[first..][0..search.n]);
        }
    }

    /// One start: grows its subspace until every value nearer than the
    /// farthest wanted has settled, keeps those that have and locks them.
    /// Returns whether another start may find more.
    fn run(search: *Search, random: std.Random, settings: Settings, limit: usize, largest: *f64, kept: *std.ArrayList(Complex)) Error!bool {
        const gpa = search.gpa;
        const n = search.n;
        const room = @min(limit, n - search.locked.items.len / n);
        if (room == 0) return false;
        var basis: std.ArrayList(f64) = .empty;
        defer basis.deinit(gpa);
        const h = try gpa.alloc(f64, (room + 1) * room);
        defer gpa.free(h);
        @memset(h, 0);
        const values = try gpa.alloc(Complex, room);
        defer gpa.free(values);

        // A start with nothing of infinity's in it: a random vector through M.
        try basis.resize(gpa, n);
        for (basis.items) |*value| value.* = random.floatNorm(f64);
        search.step(basis.items);
        search.step(basis.items);
        const opening = norm(basis.items);
        if (!(opening > 0)) return false;
        for (basis.items) |*value| value.* /= opening;

        var size: usize = 0;
        while (size < room) {
            try basis.resize(gpa, (size + 2) * n);
            const next = basis.items[(size + 1) * n ..][0..n];
            @memcpy(next, basis.items[size * n ..][0..n]);
            search.step(next);
            const before = norm(next);
            for (0..2) |_| for (0..size + 1) |row| {
                h[row * room + size] += remove(next, basis.items[row * n ..][0..n]);
            };
            const left = norm(next);
            size += 1;
            // The subspace closes on itself: what it holds is exact.
            const closed = !(left > 1e-14 * before);
            h[size * room + size - 1] = if (closed) 0 else left;
            if (!closed) for (next) |*value| {
                value.* /= left;
            };
            if (!closed and size % stride != 0 and size != room) continue;
            try eigenvaluesOf(gpa, h, room, size, values[0..size]);
            std.mem.sort(Complex, values[0..size], {}, larger);
            largest.* = @max(largest.*, values[0].magnitude());
            // What a value must exceed to matter: infinity's share, and the farthest kept once there are enough.
            var floor = infinite_share * largest.*;
            if (kept.items.len >= settings.wanted) {
                std.mem.sort(Complex, kept.items, {}, larger);
                floor = @max(floor, kept.items[settings.wanted - 1].magnitude() * (1 + tie));
            }
            const short = settings.wanted -| kept.items.len;
            var settled: usize = 0;
            const all = while (settled < size) : (settled += 1) {
                const mu = values[settled];
                if (mu.magnitude() <= floor) break true;
                if (short > 0 and settled > short) break true; // enough, a pair's second half with them
                if (!closed and h[size * room + size - 1] * try lastOf(gpa, h, room, size, mu) > settings.tolerance * mu.magnitude()) break false;
            } else true;
            if (!all) {
                if (size == room and room < n) return error.NoConvergence;
                if (size < room) continue;
            }
            if (settled == 0) return false;
            if (values[settled - 1].im < 0) settled -= 1; // a lower half without its upper is one too many
            const chain = try gpa.alloc(Complex, 2 * size);
            defer gpa.free(chain);
            var y, var last = .{ chain[0..size], chain[size..] };
            @memset(last, .init(0, 0));
            const held = search.locked.items.len;
            for (values[0..settled]) |mu| {
                // Of a pair the first half's vector holds both, so the second is locked by it, and only in the chain.
                const second = mu.im > 0;
                vectorOf(h, room, size, mu, if (second) last else null, y);
                if (!second and !try search.lock(basis.items, y, mu.im != 0)) {
                    vectorOf(h, room, size, mu, last, y);
                    // Nor a direction in the chain: another copy of one locked, which the next start finds afresh.
                    if (!try search.lock(basis.items, y, mu.im != 0)) break;
                }
                try kept.append(gpa, mu);
                std.mem.swap([]Complex, &y, &last);
            }
            if (search.locked.items.len == held) return error.NoConvergence;
            return true;
        }
        unreachable;
    }

    /// Locks `y`, a vector in the subspace: its real part and, of a pair, its
    /// imaginary one. False, with nothing locked, where the vectors locked already all but hold it.
    fn lock(search: *Search, basis: []const f64, y: []const Complex, pair: bool) Allocator.Error!bool {
        const n = search.n;
        const held = search.locked.items.len;
        for (0..@as(usize, 1) + @intFromBool(pair)) |part| {
            const x = try search.locked.addManyAsSlice(search.gpa, n);
            @memset(x, 0);
            for (y, 0..) |weight, row| {
                const share = if (part == 0) weight.re else weight.im;
                for (x, basis[row * n ..][0..n]) |*value, v| value.* += share * v;
            }
            search.locked.items.len -= n;
            const first = norm(x);
            search.unlock(x);
            const left = norm(x);
            if (!(left > own_share * first)) {
                search.locked.items.len = held;
                return false;
            }
            for (x) |*value| value.* /= left;
            search.locked.items.len += n;
        }
        return true;
    }
};

/// The least a vector may have of its own beside those locked: less, and the digits of what is left are few.
const own_share = 1e-3;

/// Two sizes closer than this are one: a tie of the farthest kept.
const tie = 1e-9;

/// Vectors between two looks at the values.
const stride = 16;

/// Writes the eigenvalues nearest `pencil.shift`, nearest first, into `out`
/// and returns how many: `settings.wanted`, one more where a conjugate pair
/// would be cut, or fewer where the pencil has no more within `1 /
/// infinite_share` times the nearest one's distance. A value repeated counts as
/// often as it is one. The start vectors are fixed, so a pencil has one answer. Allocates
/// its vectors from `gpa` and frees them. Errors: `NoConvergence`, `OutOfMemory`.
/// Asserts that something is wanted and that `out` holds one more.
pub fn nearest(gpa: Allocator, pencil: Pencil, settings: Settings, out: []Complex, pool: *exec.Pool, width: exec.Width) Error!usize {
    const n = pencil.pattern.unknownCount();
    assert(settings.wanted >= 1);
    assert(out.len > settings.wanted);
    assert(pencil.factor.lane_count == 1);
    const limit: usize = @min(settings.vectors_max, n);
    var search: Search = .{
        .gpa = gpa,
        .pencil = pencil,
        .n = n,
        .pool = pool,
        .width = width,
        .product = try gpa.alloc(f64, n),
    };
    defer search.deinit();
    // The values kept, by size, and an orthonormal basis of what they span.
    var kept: std.ArrayList(Complex) = .empty;
    defer kept.deinit(gpa);
    var random: std.Random.DefaultPrng = .init(0x5eed);
    var largest: f64 = 0;
    while (true) {
        const found = try search.run(random.random(), settings, limit, &largest, &kept);
        // Nothing new that is nearer than the farthest wanted, or nothing left.
        if (!found) break;
    }
    std.mem.sort(Complex, kept.items, {}, larger);
    var count: usize = 0;
    for (kept.items) |mu| {
        // A pair is never cut: its upper half stands next to its lower.
        if (count >= settings.wanted and !(count == settings.wanted and kept.items[count - 1].im < 0)) break;
        out[count] = Complex.init(pencil.shift, 0).sub(Complex.init(1, 0).div(mu));
        count += 1;
    }
    return count;
}

/// `a . b`, summed in eights whatever the plan's width: one pencil, one answer.
pub fn inner(a: []const f64, b: []const f64) f64 {
    assert(a.len == b.len);
    const whole = a.len - a.len % 8;
    var sums: Eight = @splat(0);
    var at: usize = 0;
    while (at < whole) : (at += 8) sums += @as(Eight, a[at..][0..8].*) * @as(Eight, b[at..][0..8].*);
    var sum = @reduce(.Add, sums);
    for (a[whole..], b[whole..]) |x, y| sum += x * y;
    return sum;
}

/// The unit vector `y` of `mu` in the subspace, by Hyman's recurrence from its
/// last entry up, scaled as it grows. After a vector `before` of other values, the
/// next of their chain: `(H - mu) y = before`, a divided difference of the vectors
/// by their values. It has a direction of its own where the vectors themselves
/// have not, as those of four equal stages. Scales `before`.
pub fn vectorOf(h: []const f64, room: usize, size: usize, mu: Complex, before: ?[]Complex, y: []Complex) void {
    y[size - 1] = .init(if (before == null) 1 else 0, 0);
    var row = size - 1;
    while (row > 0) : (row -= 1) {
        var sum = mu.mul(y[row]);
        if (before) |rest| sum = sum.add(rest[row]);
        for (row..size) |column| {
            const entry = h[row * room + column];
            sum = .init(sum.re - entry * y[column].re, sum.im - entry * y[column].im);
        }
        const below = h[row * room + row - 1];
        y[row - 1] = .init(sum.re / below, sum.im / below);
        const size_now = y[row - 1].magnitude();
        if (size_now > 1e100) for ([_][]Complex{ y[row - 1 ..], if (before) |rest| rest[0..row] else &.{} }) |part| for (part) |*value| {
            value.* = .init(value.re / size_now, value.im / size_now);
        };
    }
    var total: f64 = 0;
    for (y) |value| total += value.re * value.re + value.im * value.im;
    const scale = 1 / @sqrt(total);
    for (y) |*value| value.* = .init(value.re * scale, value.im * scale);
}

// ---- private ----

/// The eigenvalues of the leading `size` rows of `h`, `room` wide.
fn eigenvaluesOf(gpa: Allocator, h: []const f64, room: usize, size: usize, out: []Complex) Error!void {
    const copy = try gpa.alloc(f64, size * size + 2 * size);
    defer gpa.free(copy);
    for (0..size) |row| @memcpy(copy[row * size ..][0..size], h[row * room ..][0..size]);
    dense_eigen.ofHessenberg(copy[0 .. size * size], size, copy[size * size ..][0..size], copy[size * size + size ..]) catch return error.NoConvergence;
    for (out, copy[size * size ..][0..size], copy[size * size + size ..]) |*value, re, im| value.* = .init(re, im);
}

/// The share of `mu`'s vector in the last direction: `|y_last| / |y|`.
fn lastOf(gpa: Allocator, h: []const f64, room: usize, size: usize, mu: Complex) Allocator.Error!f64 {
    const y = try gpa.alloc(Complex, size);
    defer gpa.free(y);
    vectorOf(h, room, size, mu, null, y);
    return y[size - 1].magnitude();
}

/// Larger first; a pair's halves together, the lower first.
fn larger(_: void, x: Complex, y: Complex) bool {
    const a = x.magnitude();
    const b = y.magnitude();
    if (a != b) return a > b;
    if (x.re != y.re) return x.re < y.re;
    return x.im < y.im;
}

/// `x <- x - (v . x) v`; returns `v . x`. With `inner`, nearly all of a large pencil's time.
fn remove(x: []f64, v: []const f64) f64 {
    const share = inner(x, v);
    const whole = x.len - x.len % 8;
    var at: usize = 0;
    while (at < whole) : (at += 8) x[at..][0..8].* = @as(Eight, x[at..][0..8].*) - @as(Eight, @splat(share)) * @as(Eight, v[at..][0..8].*);
    for (x[whole..], v[whole..]) |*value, b| value.* -= share * b;
    return share;
}

fn norm(x: []const f64) f64 {
    return @sqrt(inner(x, x));
}
