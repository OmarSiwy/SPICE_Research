//! The batched evaluation kernel of a device: one column per unknown, per
//! instance field and, for a stateful device, per committed state field
//! in, one column per staged output out, the device's card by value. The body is the device's own `eval` and `q` in the scalar
//! family of the chosen mode, flattened to columns in `contract.outputs`
//! order, so the kernel adds no arithmetic of its own. Each element is one
//! instance at one lane; elements are independent, which is what lets the
//! execution layer run the body at any SIMD width and on a GPU.
//! Cites: build brief 4.3 and 4.4 (the state protocol: an evaluation reads
//! the committed state); docs/ARCHITECTURE.md section 6.1 (the kernel
//! contract); docs/DEVICE_INTERFACE.md sections 4 and 6; docs/DECISIONS.md D8.
//!
//! Contents:
//! - `pub const Mode`: `linearize` or `residual`, from the contract.
//! - `pub fn Evaluate(comptime D: type, comptime mode: Mode) type`: the kernel of device `D`.
//!     - `pub const name`, `pub const Scalar`, `pub const Params`
//!     - `pub const input_count`, `pub const output_count`, `pub const outputs`
//!     - `pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V`
//!     - `pub const entry`: the hand-written GPU entry, from `entries.zig`.
//! - `pub fn stateNames(comptime D: type) []const [:0]const u8`: `D`'s committed state fields, in column order.
//! - `pub inline fn stateOf(comptime D: type, comptime F: type, columns: ...) State(D, F)`: the state lanes from their columns.
//! - `pub fn State(comptime D: type, comptime F: type) type`: `D`'s state lanes, or `void`.
//! - `pub inline fn runElement(comptime D: type, comptime mode: Mode, inputs: ..., outputs: ..., count: u64, params: D.Model) void`
//! - `pub const kernels`: the kernel of every hand-written model in every mode.

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const contract = device.contract;
const entries = @import("entries.zig");

/// `linearize` or `residual`: which planes an evaluation fills.
pub const Mode = contract.Mode;

/// The kernel of every hand-written model in every mode: what the kernel
/// root exports in a GPU compilation. A production model runs on the CPU only.
pub const kernels = all: {
    var list: []const type = &.{};
    for (std.enums.values(device.Kind)) |kind| {
        if (!device.handWritten(kind)) continue;
        for (std.enums.values(Mode)) |mode| list = list ++ .{Evaluate(device.Device(kind), mode)};
    }
    break :all list;
};

/// Compile-time loop budget one instantiation of a body may use. The
/// default of 1,000 is spent by a three-terminal model.
const branch_quota = 200_000;

/// The evaluation kernel of device `D` in `mode`, under the kernel contract
/// of the execution layer. Inputs: the unknowns in `D.Unknown` order, the
/// fields of `D.Instance` in declaration order, then, when `D` declares
/// `State`, its committed state fields in declaration order. Outputs:
/// `contract.outputs(D, mode)`, in that order. Fails to compile for a
/// device that declares `batch_lead`.
pub fn Evaluate(comptime D: type, comptime mode: Mode) type {
    if (contract.declares(D, .batch_lead) and D.batch_lead) @compileError("device '" ++ D.name ++
        "' declares batch_lead: its body decides per point, and the lead protocol is not built. " ++
        "Make the body straight-line, or sort its batch by `region` (docs/DEVICE_INTERFACE.md)");
    const unknown_count = contract.unknownCount(D);
    const field_names = @typeInfo(D.Instance).@"struct".field_names;
    const state_names = stateNames(D);
    return struct {
        /// The exported name of the GPU entry.
        pub const name = D.name ++ "_" ++ @tagName(mode);
        /// Device values are answers.
        pub const Scalar = f64;
        /// The card, by value: one row per batch.
        pub const Params = D.Model;
        /// Columns read: unknowns, instance fields, then committed state fields.
        pub const input_count = unknown_count + field_names.len + state_names.len;
        /// Columns written: one per staged output.
        pub const output_count = contract.outputCount(D, mode);
        /// What each output column holds, in column order.
        pub const outputs = all: {
            @setEvalBranchQuota(branch_quota);
            break :all contract.outputs(D, mode);
        };

        /// One instance at each lane of `F`. Pure and straight-line; a NaN
        /// input gives NaN outputs in that lane only.
        pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V {
            // The family resolves every lane of every value at compile time, in the caller's budget.
            @setEvalBranchQuota(branch_quota);
            const x: [unknown_count]F.V = in[0..unknown_count].*;
            var instance: contract.Lanes(D.Instance, F.V) = undefined;
            inline for (field_names, 0..) |field, index| @field(instance, field) = in[unknown_count + index];
            const state = stateOf(D, F, in[unknown_count + field_names.len ..][0..state_names.len].*);
            var out: [output_count]F.V = undefined;
            if (mode == .residual) {
                const values = residual(D, F, x, params, instance, state);
                inline for (outputs, 0..) |output, index| out[index] = switch (output.plane) {
                    .f => values.f[comptime rowPosition(D, output.row)],
                    .q => values.q[output.row],
                    .g, .c => comptime unreachable,
                };
                return out;
            }
            const both = evalQ(D, contract.Family(F, contract.allUnknowns(D)), x, params, instance, state);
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

/// The names of `D`'s committed state fields: none for a stateless device.
pub fn stateNames(comptime D: type) []const [:0]const u8 {
    if (comptime !contract.declares(D, .State)) return &.{};
    return @typeInfo(D.State).@"struct".field_names;
}

/// The committed state of `D` at each lane of `F` from its columns, or
/// nothing for a stateless device.
pub inline fn stateOf(comptime D: type, comptime F: type, columns: [stateNames(D).len]F.V) State(D, F) {
    if (comptime !contract.declares(D, .State)) return {};
    var state: contract.Lanes(D.State, F.V) = undefined;
    inline for (comptime stateNames(D), columns) |field, column| @field(state, field) = column;
    return state;
}

/// What `stateOf` returns: `D`'s state lanes, or `void`.
pub fn State(comptime D: type, comptime F: type) type {
    if (comptime !contract.declares(D, .State)) return void;
    return contract.Lanes(D.State, F.V);
}

// ---- private ----

/// `contract.evalQ`, with a stateful device's committed state passed last
/// (docs/DEVICE_INTERFACE.md section 6).
inline fn evalQ(comptime D: type, comptime S: type, x: anytype, model: D.Model, instance: anytype, state: State(D, S.Lane)) contract.EvalQ(D, S) {
    if (comptime !contract.declares(D, .State)) return contract.evalQ(D, S, x, model, instance);
    if (comptime contract.declares(D, .evalQ)) return D.evalQ(S, x, model, instance, state);
    return .{
        .f = D.eval(S, x, model, instance, state),
        .q = if (comptime contract.declares(D, .q)) D.q(S, x, model, instance, state) else .{},
    };
}

/// `contract.residual`, with a stateful device's committed state passed
/// last: its own `residual`, or `evalQ` in the family that carries only
/// the `ddx_reads` lanes, whose values are the full evaluation's bit for bit.
inline fn residual(comptime D: type, comptime F: type, x: anytype, model: D.Model, instance: anytype, state: State(D, F)) contract.Residual(D, F) {
    if (comptime !contract.declares(D, .State)) return contract.residual(D, F, x, model, instance);
    if (comptime contract.declares(D, .residual)) return D.residual(F, x, model, instance, state);
    const reads: contract.Mask = if (comptime contract.declares(D, .ddx_reads)) D.ddx_reads else 0;
    const both = evalQ(D, contract.Family(F, reads), x, model, instance, state);
    var result: contract.Residual(D, F) = undefined;
    inline for (0..contract.rowCount(D)) |position| result.f[position] = both.f[position].val();
    inline for (0..contract.siteCount(D)) |site| result.q[site] = both.q[site].val();
    return result;
}

/// The position of `row` among the rows `D.eval` writes.
fn rowPosition(comptime D: type, comptime row: comptime_int) comptime_int {
    const bit = @as(contract.Mask, 1) << row;
    std.debug.assert(D.jac_rows & bit != 0);
    return @popCount(@as(contract.Mask, D.jac_rows) & (bit - 1));
}
