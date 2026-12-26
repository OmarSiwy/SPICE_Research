//! The schedule: the request tables in, waves of lane batches out. A wave is
//! one ready set of the dependency DAG (every row whose prerequisites are in
//! earlier waves); inside a wave, rows of one lane family on one sparsity
//! pattern become one lane batch, and each pattern's symbolic work is listed
//! once, before its first use. The result is a pure function of the tables:
//! no job count, no clock and no completion order enters it, so it can be
//! printed without running and one job and N jobs execute the same batches.
//!
//! The six rules that keep lanes independent (ESpice's, section 7), as this
//! module carries them; `tests/schedule.zig` names the rule each test checks:
//! 1. symbolic work is keyed by the pattern alone, never by a batch or its
//!    first lane (`symbolic`, asserted unique in `build`);
//! 2. a batch is fixed when the schedule is built and no outcome regroups it
//!    (`run` takes the schedule as a constant);
//! 3. nothing here depends on how many lanes failed (`run` cancels a row on
//!    its own prerequisites only);
//! 4. outcomes are per lane (`run`, which asserts none is left pending);
//! 5. a batch is the unit of placement and every batch of a family reports
//!    the family's whole `population`, so all of it goes to one side
//!    (asserted in `build` against the lanes its batches sum to);
//! 6. lanes are in row order, whatever order rows became ready (asserted).
//! Cites: build brief 4.8; ESpice `src/analysis/session_sched.zig` (`gather`,
//! `peerOf`, `nextReady`) and `docs/perf_research/15-design-sweeps.md`
//! section 7 (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const BatchId`: one lane batch of a schedule.
//! - `pub const Limits = struct`: what the analyses' contracts and the caller fix.
//! - `pub const Batch = struct`: a view of one lane batch.
//! - `pub const Error`: why `build` refused.
//! - `pub const Schedule = struct`
//!     - `pub fn build(gpa: Allocator, requests: *const Requests, limits: Limits) Error!Schedule`
//!     - `pub fn deinit(schedule: *Schedule) void`
//!     - `pub fn waveCount(schedule: Schedule) u32`
//!     - `pub fn batchCount(schedule: Schedule) u32`
//!     - `pub fn queryCount(schedule: Schedule) u32`
//!     - `pub fn wave(schedule: Schedule, index: u32) exec.Block`
//!     - `pub fn batch(schedule: Schedule, id: BatchId) Batch`
//!     - `pub fn symbolicOf(schedule: Schedule, wave_index: u32) []const PatternId`
//!     - `pub fn prerequisitesOf(schedule: Schedule, query: QueryId) []const QueryId`
//!     - `pub fn inherited(schedule: *const Schedule, values: anytype, row: QueryId) @TypeOf(values[0])`: a row's, or what it needed's.
//!     - `pub fn laneOf(schedule: Schedule, query: QueryId) u32`
//!     - `pub fn print(schedule: Schedule, writer: *std.Io.Writer, names: []const []const u8) std.Io.Writer.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const requesting = @import("requests.zig");
const QueryId = core.QueryId;
const PatternId = requesting.PatternId;
const Requests = requesting.Requests;

/// One lane batch of a schedule, numbered in execution order: wave by wave,
/// and inside a wave by the batch's first row. Its own handle kind, apart
/// from the circuit's device batches.
pub const BatchId = core.Handle("lane_batch");

/// What the scheduler is told beyond the tables.
pub const Limits = struct {
    /// `forms_lane_batches` of each analysis, indexed by the analysis tag of
    /// `core.Query`. Rows of an analysis that does not form batches run one
    /// per batch.
    forms_lane_batches: []const bool,
    /// The most lanes one batch may hold. A larger family is cut in row
    /// order, which depends on nothing but the tables.
    lanes_max: u32 = 16_384,
};

/// One lane batch: rows that run as the lanes of one kernel batch. Every
/// lane has the same analysis and the same pattern. A view into the
/// schedule; valid until `Schedule.deinit`.
pub const Batch = struct {
    /// The analysis tag every lane shares.
    analysis: u16,
    /// The sparsity pattern every lane shares, or `.none`.
    pattern: PatternId,
    /// The sum of the lanes' work estimates, saturating.
    work: u64,
    /// Rows of this lane family in the whole session: the batch dimension a
    /// planner places on, the same for every batch the family was cut into.
    population: u32,
    /// The rows, ascending.
    lanes: []const QueryId,
};

/// Why `build` refused. Nothing is allocated on return.
pub const Error = Allocator.Error || error{
    /// Some rows can never become ready: the edges hold a cycle.
    DependencyCycle,
};

/// Waves of lane batches over one session's requests. Immutable after
/// `build`; every slice lives in the schedule's own arena.
pub const Schedule = struct {
    arena: std.heap.ArenaAllocator,
    /// Wave `w` holds batches `wave_starts[w] .. wave_starts[w + 1]`.
    wave_starts: []const u32,
    /// Batch `b` holds lanes `batch_starts[b] .. batch_starts[b + 1]`.
    batch_starts: []const u32,
    /// Every row once, in execution order.
    lanes: []const QueryId,
    /// The position of each row in `lanes`.
    lane_of: []const u32,
    batch_analysis: []const u16,
    batch_pattern: []const PatternId,
    batch_work: []const u64,
    batch_population: []const u32,
    /// Wave `w` first uses patterns `symbolic[symbolic_starts[w] .. symbolic_starts[w + 1]]`.
    symbolic_starts: []const u32,
    symbolic: []const PatternId,
    /// Row `q` needs rows `prerequisites[prerequisite_starts[q] .. prerequisite_starts[q + 1]]`.
    prerequisite_starts: []const u32,
    prerequisites: []const QueryId,

    /// Builds the schedule of `requests`. O(rows + edges) time; allocates
    /// the result and its scratch from `gpa` and frees the scratch before
    /// returning. Caller owns the schedule and must `deinit` it.
    /// `requests` may be freed or grown afterwards; the schedule keeps no
    /// pointer into it.
    /// Asserts that every analysis tag indexes `limits.forms_lane_batches`
    /// and that `limits.lanes_max` is at least 1.
    pub fn build(gpa: Allocator, requests: *const Requests, limits: Limits) Error!Schedule {
        assert(limits.lanes_max >= 1);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        var scratch_arena: std.heap.ArenaAllocator = .init(gpa);
        defer scratch_arena.deinit();
        const kept = arena.allocator();
        const scratch = scratch_arena.allocator();

        const queries = requests.rows.column(.query);
        const patterns = requests.rows.column(.pattern);
        const row_count: u32 = requests.queryCount();
        const edge_prerequisites = requests.edges.column(.prerequisite);
        const edge_dependents = requests.edges.column(.dependent);

        const dependents = try adjacency(scratch, row_count, edge_prerequisites, edge_dependents);
        const needs = try adjacency(kept, row_count, edge_dependents, edge_prerequisites);
        const waves = try levels(scratch, dependents, needs.starts);

        // Rows of each wave, ascending: a counting sort keeps row order.
        const wave_rows = try bucket(scratch, waves.of_row, waves.count);

        const families = try population(scratch, queries, patterns, limits.forms_lane_batches);

        // Pass 1: give every row its batch, wave by wave. A family's open
        // batch takes rows until it holds `lanes_max`.
        const batch_of = try scratch.alloc(u32, row_count);
        const wave_starts = try kept.alloc(u32, waves.count + 1);
        var batch_sizes: std.ArrayList(u32) = try .initCapacity(scratch, row_count);
        var open: std.AutoHashMapUnmanaged(Family, u32) = .empty;
        try open.ensureTotalCapacity(scratch, row_count);
        for (0..waves.count) |wave_index| {
            wave_starts[wave_index] = @intCast(batch_sizes.items.len);
            open.clearRetainingCapacity();
            for (wave_rows.items[wave_rows.starts[wave_index]..wave_rows.starts[wave_index + 1]]) |row| {
                const query = queries[row];
                assert(query.analysis < limits.forms_lane_batches.len);
                const forms = limits.forms_lane_batches[query.analysis];
                const family: Family = .{ .analysis = query.analysis, .pattern = patterns[row] };
                const candidate: ?u32 = if (forms) open.get(family) else null;
                const joined: ?u32 = if (candidate) |found| (if (batch_sizes.items[found] < limits.lanes_max) found else null) else null;
                const chosen = joined orelse blk: {
                    const created: u32 = @intCast(batch_sizes.items.len);
                    batch_sizes.appendAssumeCapacity(0);
                    if (forms) open.putAssumeCapacity(family, created);
                    break :blk created;
                };
                batch_of[row] = chosen;
                batch_sizes.items[chosen] += 1;
            }
        }
        const batch_count: u32 = @intCast(batch_sizes.items.len);
        wave_starts[waves.count] = batch_count;

        // Pass 2: lay the lanes out batch by batch. Visiting rows in wave
        // order, ascending, leaves every batch's lanes ascending.
        const batch_starts = try kept.alloc(u32, batch_count + 1);
        const batch_analysis = try kept.alloc(u16, batch_count);
        const batch_pattern = try kept.alloc(PatternId, batch_count);
        const batch_work = try kept.alloc(u64, batch_count);
        const batch_population = try kept.alloc(u32, batch_count);
        const lanes = try kept.alloc(QueryId, row_count);
        const lane_of = try kept.alloc(u32, row_count);
        const cursors = try scratch.alloc(u32, batch_count);
        var lane_total: u32 = 0;
        for (batch_sizes.items, batch_starts[0..batch_count], cursors) |size, *start, *cursor| {
            assert(size >= 1);
            assert(size <= limits.lanes_max);
            start.* = lane_total;
            cursor.* = lane_total;
            lane_total += size;
        }
        batch_starts[batch_count] = lane_total;
        assert(lane_total == row_count);
        @memset(batch_work, 0);
        const work = requests.rows.column(.work);
        for (wave_rows.items) |row| {
            const into = batch_of[row];
            const at = cursors[into];
            cursors[into] = at + 1;
            lanes[at] = .from(row);
            lane_of[row] = at;
            batch_analysis[into] = queries[row].analysis;
            batch_pattern[into] = patterns[row];
            batch_work[into] +|= work[row];
            batch_population[into] = if (limits.forms_lane_batches[queries[row].analysis])
                families.get(.{ .analysis = queries[row].analysis, .pattern = patterns[row] }).?
            else
                1;
        }

        // Symbolic work: each pattern once, in the wave of its first batch.
        const symbolic_starts = try kept.alloc(u32, waves.count + 1);
        var symbolic: std.ArrayList(PatternId) = try .initCapacity(kept, batch_count);
        var listed: std.AutoHashMapUnmanaged(PatternId, void) = .empty;
        try listed.ensureTotalCapacity(scratch, batch_count);
        for (0..waves.count) |wave_index| {
            symbolic_starts[wave_index] = @intCast(symbolic.items.len);
            for (batch_pattern[wave_starts[wave_index]..wave_starts[wave_index + 1]]) |pattern| {
                if (pattern == .none) continue;
                if (listed.getOrPutAssumeCapacity(pattern).found_existing) continue;
                symbolic.appendAssumeCapacity(pattern);
            }
        }
        symbolic_starts[waves.count] = @intCast(symbolic.items.len);
        assert(symbolic.items.len == listed.count());

        const schedule: Schedule = .{
            .arena = arena,
            .wave_starts = wave_starts,
            .batch_starts = batch_starts,
            .lanes = lanes,
            .lane_of = lane_of,
            .batch_analysis = batch_analysis,
            .batch_pattern = batch_pattern,
            .batch_work = batch_work,
            .batch_population = batch_population,
            .symbolic_starts = symbolic_starts,
            .symbolic = symbolic.items,
            .prerequisite_starts = needs.starts,
            .prerequisites = needs.items,
        };
        if (std.debug.runtime_safety) {
            var lanes_seen: std.AutoHashMapUnmanaged(Family, u32) = .empty;
            try lanes_seen.ensureTotalCapacity(scratch, batch_count);
            schedule.assertLanesIndependent(queries, patterns, waves.of_row, limits.forms_lane_batches, &lanes_seen);
        }
        return schedule;
    }

    /// Frees every slice of the schedule. Invalidates every `Batch` it returned.
    pub fn deinit(schedule: *Schedule) void {
        assert(schedule.wave_starts.len >= 1);
        schedule.arena.deinit();
        schedule.* = undefined;
    }

    /// Waves in the schedule: the length of the longest dependency chain.
    pub fn waveCount(schedule: Schedule) u32 {
        return @intCast(schedule.wave_starts.len - 1);
    }

    /// Lane batches in the schedule.
    pub fn batchCount(schedule: Schedule) u32 {
        return @intCast(schedule.batch_starts.len - 1);
    }

    /// Rows in the schedule: every requested query, once.
    pub fn queryCount(schedule: Schedule) u32 {
        return @intCast(schedule.lanes.len);
    }

    /// The batches of wave `index`, as a range of `BatchId` indices. The
    /// batches of one wave have no path between them and may run at once.
    /// Asserts that `index < waveCount()`.
    pub fn wave(schedule: Schedule, index: u32) exec.Block {
        assert(index < schedule.waveCount());
        const block: exec.Block = .{ .first = schedule.wave_starts[index], .end = schedule.wave_starts[index + 1] };
        assert(block.first <= block.end);
        return block;
    }

    /// The batch `id`.
    /// Asserts that `id` is a batch of this schedule.
    pub fn batch(schedule: Schedule, id: BatchId) Batch {
        const index = id.index();
        assert(index < schedule.batchCount());
        const lanes = schedule.lanes[schedule.batch_starts[index]..schedule.batch_starts[index + 1]];
        assert(lanes.len >= 1);
        return .{
            .analysis = schedule.batch_analysis[index],
            .pattern = schedule.batch_pattern[index],
            .work = schedule.batch_work[index],
            .population = schedule.batch_population[index],
            .lanes = lanes,
        };
    }

    /// The patterns whose symbolic work must finish before wave `wave_index`
    /// starts: those no earlier wave used. Each pattern of the session
    /// appears in exactly one wave's list.
    /// Asserts that `wave_index < waveCount()`.
    pub fn symbolicOf(schedule: Schedule, wave_index: u32) []const PatternId {
        assert(wave_index < schedule.waveCount());
        return schedule.symbolic[schedule.symbolic_starts[wave_index]..schedule.symbolic_starts[wave_index + 1]];
    }

    /// The rows `query` needs first, one per edge, in edge order.
    /// Asserts that `query` is a row of this schedule.
    pub fn prerequisitesOf(schedule: Schedule, query: QueryId) []const QueryId {
        const row = query.index();
        assert(row < schedule.queryCount());
        return schedule.prerequisites[schedule.prerequisite_starts[row]..schedule.prerequisite_starts[row + 1]];
    }

    /// What `values`, one a row and each null or not, has of `row`, or of the first row it needed that has something.
    pub fn inherited(schedule: *const Schedule, values: anytype, row: QueryId) @TypeOf(values[0]) {
        if (values[row.index()]) |own| return own;
        if (schedule.prerequisite_starts.len == 0) return null;
        for (schedule.prerequisitesOf(row)) |needed| if (schedule.inherited(values, needed)) |value| return value;
        return null;
    }

    /// The position of `query` in execution order: the index of its lane in
    /// the per-lane arrays `run` fills.
    /// Asserts that `query` is a row of this schedule.
    pub fn laneOf(schedule: Schedule, query: QueryId) u32 {
        assert(query.index() < schedule.queryCount());
        const lane = schedule.lane_of[query.index()];
        assert(schedule.lanes[lane] == query);
        return lane;
    }

    /// Writes the schedule as text, one line per wave, symbolic step and
    /// batch, without running anything. `names[tag]` is the name of the
    /// analysis with that tag. The bytes depend on the request tables and
    /// the limits alone.
    /// Asserts that every batch's analysis tag indexes `names`.
    pub fn print(schedule: Schedule, writer: *std.Io.Writer, names: []const []const u8) std.Io.Writer.Error!void {
        for (0..schedule.waveCount()) |wave_index| {
            const block = schedule.wave(@intCast(wave_index));
            try writer.print("wave {d}: {d} batches\n", .{ wave_index, block.end - block.first });
            for (schedule.symbolicOf(@intCast(wave_index))) |pattern| {
                try writer.print("  symbolic: pattern {d}\n", .{pattern.index()});
            }
            for (block.first..block.end) |batch_index| {
                const view = schedule.batch(.from(batch_index));
                assert(view.analysis < names.len);
                try writer.print("  batch {d}: {s} x{d} of {d}", .{ batch_index, names[view.analysis], view.lanes.len, view.population });
                if (view.pattern != .none) try writer.print(", pattern {d}", .{view.pattern.index()});
                try writer.print(", work {d}, rows", .{view.work});
                for (view.lanes) |lane| try writer.print(" {d}", .{lane.index()});
                try writer.writeByte('\n');
            }
        }
    }

    // ---- private ----

    /// The rules of the file header that a finished schedule can be checked
    /// for: every row once, a wave after all its prerequisites, one family
    /// per batch, lanes ascending, each pattern's symbolic work once, and
    /// every batch of a family reporting the rows its batches sum to.
    /// `lanes_seen` is empty scratch with room for one entry per batch.
    fn assertLanesIndependent(
        schedule: Schedule,
        queries: []const core.Query,
        patterns: []const PatternId,
        wave_of_row: []const u32,
        forms_lane_batches: []const bool,
        lanes_seen: *std.AutoHashMapUnmanaged(Family, u32),
    ) void {
        assert(schedule.lanes.len == queries.len);
        assert(lanes_seen.count() == 0);
        for (0..schedule.waveCount()) |wave_index| {
            const block = schedule.wave(@intCast(wave_index));
            for (block.first..block.end) |batch_index| {
                const view = schedule.batch(.from(batch_index));
                for (view.lanes, 0..) |lane, position| {
                    const row = lane.index();
                    assert(wave_of_row[row] == wave_index);
                    assert(queries[row].analysis == view.analysis);
                    assert(patterns[row] == view.pattern);
                    if (position > 0) assert(view.lanes[position - 1].index() < row);
                    for (schedule.prerequisitesOf(lane)) |needed| assert(wave_of_row[needed.index()] < wave_index);
                }
            }
        }
        for (schedule.symbolic, 0..) |pattern, position| {
            assert(pattern != .none);
            for (schedule.symbolic[0..position]) |earlier| assert(earlier != pattern);
        }

        // Rule 5: the population is counted from the rows; the lanes are summed here from the batches.
        for (0..schedule.batchCount()) |batch_index| {
            const view = schedule.batch(.from(batch_index));
            if (!forms_lane_batches[view.analysis]) continue;
            const entry = lanes_seen.getOrPutAssumeCapacity(.{ .analysis = view.analysis, .pattern = view.pattern });
            entry.value_ptr.* = if (entry.found_existing) entry.value_ptr.* + @as(u32, @intCast(view.lanes.len)) else @intCast(view.lanes.len);
        }
        for (0..schedule.batchCount()) |batch_index| {
            const view = schedule.batch(.from(batch_index));
            if (forms_lane_batches[view.analysis]) {
                assert(view.population == lanes_seen.get(.{ .analysis = view.analysis, .pattern = view.pattern }).?);
            } else {
                assert(view.population == 1);
                assert(view.lanes.len == 1);
            }
        }
    }
};

/// One lane family: rows that may be lanes of one batch.
const Family = struct { analysis: u16, pattern: PatternId };

/// A graph in compressed rows: row `r` lists `items[starts[r] .. starts[r + 1]]`.
const Adjacency = struct { starts: []u32, items: []QueryId };

/// The wave of every row, and how many waves there are.
const Levels = struct { of_row: []u32, count: u32 };

/// Rows grouped by wave: wave `w` holds `items[starts[w] .. starts[w + 1]]`, ascending.
const Buckets = struct { starts: []u32, items: []u32 };

// ---- private ----

/// For each row, the `others` of the edges whose `keys` name it, in edge order.
fn adjacency(gpa: Allocator, row_count: u32, keys: []const QueryId, others: []const QueryId) Allocator.Error!Adjacency {
    assert(keys.len == others.len);
    const starts = try gpa.alloc(u32, row_count + 1);
    const items = try gpa.alloc(QueryId, keys.len);
    @memset(starts, 0);
    for (keys) |key| starts[key.index() + 1] += 1;
    for (starts[1..], starts[0..row_count]) |*end, before| end.* += before;
    assert(starts[row_count] == keys.len);
    // `starts[r]` walks forward as row `r` fills, then is restored below.
    for (keys, others) |key, other| {
        items[starts[key.index()]] = other;
        starts[key.index()] += 1;
    }
    var before: u32 = 0;
    for (starts[0..row_count]) |*start| std.mem.swap(u32, start, &before);
    assert(starts[row_count] == keys.len);
    return .{ .starts = starts, .items = items };
}

/// The wave of each row: 0 for a row with no prerequisite, otherwise one
/// more than its latest prerequisite. This is the ready set drained breadth
/// first: `ready[head..tail]` is the rows whose prerequisites are all placed.
fn levels(scratch: Allocator, dependents: Adjacency, need_starts: []const u32) Error!Levels {
    const row_count: u32 = @intCast(need_starts.len - 1);
    const of_row = try scratch.alloc(u32, row_count);
    const waiting = try scratch.alloc(u32, row_count);
    const ready = try scratch.alloc(u32, row_count);
    var tail: u32 = 0;
    for (0..row_count) |row| {
        of_row[row] = 0;
        waiting[row] = need_starts[row + 1] - need_starts[row];
        if (waiting[row] != 0) continue;
        ready[tail] = @intCast(row);
        tail += 1;
    }
    var count: u32 = 0;
    var head: u32 = 0;
    while (head < tail) : (head += 1) {
        const row = ready[head];
        count = @max(count, of_row[row] + 1);
        for (dependents.items[dependents.starts[row]..dependents.starts[row + 1]]) |dependent| {
            const next = dependent.index();
            of_row[next] = @max(of_row[next], of_row[row] + 1);
            waiting[next] -= 1;
            if (waiting[next] != 0) continue;
            ready[tail] = next;
            tail += 1;
        }
    }
    assert(head == tail);
    assert(tail <= row_count);
    if (tail != row_count) return error.DependencyCycle;
    return .{ .of_row = of_row, .count = count };
}

/// Rows grouped by wave, each wave ascending: a counting sort on the wave.
fn bucket(scratch: Allocator, wave_of_row: []const u32, wave_count: u32) Allocator.Error!Buckets {
    const starts = try scratch.alloc(u32, wave_count + 1);
    const items = try scratch.alloc(u32, wave_of_row.len);
    @memset(starts, 0);
    for (wave_of_row) |wave_index| starts[wave_index + 1] += 1;
    for (starts[1..], starts[0..wave_count]) |*end, before| end.* += before;
    const cursors = try scratch.dupe(u32, starts[0..wave_count]);
    for (wave_of_row, 0..) |wave_index, row| {
        items[cursors[wave_index]] = @intCast(row);
        cursors[wave_index] += 1;
    }
    assert(starts[wave_count] == wave_of_row.len);
    return .{ .starts = starts, .items = items };
}

/// How many rows each lane family holds in the whole session.
fn population(
    scratch: Allocator,
    queries: []const core.Query,
    patterns: []const PatternId,
    forms_lane_batches: []const bool,
) Allocator.Error!std.AutoHashMapUnmanaged(Family, u32) {
    assert(queries.len == patterns.len);
    var families: std.AutoHashMapUnmanaged(Family, u32) = .empty;
    try families.ensureTotalCapacity(scratch, @intCast(queries.len));
    for (queries, patterns) |query, pattern| {
        assert(query.analysis < forms_lane_batches.len);
        if (!forms_lane_batches[query.analysis]) continue;
        const entry = families.getOrPutAssumeCapacity(.{ .analysis = query.analysis, .pattern = pattern });
        entry.value_ptr.* = if (entry.found_existing) entry.value_ptr.* + 1 else 1;
    }
    assert(families.count() <= queries.len);
    return families;
}

comptime {
    assert(@sizeOf(BatchId) == 4);
    assert(@sizeOf(Family) == 8);
}

// ---- tests ----

test adjacency {
    // Oracle: a hand-worked graph. Edges 0->2, 1->2, 0->1 keyed by their first end give
    // row 0 the list {2, 1}, row 1 the list {2} and row 2 nothing.
    const gpa = std.testing.allocator;
    const keys = [_]QueryId{ .from(0), .from(1), .from(0) };
    const others = [_]QueryId{ .from(2), .from(2), .from(1) };
    const graph = try adjacency(gpa, 3, &keys, &others);
    defer gpa.free(graph.starts);
    defer gpa.free(graph.items);
    try std.testing.expectEqualSlices(u32, &.{ 0, 2, 3, 3 }, graph.starts);
    try std.testing.expectEqualSlices(QueryId, &.{ .from(2), .from(1), .from(2) }, graph.items);
}
