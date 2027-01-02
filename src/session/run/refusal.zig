//! Why a lane batch did not run: the closed set of reasons the spine gives,
//! as a run reports them and a preview foretells them.
//! Cites: docs/DECISIONS.md V3, M6, TW10; docs/REQUESTS.md requests 28, 45, 60.
//!
//! Contents:
//! - `pub const Refusal = union(enum)`: why a lane batch did not run.
//!     - `pub fn ofCard(refusals: []const ?Refusal) ?Refusal`
//!     - `pub fn ofRow(comptime A: type, gpa: Allocator, circuit: *const Circuit, system: *const technique.System, row: A.Params) Allocator.Error!?Refusal`
//!     - `pub fn strays(comptime A: type, row: A.Params, steady: plan.Steady) bool`
//!     - `pub fn ofPath(gpa: Allocator, circuit: *const Circuit, path: Path) Allocator.Error!?Refusal`
//! - `pub const Path = struct`: what an analysis does not have of a transient's.
//! - `pub const Unmet = struct`: what a cancelled query waited for.

const Allocator = @import("std").mem.Allocator;
const core = @import("core");
const Circuit = core.circuit.Circuit;
const device = @import("device");
const exec = @import("exec");
const plan = @import("plan");
const nonlinear = @import("nonlinear");
const Published = @import("integrate").published.Published;
const changed = @import("small_signal").changed;
const assembly = @import("assembly");
const integrate = @import("integrate");
const technique = @import("technique");
const operating_point = @import("operating_point");
const registry = @import("registry");
const window = @import("window");

/// What an analysis does that no transient would: `strays` from the path a charge is summed along (`.charge`),
/// `sweeps` over points that do not know one another (`.hysteresis`), `drops_positions` between its points (`.position`),
/// has no way to say the `delays` of a line (`.delay`), asks what a device does `by_frequency`, about a point or a period (`.samples`), or has time in it that `moves` (`.events`).
pub const Path = struct { strays: bool, sweeps: bool, drops_positions: bool, delays: bool, by_frequency: bool, moves: bool };

/// Why a lane batch did not run. Its lanes are `failed`.
pub const Refusal = union(enum) {
    /// `place` refused a pin.
    pin: plan.Refusal,
    /// The plan chose, for this field, a body this spine does not run (the
    /// plan holds which): the torn-Krylov solver, the wave-order start, the multilevel estimator, an integrator,
    /// a card, or a solve form other than replay.
    /// A pin is never run without the body it names.
    not_built: plan.Field,
    /// A row asks for this point of its converged steps, which its plan's
    /// window of steps, its replay, or its integrator, does not publish.
    published: Published,
    /// A row asks for the derivative by a device parameter that has none, and why.
    parameter: changed.Fault,
    /// The analysis walks no path from one accepted point to the next (a periodic one, an
    /// alternating sensitivity), and this model of the circuit has a gate charge that only a
    /// path gives (`device.chargeOfPath`).
    charge: device.Kind,
    /// A sweep's points do not know one another, and this switch of the circuit has hysteresis:
    /// where it stands inside its band is what the points before left.
    hysteresis: device.Kind,
    /// The analysis has no way to say a delay (a periodic one, poles and zeros, an alternating sensitivity, the noise at moments), and this batch of the circuit is of lines without loss.
    delay: core.circuit.BatchId,
    /// The analysis carries no device's position from one point of time to the next (a period, a
    /// transient's noise), and this model of the circuit, a switch or a digital one, has one.
    position: device.Kind,
    /// This model takes its input at moments of its own (`abi.Layout.no_small_signal`, a filter in z): what it does by frequency nobody here can say.
    samples: device.Kind,
    /// This model waits for something in time, an event, a moment or what went into a delay (`abi.Layout.watches`), and nobody here asks it yet what.
    events: device.Kind,
    /// This module, which the deck brought, asks for the time, and the analysis does not go from one point to the next.
    module: device.Kind,
    /// A row's point holds this node at other volts than a source gives it, whose current would carry the difference.
    held: operating_point.held.Clash,
    /// A row asks for more of this than the core has room for.
    excess: registry.analysis.Excess,
    /// A transient's longest step is no number beside its end, or its shortest no normal one (DECISIONS SC21): the step, the end, and
    /// the line whose delay bounds it, by batch and instance, if one does.
    steps: struct { longest: f64, end: f64, line: ?[2]u32 },
    /// The circuit's matrix has no zero-free diagonal: it is singular
    /// whatever its values, and no factor exists.
    structurally_singular,
    /// The session pins a card, and this of the circuit or of what is asked keeps it off one.
    off_card: window.card.Bar,
    /// The plan names a card, and no point came from it: why, and how far it had come. It says so itself (`{f}`).
    card: exec.Room,
    /// Memory ran out inside the batch.
    out_of_memory,

    /// The first of `refusals` that is a card's, which the host might run; null for none.
    pub fn ofCard(refusals: []const ?Refusal) ?Refusal {
        return for (refusals) |refusal| {
            const why = refusal orelse continue;
            if (why == .card or why == .off_card or (why == .pin and why.pin.field == .evaluate)) break why;
        } else null;
    }

    /// Why row `row` of analysis `A` would not run on `circuit`, whose system is `system`: a derivative by a parameter that cannot move, steps that are no
    /// numbers, or a node to be held at other volts than a source gives it. Null for nothing. Errors: `OutOfMemory`.
    pub fn ofRow(comptime A: type, gpa: Allocator, circuit: *const Circuit, system: *const technique.System, row: A.Params) Allocator.Error!?Refusal {
        if (@hasField(A.Params, "devices")) if (try changed.faultOf(gpa, circuit, row.devices)) |found| return .{ .parameter = found };
        if (@hasField(A.Params, "step_max")) {
            const longest, const line = assembly.longestStep(circuit, row);
            if (!integrate.policy.isSteppable(longest, row.end)) return .{ .steps = .{ .longest = longest, .end = row.end, .line = line } };
        }
        if (@hasField(A.Params, "held")) switch (try operating_point.held.of(gpa, .{ .circuit = circuit, .system = system }, row)) {
            .clash => |clash| return .{ .held = clash },
            .free => |free| gpa.free(free),
        };
        return null;
    }

    /// Whether the row `row` of analysis `A` walks no path: a periodic one but for a period by shooting, which a row names or the plan's `steady` is, and
    /// an alternating sensitivity, which moves a device from a point it remembers.
    pub fn strays(comptime A: type, row: A.Params, steady: plan.Steady) bool {
        if (@hasField(A.Params, "alternating")) return row.alternating != null;
        if (@hasField(A.Params, "solver")) return if (row.solver) |own| own != .shooting else steady != .shooting;
        return A.family == .periodic;
    }

    /// The first model of `circuit` that an analysis without a path would
    /// get wrong; null for none. `gpa` holds a card meanwhile.
    pub fn ofPath(gpa: Allocator, circuit: *const Circuit, path: Path) Allocator.Error!?Refusal {
        for (circuit.batches, 0..) |batch, index| {
            const kind = device.kindOf(batch);
            const record = device.layoutOf(kind);
            if (path.by_frequency and record.no_small_signal) return .{ .samples = kind };
            if (path.moves and (record.watch_count > 0 or record.jumped != device.abi.no_state)) return .{ .events = kind };
            if ((path.strays or path.drops_positions) and device.timeField(kind) != null) return .{ .module = kind };
            if (path.delays and kind == .line) return .{ .delay = .from(index) };
            // A switch without a band remembers nothing: each evaluation takes where it stands from its own control. What has no path cannot follow it over its edge.
            if (path.drops_positions and device.holdsPosition(batch) and (path.strays or device.handWrittenOf(kind) != null or try device.hasHysteresis(gpa, batch))) return .{ .position = kind };
            if (path.sweeps and try device.hasHysteresis(gpa, batch)) return .{ .hysteresis = kind };
            if (path.strays and try device.chargeOfPath(gpa, batch)) return .{ .charge = device.modelOfKernel(kind) };
        }
        return null;
    }
};

/// What a cancelled query waited for: the one that failed, which may be none
/// of the session's, and of an operating point the row that misses most where its climb gave up and the device whose model stops there (`Record.stopped`).
pub const Unmet = struct { query: core.Query, unbalanced: ?nonlinear.balance.Missing, stopped: u32 };
