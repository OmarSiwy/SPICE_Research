//! Time-varying independent sources: a source's shape and a time in, its
//! value out; a shape and an end time in, the times its edges imply out.
//! Shapes are circuit data, stored as one kind and one run of parameters
//! per source in the circuit's arena, and evaluated per lane at the lane's
//! own time, so a lane batch whose lanes stand at different times reads one
//! table. A source's DC value, the one an operating point solves at, is its
//! value at t = 0.
//! Cites: ngspice 45 manual 4.1 (PULSE, SIN, PWL, EXP and their parameters) and
//! `vsrc/vsrcacct.c` (the breakpoints a PULSE and a PWL set); build brief
//! 4.7 ("an event known in advance is landed by clipping the step").
//!
//! Contents:
//! - `pub const Kind = enum(u8)`: the shapes.
//! - `pub const Step = struct`, `pub const Pulse = struct`, `pub const Sine = struct`, `pub const Exponential = struct`, `pub const Point = struct`
//! - `pub const Shape = union(Kind)`: one source's shape, as a caller writes it.
//!     - `pub fn parameterCount(shape: Shape) u32`
//!     - `pub fn store(shape: Shape, out: []f64) void`
//! - `pub fn value(kind: Kind, parameters: []const f64, time: f64) f64`
//! - `pub fn steadyValue(kind: Kind, parameters: []const f64, time: f64) f64`, `pub fn repeats(kind: Kind, parameters: []const f64, period: f64) bool`
//! - `pub fn breakpoints(kind: Kind, parameters: []const f64, end: f64, out: ?[]f64) u32`, `pub fn steadyBreakpoints`, alike
//! - `pub fn span(kind: Kind, parameters: []const f64) [2]f64`, `pub fn haveCorners(kinds: []const Kind, starts: []const u32, parameters: []const f64, held: u32) bool`
//! - `pub fn valuesAt(kinds: []const Kind, starts: []const u32, parameters: []const f64, times: []const f64, held: []const u32, held_volts: []const f64, out: []f64) void`, `pub fn steadyValuesAt`, alike

const std = @import("std");
const laneIndex = @import("lanes.zig").laneIndex;
const assert = std.debug.assert;

/// The shape of a source's value over time.
pub const Kind = enum(u8) { constant, step, pulse, sine, pwl, exponential };

/// A step or a ramp: `from` until `delay`, then a straight line to `to`
/// over `rise` seconds, then `to`. With `rise` zero the value jumps just
/// after `delay`: the value at `delay` itself is still `from`, so a step
/// that lands on the edge sees none of it and the restart after the
/// landing integrates it.
pub const Step = struct { from: f64, to: f64, delay: f64 = 0, rise: f64 = 0 };

/// ngspice's PULSE: `low` until `delay`, then per `period` a rise to `high`
/// over `rise`, `width` seconds at `high`, a fall over `fall`, `low` for the
/// rest. A zero `period` is one pulse.
pub const Pulse = struct { low: f64, high: f64, delay: f64 = 0, rise: f64, fall: f64, width: f64, period: f64 = 0 };

/// ngspice's SIN: `offset + amplitude sin(phase)` until `delay`, then
/// `offset + amplitude exp(-damping s) sin(2 pi frequency s + phase)` with
/// `s` the time since `delay`. `phase` in degrees, as ngspice reads it.
pub const Sine = struct { offset: f64, amplitude: f64, frequency: f64, delay: f64 = 0, damping: f64 = 0, phase: f64 = 0 };

/// ngspice's EXP: `from` until `rise_delay`, then towards `to` with the time
/// constant `rise`, and from `fall_delay` back with `fall`, both going on
/// at once. A fall that is due first waits for the rise, as ngspice's does.
pub const Exponential = struct { from: f64, to: f64, rise_delay: f64, rise: f64, fall_delay: f64, fall: f64 };

/// One corner of a piecewise-linear source.
pub const Point = struct { time: f64, volts: f64 };

/// One source's shape, as a caller builds it. `pwl` corners ascend in time;
/// before the first the value is the first's, after the last the last's.
pub const Shape = union(Kind) {
    constant: f64,
    step: Step,
    pulse: Pulse,
    sine: Sine,
    pwl: []const Point,
    exponential: Exponential,

    /// The parameters `store` writes.
    pub fn parameterCount(shape: Shape) u32 {
        return switch (shape) {
            .constant => 1,
            .step => 4,
            .pulse => 7,
            .sine, .exponential => 6,
            .pwl => |corners| @intCast(1 + 2 * corners.len),
        };
    }

    /// Writes the parameters `value` and `breakpoints` read. Asserts that
    /// `out` holds `parameterCount()` values and that the shape is one a
    /// transient can land on: positive edges, a pulse that fits its period,
    /// corners ascending.
    pub fn store(shape: Shape, out: []f64) void {
        assert(out.len == shape.parameterCount());
        switch (shape) {
            .constant => |volts| out[0] = volts,
            .step => |s| {
                assert(s.rise >= 0);
                assert(s.delay >= 0);
                out[0..4].* = .{ s.from, s.to, s.delay, s.rise };
            },
            .pulse => |p| {
                assert(p.rise > 0);
                assert(p.fall > 0);
                assert(p.width >= 0);
                assert(p.period == 0 or p.rise + p.width + p.fall <= p.period);
                out[0..7].* = .{ p.low, p.high, p.delay, p.rise, p.fall, p.width, p.period };
            },
            .sine => |s| out[0..6].* = .{ s.offset, s.amplitude, s.frequency, s.delay, s.damping, s.phase },
            .exponential => |e| {
                assert(e.rise > 0);
                assert(e.fall > 0);
                out[0..6].* = .{ e.from, e.to, e.rise_delay, e.rise, e.fall_delay, e.fall };
            },
            .pwl => |corners| {
                assert(corners.len >= 1);
                out[0] = @floatFromInt(corners.len);
                for (corners, 0..) |corner, index| {
                    if (index > 0) assert(corner.time > corners[index - 1].time);
                    out[1 + 2 * index ..][0..2].* = .{ corner.time, corner.volts };
                }
            },
        }
    }
};

/// Where `breakpoints` writes, and the last time it kept.
const Sink = struct {
    out: ?[]f64,
    count: *u32,
    last: *f64,
    end: f64,

    /// Keeps `time` when it lies in (0, `end`] and after the last one kept,
    /// writing it when there is a list. Counting and writing agree.
    fn emit(sink: Sink, time: f64) void {
        if (time <= sink.last.* or time > sink.end) return;
        if (sink.out) |list| list[sink.count.*] = time;
        sink.last.* = time;
        sink.count.* += 1;
    }
};

/// The value of a source of `kind` with `parameters` (as `Shape.store`
/// wrote them) at `time`, in volts. Asserts a finite, non-negative time.
pub fn value(kind: Kind, parameters: []const f64, time: f64) f64 {
    assert(time >= 0);
    assert(std.math.isFinite(time));
    return switch (kind) {
        .constant => parameters[0],
        .step => step: {
            const from, const to, const delay, const rise = parameters[0..4].*;
            if (time <= delay) break :step from;
            if (time >= delay + rise) break :step to;
            break :step from + (to - from) * (time - delay) / rise;
        },
        .pulse => pulse: {
            const low, const high, const delay, const rise, const fall, const width, const period = parameters[0..7].*;
            if (time <= delay) break :pulse low;
            // Which piece it is on it knows from its corners, by the sums that `breakpoints` tells them by: a run that lands on one stands
            // at it, and not a rounding up the edge, which the whole step before it would have (docs/DECISIONS.md SC24). The level pieces
            // are asked first: they are nearly all of it.
            const periods = if (period > 0) @floor((time - delay) / period) else 0;
            const start = delay + periods * period;
            if (time <= start or time >= start + (rise + width + fall)) break :pulse low;
            if (time <= start + (rise + width) and time >= start + rise) break :pulse high;
            const phase = time - delay - period * periods;
            break :pulse if (time < start + rise) low + (high - low) * phase / rise else high + (low - high) * (phase - rise - width) / fall;
        },
        .sine => sine: {
            const offset, const amplitude, const frequency, const delay, const damping, const phase = parameters[0..6].*;
            const radians = phase * std.math.pi / 180;
            if (time <= delay) break :sine offset + amplitude * @sin(radians);
            const since = time - delay;
            break :sine offset + amplitude * @exp(-damping * since) * @sin(2 * std.math.pi * frequency * since + radians);
        },
        .pwl => pwl: {
            const count: usize = @intFromFloat(parameters[0]);
            const corners = parameters[1..][0 .. 2 * count];
            if (time <= corners[0]) break :pwl corners[1];
            for (1..count) |index| {
                const t1 = corners[2 * index];
                if (time > t1) continue;
                const t0 = corners[2 * index - 2];
                const v0 = corners[2 * index - 1];
                break :pwl v0 + (corners[2 * index + 1] - v0) * (time - t0) / (t1 - t0);
            }
            break :pwl corners[2 * count - 1];
        },
        .exponential => exponential: {
            const from, const to, const rise_delay, const rise, const fall_delay, const fall = parameters[0..6].*;
            if (time <= rise_delay) break :exponential from;
            const risen = from + (to - from) * (1 - @exp(-(time - rise_delay) / rise));
            break :exponential if (time <= fall_delay) risen else risen + (from - to) * (1 - @exp(-(time - fall_delay) / fall));
        },
    };
}

/// The value at `time` in one period of a circuit that repeats, `value`'s once every delay is long over. A wave by
/// corners and a pulse without a period of its own are run once in each. Asserts nothing: ask `repeats` first.
pub fn steadyValue(kind: Kind, parameters: []const f64, time: f64) f64 {
    switch (kind) {
        .sine => {
            const offset, const amplitude, const frequency, const delay, _, const phase = parameters[0..6].*;
            return offset + amplitude * @sin(2 * std.math.pi * frequency * (time - delay) + phase * std.math.pi / 180);
        },
        .pulse => {
            var moved = parameters[0..7].*;
            // From the last of its beginnings at or before zero.
            if (moved[6] > 0) return value(.pulse, &.{ moved[0], moved[1], 0, moved[3], moved[4], moved[5], moved[6] }, time + moved[6] * @ceil(moved[2] / moved[6]) - moved[2]);
            return value(.pulse, &moved, time);
        },
        .constant, .step, .pwl, .exponential => return value(kind, parameters, time),
    }
}

/// Whether a source of `kind` can have the period `period`: it stands, or goes through a whole number of periods
/// of its own and does not fade, or is one wave that ends within it.
pub fn repeats(kind: Kind, parameters: []const f64, period: f64) bool {
    const close = 1e-6; // a frequency and a period are both typed, one of them rounded
    const turns = switch (kind) {
        .constant => return true,
        .step, .exponential => return parameters[0] == parameters[1],
        .pwl => return parameters[2 * @as(usize, @intFromFloat(parameters[0])) - 1] <= period * (1 + close),
        .sine => sine: {
            if (parameters[1] == 0 or parameters[2] == 0) return true;
            if (parameters[4] != 0) return false;
            break :sine parameters[2] * period;
        },
        .pulse => pulse: {
            const low, const high, const delay, const rise, const fall, const width, const own = parameters[0..7].*;
            if (low == high) return true;
            if (own == 0) return delay + rise + width + fall <= period * (1 + close);
            break :pulse period / own;
        },
    };
    return @round(turns) >= 1 and @abs(turns - @round(turns)) <= close * turns;
}

/// Two values between which a source of `kind` stays over all time: its least and
/// its greatest, but for a damped sine and an exponential, which may stay further inside.
pub fn span(kind: Kind, parameters: []const f64) [2]f64 {
    return switch (kind) {
        .constant => .{ parameters[0], parameters[0] },
        .step, .pulse => .{ @min(parameters[0], parameters[1]), @max(parameters[0], parameters[1]) },
        // A damped sine only shrinks.
        .sine => .{ parameters[0] - @abs(parameters[1]), parameters[0] + @abs(parameters[1]) },
        .pwl => pwl: {
            const count: usize = @intFromFloat(parameters[0]);
            assert(count >= 1);
            var least = parameters[2];
            var greatest = parameters[2];
            for (1..count) |index| {
                least = @min(least, parameters[2 + 2 * index]);
                greatest = @max(greatest, parameters[2 + 2 * index]);
            }
            break :pwl .{ least, greatest };
        },
        // Two terms, each between nothing and the whole way, one up and one down.
        .exponential => .{ parameters[0] - @abs(parameters[1] - parameters[0]), parameters[0] + @abs(parameters[1] - parameters[0]) },
    };
}

/// Whether a source, but for the row `held` (`maxInt` for none), moves by corners: a pulse or a wave by points.
pub fn haveCorners(kinds: []const Kind, starts: []const u32, parameters: []const f64, held: u32) bool {
    return for (kinds, starts[0..kinds.len], 0..) |kind, first, source| {
        if (source == held or (kind != .pulse and kind != .pwl)) continue;
        const least, const greatest = span(kind, parameters[first..]);
        if (least < greatest) break true;
    } else false;
}

/// Every source's value on every lane at the lane's own time, into
/// `out[laneIndex(source, lane, lane_count)]`: source `k` has shape `kinds[k]` with
/// its parameters from `parameters[starts[k]..]`; a lane holds source
/// `held[lane]` (`maxInt` for none) at `held_volts[lane]` instead. Asserts
/// one time per lane and an output of every source's lanes.
pub fn valuesAt(kinds: []const Kind, starts: []const u32, parameters: []const f64, times: []const f64, held: []const u32, held_volts: []const f64, out: []f64) void {
    fill(value, kinds, starts, parameters, times, held, held_volts, out);
}

/// `valuesAt` in one period of a circuit that repeats: each source's `steadyValue`.
pub fn steadyValuesAt(kinds: []const Kind, starts: []const u32, parameters: []const f64, times: []const f64, held: []const u32, held_volts: []const f64, out: []f64) void {
    fill(steadyValue, kinds, starts, parameters, times, held, held_volts, out);
}

/// The times in (0, `end`] a step must land on for a source of `kind`: the
/// corners its shape has there, ascending. Writes them into `out` when
/// given (which must hold them) and returns how many there are, so a
/// caller counts first and allocates once. Asserts a positive end.
pub fn breakpoints(kind: Kind, parameters: []const f64, end: f64, out: ?[]f64) u32 {
    assert(end > 0);
    var count: u32 = 0;
    var last: f64 = 0;
    const sink: Sink = .{ .out = out, .count = &count, .last = &last, .end = end };
    switch (kind) {
        .constant => {},
        .step => {
            const delay, const rise = parameters[2..4].*;
            sink.emit(delay);
            if (rise > 0) sink.emit(delay + rise);
        },
        .pulse => {
            const delay, const rise, const fall, const width, const period = parameters[2..7].*;
            const edges = [4]f64{ 0, rise, rise + width, rise + width + fall };
            // A pulse repeats until `end`; the bound is one period per pass.
            const periods: u64 = if (period > 0) @intFromFloat(@ceil((end - delay) / period) + 1) else 1;
            for (0..periods) |k| {
                const start = delay + @as(f64, @floatFromInt(k)) * period;
                if (start > end) break;
                for (edges) |edge| sink.emit(start + edge);
            }
        },
        .sine => sink.emit(parameters[3]),
        .exponential => for ([_]f64{ parameters[2], parameters[4] }) |delay| sink.emit(delay),
        .pwl => {
            const corners: usize = @intFromFloat(parameters[0]);
            for (0..corners) |index| sink.emit(parameters[1 + 2 * index]);
        },
    }
    if (std.debug.runtime_safety) if (out) |list| if (count > 1) for (list[1..count], list[0 .. count - 1]) |later, earlier| assert(later > earlier);
    return count;
}

/// `breakpoints` of one period of a circuit that repeats, `end` seconds long: the corners of `steadyValue`, which a sine has none of.
pub fn steadyBreakpoints(kind: Kind, parameters: []const f64, end: f64, out: ?[]f64) u32 {
    if (kind == .sine) return 0;
    if (kind != .pulse or parameters[6] == 0) return breakpoints(kind, parameters, end, out);
    // From the last of its beginnings at or before zero, as `steadyValue`.
    var moved = parameters[0..7].*;
    moved[2] -= moved[6] * @ceil(moved[2] / moved[6]);
    return breakpoints(.pulse, &moved, end, out);
}

// ---- private ----

/// `valuesAt` by `valueOf`.
fn fill(comptime valueOf: fn (kind: Kind, parameters: []const f64, time: f64) f64, kinds: []const Kind, starts: []const u32, parameters: []const f64, times: []const f64, held: []const u32, held_volts: []const f64, out: []f64) void {
    const lanes = times.len;
    assert(held.len == lanes);
    assert(out.len == kinds.len * lanes);
    for (kinds, starts, 0..) |kind, first, source| {
        for (times, held, held_volts, 0..) |time, holds, volts, lane| {
            out[laneIndex(source, lane, lanes)] = if (holds == source) volts else valueOf(kind, parameters[first..], time);
        }
    }
}

// ---- tests ----

const testing = std.testing;

/// The parameters of `shape`, in a buffer large enough for the tests' shapes.
fn stored(shape: Shape, buffer: []f64) []const f64 {
    const parameters = buffer[0..shape.parameterCount()];
    shape.store(parameters);
    return parameters;
}

test "each shape takes ngspice's values at its corners and between them" {
    // Oracle: the ngspice 45 manual's definitions (section 4.1), worked by hand at
    // corners and midpoints chosen so every value is exact in binary.
    var buffer: [16]f64 = undefined;
    const ramp = stored(.{ .step = .{ .from = 1, .to = 1.5, .delay = 2, .rise = 4 } }, &buffer);
    for ([_][2]f64{ .{ 0, 1 }, .{ 2, 1 }, .{ 4, 1.25 }, .{ 6, 1.5 }, .{ 9, 1.5 } }) |case| {
        try testing.expectEqual(case[1], value(.step, ramp, case[0]));
    }
    const jump = stored(.{ .step = .{ .from = 0, .to = 1, .delay = 1 } }, &buffer);
    try testing.expectEqual(@as(f64, 0), value(.step, jump, 1));
    try testing.expectEqual(@as(f64, 1), value(.step, jump, 1.0000001));

    const pulse = stored(.{ .pulse = .{ .low = 0, .high = 2, .delay = 1, .rise = 1, .fall = 2, .width = 3, .period = 10 } }, &buffer);
    const expected = [_][2]f64{ .{ 0.5, 0 }, .{ 1.5, 1 }, .{ 2, 2 }, .{ 5, 2 }, .{ 6, 1 }, .{ 7, 0 }, .{ 10, 0 }, .{ 11.5, 1 }, .{ 13, 2 } };
    for (expected) |case| try testing.expectEqual(case[1], value(.pulse, pulse, case[0]));

    const sine = stored(.{ .sine = .{ .offset = 1, .amplitude = 2, .frequency = 0.25, .delay = 1, .phase = 90 } }, &buffer);
    try testing.expectApproxEqAbs(@as(f64, 3), value(.sine, sine, 0.5), 1e-15);
    try testing.expectApproxEqAbs(@as(f64, 1), value(.sine, sine, 2), 1e-15);
    try testing.expectApproxEqAbs(@as(f64, -1), value(.sine, sine, 3), 1e-15);

    // `vsrcload.c`'s formula at whole time constants, 1 - 1/e = 0.6321205588285577 of the way; where the
    // fall's delay comes first the source still waits for the rise's, and then has both terms.
    const bump = stored(.{ .exponential = .{ .from = 1, .to = 3, .rise_delay = 2, .rise = 1, .fall_delay = 4, .fall = 2 } }, &buffer);
    for ([_][2]f64{ .{ 0, 1 }, .{ 2, 1 }, .{ 3, 2.2642411176571153 }, .{ 4, 2.7293294335267744 }, .{ 6, 1.6991276045654162 }, .{ 200, 1 } }) |case| {
        try testing.expectApproxEqAbs(case[1], value(.exponential, bump, case[0]), 2e-15);
    }
    const early = stored(.{ .exponential = .{ .from = 1, .to = 3, .rise_delay = 4, .rise = 1, .fall_delay = 2, .fall = 2 } }, &buffer);
    for ([_][2]f64{ .{ 3, 1 }, .{ 4, 1 }, .{ 5, 0.7105014379539749 } }) |case| {
        try testing.expectApproxEqAbs(case[1], value(.exponential, early, case[0]), 2e-15);
    }

    const pwl = stored(.{ .pwl = &.{ .{ .time = 1, .volts = 2 }, .{ .time = 3, .volts = 6 }, .{ .time = 4, .volts = 6 } } }, &buffer);
    for ([_][2]f64{ .{ 0, 2 }, .{ 1, 2 }, .{ 2, 4 }, .{ 3.5, 6 }, .{ 8, 6 } }) |case| {
        try testing.expectEqual(case[1], value(.pwl, pwl, case[0]));
    }
}

test "a shape repeats with a period it divides, and is then what a run has long after its start" {
    // Oracle: `value` a thousand periods on, and by hand for which periods a shape fits.
    var buffer: [16]f64 = undefined;
    const Case = struct { shape: Shape, fits: f64, not: f64 };
    for ([_]Case{
        .{ .shape = .{ .pulse = .{ .low = 0, .high = 2, .delay = 7, .rise = 1, .fall = 2, .width = 3, .period = 8 } }, .fits = 16, .not = 12 },
        .{ .shape = .{ .sine = .{ .offset = 1, .amplitude = 2, .frequency = 0.25, .delay = 3, .phase = 30 } }, .fits = 8, .not = 6 },
        .{ .shape = .{ .constant = 5 }, .fits = 3, .not = -1 },
    }) |case| {
        const parameters = stored(case.shape, &buffer);
        try testing.expect(repeats(case.shape, parameters, case.fits));
        if (case.not > 0) try testing.expect(!repeats(case.shape, parameters, case.not));
        for (0..65) |sample| {
            const time = case.fits * @as(f64, @floatFromInt(sample)) / 64;
            try testing.expectApproxEqAbs(value(case.shape, parameters, time + 1000 * case.fits), steadyValue(case.shape, parameters, time), 1e-9);
        }
    }
    // One wave alone is run once a period, where it ends inside.
    const triangle = stored(.{ .pwl = &.{ .{ .time = 0, .volts = 0 }, .{ .time = 1, .volts = 6 }, .{ .time = 4, .volts = 0 } } }, &buffer);
    try testing.expect(repeats(.pwl, triangle, 4) and !repeats(.pwl, triangle, 3));
    try testing.expectEqual(@as(f64, 3), steadyValue(.pwl, triangle, 0.5));
    // What fades or moves for good never does.
    for ([_]Shape{ .{ .sine = .{ .offset = 0, .amplitude = 1, .frequency = 1, .damping = 1 } }, .{ .step = .{ .from = 0, .to = 1 } }, .{ .exponential = .{ .from = 0, .to = 1, .rise_delay = 0, .rise = 1, .fall_delay = 2, .fall = 1 } } }) |shape| {
        try testing.expect(!repeats(shape, stored(shape, &buffer), 10));
    }
}

test "the corners of a shape that repeats are its own wherever its first one began" {
    // Oracle: by hand. A pulse of 8 that first begins at 7 has begun at -1, 7 and 15 once it repeats, and has its corners 0, 1, 4 and 6 behind each; one without a period of
    // its own is run once in each, a sine has none, and its delay is over.
    var buffer: [16]f64 = undefined;
    const pulse = stored(.{ .pulse = .{ .low = 0, .high = 2, .delay = 7, .rise = 1, .fall = 2, .width = 3, .period = 8 } }, &buffer);
    var corners: [8]f64 = undefined;
    try testing.expectEqual(8, steadyBreakpoints(.pulse, pulse, 16, null));
    try testing.expectEqual(8, steadyBreakpoints(.pulse, pulse, 16, &corners));
    try testing.expectEqualSlices(f64, &.{ 3, 5, 7, 8, 11, 13, 15, 16 }, &corners);
    const once = stored(.{ .pulse = .{ .low = 0, .high = 2, .delay = 7, .rise = 1, .fall = 2, .width = 3 } }, &buffer);
    try testing.expectEqual(4, steadyBreakpoints(.pulse, once, 16, &corners));
    try testing.expectEqualSlices(f64, &.{ 7, 8, 11, 13 }, corners[0..4]);
    const sine = stored(.{ .sine = .{ .offset = 0, .amplitude = 1, .frequency = 1, .delay = 3 } }, &buffer);
    try testing.expectEqual(0, steadyBreakpoints(.sine, sine, 16, null));
}

test "a shape's span is the range of the values it takes" {
    // Oracle: `value` at 4,001 times, whose range the span contains and, at
    // corners and quarter periods that are samples, equals.
    var buffer: [16]f64 = undefined;
    const shapes = [_]Shape{
        .{ .constant = -0.5 },
        .{ .step = .{ .from = 1, .to = -1.5, .delay = 2, .rise = 4 } },
        .{ .pulse = .{ .low = 0, .high = 2, .delay = 1, .rise = 1, .fall = 2, .width = 3, .period = 10 } },
        .{ .sine = .{ .offset = 1, .amplitude = -2, .frequency = 0.25 } },
    };
    for (shapes) |shape| {
        const parameters = stored(shape, &buffer);
        var seen = [2]f64{ std.math.inf(f64), -std.math.inf(f64) };
        for (0..4001) |sample| {
            const volts = value(shape, parameters, @as(f64, @floatFromInt(sample)) / 200);
            seen = .{ @min(seen[0], volts), @max(seen[1], volts) };
        }
        const within = span(shape, parameters);
        for (within, seen) |bound, reached| try testing.expectApproxEqAbs(reached, bound, 1e-12);
    }
    // An exponential's contains it and is no tighter than its two terms: one that goes past where it began, one whose fall is due first.
    for ([_]Exponential{ .{ .from = 1, .to = -3, .rise_delay = 1, .rise = 4, .fall_delay = 2, .fall = 0.5 }, .{ .from = 1, .to = 3, .rise_delay = 4, .rise = 1, .fall_delay = 2, .fall = 2 } }) |shape| {
        const parameters = stored(.{ .exponential = shape }, &buffer);
        const within = span(.exponential, parameters);
        for (0..4001) |sample| {
            const volts = value(.exponential, parameters, @as(f64, @floatFromInt(sample)) / 200);
            try testing.expect(volts >= within[0] and volts <= within[1]);
        }
    }
}

test "a repeating pulse has at each of its corners the corner's level, however late and steep" {
    // Oracle: by definition: low where it begins to rise, high from the top to where it begins to fall, low where it is down again, in
    // every period. The times are those a run lands on (`breakpoints`), and a rounding of them is up to a thousandth of these edges.
    const pulse = [_]f64{ -1, 2, 0.0030000000000000001, 3.20009e-12, 5e-12, 7.46687656e-9, 0.01 };
    var corners: [512]f64 = undefined;
    const count = breakpoints(.pulse, &pulse, 1, &corners);
    try testing.expect(count >= 4 * 99);
    for (corners[0..count], 0..) |time, index| try testing.expectEqual(([4]f64{ -1, 2, 2, -1 })[index % 4], value(.pulse, &pulse, time));
    // Between its corners it is what it was: half way up and half way down, to what the numbers of the time tell.
    try testing.expectApproxEqAbs(@as(f64, 0.5), value(.pulse, &pulse, 0.003 + 1.600045e-12), 1e-6);
    try testing.expectApproxEqAbs(@as(f64, 0.5), value(.pulse, &pulse, 0.003 + 3.20009e-12 + 7.46687656e-9 + 2.5e-12), 1e-6);
}

test "the breakpoints are each shape's corners inside the run, once each and ascending" {
    // Oracle: the corners listed by hand from each shape's definition; t = 0 is the
    // run's own start and is not listed.
    var buffer: [16]f64 = undefined;
    var list: [32]f64 = undefined;
    const pulse = stored(.{ .pulse = .{ .low = 0, .high = 2, .delay = 1, .rise = 1, .fall = 2, .width = 3, .period = 10 } }, &buffer);
    const count = breakpoints(.pulse, pulse, 15, &list);
    try testing.expectEqual(count, breakpoints(.pulse, pulse, 15, null));
    try testing.expectEqualSlices(f64, &.{ 1, 2, 5, 7, 11, 12, 15 }, list[0..count]);

    const ramp = stored(.{ .step = .{ .from = 1, .to = 1.5, .rise = 2e-6 } }, &buffer);
    try testing.expectEqual(@as(u32, 1), breakpoints(.step, ramp, 1e-5, &list));
    try testing.expectEqual(@as(f64, 2e-6), list[0]);

    const pwl = stored(.{ .pwl = &.{ .{ .time = 0, .volts = 2 }, .{ .time = 3, .volts = 6 }, .{ .time = 40, .volts = 6 } } }, &buffer);
    try testing.expectEqual(@as(u32, 1), breakpoints(.pwl, pwl, 10, &list));
    try testing.expectEqual(@as(f64, 3), list[0]);
    const bump = stored(.{ .exponential = .{ .from = 0, .to = 1, .rise_delay = 1, .rise = 1, .fall_delay = 6, .fall = 1 } }, &buffer);
    try testing.expectEqualSlices(f64, &.{ 1, 6 }, list[0..breakpoints(.exponential, bump, 10, &list)]);
    try testing.expectEqual(@as(u32, 0), breakpoints(.constant, stored(.{ .constant = 5 }, &buffer), 10, &list));
}
