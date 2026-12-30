//! What a graphics card takes: the few numbers a calibration read on the card that is there in; nanoseconds of a transient that runs on
//! it, stage by stage, out. A card's round is the window's (`src/window/card/`): every transistor of every step in it, some
//! solves, and launches and waits that hang on no size. The host's prices are `stages.zig`'s; this has none of them.
//! Cites: docs/DECISIONS.md TW12, TW13, FC10, CH1; `research/campaign/card/choice/KILL.md`.
//!
//! Contents:
//! - `pub const Card = struct`: one card's prices.
//!     - `pub fn flawed(card: Card) bool`
//!     - `pub fn once(card: Card, features: *const plan.Features) f64`
//!     - `pub fn round(card: Card, features: *const plan.Features, window: u32) f64`
//!     - `pub fn transistors(card: Card, host: *const plan.machine.Host, features: *const plan.Features, window: u32, threads: u32) f64`
//!     - `pub fn entriesOf(features: *const plan.Features) f64`: of the matrix and the held factor.

const std = @import("std");
const exec = @import("exec");
const plan = @import("plan");

/// One card's prices, in nanoseconds.
pub const Card = struct {
    /// What its driver calls it.
    name: []const u8,
    backend: exec.Backend,
    /// The driver's own start, once a process.
    start: f64,
    /// A run's: the card opened, its images loaded; and what each entry adds, the inverses that the host makes the most of it.
    run: f64,
    made: f64,
    /// A round's launches and waits, whatever the circuit; and what each entry of each step in the window adds.
    round_least: f64,
    entry: f64,
    /// A transistor's evaluation over the same on one thread of the host, whose rows know every model.
    evaluation: f64,

    /// Whether some price is no number or below nothing.
    pub fn flawed(card: Card) bool {
        for ([_]f64{ card.start, card.run, card.made, card.round_least, card.entry, card.evaluation }) |price| {
            if (!std.math.isFinite(price) or price < 0) return true;
        }
        return card.backend == .cpu;
    }

    /// What a run pays before its first round.
    pub fn once(card: Card, features: *const plan.Features) f64 {
        return card.start + card.run + card.made * entriesOf(features);
    }

    /// A round of `window` steps without its transistors.
    pub fn round(card: Card, features: *const plan.Features, window: u32) f64 {
        return card.round_least + card.entry * entriesOf(features) * @as(f64, @floatFromInt(window));
    }

    /// The devices of `window` steps: on the card where it has their kernel, else on `threads` threads of `host`, for which the card waits.
    pub fn transistors(card: Card, host: *const plan.machine.Host, features: *const plan.Features, window: u32, threads: u32) f64 {
        var microseconds: f64 = 0;
        for (features.models, 0..) |model, index| {
            var alone = features.*;
            alone.models = features.models[index..][0..1];
            microseconds += if (model.on_card) card.evaluation * plan.cost.hostEvaluate(host, &alone, 1) else plan.cost.hostEvaluate(host, &alone, threads);
        }
        return 1e3 * microseconds * @as(f64, @floatFromInt(window));
    }

    /// The entries of the matrix and of the held factor, which a solve walks over and over.
    pub fn entriesOf(features: *const plan.Features) f64 {
        return @floatFromInt(features.jacobian_nonzeros + (features.held_entries orelse features.factor_nonzeros));
    }
};

// ---- tests ----

test Card {
    // Oracle: hand arithmetic. 30 entries at 2 ns once and 0.5 a step, 12 steps: 100 + 10 + 60 and 40 + 180. 100 transistors take the host 10 us a pass,
    // a fifth of it the card: 24 us for 12 steps; without a kernel for them the host's own 120 us.
    const card: Card = .{ .name = "", .backend = .cuda, .start = 100, .run = 10, .made = 2, .round_least = 40, .entry = 0.5, .evaluation = 0.2 };
    const host: plan.machine.Host = .{ .name = "", .models = &.{.{ .kernel = "device", .evaluate = &.{.{ .size = 100, .microseconds = 10, .evidence = .measured }} }} };
    var features: plan.Features = .{ .family = .transient, .unknowns = 10, .jacobian_nonzeros = 10, .factor_nonzeros = 100, .factor_pairs = 1, .held_entries = 20, .models = &.{.{ .kernel = "device", .instances = 100, .on_card = true }} };
    try std.testing.expectApproxEqRel(@as(f64, 170), card.once(&features), 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 220), card.round(&features, 12), 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 24_000), card.transistors(&host, &features, 12, 1), 1e-12);
    features.models = &.{.{ .kernel = "device", .instances = 100 }};
    try std.testing.expectApproxEqRel(@as(f64, 120_000), card.transistors(&host, &features, 12, 1), 1e-12);
}
