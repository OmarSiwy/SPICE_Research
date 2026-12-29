//! An operating point found from one that is known: a batch's context, a point and the unknowns of an answer nearby in; the
//! point solved by Newton from there, and nothing else tried, out. A run beside another starts so (docs/DECISIONS.md KR15),
//! and only where its circuit has one state: `isAlone` sends Newton from four places far from the answer and watches where
//! it comes to and what it comes by. A cell with feedback enough to hold two states is between them somewhere on the way
//! (C15), also where it has one state just now: the next draw may give it the other.
//! Cites: docs/DECISIONS.md KR15 and C15; ngspice `dctrcurv.c`, a sweep's point from the one before.
//!
//! Contents:
//! - `pub fn solve(comptime T: type, gpa: Allocator, context: Context(T), point: Point, start: []const f64, follows: bool) Allocator.Error!?Batch(T)`
//! - `pub fn isAlone(comptime T: type, gpa: Allocator, context: Context(T), point: Point, found: []const f64) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const assembly = @import("assembly");
const root = @import("root.zig");
const Batch = root.Batch;
const Circuit = core.circuit.Circuit;
const Context = root.Context;
const Point = root.Point;
const ground = core.circuit.ground;

/// How much nearer than its tolerances a point begun nearby is solved. Newton's last step there is a small one, and what it
/// leaves is its square: so one step more, and the answer hangs on the start by less than on anything else.
const nearer = 1e-3;

/// The most iterations of one look for another state, and the share of them that may be between two states where it does not arrive.
const look_iterations = 30;
const look_share = 0.1;

/// The one lane of a new batch at `point`, Newton begun at `start`; null where it does not end within `itl4`, or ends between
/// two states: that point is then to be solved from nothing. Not so where it `follows` the start, whose state is meant whichever
/// it is. The caller must `deinit` the batch with `gpa`.
/// Asserts a point that holds no node and a value for each unknown.
pub fn solve(comptime T: type, gpa: Allocator, context: Context(T), point: Point, start: []const f64, follows: bool) Allocator.Error!?Batch(T) {
    var close = context;
    inline for (.{ "reltol", "vntol", "abstol" }) |tolerance| @field(close.accuracy, tolerance) *= nearer;
    var batch = try begun(T, gpa, close, point, start, context.accuracy.itl4);
    errdefer batch.deinit(gpa);
    while (batch.state.running() and !batch.ladder.moved[0]) try batch.iterate(gpa, close);
    if (batch.state.verdicts[0] == .converged) {
        try batch.judge(gpa, close, 0);
        if (follows or batch.ladder.records[0].undecided.cells == 0) return batch;
    }
    batch.deinit(gpa);
    return null;
}

/// Whether nothing is seen of another state of the circuit than `found`, its unknowns at `point`: from its volts turned round
/// between the lowest and the highest of them, and from all of them at the lowest, halfway and at the highest, Newton comes to
/// the same point and by no iterate between two states. Where it does not arrive few of its iterates may be.
/// Asserts what `solve` does.
pub fn isAlone(comptime T: type, gpa: Allocator, context: Context(T), point: Point, found: []const f64) Allocator.Error!bool {
    var ends = [2]f64{ 0, 0 };
    for (found[0..context.circuit.nodeCount()]) |volts| ends = .{ @min(ends[0], volts), @max(ends[1], volts) };
    const start = try gpa.alloc(f64, found.len);
    defer gpa.free(start);
    for ([_]?f64{ null, 0, 0.5, 1 }) |share| {
        for (start, found, context.system.voltage) |*value, here, is_voltage| value.* = if (!is_voltage) 0 else if (share) |of| ends[0] + of * (ends[1] - ends[0]) else ends[0] + ends[1] - here;
        // What a source gives a node it has from the first iterate on.
        const sources = context.circuit.voltage_sources;
        for (sources.plus, sources.minus) |plus, minus| {
            const node = if (minus == ground) plus else if (plus == ground) minus else continue;
            start[Circuit.unknownOf(node).index()] = found[Circuit.unknownOf(node).index()];
        }
        var batch = try begun(T, gpa, context, point, start, look_iterations);
        defer batch.deinit(gpa);
        var between: f64 = 0;
        var iterations: f64 = 0;
        while (batch.state.running() and !batch.ladder.moved[0]) : (iterations += 1) {
            try batch.iterate(gpa, context);
            try batch.judge(gpa, context, 0);
            between += @floatFromInt(@intFromBool(batch.ladder.records[0].undecided.cells > 0));
        }
        const arrives = batch.state.verdicts[0] == .converged;
        if (between > if (arrives) 0 else look_share * iterations) return false;
        if (arrives) for (batch.x[0..found.len], found, context.system.voltage) |other, here, is_voltage| {
            if (is_voltage and @abs(other - here) > 10 * (context.accuracy.reltol * @max(@abs(other), @abs(here)) + context.accuracy.vntol)) return false;
        };
    }
    return true;
}

// ---- private ----

/// A batch of one lane at `point`, before its first iteration from `start`, of at most `limit`; `ladder.moved` says that they were in vain.
fn begun(comptime T: type, gpa: Allocator, context: Context(T), point: Point, start: []const f64, limit: u16) Allocator.Error!Batch(T) {
    assert(point.nodesets.len + point.held.len == 0);
    var batch: Batch(T) = try .init(gpa, context, 1);
    errdefer batch.deinit(gpa);
    assert(start.len + 1 == batch.x.len);
    try batch.prepare(gpa, context, &.{point});
    batch.stampStepSize(context);
    batch.ladder.settle(0, 0);
    _ = batch.ladder.warmStart(0);
    batch.state.verdicts[0] = .converged;
    batch.state.restart(0, limit);
    @memcpy(batch.x[0..start.len], start);
    assembly.seedLimits(context.circuit, context.layout, &batch.stage, batch.x, context.pool);
    return batch;
}
