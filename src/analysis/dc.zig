//! The DC sweep: a circuit, one parameter row per lane (what it sweeps, a
//! voltage source's value or an instance field of a device, from where to
//! where in which step) and the accuracy options in; per lane the
//! operating point at every value of its sweep out, written as rows (the
//! value, then every unknown) into the session's waveforms. The plan's
//! `sweep` says how the points start. Cold (the reference path): every
//! point of every sweep of the batch is one lane of one operating-point
//! batch (`operating_point`) on the topology's one pattern, each from zero
//! on the continuation ladder, so a point's bytes equal its run as an
//! operating point alone (DECISIONS SS5). Warm (tolerance class, as
//! ngspice's `dctrcurv.c` sweeps): each sweep is cut into segments of at
//! most `segment_points` points; a segment's first point starts cold and
//! every later one from the point before it, within `itl2`, falling
//! back to zero on the ladder where that fails. Where a circuit has two
//! solutions the way there picks one, so a segment also solves the next
//! one's first point from its own last, and a segment that starts on another
//! solution than that is solved again from there (DECISIONS ST12); those that P4
//! does not start are first walked to, one from the other (ST13). The segments go to the
//! workers in contiguous blocks, each solved alone on a pool of one
//! worker, and the cut depends on the sweep alone, so a point's bytes do
//! not depend on the workers (DECISIONS PA2). The batch's spine, each stage one region: its
//! points gathered and its planes made, and each warm step's points and
//! starts (`schedule`); the operating point's stages (`evaluate`,
//! `stamp_linear`, `assemble`, `factor`, `solve`, `converge`); the rows
//! written (`output`).
//! Cites: circuit-sim-by-hand `analyses/02-dc-sweep-and-transfer-function.md`
//! sections 1 and 5 (a sweep repeats the operating point; solving all points
//! simultaneously as a batch); ngspice 44 manual 11.3.2 (`.dc srcnam
//! vstart vstop vincr`); build brief 4.5.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const family`, `pub const static`, `pub const reduces`
//! - `pub const iterations_estimate`: the planner's guess of Newton iterations per point.
//! - `pub const sweeps`: a sweep's points are ordered, so each may start from the one before.
//! - `pub const segment_points_min`, `pub const segments_max`: how a warm sweep is cut.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Field = struct`: an instance field of the circuit.
//! - `pub const Swept = union(enum)`: what a sweep moves.
//! - `pub const Params = struct`: one sweep.
//!     - `pub fn count(params: Params) u32`, `pub fn value(params: Params, index: u32) f64`
//! - `pub fn schema(circuit: *const Circuit) core.QuerySchema`
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn evaluations(params: Params, circuit: *const Circuit) u64`
//! - `pub const Context`: what one lane batch runs on (`operating_point.zig`).
//! - `pub fn run(comptime technique: techniques.Tag, gpa: Allocator, context: Context(...), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const techniques = @import("techniques");
const registry = @import("registry");
const exec = @import("exec");
const solver = @import("solver");
const operating_point = @import("operating_point");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "dc";

/// What an operating point needs, R2 and R3: A02's box for a sweep.
pub const requires: core.requirements.Set = .initMany(&.{ .analytic_jacobians, .smoothness });

/// The formulation a sweep is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Sweeps of one circuit are independent, and so are their points.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch of sweeps as.
pub const family = .operating_point;

/// It reads no charge: a session of such analyses alone is solved on the
/// pattern without the capacitors (`technique.staticUnknowns`).
pub const static = true;

/// Every matrix it factors goes through `linear.direct`, so a session of
/// such analyses is solved without the nodes that ideal sources fix.
pub const reduces = true;

/// Newton iterations the planner may expect of one point: an operating
/// point's (A01's eleven from zero with junction limiting). An estimate
/// of work, never a limit.
pub const iterations_estimate = 11;

/// A sweep's points are ordered: the planner may start each from the one
/// before it (`plan.Sweep`), which it reads from this declaration.
pub const sweeps = true;

/// The fewest points a segment of a warm sweep holds, by where its first
/// point starts. P4 starts one for about the price of a warm point, and a
/// seam costs one more (DECISIONS ST12), so segments of 8 spread a short sweep over 8 workers for an eighth; elsewhere the walk
/// to one costs four (ST13), which 64 points repay.
/// Constants of the combination and not of the machine, so the cut, and
/// with it a point's bytes, does not depend on the workers.
pub const segment_points_min: std.enums.EnumArray(operating_point.Initialiser, u32) = .init(.{ .none = 32, .continuation = 64, .wave_order = 8 });

/// The most segments one sweep is cut into.
pub const segments_max = 64;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = operating_point.SourceId;

/// Instance field `field` of instance `instance` of batch `batch`.
pub const Field = struct { batch: core.circuit.BatchId, field: u8, instance: u32 };

/// What a sweep moves.
pub const Swept = union(enum) {
    /// A voltage source's value, in volts.
    source: SourceId,
    /// An instance field of a device, in the units its model declares.
    field: Field,
};

/// One sweep: `swept` at `start`, `start + step`, ... up to `stop`, which
/// is a point when the steps land on it within a millionth of a step.
pub const Params = struct {
    swept: Swept,
    start: f64,
    stop: f64,
    step: f64,
    /// Held as an operating point's at the first point, which the others start from
    /// (`dctrcurv.c`), and at every point of a cold sweep; borrowed.
    nodesets: []const operating_point.Nodeset = &.{},

    /// The points of the sweep.
    /// Asserts a step that moves from `start` towards `stop`.
    pub fn count(params: Params) u32 {
        assert(params.step != 0);
        const steps = (params.stop - params.start) / params.step;
        assert(steps >= 0);
        assert(steps < std.math.maxInt(u32));
        return @as(u32, @intFromFloat(@floor(steps + 1e-6))) + 1;
    }

    /// The swept value at point `index`, computed from the index alone.
    /// Asserts a point of the sweep.
    pub fn value(params: Params, index: u32) f64 {
        assert(index < params.count());
        return params.start + @as(f64, @floatFromInt(index)) * params.step;
    }
};

/// What one lane batch runs on, as an operating point's.
pub const Context = operating_point.Context;

/// One segment of a warm sweep: points `first .. first + length` of the
/// batch's sweep `lane`, whose solutions start at point `offset` of the
/// batch's whole list.
const Segment = struct { lane: u32, first: u32, length: u32, offset: u32 };

/// What a sweep publishes on `circuit`: the swept value, then every unknown.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    assert(circuit.unknown_count >= 1);
    return .{ .kind = .dc, .columns = circuit.unknown_count + 1, .portless = false, .plotname = "DC transfer characteristic", .scale = "sweep" };
}

/// A sweep needs nothing run before it.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    _ = params;
    return .{};
}

/// The device evaluations one sweep is expected to cost: every instance,
/// every expected iteration, every point.
pub fn evaluations(params: Params, circuit: *const Circuit) u64 {
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    return instances * iterations_estimate * params.count();
}

/// Runs one lane batch of sweeps on `technique`: lane `l` is session row
/// `lanes.rows[l]` at its row of `table`. Writes into that row of
/// `outcome` its waveform (per point: the swept value, then every
/// unknown), whether every point converged, and the Newton iterations of
/// all its points (saturated). A point that converges on no rung keeps
/// its last iterate. Allocates its working planes from `gpa` and frees
/// them before it returns; the waveform is grown with `gpa`. Errors:
/// `OutOfMemory`. Asserts that `outcome` holds waveforms.
pub fn run(
    comptime technique: techniques.Tag,
    gpa: Allocator,
    context: Context(techniques.Module(technique)),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = techniques.Module(technique);
    const site = context.site;
    const count = lanes.count();
    const n: usize = context.system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);
    // B4's shared factor is a mode of its own over independent points.
    if (context.sweep == .warm and context.estimator != .multilevel) return runWarm(T, gpa, context, lanes, table, outcome);

    const gathered = probe.begin(site.io);
    var total: u32 = 0;
    for (0..count) |lane| total += table[lanes.parameterRow(lane)].count();
    const points = try gpa.alloc(operating_point.Point, total);
    defer gpa.free(points);
    var next: usize = 0;
    for (0..count) |lane| {
        const sweep = table[lanes.parameterRow(lane)];
        for (0..sweep.count()) |index| {
            points[next] = pointOf(sweep, @intCast(index));
            points[next].nodesets = sweep.nodesets;
            next += 1;
        }
    }
    assert(next == total);
    var batch: operating_point.Batch(T) = try .init(gpa, context, total);
    defer batch.deinit(gpa);
    try batch.prepare(gpa, context, points);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, total);

    batch.stampStepSize(context);
    try batch.solve(gpa, context);

    const published = probe.begin(site.io);
    var first: u32 = 0;
    for (lanes.rows, 0..) |row, lane| {
        const sweep = table[lanes.parameterRow(lane)];
        const waveform = &outcome.waveforms[row.index()];
        try waveform.points.ensureUnusedCapacity(gpa, (n + 1) * sweep.count());
        var converged = true;
        var iterations: u64 = 0;
        var small_pivot: ?u32 = null;
        for (0..sweep.count()) |index| {
            const point = first + index;
            waveform.points.appendAssumeCapacity(sweep.value(@intCast(index)));
            for (0..n) |unknown| waveform.points.appendAssumeCapacity(batch.x[laneIndex(unknown, point, total)]);
            converged = converged and batch.state.verdicts[point] == .converged;
            iterations += batch.ladder.records[point].total();
            small_pivot = batch.ladder.records[point].small_pivot orelse small_pivot;
            if (index == 0) outcome.continuation[row.index()].undecided = batch.ladder.records[point].undecided;
            if (batch.ladder.records[point].adrift) outcome.continuation[row.index()].adrift = true;
            if (batch.ladder.records[point].stray) |node| outcome.continuation[row.index()].stray = node;
            if (batch.state.verdicts[point] != .converged) outcome.continuation[row.index()].unbalanced = batch.ladder.records[point].unbalanced;
        }
        outcome.converged[row.index()] = converged;
        outcome.tellSolves(row, iterations, batch.numeric.totals(), small_pivot);
        first += sweep.count();
    }
    assert(first == total);
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, total) * (n + 1) * @sizeOf(f64));
}

/// The result of one sweep: the swept value as its scale, then every
/// unknown as `names` names them after its scale, one point per value.
/// Copies `points` into `arena`. Asserts
/// every point, or none for a row that did not run.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    const stride = @as(usize, circuit.unknown_count) + 1;
    assert(names.len == stride);
    assert(points.len == 0 or points.len == stride * params.count());
    const varnames = try arena.dupe([]const u8, names);
    varnames[0] = "sweep";
    return .{ .plotname = "DC transfer characteristic", .varnames = varnames, .is_complex = false, .npoints = points.len / stride, .data = try arena.dupe(f64, points) };
}

// ---- private ----

/// What every segment of a warm sweep reads and writes; each segment
/// writes only its own points' entries and its own slot of `iterations`
/// and `failed`.
fn Warm(comptime T: type) type {
    return struct {
        gpa: Allocator,
        context: Context(T),
        table: []const Params,
        lanes: registry.analysis.Lanes,
        segments: []const Segment,
        solutions: []f64,
        settled: []bool,
        /// Per segment, its sweep's next point solved from its last, and
        /// whether that solve converged; false past a sweep's end.
        seams: []f64,
        joined: []bool,
        iterations: []u64,
        /// The record of the segment's last point, or of its first that failed.
        records: []operating_point.Record,
        failed: []bool,
    };
}

/// How many segments a warm sweep of `points` points, each starting as
/// `initialiser` says, is cut into.
fn segmentsOf(points: u32, initialiser: operating_point.Initialiser) u32 {
    assert(points >= 1);
    return @divCeil(points, @max(segment_points_min.get(initialiser), @divCeil(points, segments_max)));
}

/// The warm sweep (`run` under `sweep = warm`): every sweep cut into
/// balanced segments (`segmentsOf`), P4's graph built once for all of them
/// when the plan starts with it; the segments go
/// to the workers in contiguous blocks, each solved alone on a pool of one
/// worker (`solveSegment`), so a point's bytes depend on its segment alone.
/// Writes what `run` writes.
fn runWarm(
    comptime T: type,
    gpa: Allocator,
    context: Context(T),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const site = context.site;
    const count = lanes.count();
    const n: usize = context.system.unknown_count;

    const gathered = probe.begin(site.io);
    var segment_count: u32 = 0;
    var total: u32 = 0;
    for (0..count) |lane| {
        const points = table[lanes.parameterRow(lane)].count();
        segment_count += segmentsOf(points, context.initialiser);
        total += points;
    }
    const segments = try gpa.alloc(Segment, segment_count);
    defer gpa.free(segments);
    var at: u32 = 0;
    var offset: u32 = 0;
    for (0..count) |lane| {
        // Balanced: the segments of one sweep differ by at most one point.
        const points = table[lanes.parameterRow(lane)].count();
        const pieces = segmentsOf(points, context.initialiser);
        var first: u32 = 0;
        for (0..pieces) |piece| {
            const length = points / pieces + @intFromBool(piece < points % pieces);
            segments[at] = .{ .lane = @intCast(lane), .first = first, .length = length, .offset = offset + first };
            first += length;
            at += 1;
        }
        assert(first == points);
        offset += points;
    }
    assert(at == segment_count);
    assert(offset == total);
    const solutions = try gpa.alloc(f64, @as(usize, total) * n);
    defer gpa.free(solutions);
    const settled = try gpa.alloc(bool, total);
    defer gpa.free(settled);
    @memset(settled, false);
    const seams = try gpa.alloc(f64, @as(usize, segment_count) * n);
    defer gpa.free(seams);
    const joined = try gpa.alloc(bool, segment_count);
    defer gpa.free(joined);
    @memset(joined, false);
    const iterations = try gpa.alloc(u64, segment_count);
    defer gpa.free(iterations);
    @memset(iterations, 0);
    const records = try gpa.alloc(operating_point.Record, segment_count);
    defer gpa.free(records);
    const failed = try gpa.alloc(bool, segment_count);
    defer gpa.free(failed);
    @memset(failed, false);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, segment_count);

    var shared_context = context;
    var graph = if (context.initialiser == .wave_order) try graphOf(T, gpa, context) else null;
    defer if (graph) |*built| built.deinit(gpa);
    if (graph) |*built| shared_context.graph = built else shared_context.initialiser = .continuation;
    const warm: Warm(T) = .{ .gpa = gpa, .context = shared_context, .table = table, .lanes = lanes, .segments = segments, .solutions = solutions, .settled = settled, .seams = seams, .joined = joined, .iterations = iterations, .records = records, .failed = failed };
    if (graph == null) try walk(T, &warm);
    context.pool.run(segment_count, &warm, struct {
        fn segment(shared: *const Warm(T), index: u32, worker: u32) void {
            solveSegment(T, shared, index, worker, null) catch {
                shared.failed[index] = true;
            };
        }
    }.segment);
    if (std.mem.findScalar(bool, failed, true) != null) return error.OutOfMemory;
    // In the sweep's order: a segment solved again may end on another solution too.
    for (1..segment_count) |index| {
        if (segments[index - 1].lane != segments[index].lane) continue;
        // The way there has no point here: the sweep ends as one that failed, by the row its last solve names.
        if (!joined[index - 1]) {
            settled[segments[index].offset] = false;
            continue;
        }
        const reached = seams[(index - 1) * n ..][0..n];
        const point: usize = segments[index].offset;
        if (settled[point] and oneSolution(context.system.voltage, context.accuracy, reached, solutions[point * n ..][0..n])) continue;
        records[index] = records[index - 1]; // of the solve that found `reached`
        solveSegment(T, &warm, @intCast(index), context.site.worker, reached) catch return error.OutOfMemory;
    }

    const published = probe.begin(site.io);
    var first: usize = 0;
    var segment_at: usize = 0;
    for (lanes.rows, 0..) |row, lane| {
        const sweep = table[lanes.parameterRow(lane)];
        const waveform = &outcome.waveforms[row.index()];
        try waveform.points.ensureUnusedCapacity(gpa, (n + 1) * sweep.count());
        for (0..sweep.count()) |index| {
            waveform.points.appendAssumeCapacity(sweep.value(@intCast(index)));
            waveform.points.appendSliceAssumeCapacity(solutions[(first + index) * n ..][0..n]);
        }
        var sum: u64 = 0;
        var small_pivot: ?u32 = null;
        while (segment_at < segment_count and segments[segment_at].lane == lane) : (segment_at += 1) {
            sum += iterations[segment_at];
            const last = records[segment_at];
            if (segments[segment_at].first == 0) outcome.continuation[row.index()].undecided = last.undecided;
            small_pivot = last.small_pivot orelse small_pivot;
            if (last.adrift) outcome.continuation[row.index()].adrift = true;
            if (last.stray) |node| outcome.continuation[row.index()].stray = node;
            if (last.converged_on == null) outcome.continuation[row.index()].unbalanced = last.unbalanced;
        }
        outcome.converged[row.index()] = std.mem.allEqual(bool, settled[first..][0..sweep.count()], true);
        outcome.tellSolves(row, sum, .{}, small_pivot);
        first += sweep.count();
    }
    assert(first == total);
    assert(segment_at == segment_count);
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, total) * (n + 1) * @sizeOf(f64));
}

/// Whether `a` and `b`, two converged solves of one point, are one solution:
/// Newton's acceptance test at twice its tolerance, a share for each solve
/// (ESpice's `dc/segments.zig`, `agree`).
fn oneSolution(voltage: []const bool, accuracy: core.Accuracy, a: []const f64, b: []const f64) bool {
    for (voltage, a, b) |is_voltage, one, other| {
        const floor = if (is_voltage) accuracy.vntol else accuracy.abstol;
        if (!solver.nonlinear.newton.rowWithin(core.lanes.Lanes(f64, 1), one, other, 2 * floor, 2 * accuracy.reltol)) return false;
    }
    return true;
}

/// Every segment's first point on the whole pool, in order: a sweep's own
/// cold on the ladder, each later one from the one before.
fn walk(comptime T: type, shared: *const Warm(T)) Allocator.Error!void {
    var memory: std.heap.ArenaAllocator = .init(shared.gpa);
    defer memory.deinit();
    const gpa = memory.allocator();
    var batch: operating_point.Batch(T) = undefined;
    for (shared.segments, 0..) |segment, index| {
        const point = pointOf(shared.table[shared.lanes.parameterRow(segment.lane)], segment.first);
        if (segment.first == 0) {
            _ = memory.reset(.retain_capacity);
            batch = try .init(gpa, shared.context, 1);
            try batch.prepare(gpa, shared.context, &.{point});
            batch.stampStepSize(shared.context);
            try batch.solve(gpa, shared.context);
        } else try batch.solveNext(gpa, shared.context, point, try gpa.dupe(f64, batch.x));
        shared.iterations[index] = record(&batch, segment.offset, shared.solutions, shared.settled, batch.x.len - 1);
        shared.records[index] = batch.ladder.records[0];
    }
}

/// Segment `index` of `shared`, solved alone on a pool of one worker whose
/// regions are charged to `worker`: its first point `reached`, the sweep's
/// own solution there, or as `walk` left it, or cold on the operating
/// point's path (the ladder, or P4 when the plan names it); then each later point from the one
/// before, and the next segment's first. Errors:
/// `OutOfMemory`, `SystemResources` from a pool that cannot start.
fn solveSegment(comptime T: type, shared: *const Warm(T), index: u32, worker: u32, reached: ?[]const f64) !void {
    const segment = shared.segments[index];
    const sweep = shared.table[shared.lanes.parameterRow(segment.lane)];
    const gpa = shared.gpa;
    const n: usize = shared.context.system.unknown_count;
    var solo: exec.Pool = try .init(gpa, shared.context.site.io, 1);
    defer solo.deinit(gpa);
    var context = shared.context;
    context.pool = &solo;
    context.site.worker = worker;
    const site = context.site;

    const gathered = probe.begin(site.io);
    var batch: operating_point.Batch(T) = try .init(gpa, context, 1);
    defer batch.deinit(gpa);
    const last = try gpa.alloc(f64, n + 1);
    defer gpa.free(last);
    const start = reached orelse if (shared.settled[segment.offset]) shared.solutions[segment.offset * n ..][0..n] else null;
    var first = pointOf(sweep, segment.first);
    if (start != null) first.nodesets = &.{};
    try batch.prepare(gpa, context, &.{first});
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, 1);

    batch.stampStepSize(context);
    if (start) |solution| {
        @memcpy(batch.x[0..n], solution);
        batch.ladder.settle(0, 0);
        batch.state.verdicts[0] = .converged;
    } else try batch.solve(gpa, context);
    var total = record(&batch, segment.offset, shared.solutions, shared.settled, n);
    var kept = if (start == null) batch.ladder.records[0] else shared.records[index];
    const undecided = kept.undecided;
    for (1..segment.length) |step| {
        @memcpy(last, batch.x);
        try batch.solveNext(gpa, context, pointOf(sweep, segment.first + @as(u32, @intCast(step))), last);
        total += record(&batch, segment.offset + step, shared.solutions, shared.settled, n);
        if (kept.converged_on != null) kept = batch.ladder.records[0];
    }
    if (index + 1 < shared.segments.len and shared.segments[index + 1].lane == segment.lane) {
        @memcpy(last, batch.x);
        try batch.solveNext(gpa, context, pointOf(sweep, segment.first + segment.length), last);
        total += batch.ladder.records[0].total();
        @memcpy(shared.seams[@as(usize, index) * n ..][0..n], batch.x[0..n]);
        shared.joined[index] = batch.state.verdicts[0] == .converged;
        if (kept.converged_on != null) kept = batch.ladder.records[0];
    }
    shared.iterations[index] += total;
    kept.undecided = undecided; // its first point's
    shared.records[index] = kept;
}

/// P4's graph of the circuit, through a batch of its own; null where P4
/// has nothing to offer. The caller must `deinit` it with `gpa`.
fn graphOf(comptime T: type, gpa: Allocator, context: Context(T)) Allocator.Error!?operating_point.Graph {
    var batch: operating_point.Batch(T) = try .init(gpa, context, 1);
    defer batch.deinit(gpa);
    try batch.prepare(gpa, context, &.{.{}});
    batch.stampStepSize(context);
    return batch.waveGraph(gpa, context);
}

/// Point `index` of `sweep` as an operating point.
fn pointOf(sweep: Params, index: u32) operating_point.Point {
    const at = sweep.value(index);
    var point: operating_point.Point = switch (sweep.swept) {
        .source => |source| .{ .source = source, .volts = at },
        .field => |field| .{ .field = .{ .batch = field.batch, .field = field.field, .instance = field.instance, .value = at } },
    };
    if (index == 0) point.nodesets = sweep.nodesets;
    return point;
}

/// Copies the one lane of `batch` out as point `point`: its unknowns and
/// whether it converged. Returns the iterations it took.
fn record(batch: anytype, point: usize, solutions: []f64, settled: []bool, n: usize) u64 {
    assert(batch.lane_count == 1);
    assert(point < settled.len);
    @memcpy(solutions[point * n ..][0..n], batch.x[0..n]);
    settled[point] = batch.state.verdicts[0] == .converged;
    return batch.ladder.records[0].total();
}
