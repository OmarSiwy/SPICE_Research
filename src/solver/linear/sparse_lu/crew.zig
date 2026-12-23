//! One real lane's factor by tiles, on one worker or a few. The plan's
//! units, in step order, are cut into chunks of about a microsecond; every
//! worker takes the next chunk, and before it reads a step waits for the
//! chunk that finishes it. The leaves of the elimination tree so spread
//! over all, and a heavy column of its trunk takes what it owes them while
//! the columns before it are still in the making. A structure in once
//! (`init`); per factor the values in, L, U and the pivots out.
//!
//! A step's arithmetic depends on neither who does it nor when, as long as
//! the steps it reads are done: any number of workers has the bits of one.
//! Cites: ESpice `main` 9578555 `src/solver/kernels/lu_host.zig` (columns by
//! ticket) and `src/solver/subtree.zig` (subtrees, then a pipelined tail;
//! one accumulator a lane), both of which the chunks replace;
//! docs/DECISIONS.md SO11.
//!
//! Contents:
//! - `pub fn Crew(comptime width: comptime_int) type`: a structure's tiles, their chunks and every worker's planes.
//!     - `pub fn init(gpa: Allocator, tables: *const Symbolic) Allocator.Error!?Self`
//!     - `pub fn deinit(crew: *Self, gpa: Allocator) void`
//!     - `pub fn gather(crew: *Self, gpa: Allocator, tables: *const Symbolic, pool: *const exec.Pool) Allocator.Error!void`
//!     - `pub fn refactor(crew: *Self, tables: *const Symbolic, values: []const f64, planes: anytype, condition: []f64, growth: []f64, relative: f64, absolute: f64, pool: *exec.Pool) bool`
//!         - `pub inline fn wait(ready: Ready, step: u32) void`: until a step is done, for `tile.replayUnit`.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const core = @import("core");
const Lanes = core.lanes.Lanes;
const replay = @import("replay.zig");
const tile = @import("tile.zig");
const Symbolic = @import("symbolic.zig").Symbolic;

/// The most workers of a factor: the cores that share an L3 on Zen 2. Eight and sixteen there are slower than four.
const workers_most = 4;
/// The pairs that repay one more worker's meetings.
const pairs_a_worker = 10_000;
/// The least pairs of a chunk, a microsecond against a hand-off's tenth, and the most chunks, 128 KB of flags.
const chunk_pairs = 2_000;
const chunks_most = 1024;

/// The tiles of `width` columns of one structure and the crew that replays them.
pub fn Crew(comptime width: comptime_int) type {
    return struct {
        plan: Plan,
        /// Per worker a tile plane and a work plane, zero between factors.
        room: []align(64) f64,
        /// Chunk `c` holds the units `starts[c] .. starts[c + 1]`; per step, its chunk; per chunk, the last factor it is done in.
        starts: []u32 = &.{},
        chunk_of_step: []u16 = &.{},
        done: []exec.Flag = &.{},
        round: u64 = 0,

        const Self = @This();
        const Plan = tile.Plan(width);
        const Estimates = replay.Estimates(Lanes(f64, 1));

        /// Plans `tables`' tiles, or null where they do not pay. Caller owns the result and must `deinit` it with `gpa`.
        pub fn init(gpa: Allocator, tables: *const Symbolic) Allocator.Error!?Self {
            if (!tile.pays(tables)) return null;
            var plan: Plan = try .init(gpa, tables, tile.lane_use_min);
            errdefer plan.deinit(gpa);
            if (plan.tile_count > 0) return .{ .plan = plan, .room = try roomFor(gpa, tables.n, 1) };
            plan.deinit(gpa);
            return null;
        }

        /// Frees everything with the `gpa` that `init` was given.
        pub fn deinit(crew: *Self, gpa: Allocator) void {
            crew.plan.deinit(gpa);
            inline for (.{ crew.room, crew.starts, crew.chunk_of_step, crew.done }) |list| gpa.free(list);
            crew.* = undefined;
        }

        /// Makes ready for a factor on `pool`: the chunks the first time it
        /// has several workers, planes for as many as never before; else
        /// allocates nothing.
        pub fn gather(crew: *Self, gpa: Allocator, tables: *const Symbolic, pool: *const exec.Pool) Allocator.Error!void {
            const size = sizeOf(tables, pool);
            if (crew.room.len < size * strideOf(tables.n)) {
                const room = try roomFor(gpa, tables.n, size);
                gpa.free(crew.room);
                crew.room = room;
            }
            if (size == 1 or crew.done.len > 0) return;
            const share = @max(chunk_pairs, tables.counts.pairs / chunks_most);
            crew.starts = try gpa.realloc(crew.starts, chunks_most + 2);
            crew.chunk_of_step = try gpa.realloc(crew.chunk_of_step, tables.n);
            const firsts = crew.plan.unit_starts;
            var held: u64 = 0;
            var count: u32 = 0;
            crew.starts[0] = 0;
            for (firsts[0 .. firsts.len - 1], firsts[1..], 1..) |from, to, next| {
                @memset(crew.chunk_of_step[from..to], @intCast(count));
                for (tables.upper_steps[tables.upper_starts[from]..tables.upper_starts[to]]) |earlier| held += tables.lower_starts[earlier + 1] - tables.lower_starts[earlier];
                if (held < share and next + 1 < firsts.len) continue;
                held = 0;
                count += 1;
                crew.starts[count] = @intCast(next);
            }
            const done = try gpa.alloc(exec.Flag, count);
            @memset(done, .{});
            crew.done = done;
        }

        /// `tile.refactor` of `values` into `planes` (`lower`, `upper` and
        /// `diagonal`) on `pool`, for which `gather` made ready.
        pub fn refactor(crew: *Self, tables: *const Symbolic, values: []const f64, planes: anytype, condition: []f64, growth: []f64, relative: f64, absolute: f64, pool: *exec.Pool) bool {
            const size = sizeOf(tables, pool);
            assert(crew.room.len >= size * strideOf(tables.n));
            if (size == 1) return tile.refactor(f64, width, tables, &crew.plan, values, crew.own(tables.n, planes, 0), condition, growth, relative, absolute);
            const Planes = @TypeOf(planes);
            const Task = struct {
                const Task = @This();
                crew: *Self,
                tables: *const Symbolic,
                values: []const f64,
                planes: Planes,
                thresholds: [2]f64,
                pool: *const exec.Pool,
                next: std.atomic.Value(u32) = .init(0),
                found: [workers_most]Estimates = undefined,

                /// What chunk `chunk` waits on before it reads a step.
                const Ready = struct {
                    task: *Task,
                    chunk: u32,

                    pub inline fn wait(ready: Ready, step: u32) void {
                        const of = ready.task.crew;
                        const other = of.chunk_of_step[step];
                        if (other != ready.chunk) of.done[other].wait(ready.task.pool.io, ready.task.pool.awake(), of.round);
                    }
                };

                fn work(task: *Task, index: u32, _: u32) void {
                    const mine = task.crew.own(task.tables.n, task.planes, index);
                    var estimates: Estimates = .{};
                    for (0..task.crew.done.len + 1) |_| {
                        const chunk = task.next.fetchAdd(1, .monotonic);
                        if (chunk >= task.crew.done.len) break;
                        const ready: Ready = .{ .task = task, .chunk = chunk };
                        for (task.crew.starts[chunk]..task.crew.starts[chunk + 1]) |unit| tile.replayUnit(f64, width, task.tables, &task.crew.plan, task.values, mine, &estimates, unit, ready, task.thresholds[0], task.thresholds[1]);
                        task.crew.done[chunk].raise(task.pool.io, task.crew.round);
                    }
                    task.found[index] = estimates;
                }
            };
            crew.round += 1;
            var task: Task = .{ .crew = crew, .tables = tables, .values = values, .planes = planes, .thresholds = .{ relative, absolute }, .pool = pool };
            pool.run(size, &task, Task.work);
            for (task.found[1..size]) |other| task.found[0].join(other);
            return task.found[0].finish(condition, growth, 0);
        }

        // ---- private ----

        fn sizeOf(tables: *const Symbolic, pool: *const exec.Pool) u32 {
            return @intCast(std.math.clamp(tables.counts.pairs / pairs_a_worker, 1, @min(pool.workerCount(), workers_most)));
        }

        /// The entries of one worker's planes, in whole cache lines.
        fn strideOf(n: u32) usize {
            return std.mem.alignForward(usize, @as(usize, n) * (width + 1), 8);
        }

        fn roomFor(gpa: Allocator, n: u32, size: u32) Allocator.Error![]align(64) f64 {
            const room = try gpa.alignedAlloc(f64, .@"64", size * strideOf(n));
            @memset(room, 0);
            return room;
        }

        /// The factor's planes with worker `index`'s own.
        fn own(crew: *const Self, n: u32, planes: anytype, index: usize) struct { lower: []f64, upper: []f64, diagonal: []f64, tile: []f64, work: []f64 } {
            const mine = crew.room[index * strideOf(n) ..];
            const tiles = @as(usize, n) * width;
            return .{ .lower = planes.lower, .upper = planes.upper, .diagonal = planes.diagonal, .tile = mine[0..tiles], .work = mine[tiles..][0..n] };
        }
    };
}

// ---- tests ----

const testing = std.testing;

test "a crew's factor is bitwise the column walk's for any number of workers, failing and NaN values included" {
    // Oracle: `replay.refactorLanes` at width 1, which knows neither tiles nor workers. A
    // grid of 48 by 48 under both orders, whose factor is worth four workers; matrices of
    // one crew after another, some with a pivot that fails, one with a NaN.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xc2e3);
    const random = prng.random();
    const side = 48;
    var rows: std.ArrayList(core.UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(core.UnknownId) = .empty;
    defer columns.deinit(gpa);
    for (0..side * side) |node| for ([_]?usize{ node, if (node % side + 1 < side) node + 1 else null, if (node + side < side * side) node + side else null }) |maybe| if (maybe) |other| {
        try rows.appendSlice(gpa, &.{ .from(node), .from(other) });
        try columns.appendSlice(gpa, &.{ .from(other), .from(node) });
    };
    var assembly = try core.pattern.build(gpa, side * side, rows.items, columns.items);
    defer assembly.deinit(gpa);
    for ([_]@import("symbolic.zig").Ordering{ .minimum_degree, .nested_dissection }) |ordering| {
        var symbolic: Symbolic = try .init(gpa, assembly.pattern, ordering);
        defer symbolic.deinit(gpa);
        try testing.expect(symbolic.counts.pairs >= pairs_a_worker * workers_most);
        const n = symbolic.n;
        const sizes = [_]usize{ symbolic.lower_steps.len, symbolic.upper_steps.len, n };
        const stored = sizes[0] + sizes[1] + sizes[2];
        const memory = try gpa.alloc(f64, 2 * stored + n + symbolic.step_of_slot.len);
        defer gpa.free(memory);
        var rest = memory;
        const both = [2][]f64{ core.take(&rest, stored), core.take(&rest, stored) };
        const work = core.take(&rest, n);
        const values = rest;
        for ([_]u32{ 1, 3, 4 }) |workers| {
            var pool: exec.Pool = try .init(gpa, testing.io, workers);
            defer pool.deinit(gpa);
            var crew: Crew(4) = (try Crew(4).init(gpa, &symbolic)).?;
            defer crew.deinit(gpa);
            try crew.gather(gpa, &symbolic, &pool);
            for (0..4) |round| {
                for (values) |*value| value.* = random.float(f64) - 0.5;
                if (round % 3 != 1) for (0..n) |step| {
                    const column = symbolic.column_of_step[step];
                    for (symbolic.column_starts[column]..symbolic.column_starts[column + 1]) |slot| if (symbolic.step_of_slot[slot] == step) {
                        values[slot] = 6;
                    };
                };
                if (round == 3) values[random.uintLessThan(usize, values.len)] = std.math.nan(f64);
                var estimates: [2][2]f64 = undefined;
                var failed: [2]bool = undefined;
                for (both, 0..) |plane, which| {
                    @memset(plane, 0);
                    const planes = .{ .lower = plane[0..sizes[0]], .upper = plane[sizes[0]..][0..sizes[1]], .diagonal = plane[sizes[0] + sizes[1] ..], .work = work };
                    failed[which] = if (which == 0)
                        replay.refactorLanes(Lanes(f64, 1), &symbolic, values, planes, estimates[0][0..1], estimates[0][1..2], n, 1, 0, 1e-3, 1e-13)
                    else
                        crew.refactor(&symbolic, values, .{ .lower = planes.lower, .upper = planes.upper, .diagonal = planes.diagonal }, estimates[1][0..1], estimates[1][1..2], 1e-3, 1e-13, &pool);
                }
                try testing.expectEqual(failed[0], failed[1]);
                try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(both[0]), std.mem.sliceAsBytes(both[1]));
                try testing.expectEqualSlices(u8, std.mem.asBytes(&estimates[0]), std.mem.asBytes(&estimates[1]));
                for (crew.room) |entry| try testing.expectEqual(@as(f64, 0), entry);
            }
        }
    }
}
