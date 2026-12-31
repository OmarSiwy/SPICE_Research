//! Whether a card is still worth its run: the prices both sides were told in, and what the run has counted so far; whether to go on out.
//! By counts and by no clock, so that a deck takes the same side every time.
//! Cites: docs/DECISIONS.md CH1; `research/campaign/card/guard/KILL.md`.
//!
//! Contents:
//! - `pub const Counted = struct`: what a card did since the look before.
//! - `pub const Worth = struct`: both sides' prices.
//!     - `pub const first_look`: the rounds before the first.
//!     - `pub fn holds(worth: Worth, counted: Counted, window: u32, done: f64) bool`

const std = @import("std");

/// The rounds, the directions of their solves and the steps published.
pub const Counted = struct { rounds: f64 = 0, directions: f64 = 0, steps: f64 = 0 };

/// Prices in nanoseconds.
pub const Worth = struct {
    /// A round of the card but for its solve's directions, and one direction.
    round: f64,
    direction: f64,
    /// The processor's iteration, and what a step costs it once.
    iteration: f64,
    step: f64,

    /// Few, for all that is done before a look is lost if the run then leaves; each look has twice the rounds of the one before.
    pub const first_look = 16;

    /// Whether the rest of the run, of which the share `done` is behind it, ends sooner on the card than all of it on the processor, which begins from nothing. A card that
    /// publishes fewer steps a round has a circuit that takes more iterations a step, and the processor takes them too: ten a round at twelve steps, and 2 to 3.5 a step
    /// (`forecast.Card.rounds`, `forecast.history`).
    pub fn holds(worth: Worth, counted: Counted, window: u32, done: f64) bool {
        std.debug.assert(counted.rounds > 0 and done >= 0 and done <= 1);
        const steps = @max(1, counted.steps);
        const iterations = std.math.clamp(0.83 * @as(f64, @floatFromInt(window)) * counted.rounds / steps, 2, 3.5);
        return (1 - done) * (worth.round * counted.rounds + worth.direction * counted.directions) / steps <= worth.iteration * iterations + worth.step;
    }
};

// ---- tests ----

test Worth {
    // Oracle: hand arithmetic. 10 rounds with 70 directions cost 10 x 5 + 70 x 1 = 120, over 40 steps 3 a step. 0.83 x 12 x 10 / 40 = 2.49 iterations a step cost the
    // processor 2.49 + 0.5 = 2.99: not worth it from the start, and worth it with a tenth done. Over 20 steps the card costs 6 a step and the processor, at 3.5
    // iterations and no more, 4: worth it only with a third done.
    const worth: Worth = .{ .round = 5, .direction = 1, .iteration = 1, .step = 0.5 };
    for ([_]struct { f64, f64, bool }{ .{ 40, 0, false }, .{ 40, 0.1, true }, .{ 20, 0.3, false }, .{ 20, 0.34, true } }) |case| {
        try std.testing.expectEqual(case[2], worth.holds(.{ .rounds = 10, .directions = 70, .steps = case[0] }, 12, case[1]));
    }
    // Rounds without a step are dear, not free.
    try std.testing.expect(!worth.holds(.{ .rounds = 10, .directions = 70 }, 12, 0));
}
