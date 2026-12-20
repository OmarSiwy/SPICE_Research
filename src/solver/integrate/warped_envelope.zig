//! S4, the warped envelope: registered item 8 of build brief 2.5, an
//! analysis (a second solver under the envelope analysis). For an
//! autonomous circuit whose fast oscillation drifts slowly, it solves
//! `dq/dt1 + omega(t1) dq/dtau + f = b(t1)` with the local frequency
//! `omega` an unknown per slow step and one phase condition: harmonic
//! balance on the warped fast axis `tau`, BDF2 on the slow axis `t1`. A
//! circuit, the state at t = 0 and the envelope's settings in; per slow
//! point the frequency and the fast waveform's harmonics out. It exposes
//! its phase and crossing times, so a digital input could bind to that
//! phase clock (D5, a hook).
//!
//! Admitted (`plan.Item.warped_envelope`): a transient with an oscillator
//! hint; the user asks for the envelope. Fallback: a plain transient over
//! every fast cycle, which is not built either. Oracle: an analytic
//! envelope, a damped LC tank whose frequency and decay are known in closed
//! form (brief 4.10 has no row for S4). The body is a known gap,
//! `warped_envelope` (docs/TESTING.md); the script to adapt is round 3's
//! `timescales/s2_envelope.py` (127 Newton iterations where the unwarped
//! envelope took 6,281 on a VCO toy). It is not an analysis file yet: the
//! envelope analysis it would sit under is not built (DECISIONS.md, R2).
//! What remains (DECISIONS.md, P13): the body is `periodic.Balance` with
//! the slow axis's BDF2 companion added to every sample's residual and
//! diagonal block, `omega` bordered with the phase row as for an
//! oscillator, one solve per slow step; this signature cannot evaluate
//! devices from the `solver` module, so the body belongs in an `envelope`
//! analysis over `periodic.Balance`, and this file's check moves with it.
//!
//! Kill experiment (round 3 `timescales/REPORT.md`, S4): a ring VCO with
//! BSIM4; dead if more than K = 30 harmonics are needed for 1% in
//! frequency. Not run (it needs BSIM4 and this body). Round 4 (`dynamics`)
//! adds a behavioural PLL where TR-BDF2 needs 1.6 times the trapezoid's
//! iterations; S4 with phase events (D5) is its candidate, a hook only.
//! Cites: build brief 2.5 item 8 and decision 6.4; Narayan and Roychowdhury,
//! IEEE TCAS-I 2003 (WaMPDE), opened by round 3; round 3 `audit/AUDIT.md` 5.2 item 8.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const Params = struct`: the envelope's settings.
//! - `pub const Envelope = struct`: what a run writes, into the caller's buffers.
//! - `pub const Error = error{NotBuilt}`
//! - `pub fn run(gpa: Allocator, circuit: *const Circuit, start: []const f64, params: Params, envelope: *Envelope) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Circuit = core.circuit.Circuit;

/// The planner's tag for this item (`plan.Item`).
pub const item = .warped_envelope;
/// Its class (`plan.Class`): an analysis the user asks for.
pub const class = .analysis;
/// A10's box: R1 and R2, evaluated on a grid of fast-time samples.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians });

/// The envelope's settings.
pub const Params = struct {
    /// Harmonics K of the fast axis; the fast waveform has 2K + 1 coefficients.
    harmonics: u16,
    /// The slow step, in seconds.
    slow_step: f64,
    /// The end of the slow axis, in seconds.
    slow_end: f64,
    /// The unknown whose fundamental's sine part the phase condition pins to zero.
    phase_entry: core.UnknownId,
    /// The frequency the first slow point starts its search from, in rad/s.
    frequency_guess: f64,
};

/// What a run writes. The caller owns the buffers; their lengths are the capacity.
pub const Envelope = struct {
    /// Each slow point's time, in seconds.
    slow_times: []f64,
    /// Each slow point's local frequency `omega`, in rad/s.
    frequencies: []f64,
    /// `harmonics[(point * unknown_count + unknown) * (2K + 1) + k]`:
    /// the constant term, then the cosine and sine of each harmonic.
    harmonics: []f64,
    point_count: u32 = 0,
};

/// Why the envelope did not run.
pub const Error = error{
    /// The warped envelope is not built.
    NotBuilt,
};

/// Follows the oscillation of `circuit` from the state `start` at t = 0.
/// Not built: fails with `error.NotBuilt` (known gap `warped_envelope`).
/// Asserts one start value per unknown, at least one harmonic and a
/// positive slow step.
pub fn run(gpa: Allocator, circuit: *const Circuit, start: []const f64, params: Params, envelope: *Envelope) Error!void {
    assert(start.len == circuit.unknown_count);
    assert(params.harmonics >= 1);
    assert(params.slow_step > 0);
    assert(envelope.frequencies.len == envelope.slow_times.len);
    _ = gpa;
    return error.NotBuilt;
}
