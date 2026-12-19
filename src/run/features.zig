//! The planner's view of one lane batch: the circuit, the technique's
//! system, the linear solver's symbolic part and the analysis's own
//! estimates in; one `plan.Features` out. Each owner's numbers come from
//! that owner's plain data: counts and shares from the circuit, `z` from
//! the technique's pattern, `nnz(L+U)`, `F`, depth and the widest front from
//! the symbolic factor, and the family, iterations and lanes from the
//! analysis and the schedule.
//! Cites: build brief 4.9 ("Features"); circuit-sim-by-hand
//! `00-shared-example.md` section 7 (the symbols); docs/REQUESTS.md,
//! requests 7, 8 and 9.
//!
//! Contents:
//! - `pub const Analysis = struct`: what an analysis says of one batch.
//! - `pub fn of(circuit: *const Circuit, jacobian_nonzeros: u64, symbolic: *const dense_lu.Symbolic, analysis: Analysis, kernels: []plan.ModelCount) plan.Features`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const solver = @import("solver");
const device = @import("device");
const plan = @import("plan");
const dense_lu = solver.linear.dense_lu;
const Circuit = core.circuit.Circuit;

/// What the analysis and the schedule say of one lane batch.
pub const Analysis = struct {
    family: plan.Family,
    /// Newton iterations one lane is expected to take.
    newton_iterations: u32,
    /// The lane family's whole population (`sched.Batch.population`).
    lanes: u32,
};

/// Columns from which a front counts as wide (brief 2.5, "columns at least 256 wide").
const wide_front = 256;

/// The features of one lane batch. `kernels` receives one entry per device
/// batch of the circuit, in batch order, and is what `models` points at.
/// Asserts that `kernels` holds one entry per device batch and that the
/// circuit has an unknown.
pub fn of(circuit: *const Circuit, jacobian_nonzeros: u64, symbolic: *const dense_lu.Symbolic, analysis: Analysis, kernels: []plan.ModelCount) plan.Features {
    assert(kernels.len == circuit.batches.len);
    assert(circuit.unknown_count >= 1);
    var instances: u32 = 0;
    var classes: u32 = 0;
    for (circuit.batches, kernels) |batch, *kernel| {
        kernel.* = .{ .kernel = kernelName(batch), .instances = batch.instance_count };
        instances += batch.instance_count;
        classes += batch.class_count;
    }
    const linear: u32 = @intCast(circuit.voltage_sources.volts.len + circuit.resistors.siemens.len +
        circuit.grounded_capacitors.farads.len + circuit.coupling_capacitors.farads.len);
    const parasitics: u32 = @intCast(circuit.resistors.siemens.len + circuit.grounded_capacitors.farads.len +
        circuit.coupling_capacitors.farads.len);
    const devices = instances + linear;
    const n: u64 = symbolic.n;
    const features: plan.Features = .{
        .family = analysis.family,
        .unknowns = circuit.unknown_count,
        .devices = devices,
        .jacobian_nonzeros = jacobian_nonzeros,
        .factor_nonzeros = symbolic.factorNonzeros(),
        .newton_iterations = analysis.newton_iterations,
        .lanes = analysis.lanes,
        .linear_parasitic_share = if (devices == 0) 0 else @as(f64, @floatFromInt(parasitics)) / @as(f64, @floatFromInt(devices)),
        .duplicate_state_fraction = if (instances == 0) 0 else 1 - @as(f64, @floatFromInt(classes)) / @as(f64, @floatFromInt(instances)),
        .factor_pairs = symbolic.factorPairs(),
        // A dense factor's every column waits on the one before it, and its one front is the whole matrix.
        .critical_path_depth = symbolic.n,
        .widest_front = symbolic.n,
        .wide_front_share = if (n >= wide_front) 1 else 0,
        .models = kernels,
    };
    assert(features.duplicate_state_fraction >= 0);
    assert(features.factor_nonzeros >= features.jacobian_nonzeros);
    return features;
}

// ---- private ----

/// The kernel name of a device batch: its model's name, the key of its machine-file rows.
fn kernelName(batch: core.circuit.Batch) []const u8 {
    return switch (device.kindOf(batch)) {
        inline else => |kind| device.Device(kind).name,
    };
}
