//! A6, adjoint sampled noise: registered item 3 of build brief 2.5, an
//! analysis. The noise variance of one output at one instant of a
//! large-signal transient, and each source's share of it. A recorded
//! trajectory (`trajectory.zig`: each step's `G`, `C` and source densities),
//! the noise sources' incidence and the observation in; per lane the
//! variance and the contribution table out. One backward sweep with
//! transposed solves replaces a transient-noise Monte Carlo: for backward
//! Euler, `lambda_N = A_N^-T l`, `lambda_(n-1) = A_(n-1)^-T (C_(n-1)^T
//! lambda_n / h_n)`, `A_n = C_n / h_n + G_n`, and `var(y_T) = sum_n sum_k
//! (b_k' lambda_n)^2 S_(k,n) / (2 h_n)`: white noise of density `S` held
//! over a step of `h` has variance `S / (2 h)`. Per step one sparse factor
//! of every lane's `A_n` (lanes adjacent) and one transposed solve (R5).
//! Built for backward Euler; another method's recursion, and a jump at an
//! event (round 3's audit: the sweep must apply the jump an event record
//! carries; the store records none), are refused, not approximated.
//!
//! Admitted (`plan.Item.adjoint_sampled_noise`): a transient; the user asks
//! for it by name. Fallback: none inside this core; the incumbent answer is
//! a transient-noise Monte Carlo, which `tests/adjoint_noise.zig` runs as
//! its oracle. Oracles (brief 4.10): the covariance recursion on small
//! circuits (the check beside the body) and round 1's `e1_noise_mc.py` on
//! the shared example's tone trajectory (2.8666 uV), with a noise Monte
//! Carlo on the same recursion. Not an analysis file yet: the transient
//! does not fill a trajectory store (DECISIONS SS11), so a caller records
//! the steps and calls `variance`.
//!
//! Kill experiment (round 1 `RESEARCH-challengers.md`, A6): a StrongARM
//! latch with BSIM4 noise, input-referred sigma against a 1,000-lane
//! transient-noise run and against PSS plus PNOISE; dead if it disagrees
//! beyond the Monte Carlo error, or if the stored trajectory does not fit in
//! memory with checkpointing. Not run (it needs BSIM4 noise and a transient
//! that records its trajectory).
//! Cites: build brief 2.5 item 3, 4.6 (the trajectory store with transposed
//! solves) and 4.10; round 1 `e1_noise_mc.py` (A2, the backward sweep);
//! round 3 `audit/AUDIT.md` 5.1 ("needs jump matrices at events").
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const Source = struct`: where one noise current enters and leaves.
//! - `pub const Observation = struct`: the output and the instant.
//! - `pub const Error`: why no variance came out.
//! - `pub fn variance(gpa: Allocator, pattern: Pattern, store: *const trajectory.Store, method: coefficients.Method, sources: []const Source, observation: Observation, pool: *exec.Pool, width: exec.Width, variances: []f64, contributions: []f64) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const events = @import("events");
const trajectory = @import("trajectory.zig");
const coefficients = @import("coefficients.zig");
const sparse_lu = @import("../linear/sparse_lu/root.zig");
const laneIndex = core.lanes.laneIndex;
const Pattern = core.pattern.Pattern;

/// The planner's tag for this item (`plan.Item`).
pub const item = .adjoint_sampled_noise;
/// Its class (`plan.Class`): an analysis the user asks for.
pub const class = .analysis;
/// A05's box for noise (R1, R2, R5, R7) and R8 for the stored trajectory.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .noise_definitions, .time_varying_linearisation });

/// One noise current: it leaves `row` and returns through `return_row`
/// (`none` for ground), so its incidence `b` is `+1` and `-1` there.
pub const Source = struct {
    row: core.UnknownId,
    return_row: core.UnknownId,
};

/// The quantity whose variance is asked for.
pub const Observation = struct {
    /// The unknown observed.
    output: core.UnknownId,
    /// The recorded step at whose end it is observed.
    step: events.scope.StepId,
};

/// Why no variance came out.
pub const Error = Allocator.Error || error{
    /// The steps were taken by a method other than backward Euler, whose
    /// recursion is not built.
    MethodNotBuilt,
    /// The pattern has no zero-free diagonal.
    StructurallySingular,
    /// Some step's `C / h + G` has no factor in some lane.
    Singular,
};

/// Writes each lane's variance of `observation` into `variances`, and each
/// source's share into `contributions[laneIndex(source, lane, lane_count)]`, for a
/// trajectory whose steps `method` took: the store's steps up to and
/// including `observation.step`, each lane's own lengths. Factors every
/// step on the pool at `width`. Allocates its planes from `gpa` and frees
/// them. Errors: `MethodNotBuilt` for anything but backward Euler,
/// `StructurallySingular`, `Singular`, `OutOfMemory`; the outputs are then
/// garbage. Asserts output lengths that match the store and the sources,
/// and that every lane recorded the observed step.
pub fn variance(
    gpa: Allocator,
    pattern: Pattern,
    store: *const trajectory.Store,
    method: coefficients.Method,
    sources: []const Source,
    observation: Observation,
    pool: *exec.Pool,
    width: exec.Width,
    variances: []f64,
    contributions: []f64,
) Error!void {
    const lanes = store.capacity.lane_count;
    const n: usize = pattern.unknownCount();
    const slots: usize = pattern.slotCount();
    const last = observation.step.index();
    assert(variances.len == lanes);
    assert(contributions.len == sources.len * variances.len);
    assert(slots == store.capacity.slot_count);
    assert(sources.len == store.capacity.source_count);
    if (std.debug.runtime_safety) for (0..lanes) |lane| assert(store.stepCount(@intCast(lane)) > last);
    if (method != .backward_euler) return error.MethodNotBuilt;

    var symbolic = sparse_lu.Symbolic.init(gpa, pattern, .minimum_degree) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => return error.StructurallySingular,
    };
    defer symbolic.deinit(gpa);
    var numeric: sparse_lu.Numeric = try .init(gpa, lanes);
    defer numeric.deinit(gpa);
    // A_n's values, then lambda with a zero row for ground, then C^T lambda / h.
    const planes = try gpa.alloc(f64, (slots + 2 * n + 1) * lanes);
    defer gpa.free(planes);
    const values = planes[0 .. slots * lanes];
    const lambda = planes[slots * lanes ..][0 .. (n + 1) * lanes];
    const carried = planes[(slots + n + 1) * lanes ..];
    @memset(lambda, 0);
    @memset(contributions, 0);
    for (0..lanes) |lane| lambda[laneIndex(observation.output.index(), lane, lanes)] = 1;

    var step = last + 1;
    while (step > 0) {
        step -= 1;
        const at = store.at(.from(step));
        for (0..slots) |slot| for (0..lanes) |lane| {
            const entry = laneIndex(slot, lane, lanes);
            values[entry] = at.charge[entry] / at.step[lane] + at.conductance[entry];
        };
        _ = try sparse_lu.factor(&symbolic, &numeric, values, .of(.{}), gpa, pool, width);
        for (numeric.singular) |singular| if (singular) return error.Singular;
        sparse_lu.solveTransposed(&numeric, lambda[0 .. n * lanes], pool, width);
        for (sources, 0..) |source, index| for (0..lanes) |lane| {
            const into = lambda[laneIndex(rowOf(source.row, n), lane, lanes)];
            const from = lambda[laneIndex(rowOf(source.return_row, n), lane, lanes)];
            const reach = into - from;
            contributions[laneIndex(index, lane, lanes)] += reach * reach * at.noise[laneIndex(index, lane, lanes)] / (2 * at.step[lane]);
        };
        if (step == 0) break;
        // The right-hand side of the step before: C_(n-1)^T lambda_n / h_n.
        const before = store.at(.from(step - 1));
        @memset(carried, 0);
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            for (0..lanes) |lane| {
                carried[laneIndex(column, lane, lanes)] += before.charge[laneIndex(slot, lane, lanes)] * lambda[laneIndex(row, lane, lanes)];
            }
        };
        for (0..n) |unknown| for (0..lanes) |lane| {
            lambda[laneIndex(unknown, lane, lanes)] = carried[laneIndex(unknown, lane, lanes)] / at.step[lane];
        };
    }
    for (variances, 0..) |*total, lane| {
        total.* = 0;
        for (0..sources.len) |index| total.* += contributions[laneIndex(index, lane, lanes)];
    }
}

// ---- private ----

/// The row of `unknown` in a plane with a zero row at `ground` for `none`.
fn rowOf(unknown: core.UnknownId, ground: usize) usize {
    return if (unknown == .none) ground else unknown.index();
}

// ---- tests ----

const testing = std.testing;

test "the backward sweep equals the forward covariance recursion, source by source" {
    // Oracle (brief 4.10, A6 against the covariance recursion; the known-gap check
    // `adjoint_sampled_noise`, which passed and moved here): two nodes, G not symmetric
    // (a one-way transconductance from node 0 to node 1), two noise currents (node 0 to
    // ground, node 0 to node 1), backward Euler over 200 steps of 1 ns. The forward
    // recursion P_n = A^-1 ((C/h) P_(n-1) (C/h)^T + sum_k b_k b_k^T S_k / (2h)) A^-T from
    // P_0 = 0 gives the variance of node 1 at the last step and each source's share; the
    // backward sweep must equal both to 1e-12, on two lanes at width 1 and 2.
    const gpa = testing.allocator;
    const h: f64 = 1e-9;
    const steps = 200;
    const g = [2][2]f64{ .{ 1.5e-3, -0.5e-3 }, .{ 2.5e-3, 1.0e-3 } };
    const c = [2]f64{ 1e-12, 2e-12 };
    const densities = [2]f64{ 1.6e-23, 4e-24 };
    const incidence = [2][2]f64{ .{ 1, 0 }, .{ 1, -1 } };
    var assembly = try core.pattern.build(gpa, 2, &.{ .from(0), .from(1), .from(0), .from(1) }, &.{ .from(0), .from(0), .from(1), .from(1) });
    defer assembly.deinit(gpa);
    const pattern = assembly.pattern;
    const lanes = 2;
    var store: trajectory.Store = try .init(gpa, .{ .steps_max = steps, .slot_count = 4, .source_count = 2, .lane_count = lanes });
    defer store.deinit(gpa);
    var conductance: [4 * lanes]f64 = undefined;
    var charge: [4 * lanes]f64 = undefined;
    for (0..2) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        for (0..lanes) |lane| {
            conductance[laneIndex(slot, lane, lanes)] = g[row][column];
            charge[laneIndex(slot, lane, lanes)] = if (row == column) c[row] else 0;
        }
    };
    const noise = [_]f64{ densities[0], densities[0], densities[1], densities[1] };
    for (0..steps) |step| {
        const time = @as(f64, @floatFromInt(step + 1)) * h;
        try store.record(&.{ true, true }, &.{ time, time }, &.{ h, h }, &conductance, &charge, &noise);
    }
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    for ([_]exec.Width{ .w1, .w2 }) |width| {
        var variances: [lanes]f64 = undefined;
        var contributions: [2 * lanes]f64 = undefined;
        try variance(gpa, pattern, &store, .backward_euler, &.{
            .{ .row = .from(0), .return_row = .none },
            .{ .row = .from(0), .return_row = .from(1) },
        }, .{ .output = .from(1), .step = .from(steps - 1) }, &pool, width, &variances, &contributions);

        var total: f64 = 0;
        for (0..2) |source| {
            // The forward covariance recursion with this source alone.
            var p: [2][2]f64 = @splat(@splat(0));
            const a = [2][2]f64{ .{ g[0][0] + c[0] / h, g[0][1] }, .{ g[1][0], g[1][1] + c[1] / h } };
            for (0..steps) |_| {
                var inner: [2][2]f64 = undefined;
                for (0..2) |i| for (0..2) |j| {
                    inner[i][j] = (c[i] / h) * p[i][j] * (c[j] / h) + incidence[source][i] * incidence[source][j] * densities[source] / (2 * h);
                };
                p = sandwich(a, inner);
            }
            for (0..lanes) |lane| try testing.expectApproxEqRel(p[1][1], contributions[laneIndex(source, lane, lanes)], 1e-12);
            total += p[1][1];
        }
        for (variances) |got| try testing.expectApproxEqRel(total, got, 1e-12);
    }
}

test "a method other than backward Euler is refused" {
    // Oracle: the rule that an unbuilt recursion fails and is never approximated.
    const gpa = testing.allocator;
    var assembly = try core.pattern.build(gpa, 1, &.{.from(0)}, &.{.from(0)});
    defer assembly.deinit(gpa);
    var store: trajectory.Store = try .init(gpa, .{ .steps_max = 1, .slot_count = 1, .source_count = 1, .lane_count = 1 });
    defer store.deinit(gpa);
    try store.record(&.{true}, &.{1e-9}, &.{1e-9}, &.{1e-3}, &.{1e-12}, &.{1e-23});
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var variances: [1]f64 = undefined;
    var contributions: [1]f64 = undefined;
    try testing.expectError(error.MethodNotBuilt, variance(gpa, assembly.pattern, &store, .trapezoid, &.{.{ .row = .from(0), .return_row = .none }}, .{ .output = .from(0), .step = .from(0) }, &pool, .w1, &variances, &contributions));
}

/// `a^-1 m a^-T` for 2 by 2 matrices.
fn sandwich(a: [2][2]f64, m: [2][2]f64) [2][2]f64 {
    const det = a[0][0] * a[1][1] - a[0][1] * a[1][0];
    const inverse = [2][2]f64{ .{ a[1][1] / det, -a[0][1] / det }, .{ -a[1][0] / det, a[0][0] / det } };
    var left: [2][2]f64 = undefined;
    for (0..2) |i| for (0..2) |j| {
        left[i][j] = inverse[i][0] * m[0][j] + inverse[i][1] * m[1][j];
    };
    var result: [2][2]f64 = undefined;
    for (0..2) |i| for (0..2) |j| {
        result[i][j] = left[i][0] * inverse[j][0] + left[i][1] * inverse[j][1];
    };
    return result;
}
