//! The timing of a calibration: a function run several times in; the
//! median of its runs and their spread out, as a machine file records them
//! beside a number (`plan.machine.Sample`). Also where a card's measured
//! rows cross the host's, which is how a card's break-even is found.
//! Cites: build brief 4.9 ("Machine file": every number with its evidence);
//! docs/REQUESTS.md request 18.
//!
//! Contents:
//! - `pub const repeats_max: u32`: the most runs one measurement takes.
//! - `pub const Timed = struct`: a median and the sample it came from.
//! - `pub fn time(io: std.Io, repeats: u32, context: anytype, comptime function: anytype) !Timed`
//! - `pub fn timeAfter(io: std.Io, repeats: u32, between: []f64, context: anytype, comptime function: anytype) !Timed`
//! - `pub fn summarize(runs: []f64) Timed`

const std = @import("std");
const assert = std.debug.assert;
const plan = @import("plan");
const Sample = plan.machine.Sample;
const TimeRow = plan.machine.TimeRow;

/// The most timed runs one measurement takes.
pub const repeats_max: u32 = 4096;

/// The median of one measurement, in nanoseconds, and the sample it came from.
pub const Timed = struct {
    nanoseconds: f64,
    sample: Sample,
};

/// The most rows one list of a crossover may hold.
const rows_max = 16;

/// Runs `function(context)` once untimed, then `repeats` times timed on the
/// awake clock, and returns the median and the spread of the timed runs.
/// `function` returns an error union; its error returns at once.
/// Asserts that `repeats` is between 1 and `repeats_max`.
pub fn time(io: std.Io, repeats: u32, context: anytype, comptime function: anytype) !Timed {
    return timeAfter(io, repeats, &.{}, context, function);
}

/// `time`, with every word of `between` written before each timed run,
/// outside the clock: what a loop leaves of the near caches to a function
/// that it calls once an iteration.
pub fn timeAfter(io: std.Io, repeats: u32, between: []f64, context: anytype, comptime function: anytype) !Timed {
    assert(repeats >= 1);
    assert(repeats <= repeats_max);
    var runs: [repeats_max]f64 = undefined;
    try function(context);
    for (runs[0..repeats], 0..) |*run, index| {
        @memset(between, @floatFromInt(index));
        std.mem.doNotOptimizeAway(between.ptr);
        const started: std.Io.Timestamp = .now(io, .awake);
        try function(context);
        run.* = @floatFromInt(started.durationTo(.now(io, .awake)).nanoseconds);
    }
    return summarize(runs[0..repeats]);
}

/// The median of `runs` (the mean of the middle two for an even count) and
/// their spread, the slowest less the fastest over the median. Sorts `runs`.
/// Asserts that there is a run and that every run is finite and not negative.
pub fn summarize(runs: []f64) Timed {
    assert(runs.len >= 1);
    std.mem.sort(f64, runs, {}, std.sort.asc(f64));
    assert(runs[0] >= 0);
    assert(std.math.isFinite(runs[runs.len - 1]));
    const middle = runs.len / 2;
    const median = if (runs.len % 2 == 1) runs[middle] else (runs[middle - 1] + runs[middle]) / 2;
    const spread = if (median > 0) (runs[runs.len - 1] - runs[0]) / median else 0;
    return .{ .nanoseconds = median, .sample = .{ .repeats = @intCast(runs.len), .spread = spread } };
}

// ---- tests ----

const testing = std.testing;

test summarize {
    // Oracle: worked by hand. Runs 4, 1, 3: median 3, spread (4 - 1) / 3; with 2 added, median 2.5.
    var odd = [_]f64{ 4, 1, 3 };
    const three = summarize(&odd);
    try testing.expectEqual(@as(f64, 3), three.nanoseconds);
    try testing.expectEqual(@as(u32, 3), three.sample.repeats);
    try testing.expectApproxEqRel(1.0, three.sample.spread, 1e-15);
    var even = [_]f64{ 4, 1, 3, 2 };
    try testing.expectEqual(@as(f64, 2.5), summarize(&even).nanoseconds);
    var one = [_]f64{7};
    try testing.expectEqual(@as(f64, 0), summarize(&one).sample.spread);
}
