//! The state update of a stateful device at an accepted point, as an
//! element kernel: the unknowns of the point, the instance fields and the
//! committed state in; the state the device's `accept` computes out, which
//! the host writes to the pending plane and commits only on an accepted
//! step. Nothing is written by the device itself, so a stage point or a
//! rejected step leaves the committed plane as it was.
//! Cites: build brief 4.4 (the state protocol: `accept` computes, the host
//! commits) and 4.7; docs/DEVICE_INTERFACE.md section 6; docs/ARCHITECTURE.md
//! section 6.1 (the kernel contract).
//!
//! Contents:
//! - `pub fn Accept(comptime D: type) type`: the accept kernel of a device that declares `State`.
//!     - `pub const name`, `pub const Scalar`, `pub const Params`, `pub const input_count`, `pub const output_count`
//!     - `pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V`

const std = @import("std");
const device = @import("device");
const evaluate = @import("evaluate/root.zig");
const contract = device.contract;

/// The kernel that runs device `D`'s `accept`. Inputs: as
/// `evaluate.Evaluate(D, mode)`'s, the unknowns, the instance fields and
/// the committed state. Outputs: the state after the point, one column per
/// field of `D.State` in declaration order. A device with no State does
/// not compile here.
pub fn Accept(comptime D: type) type {
    comptime std.debug.assert(contract.declares(D, .State));
    const unknown_count = contract.unknownCount(D);
    const field_names = @typeInfo(D.Instance).@"struct".field_names;
    const state_names = evaluate.stateNames(D);
    return struct {
        /// The kernel's name.
        pub const name = D.name ++ "_accept";
        /// State values are answers.
        pub const Scalar = f64;
        /// The card, by value.
        pub const Params = D.Model;
        /// Columns read: unknowns, instance fields, committed state.
        pub const input_count = unknown_count + field_names.len + state_names.len;
        /// Columns written: the state after the point.
        pub const output_count = state_names.len;

        /// One instance at each lane of `F`: the device's `accept` in the
        /// family that carries no derivative.
        pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V {
            var instance: contract.Lanes(D.Instance, F.V) = undefined;
            inline for (field_names, 0..) |field, index| @field(instance, field) = in[unknown_count + index];
            const state = evaluate.stateOf(D, F, in[unknown_count + field_names.len ..][0..state_names.len].*);
            const next = D.accept(contract.Family(F, 0), in[0..unknown_count].*, params, instance, state);
            var out: [output_count]F.V = undefined;
            inline for (state_names, &out) |field, *value| value.* = @field(next, field);
            return out;
        }
    };
}
