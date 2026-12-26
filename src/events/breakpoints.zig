//! Events known in advance: a source's edges, a digital block's next
//! breakpoint. A circuit's sources and each lane's run in, each lane's
//! breakpoints out (`gather`); then the current time, a proposed step, the
//! partition's step bound and the breakpoints in, the step that lands on
//! the next breakpoint out (`clip`). A step that would pass a breakpoint is
//! clipped to end on it, so finding one costs no rejection, and the last two
//! before one are equal.
//! Cites: build brief 4.7 ("an event known in advance is landed by clipping
//! the step"); ngspice `dctran.c` (a step that would pass a breakpoint is
//! cut to land on it, and a breakpoint closer than `delmin` counts as
//! reached) through the `spice-engine` skill's NUMERICS.md, "Breakpoints".
//!
//! Contents:
//! - `pub const Run = struct`: what `gather` reads of one lane.
//! - `pub fn gather(gpa: Allocator, circuit: *const Circuit, runs: []const Run, starts: []u32) Allocator.Error![]f64`
//! - `pub const Clip = struct`: the step to take and whether it ends on a breakpoint.
//! - `pub const LastTwo = enum`: whether the last two steps before a breakpoint are made equal.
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
    /// Breakpoints closer than this are one (ngspice's `CKTminBreak`).
    merge: f64,
    /// The source the lane holds constant, whose edges it does not have,
    /// as its row of the source table; `maxInt` for none.
    held: u32 = std.math.maxInt(u32),
    /// A breakpoint of the run and of no source; past the end for none.
    corner: f64 = std.math.inf(f64),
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
/// (`waveform.breakpoints`; none for the source it holds) and its own corner,
/// ascending, of those within its `merge` the first, then its end. Lane `l`'s are at
/// `[starts[l] .. starts[l + 1]]`. Errors: `OutOfMemory`, with nothing
/// allocated. Asserts one start per lane plus one.
pub fn gather(gpa: Allocator, circuit: *const Circuit, runs: []const Run, starts: []u32) Allocator.Error![]f64 {
    assert(starts.len == runs.len + 1);
    const sources = circuit.voltage_sources;
    var total: usize = 0;
    for (runs) |run| {
        for (0..sources.volts.len) |source| {
            if (source == run.held) continue;
            total += waveform.breakpoints(sources.shapes[source], sources.parameters[sources.parameter_starts[source]..], run.end, null);
        }
        total += 2;
    }
    const list = try gpa.alloc(f64, total);
    var next: u32 = 0;
    for (runs, 0..) |run, lane| {
        starts[lane] = next;
        for (0..sources.volts.len) |source| {
            if (source == run.held) continue;
            next += waveform.breakpoints(sources.shapes[source], sources.parameters[sources.parameter_starts[source]..], run.end, list[next..]);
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

/// Clips `proposed` to the partition's `step_max`, then to end on the first
/// breakpoint after `now`. A step that ends before it, but leaves less than
/// nine tenths of itself, takes half of the gap if the last two are to be
/// `equal`: two steps end on the breakpoint, not a whole one and a sliver
/// (ngspice since release 46; DECISIONS SC13). A breakpoint within `resolution` of `now` counts
/// as reached, and a step that ends within `resolution` before one is
/// stretched to land on it, so no step shorter than `resolution` is left
/// over. Asserts a positive step and bound, a non-negative resolution, and
/// `breakpoints` ascending around the one found.
pub fn clip(now: f64, proposed: f64, step_max: f64, breakpoints: []const f64, resolution: f64, last_two: LastTwo) Clip {
    assert(proposed > 0);
    assert(step_max > 0);
    assert(resolution >= 0);
    const bounded = @min(proposed, step_max);
    const next = std.sort.partitionPoint(f64, breakpoints, now + resolution, reachedBy);
    if (next == breakpoints.len) return .{ .step = bounded, .lands = false };
    if (next > 0) assert(breakpoints[next - 1] <= breakpoints[next]);
    const gap = breakpoints[next] - now;
    assert(gap > resolution);
    if (bounded < gap - resolution) return .{ .step = if (last_two == .equal and now + 1.9 * bounded > breakpoints[next]) gap / 2 else bounded, .lands = false };
    return .{ .step = gap, .lands = true };
}

// ---- private ----

/// Makes one of the ascending breakpoints no further than `within` apart: the first, as ngspice does (`cktsetbk.c`), so that
/// an edge shorter than that begins where it did and is over after the next step. The start of the run, time 0, and its
/// `end`, which is among them and stays last, stand before any. Returns how many remain.
fn merge(list: []f64, within: f64, end: f64) u32 {
    var kept: u32 = 0;
    var last: f64 = 0;
    for (list) |time| {
        if (time - last <= within or end - time <= within) continue;
        list[kept] = time;
        last = time;
        kept += 1;
    }
    assert(kept < list.len);
    list[kept] = end;
    return kept + 1;
}

/// Whether `breakpoint` is at or before `time`, so already reached.
fn reachedBy(time: f64, breakpoint: f64) bool {
    return breakpoint <= time;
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

test "a breakpoint within the resolution counts as reached, and none is left a sliver short" {
    // Oracle: hand arithmetic with a resolution of 1e-3 around an edge at 1.
    const edges = [_]f64{ 1, 2 };
    // At 0.9995 the edge at 1 is reached; the next is 2.
    try testing.expectEqual(Clip{ .step = 0.5, .lands = false }, clip(0.9995, 0.5, 10, &edges, 1e-3, .equal));
    // A step ending 5e-4 before the edge is stretched to land on it.
    const stretched = clip(0.5, 0.4995, 10, &edges, 1e-3, .equal);
    try testing.expect(stretched.lands);
    try testing.expectEqual(@as(f64, 0.5), stretched.step);
}

test "a step stretched onto a breakpoint always moves the time, however near the two are" {
    // Oracle: rounding, by hand. A breakpoint is ahead only past `now + resolution` as the machine rounds it, so the gap is over the
    // resolution by more than half a spacing of numbers, and so is a step stretched for lying within the resolution of it. The
    // clock rests on it: it knows a refused step by a target ahead of the time (`integrate.clock.propose`).
    var random = std.Random.DefaultPrng.init(1);
    const draw = random.random();
    var stretched: u32 = 0;
    for (0..200_000) |_| {
        const now = std.math.ldexp(0.5 + 0.5 * draw.float(f64), draw.intRangeAtMost(i32, -40, 3));
        const spacing = std.math.nextAfter(f64, now, std.math.inf(f64)) - now;
        var corner = now;
        for (0..draw.intRangeAtMost(u32, 1, 12)) |_| corner = std.math.nextAfter(f64, corner, std.math.inf(f64));
        const proposed = spacing * 14 * draw.float(f64) + 1e-3 * spacing;
        const taken = clip(now, proposed, 1, &.{ corner, 100 }, spacing * 14 * draw.float(f64), .equal);
        if (!taken.lands or taken.step <= proposed) continue;
        stretched += 1;
        try testing.expect(now + proposed > now);
    }
    try testing.expect(stretched > 1000);
}

test "each lane gathers its sources' edges inside its run, merged, its end last, without the source it holds" {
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
    // 1e-12 s before the source's at 3 s, of which the earlier stays, then past the end of the run at 10 s.
    const gpa = testing.allocator;
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 1, .voltage_sources = 1, .waveform_values = 4 });
    errdefer b.deinit();
    b.voltageWaveform(b.node("x"), .none, .{ .step = .{ .from = 0, .to = 1, .delay = 1, .rise = 2 } });
    var circuit = try b.finish();
    defer circuit.deinit();
    var starts: [4]u32 = undefined;
    const list = try gather(gpa, &circuit, &.{ .{ .end = 10, .merge = 1e-11, .corner = 2 }, .{ .end = 10, .merge = 1e-11, .corner = 3 - 1e-12 }, .{ .end = 10, .merge = 1e-11, .corner = 11 } }, &starts);
    defer gpa.free(list);
    try testing.expectEqualSlices(f64, &.{ 1, 2, 3, 10 }, list[starts[0]..starts[1]]);
    try testing.expectEqualSlices(f64, &.{ 1, 3 - 1e-12, 10 }, list[starts[1]..starts[2]]);
    try testing.expectEqualSlices(f64, &.{ 1, 3, 10 }, list[starts[2]..starts[3]]);
}

test "of corners too close to tell apart the first stays, and none stands beside the start or the end" {
    // Oracle: ngspice's `cktsetbk.c`, "very close together - take earlier point", by hand. An edge of 1 ps in a run
    // whose corners are one within 2 ps begins where it did; nine corners 1 ps apart are three, each over 2 ps behind the
    // one kept, not the last alone; the start is a corner reached, and the end stays whatever stands before it.
    var edge = [_]f64{ 0.5, 0.5 + 1e-12, 1 };
    try testing.expectEqualSlices(f64, &.{ 0.5, 1 }, edge[0..merge(&edge, 2e-12, 1)]);
    var row = [_]f64{ 10, 11, 12, 13, 14, 15, 16, 17, 18, 100 };
    try testing.expectEqualSlices(f64, &.{ 10, 13, 16, 100 }, row[0..merge(&row, 2, 100)]);
    var ends = [_]f64{ 1, 2, 3, 98, 99, 100, 101 };
    try testing.expectEqualSlices(f64, &.{ 3, 100 }, ends[0..merge(&ends, 2, 100)]);
}
