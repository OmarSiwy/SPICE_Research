//! Dense LU with partial pivoting, lane-batched: one sparsity pattern in
//! (the symbolic part, built once and shared by every lane), then per lane
//! batch the pattern's values of N matrices in, their factors, pivots,
//! growth and condition estimates out, and right-hand sides solved in
//! place. Every lane is factored on its own, with its own pivot sequence,
//! so a lane batch at SIMD width W gives each lane the bytes the width-1
//! instantiation gives it alone. All value arrays use the batched layout,
//! the lanes of one entry adjacent.
//! The stand-in direct solver of the slice: ESpice measured dense LU 2 to 4
//! times slower than sparse replay at small n (`07-prior-work.md`), and the
//! sparse factor with frozen-pattern replay is the reference path once it
//! is ported (`sparse_lu.zig`, `lu_replay.zig`).
//! Cites: Golub and Van Loan, Matrix Computations, algorithm 3.4.1 (outer-
//! product Gaussian elimination with partial pivoting, the row swap over
//! every column); build brief 4.6; docs/ARCHITECTURE.md section 6.6.
//!
//! Contents:
//! - `pub const provides`, `pub const lever`: the operator's declarations.
//! - `pub const unknowns_max`: the largest system it factors.
//! - `pub const Symbolic = struct`: the dense position of every slot, and the factor's shape.
//!     - `pub fn init(gpa: Allocator, pattern: Pattern) Allocator.Error!Symbolic`
//!     - `pub fn deinit(symbolic: *Symbolic, gpa: Allocator) void`
//!     - `pub fn factorPairs(symbolic: Symbolic) u64`
//! - `pub const Numeric = struct`: the factors of one lane batch.
//!     - `pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//! - `pub fn factor(symbolic: Symbolic, numeric: *Numeric, values: []const f64, pivot_tolerance: f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn solve(numeric: *const Numeric, rhs: []f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn lu_factor(...)`, `pub fn lu_solve(...)`: the width-1 GPU entries, one thread per lane.
//! - `pub fn solveDense(order: usize, matrix: []f64, rhs: []f64) error{Singular}!f64`: one small row-major system in place.
//! - `pub fn factorLanes(comptime F: type, ...) @Int(.unsigned, F.width)`, `pub fn solveLanes(comptime F: type, ...) void`: one group of lanes, the bodies `factor`, `solve` and the GPU entries share.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const groups = @import("../groups.zig");
const digits = @import("digits.zig");
const Pattern = core.pattern.Pattern;
const Lanes = core.lanes.Lanes;
const laneIndex = core.lanes.laneIndex;

/// No R5, R6 or R9: it solves real systems with `A`, not with `A^T`, and
/// needs the assembled matrix.
pub const provides: core.requirements.Set = .empty;

/// Against frozen-pattern replay, the reference path: the same solution in
/// exact arithmetic, reached through another elimination order and another
/// pivot rule (largest magnitude, not a threshold that keeps the
/// diagonal), so it moves a result by rounding.
pub const lever: core.LeverClass = .rounding;

/// The most unknowns a dense factor takes: every dense position must fit a
/// `u32`. Past it a dense LU is no stand-in anyway: its factor alone holds
/// n^2 values per lane.
pub const unknowns_max = 65535;

/// The pattern's dense shape: where each slot of a values plane lands in
/// the `n` by `n` matrix. Built once per pattern; read by every lane batch.
pub const Symbolic = struct {
    /// Rows and columns.
    n: u32,
    /// The dense position (`row * n + column`) of each slot.
    entry_of_slot: []const u32,

    /// The dense shape of `pattern`. One allocation; caller owns the result
    /// and must `deinit` it with `gpa`.
    /// Asserts that the pattern has at most `unknowns_max` unknowns.
    pub fn init(gpa: Allocator, pattern: Pattern) Allocator.Error!Symbolic {
        const n = pattern.unknownCount();
        assert(n <= unknowns_max);
        const entry_of_slot = try gpa.alloc(u32, pattern.slotCount());
        for (0..n) |column| {
            for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                assert(row < n);
                entry_of_slot[slot] = @intCast(row * n + column);
            }
        }
        assert(entry_of_slot.len == pattern.slotCount());
        return .{ .n = n, .entry_of_slot = entry_of_slot };
    }

    /// Frees the positions with the `gpa` that `init` allocated them from.
    pub fn deinit(symbolic: *Symbolic, gpa: Allocator) void {
        gpa.free(symbolic.entry_of_slot);
        symbolic.* = undefined;
    }

    /// F: the multiply-add pairs of one factor, `(n - 1 - k)^2` at column `k`.
    pub fn factorPairs(symbolic: Symbolic) u64 {
        var pairs: u64 = 0;
        for (0..symbolic.n) |k| pairs += @as(u64, symbolic.n - 1 - k) * (symbolic.n - 1 - k);
        assert(pairs <= @as(u64, symbolic.n) * symbolic.n * symbolic.n);
        return pairs;
    }
};

/// The factors of one lane batch and what they report per lane. Every
/// array lives as long as the batch; `factor` overwrites all of them.
pub const Numeric = struct {
    lane_count: u32,
    n: u32,
    /// `L` below the diagonal (unit diagonal implied) and `U` on and above
    /// it, entry `row * n + column`, lanes adjacent.
    factors: []f64,
    /// The row swapped with row `k` at step `k`, per lane: `pivots[laneIndex(k, lane, lane_count)]`.
    pivots: []u32,
    /// Per lane: the largest over the smallest magnitude on `U`'s
    /// diagonal, a lower bound of `U`'s 2-norm condition number.
    condition: []f64,
    /// Per lane: the largest magnitude in `U` over the largest in `A`, the
    /// final stage's share of the growth factor (which also counts the
    /// stages between, and so is at least this and at least 1).
    growth: []f64,
    /// Per lane: whether some pivot was not above the pivot tolerance, or
    /// NaN, and the matrix has no digits left (`digits.zig`). Such a lane's
    /// factors and solves are not to be used.
    singular: []bool,
    /// Per lane: the unknown of the smallest pivot where one was not above the
    /// tolerance and the matrix has digits all the same; `digits.none` else.
    small_unknown: []u32,
    /// Per lane: the last such unknown of any factor since `init`.
    small_ever: []u32,
    /// The right-hand side of the digits' question.
    asked: []f64,

    /// Allocates the arrays of a batch of `lane_count` lanes. Caller owns
    /// the result and must `deinit` it with `gpa`.
    /// Asserts that `lane_count >= 1`.
    pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric {
        assert(lane_count >= 1);
        const n: usize = symbolic.n;
        const factors = try gpa.alloc(f64, n * n * lane_count);
        errdefer gpa.free(factors);
        const pivots = try gpa.alloc(u32, n * lane_count);
        errdefer gpa.free(pivots);
        const estimates = try gpa.alloc(f64, 2 * @as(usize, lane_count));
        errdefer gpa.free(estimates);
        const asked = try gpa.alloc(f64, n * lane_count);
        errdefer gpa.free(asked);
        const small = try gpa.alloc(u32, 2 * @as(usize, lane_count));
        errdefer gpa.free(small);
        const singular = try gpa.alloc(bool, lane_count);
        @memset(singular, true);
        @memset(small, digits.none);
        return .{
            .lane_count = lane_count,
            .n = symbolic.n,
            .factors = factors,
            .pivots = pivots,
            .condition = estimates[0..lane_count],
            .growth = estimates[lane_count..],
            .singular = singular,
            .small_unknown = small[0..lane_count],
            .small_ever = small[lane_count..],
            .asked = asked,
        };
    }

    /// Frees every array with the `gpa` that `init` allocated them from.
    pub fn deinit(numeric: *Numeric, gpa: Allocator) void {
        gpa.free(numeric.factors);
        gpa.free(numeric.pivots);
        gpa.free(numeric.condition.ptr[0 .. 2 * @as(usize, numeric.lane_count)]);
        gpa.free(numeric.singular);
        gpa.free(numeric.small_unknown.ptr[0 .. 2 * @as(usize, numeric.lane_count)]);
        gpa.free(numeric.asked);
        numeric.* = undefined;
    }
};

/// Factors the `lane_count` matrices whose slot values `values` holds
/// (`values[laneIndex(slot, lane, lane_count)]`), each lane with its own pivots, and
/// fills every array of `numeric`. A pivot of magnitude at or below
/// `pivot_tolerance` (or NaN) marks its lane singular unless the matrix has
/// digits all the same (DECISIONS K26); the other lanes are
/// untouched by it. The bytes of a lane do not depend on `width`, on the
/// worker count or on the other lanes. Allocates nothing.
/// Asserts that `values` holds every slot of the pattern at the batch's lane count.
pub fn factor(symbolic: Symbolic, numeric: *Numeric, values: []const f64, pivot_tolerance: f64, pool: *exec.Pool, width: exec.Width) void {
    assert(values.len == symbolic.entry_of_slot.len * numeric.lane_count);
    assert(numeric.n == symbolic.n);
    assert(pivot_tolerance >= 0);
    const Context = struct { symbolic: Symbolic, numeric: *Numeric, values: []const f64, tolerance: f64 };
    const context: Context = .{ .symbolic = symbolic, .numeric = numeric, .values = values, .tolerance = pivot_tolerance };
    groups.run(pool, width, numeric.lane_count, &context, struct {
        fn group(comptime F: type, shared: *const Context, first: usize) void {
            const batch = shared.numeric;
            const singular = factorLanes(F, shared.values.ptr, shared.symbolic.entry_of_slot, batch.factors.ptr, batch.pivots.ptr, batch.condition.ptr, batch.growth.ptr, batch.n, batch.lane_count, first, shared.tolerance);
            for (0..F.width) |lane| batch.singular[first + lane] = (singular >> @intCast(lane)) & 1 != 0;
        }
    }.group);
    // The largest candidate was taken whatever its size, so a lane marked here has its factor.
    @memset(numeric.small_unknown, digits.none);
    for (numeric.singular, 0..) |*singular, lane| {
        if (!singular.*) continue;
        const unknown = askDigits(symbolic, numeric, values, lane) orelse continue;
        singular.* = false;
        numeric.small_unknown[lane] = unknown;
        numeric.small_ever[lane] = unknown;
    }
}

/// Solves `A x = rhs` in place for every lane with the factors of the last
/// `factor`: `rhs[laneIndex(row, lane, lane_count)]` becomes `x`. A singular lane's
/// result is meaningless. Allocates nothing.
/// Asserts that `rhs` holds `n` entries at the batch's lane count.
pub fn solve(numeric: *const Numeric, rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
    assert(rhs.len == @as(usize, numeric.n) * numeric.lane_count);
    const Context = struct { numeric: *const Numeric, rhs: []f64 };
    const context: Context = .{ .numeric = numeric, .rhs = rhs };
    groups.run(pool, width, numeric.lane_count, &context, struct {
        fn group(comptime F: type, shared: *const Context, first: usize) void {
            const batch = shared.numeric;
            solveLanes(F, batch.factors.ptr, batch.pivots.ptr, shared.rhs.ptr, batch.n, batch.lane_count, first);
        }
    }.group);
}

/// The GPU entry of `factor`: one thread per lane, at width 1. `count` is
/// the lane count; `estimates` holds the condition of every lane, then the
/// growth of every lane; `singular` one flag per lane, 1 or 0.
pub fn lu_factor(
    values: exec.device.Global(f64),
    entry_of_slot: exec.device.Global(u32),
    factors: exec.device.Global(f64),
    pivots: exec.device.Global(u32),
    estimates: exec.device.Global(f64),
    singular: exec.device.Global(u32),
    count: u64,
    slot_count: u64,
    n: u64,
    pivot_tolerance: f64,
) callconv(exec.device.entry_callconv) void {
    const lane = exec.device.globalIndex();
    if (lane >= count) return;
    const F = Lanes(f64, 1);
    const slots = entry_of_slot[0..slot_count];
    const flag = factorLanes(F, values, slots, factors, pivots, estimates, estimates + @as(usize, @intCast(count)), n, count, lane, pivot_tolerance);
    singular[lane] = flag;
}

/// The GPU entry of `solve`: one thread per lane, at width 1.
pub fn lu_solve(
    factors: exec.device.Global(f64),
    pivots: exec.device.Global(u32),
    rhs: exec.device.Global(f64),
    count: u64,
    n: u64,
) callconv(exec.device.entry_callconv) void {
    const lane = exec.device.globalIndex();
    if (lane >= count) return;
    solveLanes(Lanes(f64, 1), factors, pivots, rhs, n, count, lane);
}

/// Factors lanes `first .. first + F.width`: scatters the slot values into
/// the dense matrix, eliminates with partial pivoting, writes the pivots and
/// both estimates, and returns the singular lanes as bits. Straight-line
/// per lane: the pivot of each lane is chosen by selects, and its row swap
/// is a swap with itself when the pivot is already on the diagonal.
/// Asserts that the group lies inside the batch and that `tolerance >= 0`.
pub fn factorLanes(
    comptime F: type,
    values: anytype,
    entry_of_slot: anytype,
    factors: anytype,
    pivots: anytype,
    condition: anytype,
    growth: anytype,
    n: usize,
    lane_count: usize,
    first: usize,
    tolerance: f64,
) @Int(.unsigned, F.width) {
    assert(first + F.width <= lane_count);
    assert(tolerance >= 0);
    for (0..n * n) |entry| F.store(factors, laneIndex(entry, first, lane_count), F.splat(0));
    var largest_input = F.splat(0);
    for (entry_of_slot, 0..) |entry, slot| {
        const value = F.load(values, laneIndex(slot, first, lane_count));
        F.store(factors, laneIndex(entry, first, lane_count), value);
        largest_input = @max(largest_input, @abs(value));
    }

    var singular = F.none;
    for (0..n) |k| {
        var best = @abs(F.load(factors, laneIndex((k * n + k), first, lane_count)));
        var at = F.splat(@floatFromInt(k));
        for (k + 1..n) |row| {
            const candidate = @abs(F.load(factors, laneIndex((row * n + k), first, lane_count)));
            const larger = F.cmp(.gt, candidate, best);
            best = F.select(larger, candidate, best);
            at = F.select(larger, F.splat(@floatFromInt(row)), at);
        }
        singular = F.either(singular, F.not(F.cmp(.gt, best, F.splat(tolerance))));
        for (0..F.width) |lane| {
            const pivot: usize = @intFromFloat(F.lane(at, lane));
            pivots[laneIndex(k, first + lane, lane_count)] = @intCast(pivot);
            for (0..n) |column| {
                const here = laneIndex((k * n + column), first + lane, lane_count);
                const there = laneIndex((pivot * n + column), first + lane, lane_count);
                const kept = factors[here];
                factors[here] = factors[there];
                factors[there] = kept;
            }
        }
        const pivot = F.load(factors, laneIndex((k * n + k), first, lane_count));
        for (k + 1..n) |row| {
            const multiplier = F.load(factors, laneIndex((row * n + k), first, lane_count)) / pivot;
            F.store(factors, laneIndex((row * n + k), first, lane_count), multiplier);
            for (k + 1..n) |column| {
                const index = laneIndex((row * n + column), first, lane_count);
                F.store(factors, index, F.load(factors, index) - multiplier * F.load(factors, laneIndex((k * n + column), first, lane_count)));
            }
        }
    }

    var largest_factor = F.splat(0);
    var largest_pivot = F.splat(0);
    var smallest_pivot = F.splat(std.math.inf(f64));
    for (0..n) |row| for (row..n) |column| {
        const magnitude = @abs(F.load(factors, laneIndex((row * n + column), first, lane_count)));
        largest_factor = @max(largest_factor, magnitude);
        if (row == column) largest_pivot = @max(largest_pivot, magnitude);
        if (row == column) smallest_pivot = @min(smallest_pivot, magnitude);
    };
    F.store(condition, first, largest_pivot / smallest_pivot);
    F.store(growth, first, largest_factor / largest_input);
    return if (F.width == 1) @intFromBool(singular) else singular;
}

/// Solves lanes `first .. first + F.width` in place: the pivots' row
/// swaps in order, forward substitution with the unit `L`, then backward
/// substitution with `U`, each row's terms in ascending column order.
/// Asserts that the group lies inside the batch and that the system is not empty.
pub fn solveLanes(comptime F: type, factors: anytype, pivots: anytype, rhs: anytype, n: usize, lane_count: usize, first: usize) void {
    assert(first + F.width <= lane_count);
    assert(n >= 1);
    for (0..n) |k| for (0..F.width) |lane| {
        const pivot: usize = pivots[laneIndex(k, first + lane, lane_count)];
        const here = laneIndex(k, first + lane, lane_count);
        const there = laneIndex(pivot, first + lane, lane_count);
        const kept = rhs[here];
        rhs[here] = rhs[there];
        rhs[there] = kept;
    };
    for (0..n) |row| {
        var sum = F.load(rhs, laneIndex(row, first, lane_count));
        for (0..row) |column| sum -= F.load(factors, laneIndex((row * n + column), first, lane_count)) * F.load(rhs, laneIndex(column, first, lane_count));
        F.store(rhs, laneIndex(row, first, lane_count), sum);
    }
    var row = n;
    while (row > 0) {
        row -= 1;
        var sum = F.load(rhs, laneIndex(row, first, lane_count));
        for (row + 1..n) |column| sum -= F.load(factors, laneIndex((row * n + column), first, lane_count)) * F.load(rhs, laneIndex(column, first, lane_count));
        F.store(rhs, laneIndex(row, first, lane_count), sum / F.load(factors, laneIndex((row * n + row), first, lane_count)));
    }
}

/// Solves `matrix x = rhs` in place (`rhs` becomes `x`) by Gaussian
/// elimination with partial pivoting, and returns the sign of its determinant; `matrix` is row-major and destroyed.
/// Errors: `Singular` when a column has no non-zero finite pivot or the
/// solution is not finite, `rhs` then undefined. Cost: `n^3 / 3`
/// multiply-adds; for one small system that is solved once (a shooting
/// update, a wave's block), not a lane batch.
/// Asserts the sizes.
pub fn solveDense(order: usize, matrix: []f64, rhs: []f64) error{Singular}!f64 {
    assert(matrix.len == order * order);
    assert(rhs.len == order);
    var sign: f64 = 1;
    for (0..order) |k| {
        var pivot = k;
        for (k + 1..order) |row| {
            if (@abs(matrix[row * order + k]) > @abs(matrix[pivot * order + k])) pivot = row;
        }
        const value = matrix[pivot * order + k];
        if (value == 0 or !std.math.isFinite(value)) return error.Singular;
        if (pivot != k) {
            for (0..order) |column| std.mem.swap(f64, &matrix[k * order + column], &matrix[pivot * order + column]);
            std.mem.swap(f64, &rhs[k], &rhs[pivot]);
            sign = -sign;
        }
        sign *= std.math.sign(value);
        for (k + 1..order) |row| {
            const multiplier = matrix[row * order + k] / value;
            if (multiplier == 0) continue;
            for (k..order) |column| matrix[row * order + column] -= multiplier * matrix[k * order + column];
            rhs[row] -= multiplier * rhs[k];
        }
    }
    var k = order;
    while (k > 0) {
        k -= 1;
        var sum = rhs[k];
        for (k + 1..order) |column| sum -= matrix[k * order + column] * rhs[column];
        rhs[k] = sum / matrix[k * order + k];
    }
    for (rhs) |value| if (!std.math.isFinite(value)) return error.Singular;
    return sign;
}

// ---- private ----



comptime {
    assert(core.precision.allowed(.answer, .double));
    assert(@as(u64, unknowns_max) * unknowns_max <= std.math.maxInt(u32));
}

// ---- private ----

/// The unknown of lane `lane`'s smallest pivot where its matrix, whose factor
/// `numeric` holds, has digits; null where it has none.
fn askDigits(symbolic: Symbolic, numeric: *Numeric, values: []const f64, lane: usize) ?u32 {
    const n: usize = numeric.n;
    const lanes: usize = numeric.lane_count;
    for (0..n) |row| numeric.asked[laneIndex(row, lane, lanes)] = 0;
    for (symbolic.entry_of_slot, 0..) |entry, slot| {
        numeric.asked[laneIndex(entry / n, lane, lanes)] += @abs(values[laneIndex(slot, lane, lanes)]);
    }
    for (0..n) |row| numeric.asked[laneIndex(row, lane, lanes)] *= digits.share(row);
    solveLanes(Lanes(f64, 1), numeric.factors.ptr, numeric.pivots.ptr, numeric.asked.ptr, n, lanes, lane);
    var smallest = std.math.inf(f64);
    var unknown: usize = 0;
    for (0..n) |k| {
        if (!digits.stand(@abs(numeric.asked[laneIndex(k, lane, lanes)]))) return null;
        const pivot = @abs(numeric.factors[laneIndex(k * n + k, lane, lanes)]);
        if (pivot < smallest) {
            smallest = pivot;
            unknown = k;
        }
    }
    return if (smallest > 0) @intCast(unknown) else null;
}

// ---- tests ----

const testing = std.testing;
const UnknownId = core.UnknownId;

/// A dense `n` by `n` pattern: every entry a slot, column by column.
fn densePattern(gpa: Allocator, n: u32) !core.pattern.Assembly {
    const rows = try gpa.alloc(UnknownId, n * n);
    defer gpa.free(rows);
    const columns = try gpa.alloc(UnknownId, n * n);
    defer gpa.free(columns);
    for (0..n) |column| for (0..n) |row| {
        rows[column * n + row] = .from(row);
        columns[column * n + row] = .from(column);
    };
    return core.pattern.build(gpa, n, rows, columns);
}

test "factor and solve a hand-worked system that needs two row swaps" {
    // Oracle: worked by hand. A = [0 1 1; 2 4 -2; 0 3 15], b = [4 2 36] has x = [-1 2 2];
    // column 0 takes row 1 as pivot and column 1 takes row 2.
    const gpa = testing.allocator;
    var assembled = try densePattern(gpa, 3);
    defer assembled.deinit(gpa);
    var symbolic: Symbolic = try .init(gpa, assembled.pattern);
    defer symbolic.deinit(gpa);
    var numeric: Numeric = try .init(gpa, symbolic, 1);
    defer numeric.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    // Column by column: (0,0) (1,0) (2,0), (0,1) ...
    const values = [_]f64{ 0, 2, 0, 1, 4, 3, 1, -2, 15 };
    factor(symbolic, &numeric, &values, 1e-13, &pool, .w1);
    var rhs = [_]f64{ 4, 2, 36 };
    solve(&numeric, &rhs, &pool, .w1);
    try testing.expect(!numeric.singular[0]);
    try testing.expectEqualSlices(u32, &.{ 1, 2, 2 }, numeric.pivots);
    for ([_]f64{ -1, 2, 2 }, rhs) |want, got| try testing.expectApproxEqAbs(want, got, 1e-14);
    try testing.expectEqual(@as(u64, 4 + 1 + 0), symbolic.factorPairs());
}

test "each lane of a batch equals its own factor and solve alone, for every width and worker count" {
    // Oracle: the same matrix factored and solved as a batch of one lane at width 1,
    // bitwise: factors, pivots, both estimates, the singular flag and the solution. Lane 3
    // has a zero column (singular) and lane 5 a NaN entry; neither may reach another lane.
    const gpa = testing.allocator;
    const n = 6;
    const lane_count = 11;
    var assembled = try densePattern(gpa, n);
    defer assembled.deinit(gpa);
    var symbolic: Symbolic = try .init(gpa, assembled.pattern);
    defer symbolic.deinit(gpa);
    var prng: std.Random.DefaultPrng = .init(0x1a4e);
    const random = prng.random();
    var values: [n * n * lane_count]f64 = undefined;
    var rhs: [n * lane_count]f64 = undefined;
    for (&values) |*value| value.* = random.float(f64) * 4 - 2;
    for (&rhs) |*value| value.* = random.float(f64) * 10 - 5;
    for (0..n) |row| values[(2 * n + row) * lane_count + 3] = 0;
    values[7 * lane_count + 5] = std.math.nan(f64);

    var alone: [lane_count]struct { numeric: Numeric, x: [n]f64 } = undefined;
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    for (&alone, 0..) |*one, lane| {
        one.numeric = try .init(gpa, symbolic, 1);
        var own: [n * n]f64 = undefined;
        for (&own, 0..) |*value, slot| value.* = values[laneIndex(slot, lane, lane_count)];
        factor(symbolic, &one.numeric, &own, 1e-13, &single, .w1);
        for (&one.x, 0..) |*value, row| value.* = rhs[laneIndex(row, lane, lane_count)];
        solve(&one.numeric, &one.x, &single, .w1);
    }
    defer for (&alone) |*one| one.numeric.deinit(gpa);
    try testing.expect(alone[3].numeric.singular[0]);
    try testing.expect(alone[5].numeric.singular[0]);

    for ([_]u32{ 1, 3 }) |worker_count| for (std.enums.values(exec.Width)) |width| {
        var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
        defer pool.deinit(gpa);
        var numeric: Numeric = try .init(gpa, symbolic, lane_count);
        defer numeric.deinit(gpa);
        factor(symbolic, &numeric, &values, 1e-13, &pool, width);
        var x = rhs;
        solve(&numeric, &x, &pool, width);
        for (alone, 0..) |one, lane| {
            try testing.expectEqual(one.numeric.singular[0], numeric.singular[lane]);
            try expectSameBits(one.numeric.condition[0], numeric.condition[lane]);
            try expectSameBits(one.numeric.growth[0], numeric.growth[lane]);
            for (0..n) |k| try testing.expectEqual(one.numeric.pivots[k], numeric.pivots[laneIndex(k, lane, lane_count)]);
            for (0..n * n) |entry| try expectSameBits(one.numeric.factors[entry], numeric.factors[laneIndex(entry, lane, lane_count)]);
            for (0..n) |row| try expectSameBits(one.x[row], x[laneIndex(row, lane, lane_count)]);
        }
    };
}

test "the scaled residual of every solve, recomputed from A, is within the backward-error bound" {
    // Oracle: b - A x recomputed with a plain loop over the slot triples, which uses no
    // factor, against the backward-error bound of elimination with partial pivoting
    // (Higham, Accuracy and Stability of Numerical Algorithms, theorem 9.4 with
    // ||L|| <= n and ||U|| <= n growth ||A||): ||b - A x|| <= 3 n^3 growth eps ||A|| ||x||.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5ca1ed);
    const random = prng.random();
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    for (1..13) |size| {
        const n: u32 = @intCast(size);
        const lane_count = 7;
        var assembled = try densePattern(gpa, n);
        defer assembled.deinit(gpa);
        var symbolic: Symbolic = try .init(gpa, assembled.pattern);
        defer symbolic.deinit(gpa);
        var numeric: Numeric = try .init(gpa, symbolic, lane_count);
        defer numeric.deinit(gpa);
        const values = try gpa.alloc(f64, n * n * lane_count);
        defer gpa.free(values);
        const x = try gpa.alloc(f64, n * lane_count);
        defer gpa.free(x);
        // Entries spread over twelve decades, as MNA's conductances and unit incidences are.
        for (values) |*value| value.* = (random.float(f64) - 0.5) * std.math.pow(f64, 10, @floatFromInt(random.intRangeAtMost(i32, -6, 6)));
        for (x) |*value| value.* = random.float(f64) - 0.5;
        const b = try gpa.dupe(f64, x);
        defer gpa.free(b);
        factor(symbolic, &numeric, values, 0, &pool, .w4);
        solve(&numeric, x, &pool, .w4);
        for (0..lane_count) |lane| {
            if (numeric.singular[lane]) continue;
            var residual_norm: f64 = 0;
            var matrix_norm: f64 = 0;
            var x_norm: f64 = 0;
            for (0..n) |row| {
                var residual = b[laneIndex(row, lane, lane_count)];
                var row_sum: f64 = 0;
                for (0..n) |column| {
                    const a = values[laneIndex(column * n + row, lane, lane_count)];
                    residual -= a * x[laneIndex(column, lane, lane_count)];
                    row_sum += @abs(a);
                }
                residual_norm = @max(residual_norm, @abs(residual));
                matrix_norm = @max(matrix_norm, row_sum);
                x_norm = @max(x_norm, @abs(x[laneIndex(row, lane, lane_count)]));
            }
            // The theorem's growth counts every stage, the input included, so it is at least 1.
            const growth = @max(numeric.growth[lane], 1);
            const bound = 3 * std.math.pow(f64, @floatFromInt(n), 3) * growth * std.math.floatEps(f64) * matrix_norm * x_norm;
            try testing.expect(residual_norm <= bound);
        }
    }
}

fn expectSameBits(expected: f64, actual: f64) !void {
    try testing.expectEqual(@as(u64, @bitCast(expected)), @as(u64, @bitCast(actual)));
}

test "a matrix with a zero column is singular, and so is a NaN" {
    // Oracle: the negative space of the pivot test, by construction.
    var zero_column = [4]f64{ 1, 0, 2, 0 };
    var rhs = [2]f64{ 1, 1 };
    try testing.expectError(error.Singular, solveDense(2, &zero_column, &rhs));
    var not_finite = [4]f64{ std.math.nan(f64), 1, 1, 1 };
    try testing.expectError(error.Singular, solveDense(2, &not_finite, &rhs));
}
