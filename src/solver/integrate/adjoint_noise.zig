//! A6, adjoint sampled noise: registered item 3 of build brief 2.5, an
//! analysis. The noise variance of one output at one instant of a
//! large-signal transient, and each source's share of it. A recorded
//! trajectory (`trajectory.zig`: each step's `G`, `C` and source densities),
//! the noise sources' incidence and the observation in; per lane the
//! variance and the contribution table out. One backward sweep with
//! transposed solves replaces a transient-noise Monte Carlo: for backward
//! Euler, `lambda_N = A_N^-T l`, `lambda_(n-1) = A_(n-1)^-T (C_(n-1)^T
//! lambda_n / h)`, `A_n = C_n / h + G_n`, and `var(y_T) = sum_n sum_k
//! (b_k' lambda_n)^2 S_(k,n) / (2 h)`. At an event the sweep applies the
//! jump its record carries (`events.scope.Event`).
//!
//! Admitted (`plan.Item.adjoint_sampled_noise`): a transient; the user asks
//! for it by name. Fallback: none inside this core; the incumbent answer is
//! a transient-noise Monte Carlo, which is not built either. Oracle (brief
//! 4.10): the covariance recursion on small circuits, noise Monte Carlo on
//! larger ones. The body is a known gap, `adjoint_sampled_noise`
//! (docs/TESTING.md); the script to adapt is round 1's `e1_noise_mc.py`
//! (`out/experiments.zip`), where the adjoint equals a forward
//! full-covariance recursion to 3.9e-16 relative on the shared example.
//! It is not an analysis file yet: `src/analysis/` holds analyses the spine
//! runs, and this one needs R5 and R8 from a built solver of the
//! combination; the store gives R8, no linear solver gives R5 (DECISIONS.md, R2).
//!
//! Kill experiment (round 1 `RESEARCH-challengers.md`, A6): a StrongARM
//! latch with BSIM4 noise, input-referred sigma against a 1,000-lane
//! transient-noise run and against PSS plus PNOISE; dead if it disagrees
//! beyond the Monte Carlo error, or if the stored trajectory does not fit in
//! memory with checkpointing. Not run (it needs BSIM4 noise and a transient).
//! Cites: build brief 2.5 item 3, 4.6 (the trajectory store with transposed
//! solves) and 4.10; round 3 `audit/AUDIT.md` 5.1 ("needs jump matrices at events").
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const Source = struct`: where one noise current enters and leaves.
//! - `pub const Observation = struct`: the output and the instant.
//! - `pub const Error = error{NotBuilt}`
//! - `pub fn variance(gpa: Allocator, pattern: Pattern, store: *const trajectory.Store, method: coefficients.Method, sources: []const Source, observation: Observation, variances: []f64, contributions: []f64) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const events = @import("events");
const trajectory = @import("trajectory.zig");
const coefficients = @import("coefficients.zig");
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

/// Why the analysis did not run.
pub const Error = error{
    /// The backward sweep is not built.
    NotBuilt,
};

/// Writes each lane's variance of `observation` into `variances`, and each
/// source's share into `contributions[source * lane_count + lane]`, for a
/// trajectory whose steps `method` took (its weights set the recursion).
/// Not built: fails with `error.NotBuilt` (known gap
/// `adjoint_sampled_noise`). Asserts output lengths that match the store
/// and the sources.
pub fn variance(
    gpa: Allocator,
    pattern: Pattern,
    store: *const trajectory.Store,
    method: coefficients.Method,
    sources: []const Source,
    observation: Observation,
    variances: []f64,
    contributions: []f64,
) Error!void {
    assert(variances.len == store.capacity.lane_count);
    assert(contributions.len == sources.len * variances.len);
    assert(pattern.slotCount() == store.capacity.slot_count);
    _ = gpa;
    _ = method;
    _ = observation;
    return error.NotBuilt;
}
