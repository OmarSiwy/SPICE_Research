//! Problem features: what the planner knows about one query (or one lane
//! batch) before it runs, as one plain struct. The circuit builder and the
//! analysis fill it; the planner reads it and nothing else about the
//! problem, so a saved `Features` replays a placement exactly.
//! Cites: build brief 4.9 ("Features"); circuit-sim-by-hand
//! `complexity/01-cpu-and-gpu-complexity.md` (the symbols N, m, z, z_LU, I,
//! T_s, S, N_f, P, M, p); ESpice `docs/perf_research/08-placement.md`
//! section 2, "The cost model" (the problem side).
//!
//! Contents:
//! - `pub const Family = enum(u8)`: the lane family of a query.
//! - `pub const Hints = struct`: what the caller knows about the circuit's behaviour.
//! - `pub const ModelCount = struct`: one device batch.
//! - `pub const Factor = struct`: what one ordering gives the factor.
//! - `pub const FixedNodes = enum`: what became of the nodes that ideal sources fix.
//! - `pub const ReplayBar = enum`: what replay on a budget was not judged with.
//! - `pub const Features = struct`: the planner's whole view of a problem.
//!     - `pub fn withFactor(features: Features, factor: Factor) Features
//!     - `pub fn passes(features: Features) u64`
//!     - `pub fn refactors(features: Features) u64`
//!     - `pub fn rightHandSides(features: Features) u64`
//!     - `pub fn sharedRightHandSides(features: Features) u64`
//!     - `pub fn pairsPerUnknown(features: Features) f64`
//!     - `pub fn thick(features: Features) bool`
//! - `pub const mesh_block_unknowns_min: u32`: the smallest supply mesh N2 tears out.
//! - `pub const thick_pairs_per_unknown: f64`: where a block starts to count as thick.

const std = @import("std");
const assert = std.debug.assert;

/// The lane family of a query: which kind of independent point its batch
/// holds. The machine file's lane rows are keyed by it, and it says which
/// solver purposes apply.
pub const Family = enum(u8) {
    /// Operating points and DC sweep points.
    operating_point,
    /// Transients: one time grid per lane.
    transient,
    /// Periodic steady state, by shooting or harmonic balance.
    periodic,
    /// Small-signal frequency points: AC, noise, S-parameters.
    frequency,
};

/// What the caller knows about the circuit's behaviour. Each hint is
/// independent of the others; all false means nothing is known.
pub const Hints = struct {
    /// Linear or mildly nonlinear: few harmonics carry the response.
    linear: bool = false,
    /// Widely separated time constants.
    stiff: bool = false,
    /// An autonomous oscillator sets the fast time scale.
    oscillatory: bool = false,
};

/// One device batch of the circuit: the instances that share a kernel and a
/// model card. It is one batch dimension of an evaluation pass.
pub const ModelCount = struct {
    /// The model's kernel name, the key of its rows in a machine file. Two
    /// batches may name the same kernel (an n-channel and a p-channel card).
    kernel: []const u8,
    /// Instances in the batch, at least 1.
    instances: u32,
    /// Outputs one evaluation of an instance stages (its model's values and
    /// partials): a proxy of its evaluation's price that needs no machine
    /// file, as the model library sizes its chunks by (`kernel.library`). 0
    /// when not counted.
    outputs: u32 = 0,
    /// Whether a terminal steers it and draws no DC current, as a gate does (`device.gated`):
    /// at DC such devices part a circuit into small components, and a base does not.
    gated: bool = false,
    /// The model a kernel serves the cards of: its row prices the kernel
    /// while the kernel has none. Empty for a model.
    model: []const u8 = "",
    /// Whether the batch is evaluated in lanes, `width` elements at a time.
    in_lanes: bool = true,
    /// Whether replay on a budget takes the batch (`assembly.canReplay`).
    replays: bool = false,
};

/// What one ordering gives a block's factor: the planner's three objectives
/// (fill, critical-path depth, widest front) and the share of the work in
/// wide fronts. The symbolic step counts it (`sparse_lu.Counts`).
pub const Factor = struct {
    /// nnz(L+U).
    nonzeros: u64,
    /// F: multiply-add pairs of one refactor.
    pairs: u64,
    /// Columns on the longest dependency chain.
    depth: u32,
    /// Order of the widest front.
    widest_front: u32,
    /// The share of F in wide fronts, 0 to 1.
    wide_front_share: f64,
};

/// What the symbolic step did with the nodes that ideal sources fix.
pub const FixedNodes = enum(u8) {
    /// They are out of the factored matrix.
    taken_out,
    /// No source alone ties a node to ground, or the caller pinned the whole matrix.
    none,
    /// An analysis of the session reads the whole matrix.
    read_whole,
    /// A supply mesh may be torn out of it.
    mesh_may_tear,
    /// The contract allows no rounding class.
    contract_forbids,
    /// The pinned solver, or a card, takes the whole matrix.
    other_solver,
};

/// What a transient asks for that replay on a budget was not judged with:
/// the planner then never chooses it (DECISIONS RB5). What a circuit holds is
/// no bar: a batch that cannot replay is evaluated whole beside those that do (RB9).
pub const ReplayBar = enum(u8) {
    none,
    /// A row asks for ngspice's own point; replay publishes the one after Newton's last update.
    ngspice_point,
    /// A row asks for another grid than ngspice's, or another method than the trapezoid.
    grid_or_method,
    /// A row watches crossings, which are found on the published points.
    crossings,
};

/// Everything the planner knows about one query. Plain data; every count is
/// per lane unless its doc says otherwise. A value the caller does not know
/// stays `null`, and the planner then refuses the choices that need it.
pub const Features = struct {
    family: Family,

    /// N: unknowns of the matrix that is factored (`fixed_nodes`).
    unknowns: u32,
    /// Whether no device moves the matrix (`Circuit.isLinear`): an exact factor stands while the step's length does.
    linear: bool = false,
    /// m: device instances, all models together.
    devices: u32,
    /// z: structural nonzeros of that matrix.
    jacobian_nonzeros: u64,
    /// z_LU, nnz(L+U): structural nonzeros of the factors.
    factor_nonzeros: u64,
    /// I: Newton iterations per solved point. 0 for a linear solve.
    newton_iterations: u32,
    /// T_s: time points solved; 1 for an operating point.
    time_steps: u32 = 1,
    /// S: fast-time samples of a periodic analysis.
    fast_samples: u32 = 1,
    /// N_f: frequency points, each one complex factorisation.
    frequencies: u32 = 0,
    /// P: parameters of a sensitivity; each adds one right-hand side.
    parameters: u32 = 0,
    /// M: samples of an ensemble.
    samples: u32 = 1,
    /// p: the declared population of the lane family this query belongs to
    /// (`sched.Batch.population`), never the size of one batch cut from it.
    lanes: u32 = 1,
    /// Whether an operating-point family's lanes iterate from a start the
    /// planner chooses; false for one that reads a solved point (a
    /// transfer function, a sensitivity).
    chooses_start: bool = true,
    /// Whether each lane walks the points of a sweep in order (a DC sweep),
    /// so a point may start from the one before it.
    sweep: bool = false,

    /// The share of elements that are linear parasitics, 0 to 1.
    linear_parasitic_share: f64 = 0,
    /// The fraction of device evaluations whose inputs repeat another's bit for bit, 0 to 1.
    duplicate_state_fraction: f64 = 0,

    /// F: multiply-add pairs of one numeric refactor.
    factor_pairs: u64,
    /// Columns on the longest dependency chain of the factor.
    critical_path_depth: u32,
    /// Order of the widest front.
    widest_front: u32,
    /// The share of F in wide fronts, once known.
    wide_front_share: ?f64 = null,
    /// The factor under nested dissection, when the symbolic step built it
    /// (a pin, or counts that repay it, `plan.ordering.pays`); the four
    /// fields above are minimum degree's.
    dissected: ?Factor = null,
    /// Whether the symbolic step laid the thin factor's rows out in lanes
    /// (a pin, or counts that repay it, `run.admission.lanesPay`).
    rows_in_lanes: bool = false,
    /// The lane plan's operations of one factor and solve, where there is one.
    lane_operations: u64 = 0,
    /// Whether the plan's order makes the factor on that plan (`factoring.pricedUnder`).
    factor_in_lanes: bool = false,
    /// The entries both sweeps of a held factor read, once a trial made one
    /// (`run.admission.heldEntries`); null where this matrix takes none.
    held_entries: ?u64 = null,
    /// Whether the symbolic step took the nodes that ideal sources fix out
    /// of the matrix, or why not (`run.admission.fixedNodes`).
    fixed_nodes: FixedNodes = .none,
    /// Why replay on a budget may not be chosen here, whatever the transistors.
    replay_bar: ReplayBar = .none,

    /// One entry per device batch, in any order.
    models: []const ModelCount = &.{},
    /// Bytes that cross the bus per evaluation pass when device evaluation
    /// runs on a card and the factor stays on the host.
    transfer_bytes: u64 = 0,
    /// Bytes one lane holds on a card: its planes and its factor values.
    device_bytes_per_lane: u64 = 0,

    /// g: iterations a preconditioned Krylov solve is expected to take.
    krylov_iterations: ?u32 = null,
    /// The condition number of the Jacobian after diagonal scaling.
    scaled_condition: ?f64 = null,
    hints: Hints = .{},

    /// Device-evaluation passes of one lane: I x T_s.
    pub fn passes(features: Features) u64 {
        assert(features.time_steps >= 1);
        return @as(u64, features.newton_iterations) * features.time_steps;
    }

    /// Numeric factorisations of one lane: one per pass and one per frequency.
    pub fn refactors(features: Features) u64 {
        return features.passes() + features.frequencies;
    }

    /// Right-hand sides solved against one factor at a time: every lane,
    /// and for each one solve per sensitivity parameter besides its own.
    pub fn rightHandSides(features: Features) u64 {
        assert(features.lanes >= 1);
        return @as(u64, features.lanes) * (1 + @as(u64, features.parameters));
    }

    /// Right-hand sides one lane's factor serves at once: its own and one
    /// per sensitivity parameter.
    pub fn sharedRightHandSides(features: Features) u64 {
        return 1 + @as(u64, features.parameters);
    }

    /// F/n: refactor pairs per unknown, the thickness of the factor.
    /// Asserts that the circuit has at least one unknown.
    pub fn pairsPerUnknown(features: Features) f64 {
        assert(features.unknowns >= 1);
        return @as(f64, @floatFromInt(features.factor_pairs)) / @as(f64, @floatFromInt(features.unknowns));
    }

    /// Whether the factor is a thick block: F/n at or above `thick_pairs_per_unknown`.
    pub fn thick(features: Features) bool {
        return features.pairsPerUnknown() >= thick_pairs_per_unknown;
    }

    /// The same problem with the factor `factor` describes in place of the
    /// incumbent's: what the prices of a plan under another ordering read.
    /// Asserts that the factor holds at least the matrix's own entries.
    pub fn withFactor(features: Features, factor: Factor) Features {
        assert(factor.nonzeros >= features.jacobian_nonzeros);
        assert(factor.wide_front_share >= 0);
        var priced = features;
        priced.factor_nonzeros = factor.nonzeros;
        priced.factor_pairs = factor.pairs;
        priced.critical_path_depth = factor.depth;
        priced.widest_front = factor.widest_front;
        priced.wide_front_share = factor.wide_front_share;
        return priced;
    }
};

/// The fewest unknowns a supply mesh holds to be torn into a block of its
/// own (`core.classes.meshBlocks`, N2): one pivot block's width (G1), so
/// a block's own factor and its bridge repay their set-up.
pub const mesh_block_unknowns_min: u32 = 64;

/// F/n from which a block counts as thick. It is the per-unknown bar of
/// ESpice's device-LU rule (F/n >= 500), the same class of factor that
/// nested dissection is registered for.
pub const thick_pairs_per_unknown: f64 = 500;

// ---- tests ----

test "Features derives its work counts from the symbols" {
    // Oracle: hand arithmetic. A transient of 100 points at 3 iterations is 300 passes; with
    // 5 frequencies 305 factorisations; 8 lanes with 2 parameters are 24 right-hand sides.
    const features: Features = .{
        .family = .transient,
        .unknowns = 1_000,
        .devices = 400,
        .jacobian_nonzeros = 5_000,
        .factor_nonzeros = 20_000,
        .newton_iterations = 3,
        .time_steps = 100,
        .frequencies = 5,
        .parameters = 2,
        .lanes = 8,
        .factor_pairs = 600_000,
        .critical_path_depth = 40,
        .widest_front = 30,
    };
    try std.testing.expectEqual(@as(u64, 300), features.passes());
    try std.testing.expectEqual(@as(u64, 305), features.refactors());
    try std.testing.expectEqual(@as(u64, 24), features.rightHandSides());
    try std.testing.expectEqual(@as(f64, 600), features.pairsPerUnknown());
    try std.testing.expect(features.thick());
    var thin = features;
    thin.factor_pairs = 499_999;
    try std.testing.expect(!thin.thick());
    const dissected = features.withFactor(.{ .nonzeros = 30_000, .pairs = 300_000, .depth = 12, .widest_front = 40, .wide_front_share = 0 });
    try std.testing.expectEqual(@as(f64, 300), dissected.pairsPerUnknown());
    try std.testing.expectEqual(@as(u32, 12), dissected.critical_path_depth);
}
