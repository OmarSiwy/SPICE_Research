//! A frequency sweep: a scale, a point count and a band in; the count of
//! frequencies and each one, in hertz, out. ngspice's three scales: points
//! spread evenly over the band (`lin`), so many per decade (`dec`) or per
//! octave (`oct`) from the start. Each frequency is computed from its index
//! alone (no running product), so a point's bits do not depend on the
//! points before it: a lane alone and inside its sweep see one frequency.
//! And what drives the circuit at each of them.
//! Cites: ngspice 44 manual 11.3.1 (`.ac dec nd fstart fstop`, `oct no`,
//! `lin np`) and `acan.c` (the stop frequency included within a tolerance).
//!
//! Contents:
//! - `pub const Scale = enum(u8)`: how points are spread.
//! - `pub const Drive = struct`: a source that carries a small signal.
//! - `pub const Sweep = struct`: one sweep.
//!     - `pub fn count(sweep: Sweep) u32`
//!     - `pub fn frequency(sweep: Sweep, index: u32) f64`
//!     - `pub fn valid(sweep: Sweep) bool`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");

/// How a sweep's points are spread over its band.
pub const Scale = enum(u8) {
    linear,
    decade,
    octave,
    /// The whole steps of `decade` spread over a band of a decade or more, so that the last point is `stop`: `.ac dec` of ngspice
    /// since release 47 (`acan.c`), and of no other analysis there. Below a decade it is `decade`.
    decade_to_stop,
};

/// A source that carries a small signal, and its phasor in volts. The circuit is linear there, so all that carry one stand in one right-hand side.
pub const Drive = struct { source: core.Handle("voltage_source"), re: f64 = 1, im: f64 = 0 };

/// One frequency sweep.
pub const Sweep = struct {
    scale: Scale = .decade,
    /// Points per decade or per octave, or the total of a linear sweep.
    points: u32,
    /// The first frequency, in hertz.
    start: f64,
    /// The last frequency, in hertz; a log sweep ends at the last point not past it, `decade_to_stop` on it.
    stop: f64,
    /// Which of its points are asked for, ascending; empty for all.
    rows: []const u32 = &.{},

    /// Whether the sweep describes points: a positive count, a band that
    /// does not run backwards, and a positive start on a log scale.
    pub fn valid(sweep: Sweep) bool {
        if (sweep.points == 0 or !(sweep.stop >= sweep.start) or !std.math.isFinite(sweep.stop)) return false;
        if (sweep.scale != .linear and !(sweep.start > 0)) return false;
        return sweep.start >= 0;
    }

    /// How many frequencies are asked for. Asserts a valid sweep.
    pub fn count(sweep: Sweep) u32 {
        return if (sweep.rows.len > 0) @intCast(sweep.rows.len) else sweep.whole();
    }

    /// The frequency of point `index` of those asked for, in hertz.
    /// Asserts a valid sweep and an index inside it.
    pub fn frequency(sweep: Sweep, index: u32) f64 {
        assert(index < sweep.count());
        return sweep.at(if (sweep.rows.len > 0) sweep.rows[index] else index);
    }

    // ---- private ----

    /// How many frequencies the sweep holds: `points` on a linear scale;
    /// on a log scale every step of the scale from `start` up to `stop`,
    /// a step short of `stop` by under a millionth of a step included.
    /// Asserts a valid sweep.
    fn whole(sweep: Sweep) u32 {
        assert(sweep.valid());
        const steps: f64 = switch (sweep.scale) {
            .linear => return sweep.points,
            .decade, .decade_to_stop => @log10(sweep.stop / sweep.start),
            .octave => @log2(sweep.stop / sweep.start),
        } * @as(f64, @floatFromInt(sweep.points));
        const total = @floor(steps + 1e-6) + 1;
        assert(total >= 1);
        assert(total < std.math.maxInt(u32));
        return @intFromFloat(total);
    }

    /// The frequency of point `row` of all it holds.
    fn at(sweep: Sweep, row: u32) f64 {
        assert(row < sweep.whole());
        const steps_before: f64 = @floatFromInt(row);
        const per: f64 = @floatFromInt(sweep.points);
        return switch (sweep.scale) {
            .linear => if (sweep.points == 1) sweep.start else sweep.start + (sweep.stop - sweep.start) * steps_before / (per - 1),
            .decade => sweep.start * std.math.pow(f64, 10, steps_before / per),
            .octave => sweep.start * std.math.pow(f64, 2, steps_before / per),
            .decade_to_stop => stretched: {
                const decades = @log10(sweep.stop / sweep.start);
                const steps: f64 = @floatFromInt(sweep.whole() - 1);
                break :stretched sweep.start * std.math.pow(f64, 10, steps_before / if (decades < 1) per else steps / decades);
            },
        };
    }
};

// ---- tests ----

const testing = std.testing;

test "a sweep asked for some of its points has those, each as the whole has it" {
    // Oracle: the sweep asked for all.
    const all: Sweep = .{ .scale = .decade_to_stop, .points = 7, .start = 10, .stop = 3e6 };
    var some = all;
    some.rows = &.{ 0, 5, 6, 38 };
    try testing.expectEqual(4, some.count());
    for (some.rows, 0..) |row, index| try testing.expectEqual(all.frequency(row), some.frequency(@intCast(index)));
}

test "a sweep's count and frequencies are ngspice's points" {
    // Oracle: the manual's examples worked by hand. `dec 10 100 100k` is three decades
    // of ten steps plus the start: 31 points, the 11th at 1 kHz and the last at 100 kHz;
    // `oct 2 1k 8k` is 7; `lin 5 0 1k` is 0, 250, ..., 1000; a single point is its start.
    const decade: Sweep = .{ .scale = .decade, .points = 10, .start = 100, .stop = 100e3 };
    try testing.expectEqual(@as(u32, 31), decade.count());
    try testing.expectApproxEqRel(@as(f64, 1e3), decade.frequency(10), 1e-15);
    try testing.expectApproxEqRel(@as(f64, 100e3), decade.frequency(30), 1e-15);
    const octave: Sweep = .{ .scale = .octave, .points = 2, .start = 1e3, .stop = 8e3 };
    try testing.expectEqual(@as(u32, 7), octave.count());
    try testing.expectApproxEqRel(@as(f64, 8e3), octave.frequency(6), 1e-15);
    const linear: Sweep = .{ .scale = .linear, .points = 5, .start = 0, .stop = 1e3 };
    try testing.expectEqual(@as(u32, 5), linear.count());
    for (0..5) |index| try testing.expectEqual(@as(f64, @floatFromInt(index * 250)), linear.frequency(@intCast(index)));
    const single: Sweep = .{ .scale = .linear, .points = 1, .start = 13.5e3, .stop = 13.5e3 };
    try testing.expectEqual(@as(f64, 13.5e3), single.frequency(0));
    // `dec 3 10 730` in ngspice 47: five steps to 730 Hz, the first to 23.586558182407; under a decade the steps stay whole.
    const stretched: Sweep = .{ .scale = .decade_to_stop, .points = 3, .start = 10, .stop = 730 };
    try testing.expectEqual(@as(u32, 6), stretched.count());
    try testing.expectApproxEqRel(@as(f64, 23.586558182407), stretched.frequency(1), 1e-13);
    try testing.expectApproxEqRel(@as(f64, 730), stretched.frequency(5), 1e-14);
    const short: Sweep = .{ .scale = .decade_to_stop, .points = 10, .start = 10, .stop = 95 };
    try testing.expectEqual((Sweep{ .scale = .decade, .points = 10, .start = 10, .stop = 95 }).frequency(9), short.frequency(9));
    try testing.expect(!(Sweep{ .scale = .decade, .points = 10, .start = 0, .stop = 1 }).valid());
    try testing.expect(!(Sweep{ .scale = .linear, .points = 3, .start = 2, .stop = 1 }).valid());
}
