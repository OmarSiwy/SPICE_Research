//! Flexible GMRES on a lane batch, one Arnoldi step at a time: each lane's
//! scaled right-hand side in, then each step's scaled operator image of the
//! lane's latest direction; the lane's basis, its Hessenberg matrix in
//! Givens-rotated form and its residual estimate out, and at the end the
//! combination of its directions that minimises its residual. The caller
//! owns the loop: it applies the preconditioner to `vector(j)` into
//! `direction(j)` and the operator to that, then calls `arnoldi`, so the
//! operator and the preconditioner stay the caller's (flexible: a
//! direction is stored, not recomputed). Every lane runs on its own
//! numbers in a fixed order: a lane's bytes do not depend on the width, the
//! workers or the other lanes, and a lane that stops keeps its state while
//! the others go on. Dot products sum in eight interleaved partial sums
//! (entry `e` into sum `e mod 8`, combined pairwise), the one order at
//! every width.
//! Cites: Saad, "A flexible inner-outer preconditioned GMRES algorithm",
//! SIAM J. Sci. Comput. 14(2), 1993 (FGMRES: the directions stored);
//! Saad and Schultz, SIAM J. Sci. Stat. Comput. 7(3), 1986 (Arnoldi with
//! modified Gram-Schmidt, Givens QR); ESpice `main` `src/solver/gmres.zig`
//! and `src/solver/kernels/gmres.zig` at 9578555 (the workspace, the
//! rotation by `hypot`, the singular triangle's floor; docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const Space = struct`: one lane batch's Krylov workspace.
//!     - `pub fn init(gpa: Allocator, n: u32, depth: u16, lane_count: u32) Allocator.Error!Space`
//!     - `pub fn deinit(space: *Space, gpa: Allocator) void`
//!     - `pub fn vector(space: Space, k: usize) []f64`, `pub fn direction(space: Space, k: usize) []f64`
//!     - `pub fn start(space: *Space, scaled: []const f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn startNorm(space: Space, lane: usize) f64`
//!     - `pub fn arnoldi(space: *Space, j: u16, image: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn running(space: Space) bool`
//!     - `pub fn combine(space: *Space, x: []f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn dot(comptime F: type, a: []const f64, b: []const f64, n: usize, lane_count: usize, first: usize) F.V`
//! - `pub fn orthogonalisationPairs(steps: u64, n: u64) u64`: the multiply-adds of `steps` Arnoldi steps.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const exec = @import("exec");
const groups = @import("../groups.zig");
const laneIndex = core.lanes.laneIndex;

/// The Krylov workspace of one lane batch: per lane `depth + 1` basis
/// vectors and `depth` directions of `n` entries (lanes adjacent, vector
/// `k` at entries `k n .. (k + 1) n`), the rotated Hessenberg matrix
/// (entry `(i, j)` at `i depth + j`), the rotations, the rotated right-hand
/// side and the steps taken. Lane `l` is done once `active[l]` is false;
/// `converged[l]` then says whether its estimate reached 1.
pub const Space = struct {
    n: u32,
    depth: u16,
    lane_count: u32,
    /// The one allocation the eight planes below are parts of.
    memory: []f64,
    basis: []f64,
    directions: []f64,
    hessenberg: []f64,
    cosines: []f64,
    sines: []f64,
    rotated: []f64,
    coefficients: []f64,
    /// Per lane: the residual estimate after its last step, |rotated[steps]|.
    estimate: []f64,
    /// Per lane: Arnoldi steps taken.
    steps: []u16,
    active: []bool,
    converged: []bool,

    /// Allocates the workspace of `lane_count` lanes of `n` unknowns for
    /// `depth` steps. Caller owns the result and must `deinit` it with `gpa`.
    /// Asserts that `n`, `depth` and `lane_count` are at least 1.
    pub fn init(gpa: Allocator, n: u32, depth: u16, lane_count: u32) Allocator.Error!Space {
        assert(n >= 1);
        assert(depth >= 1);
        assert(lane_count >= 1);
        const m: usize = depth;
        const lanes: usize = lane_count;
        const vectors = (2 * m + 1) * n * lanes;
        const small = ((m + 1) * m + 3 * m + 1 + 1 + m) * lanes;
        const memory = try gpa.alloc(f64, vectors + small);
        errdefer gpa.free(memory);
        const steps = try gpa.alloc(u16, lanes);
        errdefer gpa.free(steps);
        const flags = try gpa.alloc(bool, 2 * lanes);
        var rest = memory;
        const space: Space = .{
            .n = n,
            .depth = depth,
            .lane_count = lane_count,
            .memory = memory,
            .basis = take(&rest, (m + 1) * n * lanes),
            .directions = take(&rest, m * n * lanes),
            .hessenberg = take(&rest, (m + 1) * m * lanes),
            .cosines = take(&rest, m * lanes),
            .sines = take(&rest, m * lanes),
            .rotated = take(&rest, (m + 1) * lanes),
            .coefficients = take(&rest, m * lanes),
            .estimate = take(&rest, lanes),
            .steps = steps,
            .active = flags[0..lanes],
            .converged = flags[lanes..],
        };
        assert(rest.len == 0);
        @memset(space.steps, 0);
        @memset(flags, false);
        return space;
    }

    /// Frees what `init` allocated.
    pub fn deinit(space: *Space, gpa: Allocator) void {
        assert(space.steps.len == space.lane_count);
        gpa.free(space.memory);
        gpa.free(space.steps);
        gpa.free(space.active.ptr[0 .. 2 * @as(usize, space.lane_count)]);
        space.* = undefined;
    }

    /// Basis vector `k` of every lane, lanes adjacent.
    /// Asserts that `k <= depth`.
    pub fn vector(space: Space, k: usize) []f64 {
        assert(k <= space.depth);
        const size = @as(usize, space.n) * space.lane_count;
        return space.basis[k * size ..][0..size];
    }

    /// Direction `k` (the preconditioner's image of vector `k`) of every lane.
    /// Asserts that `k < depth`.
    pub fn direction(space: Space, k: usize) []f64 {
        assert(k < space.depth);
        const size = @as(usize, space.n) * space.lane_count;
        return space.directions[k * size ..][0..size];
    }

    /// Starts every lane from zero on its scaled right-hand side: a lane
    /// whose norm is at most 1 is done and converged with no step, one
    /// whose norm is not finite is done and not converged, and every other
    /// is active with `vector(0)` its right-hand side over its norm.
    /// Asserts one entry per unknown and lane.
    pub fn start(space: *Space, scaled: []const f64, pool: *exec.Pool, width: exec.Width) void {
        assert(scaled.len == @as(usize, space.n) * space.lane_count);
        @memset(space.steps, 0);
        const Context = struct { space: *Space, scaled: []const f64 };
        groups.run(pool, width, space.lane_count, &Context{ .space = space, .scaled = scaled }, struct {
            fn group(comptime F: type, context: *const Context, first: usize) void {
                const work = context.space;
                const lanes = work.lane_count;
                const norm = @sqrt(dot(F, context.scaled, context.scaled, work.n, lanes, first));
                const v0 = work.vector(0);
                const reciprocal = F.splat(1) / norm;
                for (0..work.n) |entry| {
                    const at = laneIndex(entry, first, lanes);
                    F.store(v0, at, F.load(context.scaled, at) * reciprocal);
                }
                for (0..F.width) |offset| {
                    const lane = first + offset;
                    const beta = F.lane(norm, offset);
                    work.rotated[lane] = beta;
                    work.estimate[lane] = beta;
                    work.converged[lane] = beta <= 1;
                    work.active[lane] = std.math.isFinite(beta) and beta > 1;
                }
            }
        }.group);
    }

    /// The norm of what lane `lane` started from: the rotations since then keep it.
    pub fn startNorm(space: Space, lane: usize) f64 {
        var sum: f64 = 0;
        for (0..space.steps[lane] + 1) |k| {
            const part = space.rotated[laneIndex(k, lane, space.lane_count)];
            sum += part * part;
        }
        return @sqrt(sum);
    }

    /// Step `j` of every active lane, `image` holding the scaled operator
    /// applied to `direction(j)` (overwritten): orthogonalised against
    /// vectors 0 to `j` by modified Gram-Schmidt into column `j`, its norm
    /// below, normalised into `vector(j + 1)`; the earlier rotations and a
    /// new one applied, and the estimate updated. A lane whose estimate
    /// reaches 1 is done and converged; one that breaks down above it, or
    /// takes its last step above it, is done and not converged. A lane
    /// that is done keeps its state; its vectors past its steps are scratch.
    /// Asserts that `j` is the next step of every active lane.
    pub fn arnoldi(space: *Space, j: u16, image: []f64, pool: *exec.Pool, width: exec.Width) void {
        assert(j < space.depth);
        assert(image.len == @as(usize, space.n) * space.lane_count);
        const Context = struct { space: *Space, image: []f64, j: u16 };
        groups.run(pool, width, space.lane_count, &Context{ .space = space, .image = image, .j = j }, struct {
            fn group(comptime F: type, context: *const Context, first: usize) void {
                const work = context.space;
                const step = context.j;
                const lanes = work.lane_count;
                const m: usize = work.depth;
                const w = context.image;
                for (0..@as(usize, step) + 1) |i| {
                    const v = work.vector(i);
                    const h = dot(F, w, v, work.n, lanes, first);
                    F.store(work.hessenberg, laneIndex(i * m + step, first, lanes), h);
                    for (0..work.n) |entry| {
                        const at = laneIndex(entry, first, lanes);
                        F.store(w, at, F.load(w, at) - h * F.load(v, at));
                    }
                }
                const norm = @sqrt(dot(F, w, w, work.n, lanes, first));
                F.store(work.hessenberg, laneIndex((@as(usize, step) + 1) * m + step, first, lanes), norm);
                const next = work.vector(@as(usize, step) + 1);
                const reciprocal = F.splat(1) / norm;
                for (0..work.n) |entry| {
                    const at = laneIndex(entry, first, lanes);
                    F.store(next, at, F.load(w, at) * reciprocal);
                }
                for (first..first + F.width) |lane| {
                    if (work.active[lane]) rotate(work, step, lane);
                }
            }
        }.group);
    }

    /// Whether any lane is still active.
    pub fn running(space: Space) bool {
        return std.mem.findScalar(bool, space.active, true) != null;
    }

    /// Writes into `x` each lane's combination of its directions that
    /// minimises its estimate: the triangle of its rotated Hessenberg
    /// solved for its coefficients, then `x = sum of coefficient k times
    /// direction k` over its steps, in step order; zero for a lane with no
    /// step. A diagonal at or below `f64` epsilon times the triangle's
    /// largest sets its coefficient to zero (a singular operator).
    /// Asserts one entry per unknown and lane, and that no lane is active.
    pub fn combine(space: *Space, x: []f64, pool: *exec.Pool, width: exec.Width) void {
        assert(x.len == @as(usize, space.n) * space.lane_count);
        assert(!space.running());
        for (0..space.lane_count) |lane| solveTriangle(space, lane);
        const Context = struct { space: *Space, x: []f64 };
        groups.run(pool, width, space.lane_count, &Context{ .space = space, .x = x }, struct {
            fn group(comptime F: type, context: *const Context, first: usize) void {
                const work = context.space;
                const lanes = work.lane_count;
                var deepest: usize = 0;
                for (work.steps[first..][0..F.width]) |steps| deepest = @max(deepest, steps);
                for (0..work.n) |entry| F.store(context.x, laneIndex(entry, first, lanes), F.splat(0));
                for (0..deepest) |k| {
                    // A lane past its own steps adds nothing: its direction there is scratch.
                    var within: [F.width]bool = undefined;
                    for (&within, work.steps[first..][0..F.width]) |*flag, steps| flag.* = k < steps;
                    const mask: F.Mask = if (F.width == 1) within[0] else @bitCast(@as(@Vector(F.width, bool), within));
                    const y = F.load(work.coefficients, laneIndex(k, first, lanes));
                    const z = work.direction(k);
                    for (0..work.n) |entry| {
                        const at = laneIndex(entry, first, lanes);
                        const sum = F.load(context.x, at);
                        F.store(context.x, at, F.select(mask, sum + y * F.load(z, at), sum));
                    }
                }
            }
        }.group);
    }
};

/// The dot product of lanes `first .. first + F.width` of two planes of `n`
/// entries each: entry `e` into partial sum `e mod 8`, the eight combined
/// pairwise. The same order at every width; one lane alone reads its
/// entries eight at a time.
/// Asserts that both planes hold `n` entries per lane.
pub fn dot(comptime F: type, a: []const f64, b: []const f64, n: usize, lane_count: usize, first: usize) F.V {
    assert(a.len >= n * lane_count);
    assert(b.len >= n * lane_count);
    var sums: [8]F.V = @splat(F.splat(0));
    var entry: usize = 0;
    // One lane alone: the eight partial sums are one vector of eight.
    if (comptime F.width == 1) if (lane_count == 1) {
        var eight: @Vector(8, f64) = @splat(0);
        while (entry + 8 <= n) : (entry += 8) {
            const left: @Vector(8, f64) = a[entry..][0..8].*;
            const right: @Vector(8, f64) = b[entry..][0..8].*;
            eight += left * right;
        }
        sums = eight;
    };
    while (entry < n) : (entry += 1) {
        const at = laneIndex(entry, first, lane_count);
        sums[entry % 8] += F.load(a, at) * F.load(b, at);
    }
    return ((sums[0] + sums[1]) + (sums[2] + sums[3])) + ((sums[4] + sums[5]) + (sums[6] + sums[7]));
}

/// The multiply-adds of `steps` Arnoldi steps on `n` unknowns, one lane:
/// step `j` takes `j + 1` dot products and updates, a norm and a scaling,
/// and the combination one update per step.
pub fn orthogonalisationPairs(steps: u64, n: u64) u64 {
    return n * (steps * (steps + 1) + 3 * steps);
}

// ---- private ----


/// The rotations of lane `lane` applied to column `j`, a new one zeroing
/// the entry below the diagonal, the rotated right-hand side and estimate
/// updated, and the lane's state: done once its estimate reaches 1, or
/// when it breaks down or takes its last step above it.
fn rotate(space: *Space, j: u16, lane: usize) void {
    const lanes: usize = space.lane_count;
    const m: usize = space.depth;
    const column: usize = j;
    assert(space.steps[lane] == j);
    const h = space.hessenberg;
    for (0..column) |i| {
        const c = space.cosines[laneIndex(i, lane, lanes)];
        const s = space.sines[laneIndex(i, lane, lanes)];
        const upper = h[laneIndex(i * m + column, lane, lanes)];
        const lower = h[laneIndex((i + 1) * m + column, lane, lanes)];
        h[laneIndex(i * m + column, lane, lanes)] = c * upper + s * lower;
        h[laneIndex((i + 1) * m + column, lane, lanes)] = -s * upper + c * lower;
    }
    const diagonal = h[laneIndex(column * m + column, lane, lanes)];
    const below = h[laneIndex((column + 1) * m + column, lane, lanes)];
    const broke = below == 0;
    // c and s with [c s; -s c] [diagonal; below] = [r; 0], by `hypot` so the squares cannot under- or overflow.
    const r = std.math.hypot(diagonal, below);
    const c: f64 = if (below == 0) 1 else if (diagonal == 0) 0 else diagonal / r;
    const s: f64 = if (below == 0) 0 else if (diagonal == 0) std.math.sign(below) else below / r;
    space.cosines[laneIndex(column, lane, lanes)] = c;
    space.sines[laneIndex(column, lane, lanes)] = s;
    h[laneIndex(column * m + column, lane, lanes)] = c * diagonal + s * below;
    h[laneIndex((column + 1) * m + column, lane, lanes)] = 0;
    const g = space.rotated[laneIndex(column, lane, lanes)];
    space.rotated[laneIndex(column, lane, lanes)] = c * g;
    space.rotated[laneIndex(column + 1, lane, lanes)] = -s * g;
    const estimate = @abs(space.rotated[laneIndex(column + 1, lane, lanes)]);
    space.estimate[lane] = estimate;
    space.steps[lane] = j + 1;
    const reached = estimate <= 1;
    space.converged[lane] = reached;
    space.active[lane] = !reached and !broke and j + 1 < space.depth and std.math.isFinite(estimate);
}

/// The coefficients of lane `lane`: its rotated Hessenberg triangle over
/// its steps solved against its rotated right-hand side, from the last row.
fn solveTriangle(space: *Space, lane: usize) void {
    const lanes: usize = space.lane_count;
    const m: usize = space.depth;
    const k: usize = space.steps[lane];
    assert(k <= m);
    const h = space.hessenberg;
    var largest: f64 = 0;
    for (0..k) |i| largest = @max(largest, @abs(h[laneIndex(i * m + i, lane, lanes)]));
    const floor = std.math.floatEps(f64) * largest;
    var row = k;
    while (row > 0) {
        row -= 1;
        var sum = space.rotated[laneIndex(row, lane, lanes)];
        for (row + 1..k) |column| sum -= h[laneIndex(row * m + column, lane, lanes)] * space.coefficients[laneIndex(column, lane, lanes)];
        const pivot = h[laneIndex(row * m + row, lane, lanes)];
        space.coefficients[laneIndex(row, lane, lanes)] = if (@abs(pivot) <= floor) 0 else sum / pivot;
    }
}

// ---- tests ----

const testing = std.testing;

test dot {
    // Oracle: the eight partial sums written out by hand for one lane, and the
    // lane-vector instantiation equal to the one-lane one bitwise at every length
    // from 0 to three times eight, the tail included.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xd07);
    const random = prng.random();
    const lanes = 4;
    for (0..25) |n| {
        const a = try gpa.alloc(f64, n * lanes);
        defer gpa.free(a);
        const b = try gpa.alloc(f64, n * lanes);
        defer gpa.free(b);
        for (a, b) |*x, *y| {
            x.* = random.float(f64) * 2 - 1;
            y.* = random.float(f64) * 1e3 - 5e2;
        }
        const wide: [4]f64 = dot(core.lanes.Lanes(f64, 4), a, b, n, lanes, 0);
        for (0..lanes) |lane| {
            const one_a = try gpa.alloc(f64, n);
            defer gpa.free(one_a);
            const one_b = try gpa.alloc(f64, n);
            defer gpa.free(one_b);
            for (0..n) |entry| {
                one_a[entry] = a[laneIndex(entry, lane, lanes)];
                one_b[entry] = b[laneIndex(entry, lane, lanes)];
            }
            var sums: [8]f64 = @splat(0);
            for (0..n) |entry| sums[entry % 8] += one_a[entry] * one_b[entry];
            const by_hand = ((sums[0] + sums[1]) + (sums[2] + sums[3])) + ((sums[4] + sums[5]) + (sums[6] + sums[7]));
            const alone = dot(core.lanes.Lanes(f64, 1), one_a, one_b, n, 1, 0);
            try testing.expectEqual(@as(u64, @bitCast(by_hand)), @as(u64, @bitCast(alone)));
            try testing.expectEqual(@as(u64, @bitCast(by_hand)), @as(u64, @bitCast(wide[lane])));
        }
    }
}
