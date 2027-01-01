//! One `.meas` card evaluated: a card and the `Wave` it reads in, its
//! listing line (ngspice's `name = value` text) and its value out, plus the
//! batch forms over every card of a deck that only want the values.
//! Cites: ngspice 45 com_measure2.c (measure functions and their printed
//! lines), measure.c (PARAM cards read every other card); HSPICE [CR
//! .MEASURE] for DERIV.
//!
//! Contents:
//! - `pub const Error = Writer.Error || error{ NoSuchVector, OutOfInterval }`
//! - `pub fn evaluate(out: *Writer, m: core.Measure, w: Wave) Error!f64`
//! - `pub fn evaluateAll(measures: []const core.Measure, analysis: Analysis, result: core.Result, out: []f64) void`
//! - `pub fn resolve(c: Clause, values: []const f64) error{OutOfInterval}!Clause`
//! - `pub fn paramValue(ops: []const core.MeasureOp, values: []const f64) f64`
//! - `Results.leaf`, public for `column.fold`

const std = @import("std");
const assert = std.debug.assert;
const Writer = std.Io.Writer;
const core = @import("core");
const columns = @import("column.zig");
const Wave = @import("Wave.zig");
const sci = @import("sci.zig").sci;
const quiet = @import("sci.zig").quiet;
const Clause = core.MeasureClause;
const Analysis = core.MeasureAnalysis;

/// Why a card has no value. `NoSuchVector`: a clause names a vector the
/// result lacks. `OutOfInterval`: its event never happens, or a value it
/// reads is NaN. A `WriteFailed` leaves part of the card's line written.
pub const Error = Writer.Error || error{ NoSuchVector, OutOfInterval };

const nan = std.math.nan(f64);

/// `paramValue`'s leaves: earlier cards' results by index.
const Results = struct {
    values: []const f64,

    pub fn leaf(s: Results, op: core.MeasureOp, _: usize) f64 {
        return switch (op) {
            .num => |x| x,
            .measure => |k| if (k < s.values.len) s.values[k] else nan,
            .vector, .add, .sub, .mul, .div, .call => nan,
        };
    }
};

/// Writes card `m`'s listing line to `out` and returns its value, the one
/// a PARAM card reads. A failed card writes nothing.
pub fn evaluate(out: *Writer, m: core.Measure, w: Wave) Error!f64 {
    const a = try resolve(m.first, w.values);
    const b = try resolve(m.second, w.values);
    switch (m.func) {
        .trig_targ => {
            const trig = try defined(if (a.at == core.measure_no_at) try w.when(a) else a.at);
            const targ = try defined(if (b.at == core.measure_no_at) try w.when(b) else b.at);
            try out.print("{s:<20}=  {f} targ=  {f} trig=  {f}\n", .{ m.name, sci(targ - trig, 6), sci(targ, 6), sci(trig, 6) });
            return targ - trig;
        },
        .find, .deriv => {
            const at = if (a.at == core.measure_no_at) try defined(try w.when(b)) else a.at;
            const v = try defined(if (m.func == .find) try w.valueAt(a, at) else try w.slopeAt(a, at));
            try out.print("{s:<20}=  {f}\n", .{ m.name, sci(v, 6) });
            return v;
        },
        .when => {
            const v = try defined(try w.when(a));
            try out.print("{s:<20}=   {f}\n", .{ m.name, sci(v, 5) });
            return v;
        },
        .rms, .integ => {
            const r = try w.rmsInteg(a, m.func == .rms);
            try out.print("{s:<20}=   {f} from=  {f} to=  {f}\n", .{ m.name, sci(try defined(r.value), 5), sci(r.from, 5), sci(r.to, 5) });
            return r.value;
        },
        .avg => {
            const r = try w.extremum(a, .avg);
            const from = if (a.at == core.measure_no_at) a.from else a.at;
            try out.print("{s:<20}=  {f} from=  {f} to=  {f}\n", .{ m.name, sci(try defined(r.value), 6), sci(from, 6), sci(r.at, 6) });
            return r.value;
        },
        .min, .max => {
            const r = try w.extremum(a, if (m.func == .min) .min else .max);
            try out.print("{s:<20}=  {f} at=  {f}\n", .{ m.name, sci(try defined(r.value), 6), sci(r.at, 6) });
            return r.value;
        },
        .min_at, .max_at => {
            const r = try w.extremum(a, if (m.func == .min_at) .min else .max);
            try out.print("{s:<20}=  {f} with=  {f}\n", .{ m.name, sci(try defined(r.at), 6), sci(r.value, 6) });
            return r.at;
        },
        .pp => {
            const lo = try defined((try w.extremum(a, .min)).value);
            const hi = try defined((try w.extremum(a, .max)).value);
            try out.print("{s:<20}=  {f} from=  {f} to=  {f}\n", .{ m.name, sci(hi - lo, 6), sci(a.from, 6), sci(a.to, 6) });
            return hi - lo;
        },
        .param => {
            const v = try defined(paramValue(m.expr, w.values));
            try out.print("{s:<20}=  {f}\n", .{ m.name, sci(v, 5) });
            return v;
        },
    }
}

/// Writes every card in `measures` that targets `analysis`, evaluated over
/// `result`, into `out` (parallel to `measures`), PARAM cards last in deck
/// order, as `print` does. A card that does not target the result, or
/// whose event never happens, reads NaN. Asserts that
/// `out.len == measures.len`.
pub fn evaluateAll(measures: []const core.Measure, analysis: Analysis, result: core.Result, out: []f64) void {
    assert(out.len == measures.len);
    @memset(out, nan);
    var discard_buf: [64]u8 = undefined;
    var discard = quiet(&discard_buf);
    for ([_]bool{ false, true }) |param| for (measures, out) |m, *v| {
        if (m.analysis != analysis or (m.func == .param) != param) continue;
        v.* = evaluate(&discard.writer, m, .{ .result = result, .analysis = analysis, .values = out }) catch nan;
    };
}

/// Returns `c` with its refs to earlier results applied; `OutOfInterval`
/// when one has no value.
pub fn resolve(c: Clause, values: []const f64) error{OutOfInterval}!Clause {
    var r = c;
    for (c.refs) |ref| {
        const v = try defined(paramValue(ref.expr, values));
        switch (ref.field) {
            .val => r.val = v,
            .td => r.td = v,
            .from => r.from = v,
            .to => r.to = v,
            .at => r.at = v,
        }
    }
    return r;
}

/// Returns a PARAM expression folded over the results in `values`; NaN when
/// a result it reads is missing or it reads a vector.
pub fn paramValue(ops: []const core.MeasureOp, values: []const f64) f64 {
    // A comparison or a `max` would make a number of a result that has none.
    for (ops) |op| if (op == .measure and (op.measure >= values.len or std.math.isNan(values[op.measure]))) return nan;
    return columns.fold(ops, Results{ .values = values });
}

// ---- private ----

fn defined(x: f64) error{OutOfInterval}!f64 {
    return if (std.math.isNan(x)) error.OutOfInterval else x;
}

// ---- tests ----

/// v(a) = t and v(b) = 4 - t on t = 0..4, sampled every 1 (test fixture).
const ramp: core.Result = .{ .plotname = "t", .varnames = &.{ "time", "v(a)", "v(b)" }, .is_complex = false, .npoints = 5, .data = &.{ 0, 0, 4, 1, 1, 3, 2, 2, 2, 3, 3, 1, 4, 4, 0 } };

test "AT= naming an earlier result reads that result" {
    const t50: []const core.MeasureOp = &.{.{ .measure = 0 }};
    const at_t50: []const core.MeasureRef = &.{.{ .field = .at, .expr = t50 }};
    const cards = [_]core.Measure{
        .{ .analysis = .tran, .name = "t", .func = .when, .first = .{ .vec = "v(a)", .val = 2.5 } },
        .{ .analysis = .tran, .name = "v", .func = .find, .first = .{ .vec = "v(b)", .refs = at_t50 } },
    };
    var values: [cards.len]f64 = undefined;
    evaluateAll(&cards, .tran, ramp, &values);
    try std.testing.expectEqualSlices(f64, &.{ 2.5, 1.5 }, &values);
}

test "par() waveforms resolve their vectors, past the cached eight too" {
    const v: core.MeasureOp = .{ .vector = .{ .name = "v(a)" } };
    const nine = [_]core.MeasureOp{ v, v, .add, v, .add, v, .add, v, .add, v, .add, v, .add, v, .add, v, .add };
    const cards = [_]core.Measure{
        .{ .analysis = .tran, .name = "sum", .func = .max, .first = .{ .ops = &.{ .{ .vector = .{ .name = "a" } }, .{ .vector = .{ .name = "v(b)" } }, .add } } },
        .{ .analysis = .tran, .name = "nine", .func = .max, .first = .{ .ops = &nine } },
        .{ .analysis = .tran, .name = "missing", .func = .max, .first = .{ .ops = &.{.{ .vector = .{ .name = "v(z)" } }} } },
    };
    var values: [cards.len]f64 = undefined;
    evaluateAll(&cards, .tran, ramp, &values);
    try std.testing.expectEqual(4, values[0]);
    try std.testing.expectEqual(36, values[1]);
    try std.testing.expect(std.math.isNan(values[2]));
}

test "malformed PARAM postfix reads NaN, and so does one of a result that has no value" {
    // Oracle: by hand. The greater of 1 and nothing is not 1.
    const greatest: core.MeasureOp = .{ .call = .{ .takes = 2, .of = struct {
        fn of(given: []const f64) f64 {
            return @max(given[0], given[1]);
        }
    }.of } };
    try std.testing.expect(std.math.isNan(paramValue(&.{.add}, &.{})));
    try std.testing.expect(std.math.isNan(paramValue(&.{ .{ .num = 1 }, greatest }, &.{})));
    try std.testing.expect(std.math.isNan(paramValue(&.{ .{ .num = 1 }, .{ .num = 2 } }, &.{})));
    try std.testing.expect(std.math.isNan(paramValue(&.{.{ .measure = 7 }}, &.{1})));
    try std.testing.expect(std.math.isNan(paramValue(&.{ .{ .num = 1 }, .{ .measure = 0 }, greatest }, &.{nan})));
    const deep: [core.measure_stack + 1]core.MeasureOp = @splat(.{ .num = 1 });
    try std.testing.expect(std.math.isNan(paramValue(&deep, &.{})));
    try std.testing.expectEqual(7, paramValue(&.{ .{ .num = 2 }, .{ .measure = 0 }, .add, .{ .num = 3 }, greatest, .{ .num = 2 }, .add }, &.{3}));
}
