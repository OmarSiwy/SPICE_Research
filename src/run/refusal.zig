//! Why a lane batch did not run: the closed set of reasons the spine gives,
//! as a run reports them and a preview foretells them.
//! Cites: docs/DECISIONS.md V3, TW10; docs/REQUESTS.md request 45.
//!
//! Contents:
//! - `pub const Refusal = union(enum)`: why a lane batch did not run.

const plan = @import("plan");
const Published = @import("solver").integrate.published.Published;
const Fault = @import("small_signal").changed.Fault;

/// Why a lane batch did not run. Its lanes are `failed`.
pub const Refusal = union(enum) {
    /// `place` refused a pin.
    pin: plan.Refusal,
    /// The plan chose, for this field, a body this spine does not run (the
    /// plan holds which): the torn-Krylov solver, the wave-order start, bypass, the multilevel estimator, an integrator,
    /// a card, or a solve form other than replay.
    /// A pin is never run without the body it names.
    not_built: plan.Field,
    /// A row asks for this point of its converged steps, which its plan's
    /// window of steps, its replay, or its integrator, does not publish.
    published: Published,
    /// A row asks for the derivative by a device parameter that has none, and why.
    parameter: Fault,
    /// The circuit's matrix has no zero-free diagonal: it is singular
    /// whatever its values, and no factor exists.
    structurally_singular,
    /// Memory ran out inside the batch.
    out_of_memory,
};
