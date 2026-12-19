//! The batched evaluation kernel of a device: one column per unknown and
//! per instance field in, one column per staged output out, the device's
//! card by value. The body is the device's own `eval` and `q` in the scalar
//! family of the chosen mode, flattened to columns in `contract.outputs`
//! order, so the kernel adds no arithmetic of its own. Each element is one
//! instance at one lane; elements are independent, which is what lets the
//! execution layer run the body at any SIMD width and on a GPU.
//! Cites: build brief 4.3 and 4.4; docs/ARCHITECTURE.md section 6.1 (the
//! kernel contract); docs/DEVICE_INTERFACE.md section 4 (the column order).
//!
//! Contents:
//! - `pub const Mode`: `linearize` or `residual`, from the contract.
//! - `pub fn Evaluate(comptime D: type, comptime mode: Mode) type`: the kernel of device `D`.
//!     - `pub const name`, `pub const Scalar`, `pub const Params`
//!     - `pub const input_count`, `pub const output_count`, `pub const outputs`
//!     - `pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V`
//!     - `pub const entry`: the hand-written GPU entry, from `entries.zig`.
//! - `pub inline fn runElement(comptime D: type, comptime mode: Mode, inputs: ..., outputs: ..., count: u64, params: D.Model) void`
//! - `pub const kernels`: the kernel of every shipped model in every mode.

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const contract = device.contract;
const entries = @import("entries.zig");

/// `linearize` or `residual`: which planes an evaluation fills.
pub const Mode = contract.Mode;

/// The kernel of every shipped model in every mode: what the kernel root
/// exports in a GPU compilation.
pub const kernels = all: {
    const kinds = std.enums.values(device.Kind);
    const modes = std.enums.values(Mode);
    var list: [kinds.len * modes.len]type = undefined;
    for (kinds, 0..) |kind, k| for (modes, 0..) |mode, m| {
        list[k * modes.len + m] = Evaluate(device.Device(kind), mode);
    };
    break :all list;
};

/// Compile-time loop budget one instantiation of a body may use. The
/// default of 1,000 is spent by a three-terminal model.
const branch_quota = 200_000;

/// The evaluation kernel of device `D` in `mode`, under the kernel contract
/// of the execution layer. Inputs: the unknowns in `D.Unknown` order, then
/// the fields of `D.Instance` in declaration order. Outputs:
/// `contract.outputs(D, mode)`, in that order. Fails to compile for a
/// device that declares `batch_lead` or `State`.
pub fn Evaluate(comptime D: type, comptime mode: Mode) type {
    if (contract.declares(D, .batch_lead) and D.batch_lead) @compileError("device '" ++ D.name ++
        "' declares batch_lead: its body decides per point, and the lead protocol is not built. " ++
        "Make the body straight-line, or sort its batch by `region` (docs/DEVICE_INTERFACE.md)");
    if (contract.declares(D, .State)) @compileError("device '" ++ D.name ++
        "' declares State: its committed state is a plane of its own that src/events/ owns, " ++
        "which is not built (docs/DEVICE_INTERFACE.md section 6)");
    const unknown_count = contract.unknownCount(D);
    const field_names = @typeInfo(D.Instance).@"struct".field_names;
    return struct {
        /// The exported name of the GPU entry.
        pub const name = D.name ++ "_" ++ @tagName(mode);
        /// Device values are answers.
        pub const Scalar = f64;
        /// The card, by value: one row per batch.
        pub const Params = D.Model;
        /// Columns read: unknowns, then instance fields.
        pub const input_count = unknown_count + field_names.len;
        /// Columns written: one per staged output.
        pub const output_count = contract.outputCount(D, mode);
        /// What each output column holds, in column order.
        pub const outputs = contract.outputs(D, mode);

        /// One instance at each lane of `F`. Pure and straight-line; a NaN
        /// input gives NaN outputs in that lane only.
        pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V {
            // The family resolves every lane of every value at compile time, in the caller's budget.
            @setEvalBranchQuota(branch_quota);
            const x: [unknown_count]F.V = in[0..unknown_count].*;
            var instance: contract.Lanes(D.Instance, F.V) = undefined;
            inline for (field_names, 0..) |field, index| @field(instance, field) = in[unknown_count + index];
            var out: [output_count]F.V = undefined;
            if (mode == .residual) {
                const values = contract.residual(D, F, x, params, instance);
                inline for (outputs, 0..) |output, index| out[index] = switch (output.plane) {
                    .f => values.f[comptime rowPosition(D, output.row)],
                    .q => values.q[output.row],
                    .g, .c => comptime unreachable,
                };
                return out;
            }
            const both = contract.evalQ(D, contract.Family(F, contract.allUnknowns(D)), x, params, instance);
            inline for (outputs, 0..) |output, index| {
                out[index] = switch (output.plane) {
                    .f => both.f[comptime rowPosition(D, output.row)].val(),
                    .g => both.f[comptime rowPosition(D, output.row)].ddxAt(output.column),
                    .q => both.q[output.row].val(),
                    .c => both.q[output.row].ddxAt(output.column),
                };
            }
            return out;
        }

        /// The GPU entry: one thread per element, at width 1.
        pub const entry = entries.of(D, mode);
    };
}

/// The body of a GPU entry of `Evaluate(D, mode)`: evaluates the element
/// this GPU thread owns, when it is below `count`. A hand-written entry is
/// its flattened parameter list and one call of this.
pub inline fn runElement(
    comptime D: type,
    comptime mode: Mode,
    inputs: [Evaluate(D, mode).input_count]exec.device.Global(f64),
    outputs: [Evaluate(D, mode).output_count]exec.device.Global(f64),
    count: u64,
    params: D.Model,
) void {
    const K = Evaluate(D, mode);
    const element = exec.device.globalIndex();
    if (element >= count) return;
    var in: [K.input_count]f64 = undefined;
    inline for (&in, inputs) |*value, column| value.* = column[element];
    const out = K.body(core.lanes.Lanes(f64, 1), in, params);
    inline for (out, outputs) |value, column| column[element] = value;
}

comptime {
    std.debug.assert(core.precision.allowed(.answer, .double));
}

// ---- private ----

/// The position of `row` among the rows `D.eval` writes.
fn rowPosition(comptime D: type, comptime row: comptime_int) comptime_int {
    const bit = @as(contract.Mask, 1) << row;
    std.debug.assert(D.jac_rows & bit != 0);
    return @popCount(@as(contract.Mask, D.jac_rows) & (bit - 1));
}
