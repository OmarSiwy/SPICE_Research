//! A two-input NAND gate with an analog bridge: a digital primitive under
//! the device contract. Its input pins' voltages, its committed bit and its
//! card in; its output pin's current and charge out, and, at an accepted
//! point, its bit there. Each input is sampled against the card's
//! threshold in `accept`, so the output follows its inputs from the
//! accepted point on, through the bridge's drive and pin capacitance
//! (`bridge.zig`). The inputs draw no current.
//! Cites: build brief 4.4 and 4.7; docs/DEVICE_INTERFACE.md section 6.
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`, `pub const State = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`, `pub const q_pattern`, `pub const q_stamps`
//! - `pub inline fn eval(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Rows(@This(), S)`
//! - `pub inline fn q(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Sites(@This(), S)`
//! - `pub inline fn accept(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Lanes(State, S.V)`
//! - `pub fn dcPattern(model: Model) [3]contract.Mask`

const contract = @import("../contract.zig");
const bridge = @import("bridge.zig");

/// The prefix of this model's GPU entries.
pub const name = "nand";

/// Two input pins and the output pin, each against ground.
pub const Unknown = enum(u8) { a, b, out };
/// No internal unknown.
pub const terminal_count = 3;

/// The card: the bridge's threshold, levels, drive and pin capacitance.
pub const Model = extern struct {
    /// The inputs' logic threshold, in volts.
    threshold: f64 = 0.5,
    /// The output's level for a 0, in volts.
    low: f64 = 0,
    /// The output's level for a 1, in volts.
    high: f64 = 1,
    /// The output's drive conductance, in siemens.
    conductance: f64 = 1e-3,
    /// The output pin's capacitance, in farads.
    capacitance: f64 = 1e-12,
};

/// No per-instance value.
pub const Instance = extern struct {};

/// The committed output bit: high with both inputs at rest low.
pub const State = extern struct { out_bit: f64 = 1 };

/// Only the output pin carries current.
pub const jac_rows = output;
/// The output row reads the output pin; the input rows are no rows.
pub const jac_pattern = [_]contract.Mask{ 0, 0, output };
/// One charge: the output pin's.
pub const q_pattern = [_]contract.Mask{output};
/// The pin charge enters the output row.
pub const q_stamps = [_]contract.QStamp(Unknown){.{ .site = 0, .row = .out, .sign = .plus }};

const output = contract.mask(Unknown, .{.out});

/// The output pin's current: its level through the drive conductance.
pub inline fn eval(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Rows(@This(), S) {
    _ = instance;
    const v = contract.probes(@This(), S, x);
    const target = bridge.level(S.Lane, state.out_bit, model.low, model.high);
    return contract.rows(@This(), S, .{ .out = v.out.sub(S.lift(target)).scale(model.conductance) });
}

/// The output pin's charge.
pub inline fn q(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Sites(@This(), S) {
    _ = .{ instance, state };
    const v = contract.probes(@This(), S, x);
    return contract.sites(@This(), S, .{v.out.scale(model.capacitance)});
}

/// The bit after an accepted point: 0 when both inputs read 1, else 1.
pub inline fn accept(comptime S: type, x: [3]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Lanes(State, S.V) {
    _ = .{ instance, state };
    const F = S.Lane;
    return .{ .out_bit = F.splat(1) - bridge.bit(F, x[0], model.threshold) * bridge.bit(F, x[1], model.threshold) };
}

/// The output row depends on the output at DC; an input draws no current.
pub fn dcPattern(model: Model) [3]contract.Mask {
    _ = model;
    return jac_pattern;
}

comptime {
    contract.validate(@This());
}

// ---- tests ----

const std = @import("std");

test "the gate's bit is NAND of its inputs' bits, whatever it held" {
    // Oracle: the NAND truth table, by hand, from both committed bits.
    const F = @import("core").lanes.Lanes(f64, 1);
    const S = contract.Family(F, 0);
    const card: Model = .{ .threshold = 0.5 };
    for ([_]f64{ 0, 1 }) |held| for ([_][2]f64{ .{ 0.1, 0.1 }, .{ 0.9, 0.1 }, .{ 0.1, 0.9 }, .{ 0.9, 0.9 } }) |inputs| {
        const next = accept(S, .{ inputs[0], inputs[1], 0 }, card, .{}, .{ .out_bit = held });
        try std.testing.expectEqual(@as(f64, if (inputs[0] > 0.5 and inputs[1] > 0.5) 0 else 1), next.out_bit);
    };
}
