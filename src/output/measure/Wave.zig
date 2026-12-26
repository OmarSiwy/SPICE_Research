//! The result one `.meas` card reads, and the whole-waveform measurements
//! over it: a result and a clause
//! in, an event time, a value at a point, an extremum, an average or an
//! integral out. Each runs a one-sample-at-a-time pass (passes.zig) over
//! every sample in order.
//! Cites: ngspice 45 com_measure2.c (com_measure_when, measure_at,
//! measure_minMaxAvg, measure_rms_integral).
//!
//! Contents:
//! - fields `result`, `analysis`, `values`, `json`
//! - `pub const Error = error{NoSuchVector}`
//! - `pub fn bounds(c: Clause) scan.Bounds`, `pub fn modeOf(analysis: Kind) scan.Mode`
//! - `pub fn len(Wave) usize`, `pub fn scale(Wave) Column`, `pub fn col(Wave, usize, Part) Column`,
//!   `pub fn column(Wave, []const u8, u8) Error!Column`,
//!   `pub fn waveform(Wave, []const u8, []const core.MeasureOp, u8) Error!Waveform`
//! - `pub fn when(Wave, Clause) Error!f64`, `pub fn crossings(Wave, Clause, []f64) Error!usize`
//! - `pub fn valueAt(Wave, Clause, f64) Error!f64`, `pub fn slopeAt(Wave, Clause, f64) Error!f64`
//! - `pub fn extremum(Wave, Clause, scan.Extremum.Op) Error!scan.Stat`
//! - `pub fn rmsInteg(Wave, Clause, bool) Error!scan.Integral`
//! - `pub fn record(Wave, []const u8, f64, results_json.Extra) Writer.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const scan = @import("passes.zig");
const columns = @import("column.zig");
const Column = columns.Column;
const Waveform = columns.Waveform;
const Part = columns.Part;
const Clause = core.MeasureClause;
const Kind = core.query.Kind;
const results_json = @import("json.zig");
const Writer = std.Io.Writer;
const Wave = @import("Wave.zig");

result: core.Result,
analysis: Kind,
/// Results of the cards evaluated so far, by card index.
values: []const f64 = &.{},
/// Where `evaluate` also writes each line as a JSON result.
json: ?results_json.Json = null,

/// A clause names a vector the result lacks (ngspice "no such vector").
pub const Error = error{NoSuchVector};

const nan = std.math.nan(f64);

/// Returns the numbers of clause `c` a shared pass reads.
pub fn bounds(c: Clause) scan.Bounds {
    return .{ .from = c.from, .to = c.to, .val = c.val, .td = c.td, .rise = c.rise, .fall = c.fall, .cross = c.cross, .has_y2 = c.vec2.len > 0 };
}

/// Returns `analysis` as the shared passes tell scales apart.
pub fn modeOf(analysis: Kind) scan.Mode {
    return switch (analysis) {
        .tran, .tran_noise => .tran,
        .dc => .dc,
        .ac, .sp => .ac,
        else => .other, // else: no other scale has a pass-specific rule
    };
}

/// Returns the sample count; 0 for a result without samples.
pub fn len(w: Wave) usize {
    return if (w.result.data.len == 0) 0 else w.result.npoints;
}

/// Returns column 0, the scale (time, frequency, sweep).
pub fn scale(w: Wave) Column {
    return w.col(0, .real);
}

/// Returns column `i` read as `part`. Asserts that the result has it.
pub fn col(w: Wave, i: usize, part: Part) Column {
    assert(i < w.result.varnames.len);
    const width: usize = if (w.result.is_complex) 2 else 1;
    return .{ .data = w.result.data, .stride = w.result.varnames.len * width, .offset = i * width, .complex = w.result.is_complex, .part = part };
}

/// Returns the column labelled `name` (`columnIndex`), read as `vectype`.
pub fn column(w: Wave, name: []const u8, vectype: u8) Error!Column {
    return w.col(columns.columnIndex(w.result.varnames, name) orelse return error.NoSuchVector, .fromVectype(vectype));
}

/// Returns the vector `name`, or the `par()` waveform `ops` when given,
/// each of its vectors resolved once.
pub fn waveform(w: Wave, name: []const u8, ops: []const core.MeasureOp, vectype: u8) Error!Waveform {
    if (ops.len == 0) return .{ .column = try w.column(name, vectype) };
    var p: columns.Par = .{ .base = w.col(0, .fromVectype(vectype)), .ops = ops, .names = w.result.varnames };
    for (ops) |op| if (op == .vector) {
        const k = columns.columnIndex(w.result.varnames, op.vector) orelse return error.NoSuchVector;
        if (p.cached < columns.Par.cache_len) {
            p.columns[p.cached] = @intCast(k);
            p.cached += 1;
        }
    };
    assert(p.cached <= columns.Par.cache_len);
    return .{ .par = p };
}

/// Returns the scale value of the event `c` names; NaN when it never
/// happens (ngspice com_measure_when).
pub fn when(w: Wave, c: Clause) Error!f64 {
    var t: [1]f64 = .{nan};
    _ = try w.crossings(c, &t);
    return t[0];
}

/// Writes the events `c` names into `times`, in one scan: `times[k]` is
/// what `when` returns for `c` with its count raised by k. Returns how many
/// were found, at most `times.len`. A clause with no count or a LAST count
/// names one event. Asserts that `times` is not empty.
pub fn crossings(w: Wave, c: Clause, times: []f64) Error!usize {
    assert(times.len > 0);
    const x = w.scale();
    const y = try w.waveform(c.vec, c.ops, c.vectype);
    const y2: ?Waveform = if (c.vec2.len > 0) try w.waveform(c.vec2, c.ops2, c.vectype) else null;
    var s: scan.Cross = .init(bounds(c), modeOf(w.analysis));
    for (0..w.len()) |i| {
        if (s.feed(times, x.get(i), y.get(i), if (y2) |c2| c2.get(i) else nan)) break;
    }
    const n = s.finish(times);
    assert(n <= times.len);
    return n;
}

/// Returns the vector interpolated at scale value `at`; NaN outside the
/// sweep (ngspice measure_at).
pub fn valueAt(w: Wave, c: Clause, at: f64) Error!f64 {
    return w.segment(c, .{ .at = at, .dc = w.analysis == .dc });
}

/// Returns the slope of the vector against the scale at `at`, off the
/// sample pair around it; NaN outside the sweep.
pub fn slopeAt(w: Wave, c: Clause, at: f64) Error!f64 {
    return w.segment(c, .{ .at = at, .dc = w.analysis == .dc, .slope = true });
}

/// Returns MIN/MAX (value, where) or AVG (trapezoidal mean, last scale
/// read) over the window, without interpolating its ends (ngspice
/// measure_minMaxAvg).
pub fn extremum(w: Wave, c: Clause, op: scan.Extremum.Op) Error!scan.Stat {
    const x = w.scale();
    const y = try w.waveform(c.vec, c.ops, c.vectype);
    var s: scan.Extremum = .{ .c = bounds(c), .dc = w.analysis == .dc, .op = op };
    for (0..w.len()) |i| if (s.feed(x.get(i), y.get(i))) break;
    return s.stat();
}

/// Returns the integral, or with `rms` the RMS, of the vector over [from,
/// to], ends interpolated, by composite Simpson 3/8, Simpson 1/3 and
/// trapezoid panels as the sample spacing allows (ngspice
/// measure_rms_integral).
pub fn rmsInteg(w: Wave, c: Clause, rms: bool) Error!scan.Integral {
    const x = w.scale();
    const y = try w.waveform(c.vec, c.ops, c.vectype);
    var s: scan.Integ = .{ .c = bounds(c), .rms = rms };
    for (0..w.len()) |i| if (s.feed(x.get(i), y.get(i))) break;
    return s.result();
}

/// Writes card `name`'s line to `json` too, when set.
pub fn record(w: Wave, name: []const u8, value: f64, extra: results_json.Extra) Writer.Error!void {
    if (w.json) |j| try results_json.writeResult(j, name, value, extra, null);
}

// ---- private ----

fn segment(w: Wave, c: Clause, pass: scan.At) Error!f64 {
    const x = w.scale();
    const y = try w.waveform(c.vec, c.ops, c.vectype);
    var s = pass;
    for (0..w.len()) |i| if (s.feed(x.get(i), y.get(i))) break;
    return s.value;
}

test "one crossings scan finds what when finds for each raised count" {
    // A two-tone wave on uneven steps, crossing 0.2 and the second vector.
    var data: [3 * 400]f64 = undefined;
    var t: f64 = 0;
    for (0..400) |i| {
        data[3 * i ..][0..3].* = .{ t, @sin(t) + 0.5 * @sin(3.1 * t), 0.3 * @cos(0.7 * t) };
        t += 0.05 + 0.04 * @abs(@sin(11 * t));
    }
    const r: core.Result = .{ .plotname = "t", .varnames = &.{ "time", "v(a)", "v(b)" }, .is_complex = false, .npoints = 400, .data = &data };
    const w: Wave = .{ .result = r, .analysis = .tran };
    for ([_]Clause{
        .{ .vec = "v(a)", .val = 0.2, .rise = 1 },
        .{ .vec = "v(a)", .val = 0.2, .fall = 2 },
        .{ .vec = "v(a)", .val = 0.2, .cross = 1, .td = 3 },
        .{ .vec = "v(a)", .vec2 = "v(b)", .rise = 1, .from = 1, .to = 25 },
    }) |c| {
        var times: [64]f64 = undefined;
        const n = try w.crossings(c, &times);
        try std.testing.expect(n >= 3 and n < times.len);
        for (0..n + 1) |k| {
            var e = c;
            const raise: i32 = @intCast(k);
            if (c.rise > 0) e.rise += raise else if (c.fall > 0) e.fall += raise else e.cross += raise;
            const want = try w.when(e);
            if (k == n) try std.testing.expect(std.math.isNan(want)) else try std.testing.expectEqual(want, times[k]);
        }
    }
}
