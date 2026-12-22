//! A toggle flip-flop with an analog bridge: a digital primitive under the
//! device contract. Its clock pin's voltage, its committed bits and its
//! card in; its output pin's current and charge out, and, at an accepted
//! point, its bits after that point. The clock is sampled against the
//! card's threshold in `accept`: a rising sample (low last, high now)
//! flips the output bit, so a chain of these, each clocked by the one
//! before, is a ripple counter and a divider by two per stage. The output
//! drives its level through the card's conductance into the card's pin
//! capacitance (`bridge.zig`). The clock pin draws no current. The bits
//! are committed only on an accepted step, by the host.
//! Cites: build brief 4.4 and 4.7 (discrete state committed on accepted
//! steps; the bridge's stamps); docs/DEVICE_INTERFACE.md section 6.
//!
//! Contents:
//! - `pub const name`, `pub const Unknown`, `pub const terminal_count`
//! - `pub const Model = extern struct`, `pub const Instance = extern struct`, `pub const State = extern struct`
//! - `pub const jac_rows`, `pub const jac_pattern`, `pub const q_pattern`, `pub const q_stamps`
//! - `pub inline fn eval(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Rows(@This(), S)`
//! - `pub inline fn q(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Sites(@This(), S)`
//! - `pub inline fn accept(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Lanes(State, S.V)`
//! - `pub fn dcPattern(model: Model) [2]contract.Mask`

const contract = @import("../contract.zig");
const bridge = @import("bridge.zig");

/// The prefix of this model's GPU entries.
pub const name = "toggle";

/// The clock pin and the output pin, each against ground.
pub const Unknown = enum(u8) { clock, out };
/// No internal unknown.
pub const terminal_count = 2;

/// The card: the bridge's threshold, levels, drive and pin capacitance.
pub const Model = extern struct {
    /// The clock's logic threshold, in volts.
    threshold: f64 = 0.5,
    /// The output's level for a 0, in volts.
    low: f64 = 0,
    /// The output's level for a 1, in volts.
    high: f64 = 1,
    /// The output's drive conductance, in siemens.
    conductance: f64 = 1e-3,
    /// The output pin's capacitance, in farads: the edge's time constant is this over the drive.
    capacitance: f64 = 1e-12,
};

/// No per-instance value.
pub const Instance = extern struct {};

/// The committed bits: the output, and the clock as last sampled.
pub const State = extern struct { out_bit: f64 = 0, clock_bit: f64 = 0 };

/// Only the output pin carries current.
pub const jac_rows = output;
/// The output row reads the output pin; the clock row is no row.
pub const jac_pattern = [_]contract.Mask{ 0, output };
/// One charge: the output pin's.
pub const q_pattern = [_]contract.Mask{output};
/// The pin charge enters the output row.
pub const q_stamps = [_]contract.QStamp(Unknown){.{ .site = 0, .row = .out, .sign = .plus }};

const output = contract.mask(Unknown, .{.out});

/// The output pin's current: its level through the drive conductance.
pub inline fn eval(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Rows(@This(), S) {
    _ = instance;
    const v = contract.probes(@This(), S, x);
    const target = bridge.level(S.Lane, state.out_bit, model.low, model.high);
    return contract.rows(@This(), S, .{ .out = v.out.sub(S.lift(target)).scale(model.conductance) });
}

/// The output pin's charge.
pub inline fn q(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Sites(@This(), S) {
    _ = .{ instance, state };
    const v = contract.probes(@This(), S, x);
    return contract.sites(@This(), S, .{v.out.scale(model.capacitance)});
}

/// The bits after an accepted point: the clock sampled, and the output
/// flipped where the clock rose since its last sample.
pub inline fn accept(comptime S: type, x: [2]S.V, model: Model, instance: contract.Lanes(Instance, S.V), state: contract.Lanes(State, S.V)) contract.Lanes(State, S.V) {
    _ = instance;
    const F = S.Lane;
    const clock = bridge.bit(F, x[0], model.threshold);
    const rising = clock * (F.splat(1) - state.clock_bit);
    return .{ .out_bit = state.out_bit + rising * (F.splat(1) - F.splat(2) * state.out_bit), .clock_bit = clock };
}

/// The output row depends on the output at DC; an input draws no current.
pub fn dcPattern(model: Model) [2]contract.Mask {
    _ = model;
    return jac_pattern;
}

comptime {
    contract.validate(@This());
}

// ---- tests ----

const std = @import("std");

test "the output flips on a rising clock sample and on no other" {
    // Oracle: a toggle flip-flop's truth table, by hand: low to high flips, high to
    // high, high to low and low to low keep the bit.
    const F = @import("core").lanes.Lanes(f64, 1);
    const S = contract.Family(F, 0);
    const card: Model = .{ .threshold = 0.5 };
    const cases = [_]struct { clock: f64, last: f64, bit: f64, want: f64 }{
        .{ .clock = 0.9, .last = 0, .bit = 0, .want = 1 },
        .{ .clock = 0.9, .last = 0, .bit = 1, .want = 0 },
        .{ .clock = 0.9, .last = 1, .bit = 1, .want = 1 },
        .{ .clock = 0.1, .last = 1, .bit = 1, .want = 1 },
        .{ .clock = 0.1, .last = 0, .bit = 0, .want = 0 },
    };
    for (cases) |case| {
        const next = accept(S, .{ case.clock, 0 }, card, .{}, .{ .out_bit = case.bit, .clock_bit = case.last });
        try std.testing.expectEqual(case.want, next.out_bit);
        try std.testing.expectEqual(@as(f64, if (case.clock > 0.5) 1 else 0), next.clock_bit);
    }
}
