//! What a graphics card takes: the few numbers a calibration read on the card that is there in; nanoseconds of a transient that runs on
//! it, stage by stage, out. A card's round is the window's (`src/analysis/window/card/`): every transistor of every step in it, some
//! solves, and launches and waits that hang on no size. The host's prices are `stages.zig`'s; this has none of them.
//! Cites: docs/DECISIONS.md TW12, FC10, CH1; `research/campaign/card/choice/KILL.md`.
//!
//! Contents:
//! - `pub const Card = struct`: one card's prices.
//!     - `pub fn flawed(card: Card) bool`
//!     - `pub fn once(card: Card, features: *const plan.Features) f64`
//!     - `pub fn round(card: Card, features: *const plan.Features, window: u32) f64`
//!     - `pub fn transistors(card: Card, host: *const plan.machine.Host, features: *const plan.Features, window: u32, threads: u32) f64`
//!     - `pub fn worth(card: Card, features: *const plan.Features, window: u32, here: *const Forecast, there: *const Forecast) exec.Worth`
//!     - `pub fn rounds(iterations: Range, window: u32) Range`
//!     - `pub fn solveOf(features: *const plan.Features) f64`: what one iteration's solve costs the host.

const std = @import("std");
const exec = @import("exec");
const plan = @import("plan");
const Range = @import("rounds.zig").Range;
const Forecast = @import("forecast.zig").Forecast;

/// One card's prices, in nanoseconds.
pub const Card = struct {
    /// What its driver calls it.
    name: []const u8,
    backend: exec.Backend,
    /// The driver's own start, once a process.
    start: f64,
    /// A run's: the card opened, its images loaded; and what each unknown adds, the inverses that the host makes the most of it.
    run: f64,
    made: f64,
    /// A round's launches and waits, whatever the circuit.
    round_least: f64,
    /// A step's solve over what one thread of the host is told to take for it (`solveOf`): 0.13 to 0.21 on fourteen of eighteen circuits.
    solve: f64,
    /// A transistor's evaluation over the same on one thread of the host, whose rows know every model.
    evaluation: f64,

    /// Whether some price is no number or below nothing.
    pub fn flawed(card: Card) bool {
        for ([_]f64{ card.start, card.run, card.made, card.round_least, card.solve, card.evaluation }) |price| {
            if (!std.math.isFinite(price) or price < 0) return true;
        }
        return card.backend == .cpu;
    }

    /// What a run pays before its first round.
    pub fn once(card: Card, features: *const plan.Features) f64 {
        return card.start + card.run + card.made * @as(f64, @floatFromInt(features.unknowns));
    }

    /// A round of `window` steps without its transistors. A solve waits for its longest row.
    pub fn round(card: Card, features: *const plan.Features, window: u32) f64 {
        return card.round_least + card.solve * solveOf(features) * @as(f64, @floatFromInt(window)) + long_entry * @as(f64, @floatFromInt(features.longest_column -| usual_row));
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

    /// The prices of a transient told `here`, on the card, and `there`, on the host, by which the card's loop asks whether it is still worth it.
    pub fn worth(card: Card, features: *const plan.Features, window: u32, here: *const Forecast, there: *const Forecast) exec.Worth {
        const solve = card.solve * solveOf(features) * @as(f64, @floatFromInt(window));
        var told: exec.Worth = .{ .round = -solve, .direction = solve / usual_directions, .iteration = 0, .step = 0 };
        for (here.terms) |term| if (term.count == .iteration or term.count == .pass) if (term.price) |price| {
            told.round += price.nanoseconds;
        };
        for (there.terms) |term| if (term.price) |price| {
            if (term.count == .iteration or term.count == .pass) told.iteration += price.nanoseconds;
            if (term.count == .step or term.count == .pass) told.step += price.nanoseconds;
        };
        return told;
    }

    /// The rounds that a loop of `iterations` becomes with `window` steps at once: 8.6 to 11.4 iterations a round at 12 steps, 10 on the median of
    /// eighteen circuits. The host's window has more rounds (`inWindow`), for its steps are not each solved by their own measure.
    pub fn rounds(iterations: Range, window: u32) Range {
        const steps: f64 = @floatFromInt(window);
        return .{ .low = iterations.low / (0.95 * steps), .middle = iterations.middle / (0.83 * steps), .high = iterations.high / (0.72 * steps) };
    }

    /// The nanoseconds that one iteration's solve behind a held factor takes the host, by the price it is chosen by.
    pub fn solveOf(features: *const plan.Features) f64 {
        return plan.holding.directionsNanoseconds(features, features.held_entries orelse features.factor_nonzeros);
    }
};

/// The directions a round that the price of a solve stands for: 5.8 to 7.0 on the layouts and meshes, 5.6 on the chains it is read from.
const usual_directions = 7;

/// The entries of a row that the price of a solve holds already: the layouts it was held against have 26 and 32 in their longest.
const usual_row = 32;

/// What an entry beyond those adds to a round, in nanoseconds: one wait for the card's memory a direction, for one thread walks a row while the others are done.
/// 5 to 9 us on eight circuits with rows of 130 to 5,000. A constant and no price read off the card: it is a latency.
const long_entry = 8_000;

// ---- tests ----

test Card {
    // Oracle: hand arithmetic. 10 unknowns at 2 ns once: 100 + 10 + 20. A solve of six directions over 20 held entries, 10 of the matrix and 20 vectors of
    // 10 takes the host 6 (9 + 3.3 + 50) = 373.8 ns, half of it the card: 40 + 12 x 186.9. 100 transistors take the host 10 us a pass, a fifth of it the
    // card: 24 us for 12 steps; without a kernel for them the host's own 120 us. 996 iterations are 100 rounds of 12 steps.
    const card: Card = .{ .name = "", .backend = .cuda, .start = 100, .run = 10, .made = 2, .round_least = 40, .solve = 0.5, .evaluation = 0.2 };
    const host: plan.machine.Host = .{ .name = "", .models = &.{.{ .kernel = "device", .evaluate = &.{.{ .size = 100, .microseconds = 10, .evidence = .measured }} }} };
    var features: plan.Features = .{ .family = .transient, .unknowns = 10, .jacobian_nonzeros = 10, .factor_nonzeros = 100, .factor_pairs = 1, .held_entries = 20, .models = &.{.{ .kernel = "device", .instances = 100, .on_card = true }} };
    try std.testing.expectApproxEqRel(@as(f64, 130), card.once(&features), 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 2282.8), card.round(&features, 12), 1e-12);
    // Of a row of 1,000 entries 968 are beyond the usual 32, at 8 us; one of 32 has none.
    for ([_]u32{ 32, 1000 }, [_]f64{ 2282.8, 7_746_282.8 }) |longest, round_there| {
        features.longest_column = longest;
        try std.testing.expectApproxEqRel(round_there, card.round(&features, 12), 1e-12);
    }
    try std.testing.expectApproxEqRel(@as(f64, 100), Card.rounds(.exactly(996), 12).middle, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 24_000), card.transistors(&host, &features, 12, 1), 1e-12);
    features.models = &.{.{ .kernel = "device", .instances = 100 }};
    try std.testing.expectApproxEqRel(@as(f64, 120_000), card.transistors(&host, &features, 12, 1), 1e-12);
}
