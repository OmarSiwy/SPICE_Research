//! Which rows of a result its `.meas` cards were read at: the cards, the result and what they came to in; a mark a row, out.
//! A value at a frequency and a crossing hang on two rows that stand side by side, whatever the others are, so a circuit a little
//! beside this one need be solved at those alone. An average, an extreme and an integral read all.
//! Cites: `passes.zig` for how a crossing is counted: ngspice looks for one from the third row on, and what lies between the first two
//! only sets the counts.
//!
//! Contents:
//! - `pub fn rowsRead(measures: []const core.Measure, analysis: Analysis, result: core.Result, values: []const f64, of: []const u32, is_read: []bool) bool`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const card = @import("card.zig");
const Wave = @import("Wave.zig");
const Clause = core.MeasureClause;
const Analysis = core.MeasureAnalysis;

/// The marks of one result.
const Marks = struct {
    wave: Wave,
    of: []const u32,
    is_read: []bool,

    /// Marks where the event of `clause` was found: two rows before the stretch as well, for a crossing is looked for from the third on,
    /// and one behind it.
    fn event(marks: Marks, clause: Clause) bool {
        if (clause.at != core.measure_no_at) return marks.around(clause.at, 0);
        for ([_]i32{ clause.rise, clause.fall, clause.cross }) |count| if (count != core.measure_unset and count != 1) return false;
        return marks.around(marks.wave.when(clause) catch return false, 1);
    }

    /// Marks the two rows about the scale's value `x`, and with `margin` those that it may move to.
    fn around(marks: Marks, x: f64, comptime margin: u1) bool {
        const scale = marks.wave.scale();
        const count = marks.is_read.len;
        if (!std.math.isFinite(x) or count == 0 or !(x >= scale.get(0) and x <= scale.get(count - 1))) return false;
        if (count == 1) {
            marks.is_read[0] = true;
            return true;
        }
        const behind = for (1..count) |row| {
            if (scale.get(row) >= x) break row;
        } else unreachable; // the last is no less
        if (marks.of.len > 0) {
            if (marks.of[behind] != marks.of[behind - 1] + 1) return false;
            // One between the first two rows is worked out from the stretch behind them, which has to be the whole sweep's too.
            if (margin == 1 and behind == 1 and !(count > 2 and marks.of[0] == 0 and marks.of[2] == 2)) return false;
        }
        const from = behind -| if (margin == 1) 3 else 1;
        for (marks.is_read[from..@min(count, behind + 1 + margin)]) |*is| is.* = true;
        return true;
    }
};

/// Marks in `is_read` the rows of `result` that the `measures` of `analysis` were read at, which came to `values`, and beside a
/// crossing those that it may move to in a circuit a little beside this one. `of`: which rows of a longer sweep these are, or empty for all
/// of one. False where that cannot be told or not by a few rows: a card that reads all, one that found nothing, a crossing that is not the
/// first; and, of a part of a sweep, what was read between two rows that are no neighbours in the whole. Then the marks say nothing.
/// Asserts a mark a row, and a scale that ascends.
pub fn rowsRead(measures: []const core.Measure, analysis: Analysis, result: core.Result, values: []const f64, of: []const u32, is_read: []bool) bool {
    assert(is_read.len == result.npoints and (of.len == 0 or of.len == result.npoints));
    const wave: Wave = .{ .result = result, .analysis = analysis, .values = values };
    const marks: Marks = .{ .wave = wave, .of = of, .is_read = is_read };
    for (measures) |measure| {
        if (measure.analysis != analysis or measure.func == .param) continue;
        const first = card.resolve(measure.first, values) catch return false;
        const second = card.resolve(measure.second, values) catch return false;
        if (!isOfRows(first, analysis) or !isOfRows(second, analysis)) return false;
        const is_told = switch (measure.func) {
            .trig_targ => marks.event(first) and marks.event(second),
            .find, .deriv => if (first.at == core.measure_no_at) marks.event(second) else marks.around(first.at, 0),
            .when => marks.event(first),
            .avg, .rms, .integ, .min, .max, .min_at, .max_at, .pp => false,
            .param => unreachable,
        };
        if (!is_told) return false;
    }
    return true;
}

// ---- private ----

/// Whether what `clause` reads has a value at a row that no other row is in: a noise's integrals gather all before.
fn isOfRows(clause: Clause, analysis: Analysis) bool {
    if (analysis != .noise) return true;
    for ([_][]const u8{ clause.vec, clause.vec2 }) |name| if (name.len > 0 and !isSpectrum(name)) return false;
    for ([_][]const core.MeasureOp{ clause.ops, clause.ops2 }) |ops| for (ops) |op| if (op == .vector and !isSpectrum(op.vector.name)) return false;
    return true;
}

fn isSpectrum(name: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(name, "spectrum");
}

// ---- tests ----

const testing = std.testing;

/// v(a) falls by one a row from 10 on eleven rows; `rows` of them, as a run at those alone gives them, the whole moved by `by`.
fn falling(buffer: *[22]f64, rows: []const u32, by: f64) core.Result {
    for (rows, 0..) |row, k| buffer[2 * k ..][0..2].* = .{ @floatFromInt(row), 10 - @as(f64, @floatFromInt(row)) + by };
    return .{ .plotname = "t", .varnames = &.{ "frequency", "v(a)" }, .is_complex = false, .npoints = rows.len, .data = buffer[0 .. 2 * rows.len] };
}

const eleven = [_]u32{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 };

test "a value at a point reads two rows, a crossing those it may move to, and what reads all says so" {
    // Oracle: by hand. v(a) = 10 - x is 3.5 at 6.5, between rows 6 and 7; at 2.25 it is read between 2 and 3.
    const at: core.Measure = .{ .analysis = .ac, .name = "g", .func = .find, .first = .{ .vec = "v(a)", .at = 2.25 } };
    const when: core.Measure = .{ .analysis = .ac, .name = "f", .func = .when, .first = .{ .vec = "v(a)", .val = 3.5, .fall = 1 } };
    var most = when;
    most.func = .max;
    var second = when;
    second.first.fall = 2;
    var never = when;
    never.first.val = -5;
    var buffer: [22]f64 = undefined;
    const whole = falling(&buffer, &eleven, 0);
    var is_read: [11]bool = @splat(false);
    try testing.expect(rowsRead(&.{ at, when }, .ac, whole, &.{ 7.75, 6.5 }, &.{}, &is_read));
    try testing.expectEqualSlices(bool, &.{ false, false, true, true, true, true, true, true, true, false, false }, &is_read);
    for ([_]core.Measure{ most, second, never }) |one| try testing.expect(!rowsRead(&.{one}, .ac, whole, &.{0}, &.{}, &is_read));
    // Of another analysis: it is not read here.
    try testing.expect(rowsRead(&.{most}, .noise, whole, &.{0}, &.{}, &is_read));
}

test "a crossing that leaves the rows that were solved is not taken for one" {
    // Oracle: the whole sweep. Rows 0, 1 and 4 to 8 stand for a gain and for a crossing at 6.5. Moved by up to a row and a half it is found where the
    // whole has it; beyond that it lies in the gap, past the end, or between the first two rows, and each of these is told.
    const when: core.Measure = .{ .analysis = .ac, .name = "f", .func = .when, .first = .{ .vec = "v(a)", .val = 3.5, .fall = 1 } };
    var buffers: [2][22]f64 = undefined;
    var is_read: [11]bool = undefined;
    var stood: u32 = 0;
    for ([_][]const u32{ &.{ 0, 1, 4, 5, 6, 7, 8 }, &.{ 4, 5, 6, 7, 8 } }) |rows| for ([_]f64{ -6, -3, -2, -1.2, -0.6, 0, 0.6, 1.2, 2, 3 }) |by| {
        errdefer std.debug.print("{any} by {d}\n", .{ rows, by });
        const part = falling(&buffers[0], rows, by);
        if (!rowsRead(&.{when}, .ac, part, &.{0}, rows, is_read[0..rows.len])) continue;
        stood += 1;
        var values: [2][1]f64 = undefined;
        card.evaluateAll(&.{when}, .ac, part, &values[0]);
        card.evaluateAll(&.{when}, .ac, falling(&buffers[1], &eleven, by), &values[1]);
        try testing.expectApproxEqAbs(values[1][0], values[0][0], 1e-12);
    };
    // Found from 5.3 to 7.7 in both, and at 4.5 where two rows lie before it.
    try testing.expectEqual(5 + 5 + 1, stood);
}

test "a noise is read at a row by its density alone" {
    // Oracle: by hand: the integral up to a frequency is a sum over all rows before it.
    var buffer: [22]f64 = undefined;
    var result = falling(&buffer, &eleven, 0);
    result.varnames = &.{ "frequency", "inoise_spectrum" };
    var is_read: [11]bool = @splat(false);
    try testing.expect(rowsRead(&.{.{ .analysis = .noise, .name = "n", .func = .find, .first = .{ .vec = "inoise_spectrum", .at = 3 } }}, .noise, result, &.{7}, &.{}, &is_read));
    result.varnames = &.{ "frequency", "onoise_integral" };
    try testing.expect(!rowsRead(&.{.{ .analysis = .noise, .name = "n", .func = .find, .first = .{ .vec = "onoise_integral", .at = 3 } }}, .noise, result, &.{7}, &.{}, &is_read));
}
