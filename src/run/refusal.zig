//! Why a lane batch did not run: a plan in; the first of its fields that
//! names a body this spine does not run, or null, out; with the closed set of
//! every other reason.
//! Cites: docs/DECISIONS.md V3; docs/REQUESTS.md request 45.
//!
//! Contents:
//! - `pub const Refusal = union(enum)`: why a lane batch did not run.
//! - `pub fn unbuilt(placed: plan.Plan) ?plan.Field`

const plan = @import("plan");

/// Why a lane batch did not run. Its lanes are `failed`.
pub const Refusal = union(enum) {
    /// `place` refused a pin.
    pin: plan.Refusal,
    /// The plan chose, for this field, a body this spine does not run (the
    /// plan holds which): the torn-Krylov solver, the wave-order start, bypass, the multilevel estimator, an integrator,
    /// a card, or a solve form other than replay.
    /// A pin is never run without the body it names.
    not_built: plan.Field,
    /// The circuit's matrix has no zero-free diagonal: it is singular
    /// whatever its values, and no factor exists.
    structurally_singular,
    /// Memory ran out inside the batch.
    out_of_memory,
};

/// The first field of `placed` that names a body this spine does not run,
/// or null. Every switch is exhaustive, so a new tag of a plan field is a
/// compile error here until someone says whether the spine runs it.
/// `continuation` runs the operating point's ladder (plain Newton, gmin
/// stepping, source stepping; `solver.nonlinear.continuation`).
/// `independent` runs each sample as its own lane. `bit_equal` bypass and
/// the `multilevel` estimator's shared factor run in the analyses whose
/// context carries them and are refused in `runLanes` elsewhere; the
/// `wave_order` start is planned only for those that carry it.
pub fn unbuilt(placed: plan.Plan) ?plan.Field {
    switch (placed.what.linear) { .sparse_lu, .dense_lu, .torn_krylov => {} }
    switch (placed.what.integrator) { .none, .trapezoid_gear2, .step_machine => {} }
    switch (placed.what.steady) { .none, .shooting, .harmonic_balance => {} }
    switch (placed.what.initialiser) { .none, .continuation, .wave_order => {} }
    switch (placed.what.bypass) { .none, .bit_equal => {} }
    switch (placed.what.estimator) { .none, .independent, .multilevel => {} }
    switch (placed.what.sweep) { .none, .cold, .warm => {} }
    switch (placed.where.evaluate) {
        .cpu => {},
        .cuda, .hip => return .evaluate,
    }
    switch (placed.where.factor) {
        .cpu => {},
        .cuda, .hip => return .factor,
    }
    switch (placed.where.solve_form) { .replay, .inverted_blocks, .inverse_products => {} }
    return null;
}
