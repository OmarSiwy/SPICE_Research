//! Which choices of a plan this spine has a body for: a plan in; the first
//! field that names a body it does not run, or none, out.
//! Cites: docs/DECISIONS.md V3 (a pin is never run without the body it names).
//!
//! Contents:
//! - `pub fn unbuilt(placed: plan.Plan) ?plan.Field`

const plan = @import("plan");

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
    switch (placed.what.linear) { .sparse_lu, .dense_lu, .torn_krylov, .held_factor => {} }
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
