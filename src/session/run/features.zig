//! The planner's view of one lane batch: the circuit, the technique's
//! system, the linear solver's symbolic part and the analysis's own
//! estimates in; one `plan.Features` out. Each owner's numbers come from
//! that owner's plain data: counts and shares from the circuit, `z` from
//! the technique's pattern, `nnz(L+U)` and `F` from the sparse LU's symbolic
//! step, and the family, iterations and lanes from the analysis and the schedule.
//! Cites: build brief 4.9 ("Features"); circuit-sim-by-hand
//! `00-shared-example.md` section 7 (the symbols); docs/REQUESTS.md,
//! requests 7, 8 and 9.
//!
//! Contents:
//! - `pub const Analysis = struct`: what an analysis says of one batch.
//! - `pub fn of(circuit: *const Circuit, factored: Pattern, counts: sparse_lu.Counts, dissected: ?sparse_lu.Counts, trial: ?admission.Trial, analysis: Analysis, kernels: []plan.ModelCount, kernel_of: []u32) plan.Features`
//! - `pub fn replayBarOf(row: anytype) plan.ReplayBar`: what a transient's row asks that replay was not judged with.
//! - `pub fn pinsFor(overrides: plan.Overrides, family: plan.Family, chooses_start: bool, is_summed: bool) plan.Overrides`: the pins that reach a family's batches.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const device = @import("device");
const plan = @import("plan");
const assembly = @import("assembly");
const window = @import("window");
const admission = @import("admission.zig");
const sparse_lu = @import("sparse_lu");
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;

/// What the analysis and the schedule say of one lane batch.
pub const Analysis = struct {
    family: plan.Family,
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
    on_card: bool = false,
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
/// `kernels` receives one row per kernel, in the order of their first batches, and is what `models` points at; `kernel_of` each batch's row.
/// The cards of one kernel are priced together: with a card a transistor, one row a batch made each question of the planner a walk
/// over all of them, and its walk over the rows the square of that.
/// Asserts that both hold one entry per device batch and that the circuit has an unknown.
pub fn of(circuit: *const Circuit, factored: Pattern, counts: sparse_lu.Counts, dissected: ?sparse_lu.Counts, trial: ?admission.Trial, analysis: Analysis, kernels: []plan.ModelCount, kernel_of: []u32) plan.Features {
    assert(kernels.len == circuit.batches.len);
    assert(circuit.unknown_count >= 1);
    var instances: u32 = 0;
    var count: u32 = 0;
    for (circuit.batches, kernel_of) |batch, *row| {
        const kind = device.kindOf(batch);
        const model = device.modelOfKernel(kind);
        // The model's outputs, whatever kernel serves the card: the proxy ranks models.
        const own: plan.ModelCount = .{ .kernel = kernelName(batch), .instances = 0, .outputs = device.layoutOf(model).linearize_count, .gated = device.gated(batch), .model = if (model == kind) "" else device.nameOf(model), .in_lanes = device.inLanes(kind), .replays = assembly.canReplay(batch), .on_card = window.card.hasImage(kind) };
        row.* = for (kernels[0..count], 0..) |known, at| {
            if (known.kernel.ptr == own.kernel.ptr and known.gated == own.gated and known.replays == own.replays) break @intCast(at);
        } else count;
        if (row.* == count) {
            kernels[count] = own;
            count += 1;
        }
        kernels[row.*].instances += batch.instance_count;
        instances += batch.instance_count;
    }
    const linear: u32 = @intCast(circuit.voltage_sources.volts.len + circuit.resistors.siemens.len +
        circuit.grounded_capacitors.farads.len + circuit.coupling_capacitors.farads.len);
    const parasitics: u32 = @intCast(circuit.resistors.siemens.len + circuit.grounded_capacitors.farads.len +
        circuit.coupling_capacitors.farads.len);
    const devices = instances + linear;
    const features: plan.Features = .{
        .family = analysis.family,
        .unknowns = factored.unknownCount(),
        .linear = circuit.isLinear(),
        .jacobian_nonzeros = factored.slotCount(),
        .longest_column = if (analysis.on_card) longestColumn(factored) else 0,
        .factor_nonzeros = counts.nonzeros,
        .lanes = analysis.lanes,
        .samples = analysis.samples,
        .sweep = analysis.sweep,
        .chooses_start = analysis.chooses_start,
        .linear_parasitic_share = if (devices == 0) 0 else @as(f64, @floatFromInt(parasitics)) / @as(f64, @floatFromInt(devices)),
        .factor_pairs = counts.pairs,
        .dissected = if (dissected) |other| .{ .nonzeros = other.nonzeros, .pairs = other.pairs } else null,
        .rows_in_lanes = analysis.rows_in_lanes,
        .lane_operations = analysis.lane_operations,
        .held_entries = analysis.held_entries,
        .on_card = analysis.on_card,
        .fixed_nodes = analysis.fixed_nodes,
        .replay_bar = analysis.replay_bar,
        .models = kernels[0..count],
        .krylov_iterations = if (trial) |measured| measured.iterations else null,
        .scaled_condition = if (trial) |measured| measured.condition else null,
    };
    assert(features.factor_nonzeros >= features.jacobian_nonzeros);
    return features;
}

/// What the row `row` of a transient asks for that replay on a budget was not
/// judged with: it was on ngspice's grid, or on ours, by the trapezoid, publishing the
/// point after Newton's last update, with no crossing watched (DECISIONS RB5, SC28).
pub fn replayBarOf(row: anytype) plan.ReplayBar {
    if (row.published == .linearised) return .ngspice_point;
    if (row.grid == .fixed or row.method != .trapezoid or row.damping != 0.5) return .grid_or_method;
    return if (row.crossings.len != 0) .crossings else .none;
}

/// The pins of `overrides` that reach a batch of `family`: an integrator,
/// a window of steps, a card, a replay on a budget and a held factor the transients, a steady-state solver the periodic
/// ones, a start those that choose one (DECISIONS T9, P5, BA3). A session
/// holds the operating points of the first two and the dependents of the last. Where the matrix has the sums of wires (`is_summed`) it is the whole one under its
/// one factor, and a run steps one at a time unless it is told otherwise.
pub fn pinsFor(overrides: plan.Overrides, family: plan.Family, chooses_start: bool, is_summed: bool) plan.Overrides {
    var pins = overrides;
    if (is_summed) pins.linear, pins.ordering, pins.bypass, pins.window = .{ .sparse_lu, .minimum_degree, .none, pins.window orelse 1 };
    if (family != .transient) pins.integrator = null;
    if (family != .transient) pins.window = null;
    if (family != .transient) pins.evaluate = null;
    if (family != .transient and pins.bypass == .budget) pins.bypass = null;
    if (family != .periodic) pins.steady = null;
    if (!chooses_start) pins.initialiser = null;
    if (family != .transient and pins.linear == .held_factor) pins.linear = null;
    return pins;
}

// ---- private ----

/// The most entries of a column of `pattern`.
fn longestColumn(pattern: Pattern) u32 {
    var longest: u32 = 0;
    for (pattern.column_starts[1..], pattern.column_starts[0..pattern.unknownCount()]) |end, start| longest = @max(longest, end - start);
    return longest;
}

/// The kernel name of a device batch: its model's name, the key of its machine-file rows.
fn kernelName(batch: core.circuit.Batch) []const u8 {
    return device.nameOf(device.kindOf(batch));
}
