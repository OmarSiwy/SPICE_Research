//! Suite: the scheduler. Request tables in; the waves, the lane batches,
//! the symbolic steps, the printed schedule and the outcomes of a run out,
//! checked against hand-worked sessions, against a serial evaluation that
//! uses neither the schedule nor the pool, and against the same session with
//! its rows reordered.
//! Cites: build brief 4.8 and 4.10 ("Thread nondeterminism", "Dependence on
//! names, order or scale"); ESpice `15-design-sweeps.md` section 7 (the six
//! rules that keep lanes independent).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const sched = @import("sched");
const QueryId = core.QueryId;

/// The analyses of every session here, by tag. `op` forms no lane batch.
const names = [_][]const u8{ "ac", "op", "tran", "noise" };
const forms_lane_batches = [_]bool{ true, false, true, true };
const ac = 0;
const op = 1;
const tran = 2;
/// The generated sessions use patterns 0, 1 and 2.
const pattern_count = 3;

/// One row of a generated session: what it asks for and what it needs first
/// (indices into the same list, each lower than the row's own).
const Planned = struct {
    row: sched.Row,
    needs: [2]?u32 = .{ null, null },
};

/// What a run leaves behind, indexed by position in `Planned` order.
const Result = struct {
    values: []u64,
    outcomes: []sched.Status,
    /// Workers that ran at least one lane.
    busy_workers: u32 = 1,
    /// Batches that were given the whole pool, and batches in all.
    pooled_batches: u32 = 0,
    batches: u32 = 0,
    /// Every pattern a row uses had its symbolic step run exactly once.
    symbolic_once: bool = true,

    fn deinit(result: Result, gpa: Allocator) void {
        gpa.free(result.values);
        gpa.free(result.outcomes);
    }
};

/// The two functions of a run over the generated sessions. A symbolic step
/// publishes its pattern's factor; a batch writes one value per lane from
/// that factor and its prerequisites' values. Given the whole pool, a batch
/// spreads its lanes over it, one chunk per lane.
const Evaluator = struct {
    schedule: *const sched.Schedule,
    queries: []const core.Query,
    patterns: []const sched.PatternId,
    /// One value per row id; a batch writes only its own rows.
    values: []u64,
    /// Lanes run, per worker: proves the run used more than one worker.
    lanes_by_worker: []u32,
    /// Batches given the whole pool. Only the calling thread runs those.
    pooled_batches: u32 = 0,
    /// What each pattern's symbolic step published, by pattern index; 0 until it runs.
    factors: [pattern_count]u64 = @splat(0),
    /// How often each pattern's symbolic step ran.
    symbolic_runs: [pattern_count]u32 = @splat(0),

    fn runSymbolic(evaluator: *Evaluator, pattern: sched.PatternId, worker: u32, whole_pool: ?*exec.Pool) void {
        _ = worker;
        _ = whole_pool;
        evaluator.symbolic_runs[pattern.index()] += 1;
        evaluator.factors[pattern.index()] = factorOf(pattern);
    }

    fn runBatch(evaluator: *Evaluator, batch: sched.Batch, lane_outcomes: []sched.Status, worker: u32, whole_pool: ?*exec.Pool) void {
        const lanes: Lanes = .{ .evaluator = evaluator, .batch = batch, .outcomes = lane_outcomes };
        if (whole_pool) |pool| {
            evaluator.pooled_batches += 1;
            pool.run(@intCast(batch.lanes.len), &lanes, Lanes.runLane);
        } else for (0..batch.lanes.len) |position| lanes.runLane(@intCast(position), worker);
    }
};

/// The lanes of one batch, as the context of a pool run.
const Lanes = struct {
    evaluator: *Evaluator,
    batch: sched.Batch,
    outcomes: []sched.Status,

    fn runLane(lanes: *const Lanes, position: u32, worker: u32) void {
        const evaluator = lanes.evaluator;
        evaluator.lanes_by_worker[worker] += 1;
        const lane = lanes.batch.lanes[position];
        const outcome = &lanes.outcomes[position];
        if (outcome.* == .cancelled) return;
        var needed_sum: u64 = 0;
        for (evaluator.schedule.prerequisitesOf(lane)) |needed| needed_sum +%= evaluator.values[needed.index()];
        const row: sched.Row = .{ .query = evaluator.queries[lane.index()], .pattern = evaluator.patterns[lane.index()] };
        const factor = if (row.pattern == .none) 0 else evaluator.factors[row.pattern.index()];
        evaluator.values[lane.index()] = valueOf(row, needed_sum, factor);
        outcome.* = if (fails(row)) .failed else .complete;
    }
};

/// Where the schedule put each planned row.
const Shape = struct { wave: u32, population: u32 };

// ---- private ----

/// The value a row publishes: a function of what it asked for, of its
/// prerequisites' values and of its pattern's factor, never of its id or of
/// its batch.
fn valueOf(row: sched.Row, needed_sum: u64, factor: u64) u64 {
    const seed = (@as(u64, row.query.analysis) << 48) ^ (@as(u64, row.query.params) << 16) ^ @backingInt(row.pattern);
    return (seed +% needed_sum +% factor) *% 0x9E37_79B9_7F4A_7C15 +% 1;
}

/// The factor a pattern's symbolic step publishes; 0 for a row with no pattern.
fn factorOf(pattern: sched.PatternId) u64 {
    if (pattern == .none) return 0;
    return (@as(u64, pattern.index()) + 1) *% 0xC2B2_AE3D_27D4_EB4F;
}

/// Whether a row fails when it runs: about one row in eleven.
fn fails(row: sched.Row) bool {
    return row.query.params % 11 == 7;
}

/// A session of `count` rows over three patterns and four analyses, with up
/// to two prerequisites per row drawn from the rows before it.
fn generate(gpa: Allocator, count: u32) ![]Planned {
    const planned = try gpa.alloc(Planned, count);
    var state: u32 = 0x1234_5678;
    for (planned, 0..) |*slot, index| {
        state = state *% 1_664_525 +% 1_013_904_223;
        const draw = state >> 8;
        slot.* = .{ .row = .{
            .query = .{ .analysis = @intCast(draw % names.len), .params = @intCast(index) },
            .pattern = if (draw % 7 == 0) .none else .from((draw >> 4) % pattern_count),
            .work = 1 + draw % 100,
        } };
        if (index == 0) continue;
        if (draw % 5 < 3) slot.needs[0] = (draw >> 9) % @as(u32, @intCast(index));
        if (draw % 5 == 0) slot.needs[1] = (draw >> 13) % @as(u32, @intCast(index));
    }
    return planned;
}

/// Requests `planned` in the order `order` gives (`order[k]` is the planned
/// row requested k-th) and returns the id each planned row got.
fn requestAll(requests: *sched.Requests, planned: []const Planned, order: []const u32, ids: []QueryId) void {
    for (order) |index| ids[index] = requests.request(planned[index].row);
    for (order) |index| for (planned[index].needs) |needed| {
        if (needed) |prerequisite| requests.depend(ids[prerequisite], ids[index]);
    };
}

/// Builds and runs `planned`, requested in `order`, on `worker_count`
/// workers. The result is indexed by planned row, whatever id it got.
fn runSession(gpa: Allocator, planned: []const Planned, order: []const u32, worker_count: u32) !Result {
    const count: u32 = @intCast(planned.len);
    var requests: sched.Requests = try .init(gpa, .{ .queries_max = count, .edges_max = 2 * count });
    defer requests.deinit(gpa);
    const ids = try gpa.alloc(QueryId, count);
    defer gpa.free(ids);
    requestAll(&requests, planned, order, ids);

    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches, .lanes_max = 6 });
    defer schedule.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
    defer pool.deinit(gpa);

    const by_id_values = try gpa.alloc(u64, count);
    defer gpa.free(by_id_values);
    @memset(by_id_values, 0);
    const by_lane_outcomes = try gpa.alloc(sched.Status, count);
    defer gpa.free(by_lane_outcomes);
    const lanes_by_worker = try gpa.alloc(u32, worker_count);
    defer gpa.free(lanes_by_worker);
    @memset(lanes_by_worker, 0);

    var evaluator: Evaluator = .{
        .schedule = &schedule,
        .queries = requests.rows.column(.query),
        .patterns = requests.rows.column(.pattern),
        .values = by_id_values,
        .lanes_by_worker = lanes_by_worker,
    };
    sched.run(&schedule, &pool, by_lane_outcomes, &evaluator, Evaluator.runSymbolic, Evaluator.runBatch);
    var symbolic_once = true;
    for (0..pattern_count) |pattern| {
        const used = std.mem.findScalar(sched.PatternId, evaluator.patterns, .from(pattern)) != null;
        symbolic_once = symbolic_once and evaluator.symbolic_runs[pattern] == @intFromBool(used);
    }
    var busy_workers: u32 = 0;
    for (lanes_by_worker) |seen| busy_workers += @intFromBool(seen > 0);

    const values = try gpa.alloc(u64, count);
    errdefer gpa.free(values);
    const outcomes = try gpa.alloc(sched.Status, count);
    for (ids, values, outcomes) |id, *value, *outcome| {
        value.* = by_id_values[id.index()];
        outcome.* = by_lane_outcomes[schedule.laneOf(id)];
    }
    return .{
        .values = values,
        .outcomes = outcomes,
        .busy_workers = busy_workers,
        .pooled_batches = evaluator.pooled_batches,
        .batches = schedule.batchCount(),
        .symbolic_once = symbolic_once,
    };
}

/// The oracle of a run: every row evaluated serially in planned order, with
/// no schedule and no pool. A row runs only when all it needs completed.
fn evaluateSerially(gpa: Allocator, planned: []const Planned) !Result {
    const values = try gpa.alloc(u64, planned.len);
    errdefer gpa.free(values);
    const outcomes = try gpa.alloc(sched.Status, planned.len);
    for (planned, values, outcomes) |slot, *value, *outcome| {
        var needed_sum: u64 = 0;
        var runnable = true;
        for (slot.needs) |needed| if (needed) |prerequisite| {
            needed_sum +%= values[prerequisite];
            runnable = runnable and outcomes[prerequisite] == .complete;
        };
        value.* = if (runnable) valueOf(slot.row, needed_sum, factorOf(slot.row.pattern)) else 0;
        outcome.* = if (!runnable) .cancelled else if (fails(slot.row)) .failed else .complete;
    }
    return .{ .values = values, .outcomes = outcomes };
}

/// The session of the hand-worked tests: two circuits, an operating point on
/// each, small-signal sweeps that need it and transients that do not.
fn handSession(gpa: Allocator) !sched.Requests {
    var requests: sched.Requests = try .init(gpa, .{ .queries_max = 8, .edges_max = 8 });
    const first: sched.PatternId = .from(0);
    const second: sched.PatternId = .from(1);
    const op_first = requests.request(.{ .query = .{ .analysis = op, .params = 0 }, .pattern = first, .work = 30 });
    const ac_a = requests.request(.{ .query = .{ .analysis = ac, .params = 0 }, .pattern = first, .work = 10 });
    const ac_b = requests.request(.{ .query = .{ .analysis = ac, .params = 1 }, .pattern = first, .work = 10 });
    _ = requests.request(.{ .query = .{ .analysis = tran, .params = 0 }, .pattern = first, .work = 400 });
    _ = requests.request(.{ .query = .{ .analysis = tran, .params = 1 }, .pattern = first, .work = 400 });
    const op_second = requests.request(.{ .query = .{ .analysis = op, .params = 0 }, .pattern = second, .work = 30 });
    const ac_c = requests.request(.{ .query = .{ .analysis = ac, .params = 0 }, .pattern = second, .work = 10 });
    const tran_c = requests.request(.{ .query = .{ .analysis = tran, .params = 2 }, .pattern = second, .work = 500 });
    requests.depend(op_first, ac_a);
    // The second sweep asks for the operating point again and gets the same row.
    requests.depend(requests.request(.{ .query = .{ .analysis = op, .params = 0 }, .pattern = first, .work = 30 }), ac_b);
    requests.depend(op_second, ac_c);
    requests.depend(op_second, tran_c);
    return requests;
}

fn expectLanes(expected: []const u32, batch: sched.Batch) !void {
    try testing.expectEqual(expected.len, batch.lanes.len);
    for (expected, batch.lanes) |row, lane| try testing.expectEqual(row, lane.index());
}

fn buildAndFree(gpa: Allocator) !void {
    var requests = try handSession(gpa);
    defer requests.deinit(gpa);
    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches });
    defer schedule.deinit();
}

/// The wave and the family population of every planned row when the session
/// is requested in `order`.
fn shapeOf(gpa: Allocator, planned: []const Planned, order: []const u32) ![]Shape {
    const count: u32 = @intCast(planned.len);
    var requests: sched.Requests = try .init(gpa, .{ .queries_max = count, .edges_max = 2 * count });
    defer requests.deinit(gpa);
    const ids = try gpa.alloc(QueryId, count);
    defer gpa.free(ids);
    requestAll(&requests, planned, order, ids);
    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches });
    defer schedule.deinit();

    const by_id = try gpa.alloc(Shape, count);
    defer gpa.free(by_id);
    for (0..schedule.waveCount()) |wave_index| {
        const block = schedule.wave(@intCast(wave_index));
        for (block.first..block.end) |batch_index| {
            const batch = schedule.batch(.from(batch_index));
            for (batch.lanes) |lane| by_id[lane.index()] = .{ .wave = @intCast(wave_index), .population = batch.population };
        }
    }
    const shape = try gpa.alloc(Shape, count);
    for (ids, shape) |id, *slot| slot.* = by_id[id.index()];
    return shape;
}

test "a shared operating point is one row and runs one wave before its dependents" {
    // Oracle: the session worked by hand. Eight distinct rows from nine requests; rows
    // 0, 3, 4 and 5 need nothing (wave 0); rows 1, 2, 6 and 7 each need an operating point.
    const gpa = testing.allocator;
    var requests = try handSession(gpa);
    defer requests.deinit(gpa);
    try testing.expectEqual(@as(u32, 8), requests.queryCount());

    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches });
    defer schedule.deinit();
    try testing.expectEqual(@as(u32, 2), schedule.waveCount());
    try testing.expectEqual(@as(u32, 6), schedule.batchCount());
    try testing.expectEqual(exec.Block{ .first = 0, .end = 3 }, schedule.wave(0));
    try testing.expectEqual(exec.Block{ .first = 3, .end = 6 }, schedule.wave(1));
    try testing.expectEqualSlices(QueryId, &.{.from(0)}, schedule.prerequisitesOf(.from(1)));
    try testing.expectEqualSlices(QueryId, &.{.from(0)}, schedule.prerequisitesOf(.from(2)));
    try testing.expectEqualSlices(QueryId, &.{.from(5)}, schedule.prerequisitesOf(.from(7)));
    try testing.expectEqualSlices(QueryId, &.{}, schedule.prerequisitesOf(.from(3)));
}

test "ready rows of one lane family on one pattern become one lane batch" {
    // Oracle: the same session by hand. Wave 0: the operating points alone (`op` forms no
    // batch) and the two transients of pattern 0 together. Wave 1: the two sweeps of
    // pattern 0 together; the sweep and the transient of pattern 1 each alone.
    const gpa = testing.allocator;
    var requests = try handSession(gpa);
    defer requests.deinit(gpa);
    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches });
    defer schedule.deinit();

    const expected = [_]struct { analysis: u16, pattern: u32, work: u64, population: u32, lanes: []const u32 }{
        .{ .analysis = op, .pattern = 0, .work = 30, .population = 1, .lanes = &.{0} },
        .{ .analysis = tran, .pattern = 0, .work = 800, .population = 2, .lanes = &.{ 3, 4 } },
        .{ .analysis = op, .pattern = 1, .work = 30, .population = 1, .lanes = &.{5} },
        .{ .analysis = ac, .pattern = 0, .work = 20, .population = 2, .lanes = &.{ 1, 2 } },
        .{ .analysis = ac, .pattern = 1, .work = 10, .population = 1, .lanes = &.{6} },
        .{ .analysis = tran, .pattern = 1, .work = 500, .population = 1, .lanes = &.{7} },
    };
    for (expected, 0..) |want, index| {
        const batch = schedule.batch(.from(index));
        try testing.expectEqual(want.analysis, batch.analysis);
        try testing.expectEqual(want.pattern, batch.pattern.index());
        try testing.expectEqual(want.work, batch.work);
        try testing.expectEqual(want.population, batch.population);
        try expectLanes(want.lanes, batch);
    }
}

test "rule 1: each pattern's symbolic work is listed once, before its first use" {
    // Oracle: by hand. Both patterns are first used in wave 0, by three batches; wave 1
    // uses both again and must list nothing.
    const gpa = testing.allocator;
    var requests = try handSession(gpa);
    defer requests.deinit(gpa);
    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches });
    defer schedule.deinit();
    try testing.expectEqualSlices(sched.PatternId, &.{ .from(0), .from(1) }, schedule.symbolicOf(0));
    try testing.expectEqualSlices(sched.PatternId, &.{}, schedule.symbolicOf(1));
}

test "rule 1: a pattern first used in a later wave is listed there, and a row without a pattern lists none" {
    // Oracle: by hand. Row 0 has no pattern; row 1 needs it and is the first use of pattern 4.
    const gpa = testing.allocator;
    var requests: sched.Requests = try .init(gpa, .{ .queries_max = 2, .edges_max = 1 });
    defer requests.deinit(gpa);
    const first = requests.request(.{ .query = .{ .analysis = op, .params = 0 } });
    const second = requests.request(.{ .query = .{ .analysis = ac, .params = 0 }, .pattern = .from(4) });
    requests.depend(first, second);
    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches });
    defer schedule.deinit();
    try testing.expectEqualSlices(sched.PatternId, &.{}, schedule.symbolicOf(0));
    try testing.expectEqualSlices(sched.PatternId, &.{.from(4)}, schedule.symbolicOf(1));
}

test "rules 5 and 6: a family past the lane limit is cut in row order and every part reports the whole population" {
    // Oracle: by hand. Ten sweeps with at most four lanes per batch are rows 0 to 3, 4 to 7
    // and 8 to 9, and each batch reports ten.
    const gpa = testing.allocator;
    var requests: sched.Requests = try .init(gpa, .{ .queries_max = 10, .edges_max = 0 });
    defer requests.deinit(gpa);
    for (0..10) |point| _ = requests.request(.{ .query = .{ .analysis = tran, .params = @intCast(point) }, .pattern = .from(0), .work = 7 });
    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches, .lanes_max = 4 });
    defer schedule.deinit();

    try testing.expectEqual(@as(u32, 3), schedule.batchCount());
    try expectLanes(&.{ 0, 1, 2, 3 }, schedule.batch(.from(0)));
    try expectLanes(&.{ 4, 5, 6, 7 }, schedule.batch(.from(1)));
    try expectLanes(&.{ 8, 9 }, schedule.batch(.from(2)));
    for (0..3) |index| try testing.expectEqual(@as(u32, 10), schedule.batch(.from(index)).population);
    try testing.expectEqual(@as(u64, 14), schedule.batch(.from(2)).work);
}

test "the schedule prints without running" {
    // Oracle: the text written by hand from the hand-worked session.
    const gpa = testing.allocator;
    var requests = try handSession(gpa);
    defer requests.deinit(gpa);
    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches });
    defer schedule.deinit();
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try schedule.print(&text.writer, &names);
    try testing.expectEqualStrings(
        \\wave 0: 3 batches
        \\  symbolic: pattern 0
        \\  symbolic: pattern 1
        \\  batch 0: op x1 of 1, pattern 0, work 30, rows 0
        \\  batch 1: tran x2 of 2, pattern 0, work 800, rows 3 4
        \\  batch 2: op x1 of 1, pattern 1, work 30, rows 5
        \\wave 1: 3 batches
        \\  batch 3: ac x2 of 2, pattern 0, work 20, rows 1 2
        \\  batch 4: ac x1 of 1, pattern 1, work 10, rows 6
        \\  batch 5: tran x1 of 1, pattern 1, work 500, rows 7
        \\
    , text.written());
}

test "a dependency cycle is refused and leaks nothing" {
    // Oracle: the definition. Rows 1 and 2 need each other, so neither is ever ready.
    const gpa = testing.allocator;
    var requests: sched.Requests = try .init(gpa, .{ .queries_max = 3, .edges_max = 3 });
    defer requests.deinit(gpa);
    const free = requests.request(.{ .query = .{ .analysis = op, .params = 0 } });
    const left = requests.request(.{ .query = .{ .analysis = ac, .params = 0 } });
    const right = requests.request(.{ .query = .{ .analysis = ac, .params = 1 } });
    requests.depend(free, left);
    requests.depend(left, right);
    requests.depend(right, left);
    try testing.expectError(error.DependencyCycle, sched.Schedule.build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches }));
}

test "an empty session is an empty schedule" {
    // Oracle: the definition. No rows, so no wave, no batch and no text.
    const gpa = testing.allocator;
    var requests: sched.Requests = try .init(gpa, .{ .queries_max = 0, .edges_max = 0 });
    defer requests.deinit(gpa);
    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms_lane_batches });
    defer schedule.deinit();
    try testing.expectEqual(@as(u32, 0), schedule.waveCount());
    try testing.expectEqual(@as(u32, 0), schedule.batchCount());
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try schedule.print(&text.writer, &names);
    try testing.expectEqualStrings("", text.written());
}

test "Schedule.build leaks nothing when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try testing.checkAllAllocationFailures(testing.allocator, buildAndFree, .{});
}

test "one job and N jobs give the same bytes, and both give the serial answer" {
    // Oracle: `evaluateSerially`, which walks the planned rows in order and uses neither
    // the schedule nor the pool. Every run, on one worker and on wider pools, is compared
    // with it byte for byte; the wider pools run some waves batch by batch with the whole
    // pool and the others one batch per worker.
    const gpa = testing.allocator;
    const planned = try generate(gpa, 300);
    defer gpa.free(planned);
    const order = try gpa.alloc(u32, planned.len);
    defer gpa.free(order);
    for (order, 0..) |*slot, index| slot.* = @intCast(index);

    const expected = try evaluateSerially(gpa, planned);
    defer expected.deinit(gpa);
    var seen: std.EnumArray(sched.Status, u32) = .initFill(0);
    for (expected.outcomes) |outcome| seen.getPtr(outcome).* += 1;
    try testing.expect(seen.get(.complete) > 0 and seen.get(.failed) > 0 and seen.get(.cancelled) > 0);

    for ([_]u32{ 1, 2, 3, 4, 8 }) |worker_count| {
        const actual = try runSession(gpa, planned, order, worker_count);
        defer actual.deinit(gpa);
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(expected.values), std.mem.sliceAsBytes(actual.values));
        try testing.expectEqualSlices(sched.Status, expected.outcomes, actual.outcomes);
        try testing.expectEqual(worker_count, actual.busy_workers);
        try testing.expect(actual.symbolic_once);
        // One worker runs every wave one batch at a time on itself; eight run some waves
        // batch by batch with the whole pool and the others one batch per worker.
        if (worker_count == 1) try testing.expectEqual(@as(u32, 0), actual.pooled_batches);
        if (worker_count == 8) try testing.expect(actual.pooled_batches > 0 and actual.pooled_batches < actual.batches);
    }
}

test "metamorphic: reordering the queries changes nothing but order" {
    // Oracle: the same session requested in its planned order. Requesting the rows in
    // another order renumbers them; every row must still publish the same value and the
    // same outcome, sit in the same wave, and share its batch with the same rows.
    const gpa = testing.allocator;
    const planned = try generate(gpa, 300);
    defer gpa.free(planned);
    const count: u32 = @intCast(planned.len);
    const natural = try gpa.alloc(u32, count);
    defer gpa.free(natural);
    const shuffled = try gpa.alloc(u32, count);
    defer gpa.free(shuffled);
    for (natural, shuffled, 0..) |*straight, *moved, index| {
        straight.* = @intCast(index);
        // 131 is coprime with 300, so this is a permutation; it sends many rows before what they need.
        moved.* = @intCast((index * 131 + 17) % count);
    }

    const expected = try runSession(gpa, planned, natural, 3);
    defer expected.deinit(gpa);
    const actual = try runSession(gpa, planned, shuffled, 3);
    defer actual.deinit(gpa);
    try testing.expectEqualSlices(u64, expected.values, actual.values);
    try testing.expectEqualSlices(sched.Status, expected.outcomes, actual.outcomes);

    const straight_shape = try shapeOf(gpa, planned, natural);
    defer gpa.free(straight_shape);
    const moved_shape = try shapeOf(gpa, planned, shuffled);
    defer gpa.free(moved_shape);
    for (straight_shape, moved_shape) |want, got| {
        try testing.expectEqual(want.wave, got.wave);
        try testing.expectEqual(want.population, got.population);
    }
}

test "rules 2 to 4: a lane that fails leaves its batch-mates and their dependents alone" {
    // Oracle: by hand. Three transients form one batch and the middle one fails (its
    // parameter row is 7). Each has one dependent sweep: the first and the third sweep
    // complete, the second is cancelled. The surviving values equal `valueOf` applied by
    // hand, which is what each row publishes when it runs alone.
    const gpa = testing.allocator;
    const planned = [_]Planned{
        .{ .row = .{ .query = .{ .analysis = tran, .params = 0 }, .pattern = .from(0) } },
        .{ .row = .{ .query = .{ .analysis = tran, .params = 7 }, .pattern = .from(0) } },
        .{ .row = .{ .query = .{ .analysis = tran, .params = 2 }, .pattern = .from(0) } },
        .{ .row = .{ .query = .{ .analysis = ac, .params = 3 }, .pattern = .from(0) }, .needs = .{ 0, null } },
        .{ .row = .{ .query = .{ .analysis = ac, .params = 4 }, .pattern = .from(0) }, .needs = .{ 1, null } },
        .{ .row = .{ .query = .{ .analysis = ac, .params = 5 }, .pattern = .from(0) }, .needs = .{ 2, null } },
    };
    const order = [_]u32{ 0, 1, 2, 3, 4, 5 };
    const actual = try runSession(gpa, &planned, &order, 2);
    defer actual.deinit(gpa);

    try testing.expectEqualSlices(sched.Status, &.{ .complete, .failed, .complete, .complete, .cancelled, .complete }, actual.outcomes);
    const factor = factorOf(.from(0));
    const first = valueOf(planned[0].row, 0, factor);
    const third = valueOf(planned[2].row, 0, factor);
    try testing.expectEqual(first, actual.values[0]);
    try testing.expectEqual(third, actual.values[2]);
    try testing.expectEqual(valueOf(planned[3].row, first, factor), actual.values[3]);
    try testing.expectEqual(@as(u64, 0), actual.values[4]);
    try testing.expectEqual(valueOf(planned[5].row, third, factor), actual.values[5]);
}
