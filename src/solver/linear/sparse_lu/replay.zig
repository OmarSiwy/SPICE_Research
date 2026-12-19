//! The numeric replay of a frozen factor, for a group of lanes: one
//! `Symbolic` and the slot values of each lane in; each lane's L, U and
//! pivots, its condition and growth estimates, and whether its pivots held,
//! out; then each lane's right-hand side solved in place. No search, no
//! allocation and no branch on a value: the walk is the symbolic step's
//! index lists, level by level, and a pivot that fails its test marks its
//! lane instead of stopping the others. Every plane stores the lanes of one
//! entry adjacently (`entry * lane_count + lane`), and the bodies are
//! generic over the lane family, so the width-1 instantiation is the
//! scalar oracle of every wider one and the GPU entry, one thread per lane.
//! Cites: Gilbert and Peierls 1988 (the left-looking column); ESpice `main`
//! `src/solver/lu_replay.zig` (`Replay.column`, the growth monitor's
//! bit-pattern max) and `src/solver/lane/lu.zig` (lanes replaying one
//! pivot tape) at 9578555; ngspice Sparse 1.3 `spOrderAndFactor` (a reused
//! pivot must stay above `pivrel` times its column); build brief 4.2 and 4.3.
//!
//! Contents:
//! - `pub fn refactorLanes(comptime F: type, tables: anytype, values: anytype, planes: anytype, condition: anytype, growth: anytype, n: usize, lane_count: usize, first: usize, relative: f64, absolute: f64) F.Mask`
//! - `pub fn solveLanes(comptime F: type, tables: anytype, planes: anytype, rhs: anytype, n: usize, lane_count: usize, first: usize) void`
//! - `pub fn lu_replay(...)`, `pub fn lu_replay_solve(...)`: the width-1 GPU entries, one thread per lane.

const std = @import("std");
const exec = @import("exec");
const groups = @import("../../groups.zig");
const Lanes = @import("core").lanes.Lanes;
const Global = exec.device.Global;

/// Refactors lanes `first .. first + F.width` on the frozen structure
/// `tables` (a `Symbolic`, or its arrays as device pointers): scatters each
/// column of A (`values[slot * lane_count + lane]`) into the work plane,
/// subtracts the L columns its U entries name in their stored order,
/// divides L by the pivot, and writes L, U, the pivots and both estimates.
/// Returns the lanes whose factor is not to be used: a pivot below
/// `relative` times its column, at or below `absolute`, or not finite, or
/// a U entry not finite. A failed lane's values are garbage; the others
/// never read them. Clears the lanes' work plane first and leaves it zero.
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
    const work = planes.work;
    for (0..n) |step| groups.store(F, work, step * lane_count + first, F.splat(0));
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
            const value = groups.load(F, values, slot * lane_count + first);
            largest_input = @max(largest_input, bitsOf(F, @abs(value)));
            groups.store(F, work, @as(usize, tables.step_of_slot[slot]) * lane_count + first, value);
        }
        for (tables.upper_starts[step]..tables.upper_starts[step + 1]) |entry| {
            const earlier: usize = tables.upper_steps[entry];
            const x = groups.load(F, work, earlier * lane_count + first);
            groups.store(F, work, earlier * lane_count + first, F.splat(0));
            groups.store(F, planes.upper, entry * lane_count + first, x);
            not_finite |= bitsOf(F, x - x);
            largest_factor = @max(largest_factor, bitsOf(F, @abs(x)));
            for (tables.lower_starts[earlier]..tables.lower_starts[earlier + 1]) |below| {
                const at = @as(usize, tables.lower_steps[below]) * lane_count + first;
                groups.store(F, work, at, groups.load(F, work, at) - groups.load(F, planes.lower, below * lane_count + first) * x);
            }
        }
        const pivot = groups.load(F, work, @as(usize, step) * lane_count + first);
        groups.store(F, work, @as(usize, step) * lane_count + first, F.splat(0));
        groups.store(F, planes.diagonal, @as(usize, step) * lane_count + first, pivot);
        const magnitude = @abs(pivot);
        // The bit pattern of a magnitude orders as the magnitude does, and a
        // NaN's sorts above infinity, so a NaN entry fails the test below.
        var column_largest = bitsOf(F, magnitude);
        for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |below| {
            const at = @as(usize, tables.lower_steps[below]) * lane_count + first;
            const v = groups.load(F, work, at);
            groups.store(F, work, at, F.splat(0));
            column_largest = @max(column_largest, bitsOf(F, @abs(v)));
            groups.store(F, planes.lower, below * lane_count + first, v / pivot);
        }
        const kept = F.cmp(.gte, magnitude, F.splat(relative) * valueOf(F, column_largest));
        const above_floor = F.cmp(.gt, magnitude, F.splat(absolute));
        const finite = F.cmp(.lt, magnitude, F.splat(std.math.inf(f64)));
        failed = F.either(failed, F.not(F.both(kept, F.both(above_floor, finite))));
        largest_factor = @max(largest_factor, bitsOf(F, magnitude));
        largest_pivot = @max(largest_pivot, bitsOf(F, magnitude));
        smallest_pivot = @min(smallest_pivot, bitsOf(F, magnitude));
    }
    groups.store(F, condition, first, valueOf(F, largest_pivot) / valueOf(F, smallest_pivot));
    groups.store(F, growth, first, valueOf(F, largest_factor) / valueOf(F, largest_input));
    return F.either(failed, nonzero(F, not_finite));
}

/// Solves `A x = rhs` in place for lanes `first .. first + F.width` with
/// the factors `refactorLanes` wrote: the rows to their pivot steps, the
/// unit L forward and U backward, each column's updates in its stored
/// order, and the steps back to their columns. A lane whose refactor failed
/// gets garbage. Uses the work plane as scratch.
pub fn solveLanes(comptime F: type, tables: anytype, planes: anytype, rhs: anytype, n: usize, lane_count: usize, first: usize) void {
    const work = planes.work;
    for (0..n) |row| groups.store(F, work, @as(usize, tables.step_of_row[row]) * lane_count + first, groups.load(F, rhs, row * lane_count + first));
    for (0..n) |step| {
        const y = groups.load(F, work, step * lane_count + first);
        for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |below| {
            const at = @as(usize, tables.lower_steps[below]) * lane_count + first;
            groups.store(F, work, at, groups.load(F, work, at) - groups.load(F, planes.lower, below * lane_count + first) * y);
        }
    }
    var step = n;
    while (step > 0) {
        step -= 1;
        const z = groups.load(F, work, step * lane_count + first) / groups.load(F, planes.diagonal, step * lane_count + first);
        groups.store(F, work, step * lane_count + first, z);
        for (tables.upper_starts[step]..tables.upper_starts[step + 1]) |above| {
            const at = @as(usize, tables.upper_steps[above]) * lane_count + first;
            groups.store(F, work, at, groups.load(F, work, at) - groups.load(F, planes.upper, above * lane_count + first) * z);
        }
    }
    for (0..n) |at| groups.store(F, rhs, @as(usize, tables.column_of_step[at]) * lane_count + first, groups.load(F, work, at * lane_count + first));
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
