//! The result one `.meas` card reads, and the whole-waveform measurements
//! over it: a result and a clause
//! in, an event time, a value at a point, an extremum, an average or an
//! integral out. Each runs a one-sample-at-a-time pass (passes.zig) over
//! every sample in order.
//! Cites: ngspice 45 com_measure2.c (com_measure_when, measure_at,
//! measure_minMaxAvg, measure_rms_integral).
//!
//! Contents:
//! - fields `result`, `analysis`, `values`
//! - `pub const Error = error{NoSuchVector}`
//! - `pub fn len(Wave) usize`, `pub fn scale(Wave) Column`, `pub fn col(Wave, usize, Part) Column`,
//!   `pub fn column(Wave, []const u8, u8) Error!Column`,
//!   `pub fn waveform(Wave, []const u8, []const core.MeasureOp, u8) Error!Waveform`
//! - `pub fn when(Wave, Clause) Error!f64`
//! - `pub fn valueAt(Wave, Clause, f64) Error!f64`, `pub fn slopeAt(Wave, Clause, f64) Error!f64`
//! - `pub fn extremum(Wave, Clause, scan.Extremum.Op) Error!scan.Stat`
//! - `pub fn rmsInteg(Wave, Clause, bool) Error!scan.Integral`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const scan = @import("passes.zig");
const columns = @import("column.zig");
const Column = columns.Column;
const Waveform = columns.Waveform;
const Part = columns.Part;
const Clause = core.MeasureClause;
const Analysis = core.MeasureAnalysis;
const Wave = @import("Wave.zig");

result: core.Result,
analysis: Analysis,
/// Results of the cards evaluated so far, by card index.
values: []const f64 = &.{},

/// A clause names a vector the result lacks (ngspice "no such vector").
pub const Error = error{NoSuchVector};

const nan = std.math.nan(f64);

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
        const places = columns.placesOf(w.result.varnames, op.vector) orelse return error.NoSuchVector;
        if (p.cached < columns.Par.cache_len) {
            p.columns[p.cached] = places;
            p.cached += 1;
        }
    };
    assert(p.cached <= columns.Par.cache_len);
    return .{ .par = p };
}

/// Returns the scale value of the event `c` names; NaN when it never
/// happens (ngspice com_measure_when).
pub fn when(w: Wave, c: Clause) Error!f64 {
    const x = w.scale();
    const y = try w.waveform(c.vec, c.ops, c.vectype);
    const y2: ?Waveform = if (c.vec2.len > 0) try w.waveform(c.vec2, c.ops2, c.vectype) else null;
    var s: scan.Cross = .{ .c = c, .analysis = w.analysis, .td = c.td };
    var stretches = w.result.stretches();
    if (w.len() > 0) while (stretches.next()) |of| for (of[0]..of[1]) |i| if (s.feed(x.get(i), y.get(i), if (y2) |c2| c2.get(i) else nan)) return s.found;
    return s.found;
}

/// Returns the vector interpolated at scale value `at`; NaN outside the
/// sweep (ngspice measure_at).
pub fn valueAt(w: Wave, c: Clause, at: f64) Error!f64 {
    // A spread at rest has one point, and no scale.
    if (w.analysis == .dcmatch) return if (w.len() == 0) nan else (try w.waveform(c.vec, c.ops, c.vectype)).get(0);
    return w.segment(c, .{ .at = at, .dc = w.analysis == .dc });
}

/// Returns the slope of the vector against the scale at `at`, off the
/// sample pair around it; NaN outside the sweep.
pub fn slopeAt(w: Wave, c: Clause, at: f64) Error!f64 {
    return w.segment(c, .{ .at = at, .dc = w.analysis == .dc, .slope = true });
}

/// Returns MIN/MAX (value, where) or AVG (trapezoidal mean, last scale
/// read) over the window, without interpolating its ends (ngspice
/// measure_minMaxAvg); of a run without a point there is none, where of a window without one ngspice's 0 is told.
pub fn extremum(w: Wave, c: Clause, op: scan.Extremum.Op) Error!scan.Stat {
    const x = w.scale();
    const y = try w.waveform(c.vec, c.ops, c.vectype);
    if (w.len() == 0) return .{ .value = nan, .at = nan };
    var s: scan.Extremum = .{ .c = c, .dc = w.analysis == .dc, .op = op };
    w.feed(x, y, &s);
    return s.stat();
}

/// Returns the integral, or with `rms` the RMS, of the vector over [from,
/// to], ends interpolated, by composite Simpson 3/8, Simpson 1/3 and
/// trapezoid panels as the sample spacing allows (ngspice
/// measure_rms_integral).
pub fn rmsInteg(w: Wave, c: Clause, rms: bool) Error!scan.Integral {
    const x = w.scale();
    const y = try w.waveform(c.vec, c.ops, c.vectype);
    var s: scan.Integ = .{ .c = c, .rms = rms };
    w.feed(x, y, &s);
    return s.result();
}

// ---- private ----

/// Gives `pass` the samples of `y` at those of the scale `x`, in their order, until it has enough. What `y` is, a column or a formula, is asked once a stretch.
fn feed(w: Wave, x: Column, y: Waveform, pass: anytype) void {
    if (w.len() == 0) return;
    var stretches = w.result.stretches();
    while (stretches.next()) |of| switch (y) {
        inline else => |source| for (of[0]..of[1]) |i| if (pass.feed(x.get(i), source.get(i))) return,
    };
}

fn segment(w: Wave, c: Clause, pass: scan.At) Error!f64 {
    const x = w.scale();
    const y = try w.waveform(c.vec, c.ops, c.vectype);
    // ngspice finds nothing in a single point. Of a noise, which it does not measure, that is the one frequency asked for.
    if (w.analysis == .noise and w.len() == 1 and x.get(0) == pass.at and !pass.slope) return y.get(0);
    // At no end: the last point, of a run that has more than one.
    if (pass.at == std.math.inf(f64)) return if (w.len() < 2) nan else y.get(w.len() - 1);
    var s = pass;
    w.feed(x, y, &s);
    return s.value;
}
