//! The planner's view of one lane batch: the circuit, the technique's
//! system, the linear solver's symbolic part and the analysis's own
//! estimates in; one `plan.Features` out. Each owner's numbers come from
//! that owner's plain data: counts and shares from the circuit, `z` from
//! the technique's pattern, `nnz(L+U)`, `F`, depth, the widest front and
//! the share of F in wide fronts from the sparse LU's symbolic step, and the
//! family, iterations and lanes from the analysis and the schedule. The
//! digital share counts the instances of the digital primitives: the
//! hand-written models that declare `State` (DECISIONS P9), as `pss` finds them.
//! Cites: build brief 4.9 ("Features"); circuit-sim-by-hand
//! `00-shared-example.md` section 7 (the symbols); docs/REQUESTS.md,
//! requests 7, 8 and 9.
//!
//! Contents:
//! - `pub const Analysis = struct`: what an analysis says of one batch.
//! - `pub fn of(circuit: *const Circuit, factored: Pattern, counts: sparse_lu.Counts, dissected: ?sparse_lu.Counts, trial: ?admission.Trial, analysis: Analysis, kernels: []plan.ModelCount) plan.Features`
//! - `pub fn cachesOf(models: []const plan.ModelCount) u32`: how many last-level caches a transient's step is worth.
//! - `pub fn replayBarOf(row: anytype) plan.ReplayBar`: what a transient's row asks that replay was not judged with.
//! - `pub fn pinsFor(overrides: plan.Overrides, family: plan.Family, chooses_start: bool) plan.Overrides`: the pins that reach a family's batches.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const solver = @import("solver");
const device = @import("device");
const plan = @import("plan");
const assembly = @import("assembly");
const admission = @import("admission.zig");
const sparse_lu = solver.linear.sparse_lu;
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;

/// What the analysis and the schedule say of one lane batch.
pub const Analysis = struct {
    family: plan.Family,
    /// Newton iterations one lane is expected to take.
    newton_iterations: u32,
    /// The lane family's whole population (`sched.Batch.population`).
    lanes: u32,
    /// The samples of an ensemble: an operating point's population, whose
    /// lanes differ only in their parameters.
    samples: u32 = 1,
    /// Whether each lane walks the points of a sweep in order (`plan.Features.sweep`).
    sweep: bool = false,
    /// Whether the topology holds the lane factor's plan (`plan.Features.rows_in_lanes`).
    rows_in_lanes: bool = false,
    /// The lane plan's operations, and the entries of the held factor the trial made (`plan.Features`).
    lane_operations: u64 = 0,
    held_entries: ?u64 = null,
    /// What the topology did with the nodes ideal sources fix (`plan.Features.fixed_nodes`).
    fixed_nodes: plan.FixedNodes = .none,
    /// Whether its lanes take a start the planner chooses (`plan.Features.chooses_start`).
    chooses_start: bool = true,
    /// What its rows ask that replay on a budget was not judged with (`replayBarOf`).
    replay_bar: plan.ReplayBar = .none,
};

/// The features of one lane batch. `factored` is the pattern the factor
/// takes, the whole matrix or the one without the fixed nodes; `counts` are the symbolic step's under
/// minimum degree and `dissected` its counts under nested dissection, when
/// it built them, each under the sequence a pivot keeps while it passes
/// its test; a lane whose first factor pivots elsewhere stores and costs
/// somewhat more. `trial` is N2's trial solve at the symbolic step, when it
/// ran and solved: g and the scaled condition (DECISIONS OR4).
/// `kernels` receives one entry per device batch of the circuit, in batch
/// order, and is what `models` points at.
/// Asserts that `kernels` holds one entry per device batch and that the
/// circuit has an unknown.
pub fn of(circuit: *const Circuit, factored: Pattern, counts: sparse_lu.Counts, dissected: ?sparse_lu.Counts, trial: ?admission.Trial, analysis: Analysis, kernels: []plan.ModelCount) plan.Features {
    assert(kernels.len == circuit.batches.len);
    assert(circuit.unknown_count >= 1);
    var instances: u32 = 0;
    var classes: u32 = 0;
    var digital: u32 = 0;
    var keeps_state = false;
    for (circuit.batches, kernels) |batch, *kernel| {
        const kind = device.kindOf(batch);
        const model = device.modelOfKernel(kind);
        // The model's outputs, whatever kernel serves the card: the proxy ranks models.
        kernel.* = .{ .kernel = kernelName(batch), .instances = batch.instance_count, .outputs = device.layoutOf(model).linearize_count, .model = if (model == kind) "" else @tagName(model), .in_lanes = device.inLanes(kind), .replays = assembly.canReplay(batch) };
        instances += batch.instance_count;
        classes += batch.class_count;
        keeps_state = keeps_state or device.layoutOf(kind).state_count > 0;
        if (device.handWrittenOf(kind) != null and device.layoutOf(kind).state_count > 0) digital += batch.instance_count;
    }
    const linear: u32 = @intCast(circuit.voltage_sources.volts.len + circuit.resistors.siemens.len +
        circuit.grounded_capacitors.farads.len + circuit.coupling_capacitors.farads.len);
    const parasitics: u32 = @intCast(circuit.resistors.siemens.len + circuit.grounded_capacitors.farads.len +
        circuit.coupling_capacitors.farads.len);
    const devices = instances + linear;
    const features: plan.Features = .{
        .family = analysis.family,
        .unknowns = factored.unknownCount(),
        .devices = devices,
        .jacobian_nonzeros = factored.slotCount(),
        .factor_nonzeros = counts.nonzeros,
        .newton_iterations = analysis.newton_iterations,
        .lanes = analysis.lanes,
        .samples = analysis.samples,
        .sweep = analysis.sweep,
        .chooses_start = analysis.chooses_start,
        .linear_parasitic_share = if (devices == 0) 0 else @as(f64, @floatFromInt(parasitics)) / @as(f64, @floatFromInt(devices)),
        .duplicate_state_fraction = if (instances == 0) 0 else 1 - @as(f64, @floatFromInt(classes)) / @as(f64, @floatFromInt(instances)),
        .digital_share = if (devices == 0) 0 else @as(f64, @floatFromInt(digital)) / @as(f64, @floatFromInt(devices)),
        .factor_pairs = counts.pairs,
        .critical_path_depth = counts.depth,
        .widest_front = counts.widest_front,
        .wide_front_share = wideShare(counts),
        .dissected = if (dissected) |other| .{
            .nonzeros = other.nonzeros,
            .pairs = other.pairs,
            .depth = other.depth,
            .widest_front = other.widest_front,
            .wide_front_share = wideShare(other),
        } else null,
        .rows_in_lanes = analysis.rows_in_lanes,
        .lane_operations = analysis.lane_operations,
        .held_entries = analysis.held_entries,
        .fixed_nodes = analysis.fixed_nodes,
        .replay_bar = if (analysis.replay_bar == .none and keeps_state) .kept_state else analysis.replay_bar,
        .models = kernels,
        .krylov_iterations = if (trial) |measured| measured.iterations else null,
        .scaled_condition = if (trial) |measured| measured.condition else null,
    };
    assert(features.duplicate_state_fraction >= 0);
    assert(features.digital_share <= 1);
    assert(features.factor_nonzeros >= features.jacobian_nonzeros);
    return features;
}

/// How many last-level caches' cores a step of one transient of `models` is worth waking:
/// up to 8,000 transistors one cache's run it as fast as more do (DECISIONS KR7).
pub fn cachesOf(models: []const plan.ModelCount) u32 {
    var transistors: u32 = 0;
    for (models) |model| transistors += model.instances;
    return @max(1, @divCeil(transistors, 8_000));
}

/// What the row `row` of a transient asks for that replay on a budget was not
/// judged with: it was on ngspice's grid by the trapezoid, publishing the
/// point after Newton's last update, with no crossing watched (DECISIONS RB5).
pub fn replayBarOf(row: anytype) plan.ReplayBar {
    if (row.published == .linearised) return .ngspice_point;
    if (row.grid != .ngspice or row.method != .trapezoid) return .grid_or_method;
    return if (row.crossings.len != 0) .crossings else .none;
}

/// The pins of `overrides` that reach a batch of `family`: an integrator,
/// a window of steps, a replay on a budget and a held factor the transients, a steady-state solver the periodic
/// ones, a start those that choose one (DECISIONS T9, P5, BA3). A session
/// holds the operating points of the first two and the dependents of the last.
pub fn pinsFor(overrides: plan.Overrides, family: plan.Family, chooses_start: bool) plan.Overrides {
    var pins = overrides;
    if (family != .transient) pins.integrator = null;
    if (family != .transient) pins.window = null;
    if (family != .transient and pins.bypass == .budget) pins.bypass = null;
    if (family != .periodic) pins.steady = null;
    if (!chooses_start) pins.initialiser = null;
    if (family != .transient and pins.linear == .held_factor) pins.linear = null;
    return pins;
}

// ---- private ----

/// The share of F in wide fronts; 0 for a factor with no pairs.
fn wideShare(counts: sparse_lu.Counts) f64 {
    if (counts.pairs == 0) return 0;
    return @as(f64, @floatFromInt(counts.wide_pairs)) / @as(f64, @floatFromInt(counts.pairs));
}

/// The kernel name of a device batch: its model's name, the key of its machine-file rows.
fn kernelName(batch: core.circuit.Batch) []const u8 {
    return @tagName(device.kindOf(batch));
}
