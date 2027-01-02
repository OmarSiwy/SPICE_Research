//! Events known in advance: a source's edges, a digital block's next
//! breakpoint. A circuit's sources and each lane's run in, each lane's
//! breakpoints out (`gather`); then the current time, a proposed step, the
//! partition's step bound and the breakpoints in, the step that lands on
//! the next breakpoint out (`clip`). A step that would pass a breakpoint is
//! clipped to end on it, so finding one costs no rejection, and the last two
//! before one are equal.
//! Cites: build brief 4.7 ("an event known in advance is landed by clipping
//! the step"); ngspice `dctran.c` (a step that would pass a breakpoint is
//! cut to land on it) through the `spice-engine` skill's NUMERICS.md, "Breakpoints".
//! Not ngspice's: breakpoints within ten of the shortest steps are one there, and what a source does between them is lost
//! (docs/DECISIONS.md SC23).
//!
//! Contents:
//! - `pub const Run = struct`: what `gather` reads of one lane.
//! - `pub fn gather(gpa: Allocator, circuit: *const Circuit, runs: []const Run, starts: []u32) Allocator.Error![]f64`
//! - `pub const Clip = struct`: the step to take and whether it ends on a breakpoint.
//! - `pub const LastTwo = enum`: whether the last two steps before a breakpoint are made equal.
//! - `pub fn ahead(breakpoints: []const f64, now: f64) usize`: where the first breakpoint stands that is not reached.
//! - `pub fn clip(now: f64, proposed: f64, step_max: f64, breakpoints: []const f64, resolution: f64, last_two: LastTwo) Clip`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Circuit = core.circuit.Circuit;
const waveform = core.circuit.waveform;

/// What `gather` reads of one lane's run.
pub const Run = struct {
    end: f64,
    /// A run this near its end is over (ngspice's `CKTminBreak`): no breakpoint stands there but the end.
    merge: f64,
    /// The source the lane holds constant, whose edges it does not have,
    /// as its row of the source table; `maxInt` for none.
    held: u32 = std.math.maxInt(u32),
    /// A breakpoint of the run and of no source; past the end for none.
    corner: f64 = std.math.inf(f64),
    /// Whether every source has long begun, and the run is one of its periods (`waveform.steadyValue`).
    steady: bool = false,
};

/// What becomes of the last two steps before a breakpoint: on a grid whose
/// steps the error chooses they are made equal, on one whose steps the user chose they stay his.
pub const LastTwo = enum { equal, proposed };

/// The step a policy takes from `now`.
pub const Clip = struct {
    /// Seconds to step; at most the proposed step and the partition's bound.
    step: f64,
    /// Whether the step ends on a breakpoint, which drops the integrator to
    /// its first order for the next step.
    lands: bool,
};

/// Every lane's breakpoints, in one allocation the caller owns and frees
/// with `gpa`: the edges of each source's shape inside the lane's run
/// (`waveform.breakpoints`, or `steadyBreakpoints`; none for the source it holds) and its own corner,
/// ascending, of those that are one (`ahead`) the first, then its end. Lane `l`'s are at
/// `[starts[l] .. starts[l + 1]]`. Errors: `OutOfMemory`, with nothing
/// allocated. Asserts one start per lane plus one.
pub fn gather(gpa: Allocator, circuit: *const Circuit, runs: []const Run, starts: []u32) Allocator.Error![]f64 {
    assert(starts.len == runs.len + 1);
    const sources = circuit.voltage_sources;
    var total: usize = 0;
    for (runs) |run| {
        for (0..sources.volts.len) |source| {
            if (source == run.held) continue;
            total += cornersOf(run, sources.shapes[source], sources.parameters[sources.parameter_starts[source]..], null);
        }
        total += 2;
    }
    const list = try gpa.alloc(f64, total);
    var next: u32 = 0;
    for (runs, 0..) |run, lane| {
        starts[lane] = next;
        for (0..sources.volts.len) |source| {
            if (source == run.held) continue;
            next += cornersOf(run, sources.shapes[source], sources.parameters[sources.parameter_starts[source]..], list[next..]);
        }
        list[next] = @min(run.corner, run.end);
        list[next + 1] = run.end;
        next += 2;
        const own = list[starts[lane]..next];
        std.mem.sort(f64, own, {}, std.sort.asc(f64));
        next = starts[lane] + merge(own, run.merge, run.end);
    }
    starts[runs.len] = next;
    assert(next <= total);
    return list;
}

/// Where the first of the ascending `breakpoints` stands that is ahead of `now`, their count for none. One that agrees with `now` to fifteen digits is
/// reached: a step between the two would be made of rounding. A run gives those from the last it passed on (`integrate.clock.State.passed`).
pub fn ahead(breakpoints: []const f64, now: f64) usize {
    return for (breakpoints, 0..) |breakpoint, index| {
        if (!isReached(now, breakpoint)) break index;
    } else breakpoints.len;
}

/// Clips `proposed` to the partition's `step_max`, then to end on the first
/// breakpoint `ahead` of `now`. A step that ends before it, but leaves less than
/// nine tenths of itself, takes half of the gap if the last two are to be
/// `equal`: two steps end on the breakpoint, not a whole one and a sliver
/// (ngspice since release 46; DECISIONS SC13). A step that ends within `resolution` before a breakpoint is
/// stretched to land on it, so that no sliver is left over; but over half the way from the breakpoint before at most, for between two
/// that are near the step behind the first is to be a short one (SC23). Asserts a positive step and bound, a non-negative resolution, and
/// `breakpoints` ascending around the one found.
pub fn clip(now: f64, proposed: f64, step_max: f64, breakpoints: []const f64, resolution: f64, last_two: LastTwo) Clip {
    assert(proposed > 0);
    assert(step_max > 0);
    assert(resolution >= 0);
    const bounded = @min(proposed, step_max);
    const next = ahead(breakpoints, now);
    if (next == breakpoints.len) return .{ .step = bounded, .lands = false };
    if (next > 0) assert(breakpoints[next - 1] <= breakpoints[next]);
    const gap = breakpoints[next] - now;
    assert(gap > 0);
    const rest = @min(resolution, (breakpoints[next] - if (next > 0) breakpoints[next - 1] else 0) / 2);
    if (bounded < gap - rest) return .{ .step = if (last_two == .equal and now + 1.9 * bounded > breakpoints[next]) gap / 2 else bounded, .lands = false };
    return .{ .step = gap, .lands = true };
}

// ---- private ----

fn cornersOf(run: Run, kind: waveform.Kind, parameters: []const f64, out: ?[]f64) u32 {
    return if (run.steady) waveform.steadyBreakpoints(kind, parameters, run.end, out) else waveform.breakpoints(kind, parameters, run.end, out);
}

/// Makes one of the ascending breakpoints that agree to fifteen digits: the first, as ngspice does (`cktsetbk.c`), so that
/// a jump begins where it did and is over after the next step. The start of the run, time 0, and its
/// `end`, which is among them and stays last with none `within` before it, stand before any. Returns how many remain.
fn merge(list: []f64, within: f64, end: f64) u32 {
    var kept: u32 = 0;
    var last: f64 = 0;
    for (list) |time| {
        if (isReached(last, time) or end - time <= within) continue;
        list[kept] = time;
        last = time;
        kept += 1;
    }
    assert(kept < list.len);
    list[kept] = end;
    return kept + 1;
}

/// Whether `breakpoint` is at or before `time`, or the same to fifteen digits: nine to eighteen spacings of numbers there. Not fewer: a
/// step stretched over a rest of ten shortest steps, and refused, has to move the time still (`integrate.clock.propose`).
fn isReached(time: f64, breakpoint: f64) bool {
    return breakpoint - time <= 2e-15 * breakpoint;
}

// ---- tests ----

const testing = std.testing;

test "a step that would pass a breakpoint is clipped to end on it" {
    // Oracle: hand arithmetic on a grid of edges at 1, 2 and 3 seconds.
    const edges = [_]f64{ 1, 2, 3 };
    try testing.expectEqual(Clip{ .step = 0.5, .lands = false }, clip(0, 0.5, 10, &edges, 1e-9, .equal));
    try testing.expectEqual(Clip{ .step = 1, .lands = true }, clip(0, 1.5, 10, &edges, 1e-9, .equal));
    try testing.expectEqual(Clip{ .step = 0.75, .lands = true }, clip(1.25, 5, 10, &edges, 1e-9, .equal));
    try testing.expectEqual(Clip{ .step = 4, .lands = false }, clip(3, 4, 10, &edges, 1e-9, .equal));
}

test "a step that would leave less than nine tenths of itself before a breakpoint takes half of the gap" {
    // Oracle: hand arithmetic, and ngspice 47's rule walked over an edge of 20 ps whose step doubles from 1 ps: 1, 2, 4,
    // then 13 are left where a step of 8 would leave 5, so 6.5 twice.
    const edges = [_]f64{ 1, 2, 3 };
    try testing.expectEqual(Clip{ .step = 0.52, .lands = false }, clip(0, 0.52, 10, &edges, 1e-9, .equal));
    try testing.expectEqual(Clip{ .step = 0.5, .lands = false }, clip(0, 0.53, 10, &edges, 1e-9, .equal));
    try testing.expectEqual(Clip{ .step = 0.5, .lands = false }, clip(1, 0.9, 10, &edges, 1e-9, .equal));
    // The bound first, then the rule: 0.6 of a gap of 1.
    try testing.expectEqual(Clip{ .step = 0.5, .lands = false }, clip(2, 5, 0.6, &edges, 1e-9, .equal));
    // Steps the user chose stay his.
    try testing.expectEqual(Clip{ .step = 0.9, .lands = false }, clip(1, 0.9, 10, &edges, 1e-9, .proposed));
    var now: f64 = 0;
    var proposed: f64 = 1;
    for ([_]Clip{ .{ .step = 1, .lands = false }, .{ .step = 2, .lands = false }, .{ .step = 4, .lands = false }, .{ .step = 6.5, .lands = false }, .{ .step = 6.5, .lands = true } }) |taken| {
        try testing.expectEqual(taken, clip(now, proposed, 100, &.{20}, 1e-3, .equal));
        now += taken.step;
        proposed = 2 * taken.step;
    }
}

test "the partition's bound clips before the breakpoint does" {
    // Oracle: hand arithmetic; the bound 0.25 is shorter than the gap to the edge at 1.
    const edges = [_]f64{1};
    try testing.expectEqual(Clip{ .step = 0.25, .lands = false }, clip(0, 0.9, 0.25, &edges, 1e-9, .equal));
    try testing.expectEqual(Clip{ .step = 0.25, .lands = true }, clip(0.75, 0.9, 0.5, &edges, 1e-9, .equal));
}

test "a breakpoint is reached where fifteen digits do not tell it from the time, and none is left a sliver short" {
    // Oracle: hand arithmetic with a resolution of 1e-3 around an edge at 1.
    const edges = [_]f64{ 1, 2 };
    // Four spacings of numbers before the edge at 1 it is reached, and the next is 2; from 0.9995 a step goes to it.
    try testing.expectEqual(Clip{ .step = 0.5, .lands = false }, clip(1 - 4.5e-16, 0.5, 10, &edges, 1e-3, .equal));
    const rest = clip(0.9995, 0.5, 10, &edges, 1e-3, .equal);
    try testing.expect(rest.lands);
    try testing.expectApproxEqAbs(@as(f64, 5e-4), rest.step, 1e-15);
    // Between two edges 1e-3 apart a step is stretched over half of that: one of a tenth is taken, one of six is stretched.
    const near = [_]f64{ 1, 1.001 };
    try testing.expectEqual(Clip{ .step = 1e-4, .lands = false }, clip(1, 1e-4, 10, &near, 1e-3, .equal));
    try testing.expect(clip(1, 6e-4, 10, &near, 1e-3, .equal).lands);
    // A step ending 5e-4 before the edge is stretched to land on it.
    const stretched = clip(0.5, 0.4995, 10, &edges, 1e-3, .equal);
    try testing.expect(stretched.lands);
    try testing.expectEqual(@as(f64, 0.5), stretched.step);
}

test "a step stretched onto a breakpoint always moves the time, however near the two are" {
    // Oracle: rounding, by hand. A breakpoint ahead is over nine spacings of numbers away, a step is no shorter than the grid's
    // shortest, and it is stretched over ten of those at most. Where the shortest is under half a spacing, ten are under five, and
    // what is stretched is over four; where it is more, it moves the time itself. The clock rests on it: it knows a refused step by
    // a target ahead of the time (`integrate.clock.propose`).
    var random = std.Random.DefaultPrng.init(1);
    const draw = random.random();
    var stretched: u32 = 0;
    for (0..400_000) |_| {
        const now = std.math.ldexp(0.5 + 0.5 * draw.float(f64), draw.intRangeAtMost(i32, -40, 3));
        const spacing = std.math.nextAfter(f64, now, std.math.inf(f64)) - now;
        const corner = now + spacing * @as(f64, @floatFromInt(draw.intRangeAtMost(u32, 1, 40)));
        const shortest = spacing * std.math.exp(8 * draw.float(f64) - 5);
        const proposed = shortest * (1 + 4 * draw.float(f64) * draw.float(f64));
        const taken = clip(now, proposed, 1, &.{ corner, 100 }, 10 * shortest, .equal);
        if (!taken.lands or taken.step <= proposed) continue;
        stretched += 1;
        try testing.expect(now + proposed > now);
    }
    try testing.expect(stretched > 1000);
}

test "each lane gathers its sources' edges inside its run, each once, its end last, without the source it holds" {
    // Oracle: the edges listed by hand. Source 0 ramps over [1, 3] s, source 1 is a
    // pulse with corners at 2, 2.5, 4.5 and 5 s; lane 1 holds source 1 constant, lane 2
    // ends at 2.5 s, which stands before the corner half a second earlier that its merging takes for the same.
    const gpa = testing.allocator;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .voltage_sources = 2, .waveform_values = 11 });
    errdefer b.deinit();
    const x = b.node("x");
    const y = b.node("y");
    b.voltageWaveform(x, .none, .{ .step = .{ .from = 0, .to = 1, .delay = 1, .rise = 2 } });
    b.voltageWaveform(y, .none, .{ .pulse = .{ .low = 0, .high = 1, .delay = 2, .rise = 0.5, .width = 2, .fall = 0.5 } });
    var circuit = try b.finish();
    defer circuit.deinit();
    var starts: [4]u32 = undefined;
    const list = try gather(gpa, &circuit, &.{ .{ .end = 10, .merge = 1e-11 }, .{ .end = 10, .merge = 1e-11, .held = 1 }, .{ .end = 2.5, .merge = 0.6 } }, &starts);
    defer gpa.free(list);
    try testing.expectEqualSlices(f64, &.{ 1, 2, 2.5, 3, 4.5, 5, 10 }, list[starts[0]..starts[1]]);
    try testing.expectEqualSlices(f64, &.{ 1, 3, 10 }, list[starts[1]..starts[2]]);
    try testing.expectEqualSlices(f64, &.{ 1, 2.5 }, list[starts[2]..starts[3]]);
}

test "a corner of no source stands among the sources' own, merged with one as near, and none lies past the end" {
    // Oracle: by hand. The source ramps over [1, 3] s; the corner given is at 2 s, then
    // 4e-15 s before the source's at 3 s, of which the earlier stays, then past the end of the run at 10 s.
    const gpa = testing.allocator;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 1, .voltage_sources = 1, .waveform_values = 4 });
    errdefer b.deinit();
    b.voltageWaveform(b.node("x"), .none, .{ .step = .{ .from = 0, .to = 1, .delay = 1, .rise = 2 } });
    var circuit = try b.finish();
    defer circuit.deinit();
    var starts: [4]u32 = undefined;
    const list = try gather(gpa, &circuit, &.{ .{ .end = 10, .merge = 1e-11, .corner = 2 }, .{ .end = 10, .merge = 1e-11, .corner = 3 - 4e-15 }, .{ .end = 10, .merge = 1e-11, .corner = 11 } }, &starts);
    defer gpa.free(list);
    try testing.expectEqualSlices(f64, &.{ 1, 2, 3, 10 }, list[starts[0]..starts[1]]);
    try testing.expectEqualSlices(f64, &.{ 1, 3 - 4e-15, 10 }, list[starts[1]..starts[2]]);
    try testing.expectEqualSlices(f64, &.{ 1, 3, 10 }, list[starts[2]..starts[3]]);
}

test "of corners that are one number the first stays, and none stands beside the start or the end" {
    // Oracle: ngspice's `cktsetbk.c`, "very close together - take earlier point", by hand, for what fifteen digits do not tell
    // apart: a jump written as two times a rounding apart begins where it did. An edge of 1 fs beside half a second stays an
    // edge. The end stays and has none within 2 s before it.
    var jump = [_]f64{ 0.5, 0.5 + 2e-16, 0.5 + 1e-15, 0.5 + 2e-15, 1 };
    try testing.expectEqualSlices(f64, &.{ 0.5, 0.5 + 2e-15, 1 }, jump[0..merge(&jump, 1e-12, 1)]);
    var ends = [_]f64{ 1, 2, 3, 98, 99, 100, 101 };
    try testing.expectEqualSlices(f64, &.{ 1, 2, 3, 100 }, ends[0..merge(&ends, 2, 100)]);
}
