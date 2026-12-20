//! The numeric replay of a frozen factor, for a group of lanes: one
//! `Symbolic` and the slot values of each lane in; each lane's L, U and
//! pivots, its condition and growth estimates, and whether its pivots held,
//! out; then each lane's right-hand side solved in place, with `A` or with
//! `A^T` (R5). The element is real or complex as the planes are
//! (`element.zig`): `G` at an operating point and `G + jwC` at a frequency
//! run the same bodies. No search, no allocation and no branch on a value: the walk is the symbolic step's
//! index lists, level by level, and a pivot that fails its test marks its
//! lane instead of stopping the others. Every plane stores the lanes of one
//! entry adjacently (`entry * lane_count + lane`), and the bodies are
//! generic over the lane family, so the width-1 instantiation is the
//! scalar oracle of every wider one and the GPU entry, one thread per lane.
//! Cites: Gilbert and Peierls 1988 (the left-looking column); ESpice `main`
//! `src/solver/lu_replay.zig` (`Replay.column`, the growth monitor's
//! bit-pattern max) and `src/solver/lane/lu.zig` (lanes replaying one
//! pivot tape) at 9578555; ngspice Sparse 1.3 `spOrderAndFactor` (a reused
//! pivot must stay above `pivrel` times its column); build brief 4.2 and 4.3;
//! circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`
//! section 1 (one transposed solve with the existing factors).
//!
//! Contents:
//! - `pub fn refactorLanes(comptime F: type, tables: anytype, values: anytype, planes: anytype, condition: anytype, growth: anytype, n: usize, lane_count: usize, first: usize, relative: f64, absolute: f64) F.Mask`
//! - `pub fn solveLanes(comptime F: type, tables: anytype, planes: anytype, rhs: anytype, n: usize, lane_count: usize, first: usize) void`
//! - `pub fn solveTransposedLanes(comptime F: type, tables: anytype, planes: anytype, rhs: anytype, n: usize, lane_count: usize, first: usize) void`
//! - `pub fn lu_replay(...)`, `pub fn lu_replay_solve(...)`: the width-1 GPU entries, one thread per lane.

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const element = @import("element.zig");
const laneIndex = @import("core").lanes.laneIndex;
const Lanes = @import("core").lanes.Lanes;
const Global = exec.device.Global;

/// Refactors lanes `first .. first + F.width` on the frozen structure
/// `tables` (a `Symbolic`, or its arrays as device pointers): scatters each
/// column of A (`values[slot * lane_count + lane]`) into the work plane,
/// subtracts the L columns its U entries name in their stored order,
/// divides L by the pivot, and writes L, U, the pivots and both estimates.
/// Returns the lanes whose factor is not to be used: a pivot below
/// `relative` times its column, at or below `absolute`, or not finite, or
/// a U entry not finite; a complex factor tests the magnitude
/// `|re| + |im|` (`element.zig`). A failed lane's values are garbage; the others
/// never read them. Clears the lanes' work plane first and leaves it zero.
/// Asserts that the group lies inside the batch and that both thresholds are in range.
pub fn refactorLanes(
    comptime F: type,
    tables: anytype,
    values: anytype,
    planes: anytype,
    condition: anytype,
    growth: anytype,
    n: usize,
    lane_count: usize,
    first: usize,
    relative: f64,
    absolute: f64,
) F.Mask {
    assert(first + F.width <= lane_count);
    assert(relative > 0);
    assert(absolute >= 0);
    const E = element.Of(F, @TypeOf(planes.work));
    comptime assert(element.kindOf(@TypeOf(values)) == E.kind);
    const work = planes.work;
    for (0..n) |step| E.store(work, laneIndex(step, first, lane_count), E.zero());
    var largest_input: Bits(F) = bitsOf(F, F.splat(0));
    var largest_factor = largest_input;
    var largest_pivot = largest_input;
    var smallest_pivot = bitsOf(F, F.splat(std.math.inf(f64)));
    // The bits of `x - x`: zero for a finite `x`, a NaN's otherwise.
    var not_finite = largest_input;
    var failed = F.none;
    for (tables.steps_by_level[0..n]) |step| {
        const column = tables.column_of_step[step];
        for (tables.column_starts[column]..tables.column_starts[column + 1]) |slot| {
            const value = E.load(values, laneIndex(slot, first, lane_count));
            largest_input = @max(largest_input, bitsOf(F, E.magnitude(value)));
            E.store(work, laneIndex(@as(usize, tables.step_of_slot[slot]), first, lane_count), value);
        }
        for (tables.upper_starts[step]..tables.upper_starts[step + 1]) |entry| {
            const earlier: usize = tables.upper_steps[entry];
            const x = E.load(work, laneIndex(earlier, first, lane_count));
            E.store(work, laneIndex(earlier, first, lane_count), E.zero());
            E.store(planes.upper, laneIndex(entry, first, lane_count), x);
            not_finite |= bitsOf(F, E.residue(x));
            largest_factor = @max(largest_factor, bitsOf(F, E.magnitude(x)));
            for (tables.lower_starts[earlier]..tables.lower_starts[earlier + 1]) |below| {
                const at = laneIndex(@as(usize, tables.lower_steps[below]), first, lane_count);
                E.store(work, at, E.sub(E.load(work, at), E.mul(E.load(planes.lower, laneIndex(below, first, lane_count)), x)));
            }
        }
        const pivot = E.load(work, laneIndex(@as(usize, step), first, lane_count));
        E.store(work, laneIndex(@as(usize, step), first, lane_count), E.zero());
        E.store(planes.diagonal, laneIndex(@as(usize, step), first, lane_count), pivot);
        const magnitude = E.magnitude(pivot);
        // The bit pattern of a magnitude orders as the magnitude does, and a
        // NaN's sorts above infinity, so a NaN entry fails the test below.
        var column_largest = bitsOf(F, magnitude);
        for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |below| {
            const at = laneIndex(@as(usize, tables.lower_steps[below]), first, lane_count);
            const v = E.load(work, at);
            E.store(work, at, E.zero());
            column_largest = @max(column_largest, bitsOf(F, E.magnitude(v)));
            E.store(planes.lower, laneIndex(below, first, lane_count), E.div(v, pivot));
        }
        const kept = F.cmp(.gte, magnitude, F.splat(relative) * valueOf(F, column_largest));
        const above_floor = F.cmp(.gt, magnitude, F.splat(absolute));
        const finite = F.cmp(.lt, magnitude, F.splat(std.math.inf(f64)));
        failed = F.either(failed, F.not(F.both(kept, F.both(above_floor, finite))));
        largest_factor = @max(largest_factor, bitsOf(F, magnitude));
        largest_pivot = @max(largest_pivot, bitsOf(F, magnitude));
        smallest_pivot = @min(smallest_pivot, bitsOf(F, magnitude));
    }
    F.store(condition, first, valueOf(F, largest_pivot) / valueOf(F, smallest_pivot));
    F.store(growth, first, valueOf(F, largest_factor) / valueOf(F, largest_input));
    return F.either(failed, nonzero(F, not_finite));
}

/// Solves `A x = rhs` in place for lanes `first .. first + F.width` with
/// the factors `refactorLanes` wrote: the rows to their pivot steps, the
/// unit L forward and U backward, each column's updates in its stored
/// order, and the steps back to their columns. A lane whose refactor failed
/// gets garbage. Uses the work plane as scratch. Real or complex as the planes are.
/// Asserts that the group lies inside the batch and that the system is not empty.
pub fn solveLanes(comptime F: type, tables: anytype, planes: anytype, rhs: anytype, n: usize, lane_count: usize, first: usize) void {
    assert(first + F.width <= lane_count);
    assert(n >= 1);
    const E = element.Of(F, @TypeOf(planes.work));
    comptime assert(element.kindOf(@TypeOf(rhs)) == E.kind);
    const work = planes.work;
    for (0..n) |row| E.store(work, laneIndex(@as(usize, tables.step_of_row[row]), first, lane_count), E.load(rhs, laneIndex(row, first, lane_count)));
    for (0..n) |step| {
        const y = E.load(work, laneIndex(step, first, lane_count));
        for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |below| {
            const at = laneIndex(@as(usize, tables.lower_steps[below]), first, lane_count);
            E.store(work, at, E.sub(E.load(work, at), E.mul(E.load(planes.lower, laneIndex(below, first, lane_count)), y)));
        }
    }
    var step = n;
    while (step > 0) {
        step -= 1;
        const z = E.div(E.load(work, laneIndex(step, first, lane_count)), E.load(planes.diagonal, laneIndex(step, first, lane_count)));
        E.store(work, laneIndex(step, first, lane_count), z);
        for (tables.upper_starts[step]..tables.upper_starts[step + 1]) |above| {
            const at = laneIndex(@as(usize, tables.upper_steps[above]), first, lane_count);
            E.store(work, at, E.sub(E.load(work, at), E.mul(E.load(planes.upper, laneIndex(above, first, lane_count)), z)));
        }
    }
    for (0..n) |at| E.store(rhs, laneIndex(@as(usize, tables.column_of_step[at]), first, lane_count), E.load(work, laneIndex(at, first, lane_count)));
}

/// Solves `A^T y = rhs` in place for lanes `first .. first + F.width` with
/// the factors `refactorLanes` wrote, the plain transpose (no conjugate)
/// for a complex factor: `P A Q = L U` gives `A^T = Q U^T L^T P`, so the
/// columns to their steps, `U^T` forward and the unit `L^T` backward, each
/// a dot product over the column `refactorLanes` stored (no scatter), and
/// the steps back to their rows. A lane whose refactor failed gets
/// garbage. Uses the work plane as scratch. Real or complex as the planes are.
/// Asserts that the group lies inside the batch and that the system is not empty.
pub fn solveTransposedLanes(comptime F: type, tables: anytype, planes: anytype, rhs: anytype, n: usize, lane_count: usize, first: usize) void {
    assert(first + F.width <= lane_count);
    assert(n >= 1);
    const E = element.Of(F, @TypeOf(planes.work));
    comptime assert(element.kindOf(@TypeOf(rhs)) == E.kind);
    const work = planes.work;
    for (0..n) |at| E.store(work, laneIndex(at, first, lane_count), E.load(rhs, laneIndex(@as(usize, tables.column_of_step[at]), first, lane_count)));
    for (0..n) |step| {
        var sum = E.load(work, laneIndex(step, first, lane_count));
        for (tables.upper_starts[step]..tables.upper_starts[step + 1]) |above| {
            const earlier = E.load(work, laneIndex(@as(usize, tables.upper_steps[above]), first, lane_count));
            sum = E.sub(sum, E.mul(E.load(planes.upper, laneIndex(above, first, lane_count)), earlier));
        }
        E.store(work, laneIndex(step, first, lane_count), E.div(sum, E.load(planes.diagonal, laneIndex(step, first, lane_count))));
    }
    var step = n;
    while (step > 0) {
        step -= 1;
        var sum = E.load(work, laneIndex(step, first, lane_count));
        for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |below| {
            const later = E.load(work, laneIndex(@as(usize, tables.lower_steps[below]), first, lane_count));
            sum = E.sub(sum, E.mul(E.load(planes.lower, laneIndex(below, first, lane_count)), later));
        }
        E.store(work, laneIndex(step, first, lane_count), sum);
    }
    for (0..n) |row| E.store(rhs, laneIndex(row, first, lane_count), E.load(work, laneIndex(@as(usize, tables.step_of_row[row]), first, lane_count)));
}

/// The GPU entry of `refactorLanes`: one thread per lane, at width 1.
/// `count` is the lane count; `estimates` holds the condition of every
/// lane, then the growth of every lane; `failed` one flag per lane, 1 or 0.
pub fn lu_replay(
    column_starts: Global(u32),
    column_of_step: Global(u32),
    step_of_slot: Global(u32),
    steps_by_level: Global(u32),
    lower_starts: Global(u32),
    lower_steps: Global(u32),
    upper_starts: Global(u32),
    upper_steps: Global(u32),
    values: Global(f64),
    lower: Global(f64),
    upper: Global(f64),
    diagonal: Global(f64),
    work: Global(f64),
    estimates: Global(f64),
    failed: Global(u32),
    count: u64,
    n: u64,
    relative: f64,
    absolute: f64,
) callconv(exec.device.entry_callconv) void {
    const lane = exec.device.globalIndex();
    if (lane >= count) return;
    const tables = .{
        .column_starts = column_starts,
        .column_of_step = column_of_step,
        .step_of_slot = step_of_slot,
        .steps_by_level = steps_by_level,
        .lower_starts = lower_starts,
        .lower_steps = lower_steps,
        .upper_starts = upper_starts,
        .upper_steps = upper_steps,
    };
    const planes = .{ .lower = lower, .upper = upper, .diagonal = diagonal, .work = work };
    const lanes: usize = @intCast(count);
    const lane_failed = refactorLanes(Lanes(f64, 1), tables, values, planes, estimates, estimates + lanes, @intCast(n), lanes, lane, relative, absolute);
    failed[lane] = @intFromBool(lane_failed);
}

/// The GPU entry of `solveLanes`: one thread per lane, at width 1.
pub fn lu_replay_solve(
    column_of_step: Global(u32),
    step_of_row: Global(u32),
    lower_starts: Global(u32),
    lower_steps: Global(u32),
    upper_starts: Global(u32),
    upper_steps: Global(u32),
    lower: Global(f64),
    upper: Global(f64),
    diagonal: Global(f64),
    work: Global(f64),
    rhs: Global(f64),
    count: u64,
    n: u64,
) callconv(exec.device.entry_callconv) void {
    const lane = exec.device.globalIndex();
    if (lane >= count) return;
    const tables = .{
        .column_of_step = column_of_step,
        .step_of_row = step_of_row,
        .lower_starts = lower_starts,
        .lower_steps = lower_steps,
        .upper_starts = upper_starts,
        .upper_steps = upper_steps,
    };
    const planes = .{ .lower = lower, .upper = upper, .diagonal = diagonal, .work = work };
    solveLanes(Lanes(f64, 1), tables, planes, rhs, @intCast(n), @intCast(count), lane);
}

// ---- private ----

/// The bit patterns of `F.V`, as signed integers: for magnitudes their
/// order is the values' order, with a NaN above infinity.
fn Bits(comptime F: type) type {
    return if (F.width == 1) i64 else @Vector(F.width, i64);
}

inline fn bitsOf(comptime F: type, v: F.V) Bits(F) {
    return @bitCast(v);
}

inline fn valueOf(comptime F: type, bits: Bits(F)) F.V {
    return @bitCast(bits);
}

/// The lanes whose bits are not all zero.
inline fn nonzero(comptime F: type, bits: Bits(F)) F.Mask {
    if (F.width == 1) return bits != 0;
    return @bitCast(bits != @as(Bits(F), @splat(0)));
}
