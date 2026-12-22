//! The parallel factor of one circuit (W3, item 3): a frozen structure,
//! its units (`tile.Plan`), a worker count and the pool's fork-and-join
//! cost in; a schedule out, once per structure; then per refactor of one
//! real lane the factor `tile.refactor` writes, bit for bit, on the pool.
//! Every entry of L and U lies on a path of the elimination tree
//! (`etree.zig`), so the steps of disjoint subtrees never read each
//! other's columns: phase one hands whole subtrees to the workers, each
//! factoring its own in step order with a work and tile plane of its own
//! (independent subtrees, ESpice's `subtree.zig`). The steps left above
//! them (the separators and their fronts) are the tail: after the join the
//! workers take its units by ticket in step order, a unit waiting only for
//! the units its source runs lie in before taking each run, so the panels
//! of one wide front take their sources from below at once and their own
//! front one after another (the parent fronts split by panel). Every unit
//! runs the serial body on final sources, so the bytes are the serial
//! factor's whatever the schedule; what each worker gathers for the
//! estimates is a maximum, a minimum or an OR, merged in worker order.
//! Cites: ESpice `development` `src/solver/subtree.zig` (phases of
//! independent subtrees dealt largest first, a ticketed tail with done
//! stamps) at a5364cd; Geist and Ng, "Task scheduling for parallel sparse
//! Cholesky factorization", 1989 (the subtree-to-worker split); Liu 1990
//! (the elimination tree); docs/DECISIONS.md K27.
//!
//! Contents:
//! - `pub const workers_max`: the most workers a schedule spreads over.
//! - `pub const Options = struct`: what a schedule must beat.
//! - `pub const Schedule = struct`: one structure's split over the workers.
//!     - `pub fn init(gpa: Allocator, symbolic: *const Symbolic, workers: u32, options: Options) Allocator.Error!?Schedule`
//!     - `pub fn assign(schedule: *Schedule, gpa: Allocator, symbolic: *const Symbolic, plan: anytype, width: usize) Allocator.Error!bool`
//!     - `pub fn deinit(schedule: *Schedule, gpa: Allocator) void`
//! - `pub fn refactor(comptime T: type, comptime width: comptime_int, schedule: *Schedule, tables: *const Symbolic, plan: *const tile.Plan(width), values: []const T, planes: anytype, condition: []T, growth: []T, relative: f64, absolute: f64, pool: *exec.Pool) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const Lanes = core.lanes.Lanes;
const take = core.take;
const etree = @import("etree.zig");
const replay = @import("replay.zig");
const tile = @import("tile.zig");
const Symbolic = @import("symbolic.zig").Symbolic;

/// The most workers a schedule spreads over.
pub const workers_max = 64;

/// What a schedule must beat, in multiply-subtract pairs of the serial
/// factor: one run of the pool (waking the workers and joining them,
/// read from the machine file and priced at its factor rate), and the
/// share of the serial time the schedule must save.
pub const Options = struct {
    /// One fork and join of the pool, in pairs. Every worker's phase-one
    /// work must exceed it.
    fork_join_pairs: u64,
    /// The serial time over the modelled parallel time must reach this.
    speedup_min: f64 = 1.2,
};

/// One structure's factor split over `workers` workers: phase one's
/// subtrees and the tail, as steps (`init`), then as units of a tile plan
/// built with `breaks` (`assign`).
pub const Schedule = struct {
    workers: u32,
    options: Options,
    /// Per step: whether a unit must start there, so no unit holds steps
    /// of two tasks or of a task and the tail: `tile.Plan.init`'s `breaks`.
    breaks: []bool,
    /// Per step: its subtree task, or `tail`.
    task_of_step: []u32,
    /// Per task: its worker.
    worker_of_task: []u32,
    /// Phase one, after `assign`: worker `w` factors units
    /// `worker_units[worker_starts[w] .. worker_starts[w + 1]]`, ascending.
    worker_starts: []u32 = &.{},
    worker_units: []u32 = &.{},
    /// The tail's units, ascending: taken by ticket after phase one.
    tail_units: []u32 = &.{},
    /// Per step: its unit.
    unit_of_step: []u32 = &.{},
    /// Per unit: the stamp of the last refactor that finished it.
    done: []std.atomic.Value(u32) = &.{},
    stamp: u32 = 0,
    /// Whether the tail runs on every worker by ticket, or on the caller alone.
    piped: bool = false,
    /// Workers 1 and up: a work plane and a tile plane each, zero between factors.
    scratch: []f64 = &.{},
    /// The model's serial time over its parallel time.
    speedup: f64 = 0,

    /// A step of no task.
    pub const tail: u32 = std.math.maxInt(u32);

    /// Splits `symbolic`'s elimination tree into subtrees for `workers`
    /// workers: every step whose subtree costs more than a share of the
    /// factor (`tasks_per_worker` shares a worker) joins the tail, and
    /// the subtrees below them are dealt largest first to the least loaded
    /// worker.
    /// Null when there are fewer subtrees than workers or a worker's
    /// share is below `options.fork_join_pairs`. A step's cost is its
    /// pairs plus `column_pairs`. Allocates from `gpa`; the caller owns
    /// the result and must `deinit` it with `gpa`.
    /// Asserts that there are two workers at least and `workers_max` at most.
    pub fn init(gpa: Allocator, symbolic: *const Symbolic, workers: u32, options: Options) Allocator.Error!?Schedule {
        assert(workers >= 2 and workers <= workers_max);
        const n = symbolic.n;
        const words = try gpa.alloc(u32, 4 * @as(usize, n) + symbolic.step_of_slot.len);
        defer gpa.free(words);
        var rest = words;
        const parent = take(&rest, n);
        const first_child = take(&rest, n);
        const next_sibling = take(&rest, n);
        const stack = take(&rest, n);
        const step_of_slot = take(&rest, symbolic.step_of_slot.len);
        @memcpy(step_of_slot, symbolic.step_of_slot);
        try etree.parents(gpa, symbolic.column_starts, step_of_slot, symbolic.column_of_step, parent);
        const below = try gpa.alloc(u64, n);
        defer gpa.free(below);
        var total: u64 = 0;
        for (0..n) |step| below[step] = stepCost(symbolic, @intCast(step));
        for (0..n) |step| {
            total += stepCost(symbolic, @intCast(step));
            if (parent[step] != etree.none) below[parent[step]] += below[step];
        }
        @memset(first_child, etree.none);
        var step = n;
        while (step > 0) {
            step -= 1;
            if (parent[step] == etree.none) continue;
            next_sibling[step] = first_child[parent[step]];
            first_child[parent[step]] = @intCast(step);
        }

        // The tasks: every subtree within the share whose parent is above
        // it (a root too), and a leaf above it; the steps above them are the tail.
        var tasks: std.ArrayList(u32) = .empty;
        defer tasks.deinit(gpa);
        const share = total / (@as(u64, workers) * tasks_per_worker);
        for (parent, 0..) |up, root| {
            const splits = below[root] > share and first_child[root] != etree.none;
            const under_split = up == etree.none or (below[up] > share and first_child[up] != etree.none);
            if (!splits and under_split) try tasks.append(gpa, @intCast(root));
        }
        if (tasks.items.len < workers) return null;

        // Largest first to the least loaded worker.
        std.mem.sortUnstable(u32, tasks.items, below, struct {
            fn costlier(cost: []const u64, a: u32, b: u32) bool {
                return cost[a] > cost[b] or (cost[a] == cost[b] and a < b);
            }
        }.costlier);
        var loads: [workers_max]u64 = @splat(0);
        const worker_of_task = try gpa.alloc(u32, tasks.items.len);
        errdefer gpa.free(worker_of_task);
        for (tasks.items, worker_of_task) |root, *worker| {
            var least: u32 = 0;
            for (1..workers) |other| if (loads[other] < loads[least]) {
                least = @intCast(other);
            };
            loads[least] += below[root];
            worker.* = least;
        }
        for (loads[0..workers]) |load| if (load < options.fork_join_pairs) {
            gpa.free(worker_of_task);
            return null;
        };

        const task_of_step = try gpa.alloc(u32, n);
        errdefer gpa.free(task_of_step);
        @memset(task_of_step, tail);
        for (tasks.items, 0..) |root, task| {
            // The subtree below `root`, depth first.
            var depth: usize = 0;
            stack[0] = root;
            while (true) {
                const top = stack[depth];
                task_of_step[top] = @intCast(task);
                var child = first_child[top];
                if (child != etree.none) {
                    first_child[top] = etree.none;
                    while (child != etree.none) : (child = next_sibling[child]) {
                        depth += 1;
                        stack[depth] = child;
                    }
                    continue;
                }
                if (depth == 0) break;
                depth -= 1;
            }
        }
        const breaks = try gpa.alloc(bool, n);
        for (breaks, 0..) |*here, at| here.* = at > 0 and task_of_step[at] != task_of_step[at - 1];
        return .{ .workers = workers, .options = options, .breaks = breaks, .task_of_step = task_of_step, .worker_of_task = worker_of_task };
    }

    /// Lays the schedule on `plan`'s units (a `tile.Plan` built with
    /// `breaks`, of tile width `width`): each worker's units, the tail's,
    /// the done stamps and the workers' planes; then prices the tail run
    /// on every worker (a unit waits for the tail units its sources lie
    /// in) and on the caller alone, takes the cheaper, and returns whether
    /// the whole beats the serial factor by `options.speedup_min`.
    /// Allocates from `gpa`; on an error the caller still owns the
    /// schedule and must `deinit` it. Asserts that no unit holds steps of
    /// two tasks.
    pub fn assign(schedule: *Schedule, gpa: Allocator, symbolic: *const Symbolic, plan: anytype, width: usize) Allocator.Error!bool {
        const n = symbolic.n;
        const workers = schedule.workers;
        const units = plan.unitCount();
        schedule.unit_of_step = try gpa.alloc(u32, n);
        for (0..units) |unit| {
            const task = schedule.task_of_step[plan.unit_starts[unit]];
            for (plan.unit_starts[unit]..plan.unit_starts[unit + 1]) |step| {
                assert(schedule.task_of_step[step] == task);
                schedule.unit_of_step[step] = @intCast(unit);
            }
        }
        schedule.worker_starts = try gpa.alloc(u32, workers + 1);
        @memset(schedule.worker_starts, 0);
        var tail_count: usize = 0;
        for (0..units) |unit| {
            const task = schedule.task_of_step[plan.unit_starts[unit]];
            if (task == tail) tail_count += 1 else schedule.worker_starts[schedule.worker_of_task[task] + 1] += 1;
        }
        for (1..workers + 1) |at| schedule.worker_starts[at] += schedule.worker_starts[at - 1];
        schedule.worker_units = try gpa.alloc(u32, units - tail_count);
        schedule.tail_units = try gpa.alloc(u32, tail_count);
        var fill: [workers_max]u32 = undefined;
        @memcpy(fill[0..workers], schedule.worker_starts[0..workers]);
        var tails: usize = 0;
        for (0..units) |unit| {
            const task = schedule.task_of_step[plan.unit_starts[unit]];
            if (task == tail) {
                schedule.tail_units[tails] = @intCast(unit);
                tails += 1;
                continue;
            }
            const worker = schedule.worker_of_task[task];
            schedule.worker_units[fill[worker]] = @intCast(unit);
            fill[worker] += 1;
        }
        schedule.done = try gpa.alloc(std.atomic.Value(u32), units);
        @memset(schedule.done, .init(0));
        schedule.scratch = try gpa.alloc(f64, (workers - 1) * @as(usize, n) * (1 + width));
        @memset(schedule.scratch, 0);

        // The model: phase one, then the tail on every worker or the caller.
        const finish = try gpa.alloc(u64, units);
        defer gpa.free(finish);
        var serial: u64 = 0;
        var phase_one: u64 = 0;
        for (0..workers) |worker| {
            var load: u64 = 0;
            for (schedule.worker_units[schedule.worker_starts[worker]..schedule.worker_starts[worker + 1]]) |unit| load += unitCost(symbolic, plan, unit);
            phase_one = @max(phase_one, load);
            serial += load;
        }
        var free: [workers_max]u64 = @splat(0);
        var tail_serial: u64 = 0;
        var tail_piped: u64 = 0;
        for (schedule.tail_units) |unit| {
            const cost = unitCost(symbolic, plan, unit);
            tail_serial += cost;
            // Waiting: the latest tail unit a source lies in; the work from the phase-one sources goes first.
            var ready: u64 = 0;
            var early: u64 = 0;
            for (plan.unit_starts[unit]..plan.unit_starts[unit + 1]) |step| for (symbolic.upper_steps[symbolic.upper_starts[step]..symbolic.upper_starts[step + 1]]) |earlier| {
                const source = schedule.unit_of_step[earlier];
                if (source == unit) continue;
                if (schedule.task_of_step[earlier] == tail) ready = @max(ready, finish[source]) else early += lowerCount(symbolic, earlier);
            };
            var least: usize = 0;
            for (1..workers) |other| if (free[other] < free[least]) {
                least = other;
            };
            finish[unit] = @max(free[least] + early, ready) + (cost - @min(cost, early));
            free[least] = finish[unit];
            tail_piped = @max(tail_piped, finish[unit]);
        }
        serial += tail_serial;
        schedule.piped = tail_piped + schedule.options.fork_join_pairs < tail_serial;
        const parallel_time = phase_one + schedule.options.fork_join_pairs + if (schedule.piped) tail_piped + schedule.options.fork_join_pairs else tail_serial;
        schedule.speedup = @as(f64, @floatFromInt(serial)) / @as(f64, @floatFromInt(@max(parallel_time, 1)));
        return schedule.speedup >= schedule.options.speedup_min;
    }

    /// Frees every array with the `gpa` that built it.
    pub fn deinit(schedule: *Schedule, gpa: Allocator) void {
        gpa.free(schedule.breaks);
        gpa.free(schedule.task_of_step);
        gpa.free(schedule.worker_of_task);
        gpa.free(schedule.worker_starts);
        gpa.free(schedule.worker_units);
        gpa.free(schedule.tail_units);
        gpa.free(schedule.unit_of_step);
        gpa.free(schedule.done);
        gpa.free(schedule.scratch);
        schedule.* = undefined;
    }
};

/// Refactors one real lane of `T` (f64, the workers' planes' float) as
/// `tile.refactor` does, bit for bit,
/// on `pool`: phase one's subtrees on the workers, then the tail by ticket
/// on every worker or on the caller alone, as `schedule` says. `planes`
/// is worker 0's, as `tile.refactor` takes it; the other workers use the
/// schedule's planes. Returns whether the factor is not to be used.
/// Asserts that the pool has the schedule's workers and the schedule its units.
pub fn refactor(comptime T: type, comptime width: comptime_int, schedule: *Schedule, tables: *const Symbolic, plan: *const tile.Plan(width), values: []const T, planes: anytype, condition: []T, growth: []T, relative: f64, absolute: f64, pool: *exec.Pool) bool {
    comptime assert(T == f64);
    assert(pool.workerCount() >= schedule.workers);
    assert(schedule.done.len == plan.unitCount());
    schedule.stamp +%= 1;
    if (schedule.stamp == 0) {
        @memset(schedule.done, .init(0));
        schedule.stamp = 1;
    }
    var estimates: [workers_max]replay.Estimates(Lanes(T, 1)) = @splat(.{});
    var ticket: std.atomic.Value(u32) = .init(0);
    const Context = struct {
        schedule: *const Schedule,
        tables: *const Symbolic,
        plan: *const tile.Plan(width),
        values: []const T,
        planes: @TypeOf(planes),
        estimates: *[workers_max]replay.Estimates(Lanes(T, 1)),
        ticket: *std.atomic.Value(u32),
        relative: f64,
        absolute: f64,

        fn own(context: *const @This(), worker: u32) @TypeOf(planes) {
            if (worker == 0) return context.planes;
            const n: usize = context.tables.n;
            const scratch = context.schedule.scratch[(worker - 1) * n * (1 + width) ..][0 .. n * (1 + width)];
            var mine = context.planes;
            mine.work = scratch[0..n];
            mine.tile = scratch[n..];
            return mine;
        }

        fn phaseOne(context: *const @This(), worker: u32, _: u32) void {
            const plan_ = context.plan;
            const mine = context.own(worker);
            const s = context.schedule;
            for (s.worker_units[s.worker_starts[worker]..s.worker_starts[worker + 1]]) |unit| {
                tile.factorUnit(T, width, context.tables, plan_, context.values, mine, &context.estimates[worker], unit, context.relative, context.absolute, replay.NoWait{});
                s.done[unit].store(s.stamp, .release);
            }
        }

        fn tailOnTickets(context: *const @This(), worker: u32, _: u32) void {
            const s = context.schedule;
            const mine = context.own(worker);
            const ready: Ready = .{ .schedule = s, .stamp = s.stamp };
            while (true) {
                const index = context.ticket.fetchAdd(1, .monotonic);
                if (index >= s.tail_units.len) break;
                const unit = s.tail_units[index];
                tile.factorUnit(T, width, context.tables, context.plan, context.values, mine, &context.estimates[worker], unit, context.relative, context.absolute, ready);
                s.done[unit].store(s.stamp, .release);
            }
        }
    };
    const context: Context = .{ .schedule = schedule, .tables = tables, .plan = plan, .values = values, .planes = planes, .estimates = &estimates, .ticket = &ticket, .relative = relative, .absolute = absolute };
    pool.run(schedule.workers, &context, Context.phaseOne);
    if (schedule.piped) {
        pool.run(schedule.workers, &context, Context.tailOnTickets);
    } else for (schedule.tail_units) |unit| {
        tile.factorUnit(T, width, tables, plan, values, planes, &estimates[0], unit, relative, absolute, replay.NoWait{});
    }
    for (estimates[1..schedule.workers]) |*other| estimates[0].merge(other);
    return estimates[0].finish(condition, growth, 0);
}

// ---- private ----

/// Subtrees a worker gets at least, so the largest-first deal can balance.
const tasks_per_worker = 4;

/// What a step costs beyond its pairs, in pairs: its scatter, pivot and
/// tests (the bench's thin factors run about 15 ns a step at 0.4 to 0.6 ns
/// a pair of thick ones).
const column_pairs = 32;

/// The tail's wait: a unit's source run is taken once every unit holding
/// a step of it carries this refactor's stamp.
const Ready = struct {
    schedule: *const Schedule,
    stamp: u32,

    /// Waits until steps `first ..= last` are final. Not bounded by a
    /// count: the lowest unfinished ticket waits on nothing unfinished, so
    /// every wait ends once the workers holding earlier tickets finish.
    pub inline fn waitSteps(ready: Ready, first: u32, last: u32) void {
        const unit_of_step = ready.schedule.unit_of_step;
        for (unit_of_step[first]..unit_of_step[last] + 1) |unit| {
            while (ready.schedule.done[unit].load(.acquire) != ready.stamp) std.atomic.spinLoopHint();
        }
    }
};

/// A step's cost in pairs: the pairs into its column and `column_pairs`.
fn stepCost(symbolic: *const Symbolic, step: u32) u64 {
    var cost: u64 = column_pairs;
    for (symbolic.upper_steps[symbolic.upper_starts[step]..symbolic.upper_starts[step + 1]]) |earlier| cost += lowerCount(symbolic, earlier);
    return cost;
}

/// A unit's cost in pairs: its steps'.
fn unitCost(symbolic: *const Symbolic, plan: anytype, unit: usize) u64 {
    var cost: u64 = 0;
    for (plan.unit_starts[unit]..plan.unit_starts[unit + 1]) |step| cost += stepCost(symbolic, @intCast(step));
    return cost;
}

fn lowerCount(symbolic: *const Symbolic, step: u32) u64 {
    return symbolic.lower_starts[step + 1] - symbolic.lower_starts[step];
}

// ---- tests ----

const testing = std.testing;

test "the parallel factor is bitwise the serial tile replay for every worker count, the tail on tickets and on the caller" {
    // Oracle: `tile.refactor` on one thread (itself bitwise the column walk, `tile.zig`).
    // Grids with a few random entries, under nested dissection (bushy trees, wide
    // separators: tiles in the tail) and minimum degree, at 2, 3 and 4 workers with no
    // fork-and-join price, so every structure splits; every L, U and pivot entry, both
    // estimates and the failure flag must match, also for values whose pivots fail.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x9a7a);
    const random = prng.random();
    const width = 8;
    var split: u32 = 0;
    var piped: u32 = 0;
    for (0..16) |draw| {
        const side: u32 = 8 + @as(u32, @intCast(draw % 9));
        const n = side * side;
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (0..n) |column| for (0..n) |row| {
            const distance = if (row > column) row - column else column - row;
            const neighbour = distance == side or (distance == 1 and row / side == column / side);
            if (distance == 0 or neighbour or random.float(f64) < 0.003) {
                try rows.append(gpa, .from(row));
                try columns.append(gpa, .from(column));
            }
        };
        var assembly = try core.pattern.build(gpa, n, rows.items, columns.items);
        defer assembly.deinit(gpa);
        var symbolic: Symbolic = try .init(gpa, assembly.pattern, if (draw % 2 == 0) .nested_dissection else .minimum_degree);
        defer symbolic.deinit(gpa);
        const values = try gpa.alloc(f64, symbolic.step_of_slot.len);
        defer gpa.free(values);
        for (values) |*value| value.* = 2 * random.float(f64) - 1;
        if (draw % 3 != 0) for (0..n) |step| {
            const column = symbolic.column_of_step[step];
            for (symbolic.column_starts[column]..symbolic.column_starts[column + 1]) |slot| {
                if (symbolic.step_of_slot[slot] == step) values[slot] = 12;
            }
        };
        const Planes = struct { lower: []f64, upper: []f64, diagonal: []f64, work: []f64, tile: []f64 };
        var planes: [2]Planes = undefined;
        for (&planes) |*made| made.* = .{
            .lower = try gpa.alloc(f64, symbolic.lower_steps.len),
            .upper = try gpa.alloc(f64, symbolic.upper_steps.len),
            .diagonal = try gpa.alloc(f64, n),
            .work = try gpa.alloc(f64, n),
            .tile = try gpa.alloc(f64, @as(usize, n) * width),
        };
        defer for (planes) |made| inline for (.{ made.lower, made.upper, made.diagonal, made.work, made.tile }) |plane| gpa.free(plane);
        for (2..5) |workers| {
            var schedule = (try Schedule.init(gpa, &symbolic, @intCast(workers), .{ .fork_join_pairs = 0, .speedup_min = 0 })) orelse continue;
            defer schedule.deinit(gpa);
            var plan: tile.Plan(width) = try .init(gpa, &symbolic, if (draw % 4 < 2) 0 else tile.lane_use_min, schedule.breaks);
            defer plan.deinit(gpa);
            try testing.expect(try schedule.assign(gpa, &symbolic, &plan, width));
            split += 1;
            var expected_estimates: [2]f64 = undefined;
            const expected = tile.refactor(f64, width, &symbolic, &plan, values, planes[0], expected_estimates[0..1], expected_estimates[1..2], 1e-3, 1e-13);
            var pool: exec.Pool = try .init(gpa, testing.io, @intCast(workers));
            defer pool.deinit(gpa);
            for ([_]bool{ true, false }) |on_tickets| {
                schedule.piped = on_tickets;
                piped += @intFromBool(on_tickets and schedule.tail_units.len > 1);
                for (0..2) |_| {
                    var estimates: [2]f64 = undefined;
                    const failed = refactor(f64, width, &schedule, &symbolic, &plan, values, planes[1], estimates[0..1], estimates[1..2], 1e-3, 1e-13, &pool);
                    try testing.expectEqual(expected, failed);
                    inline for (.{ "lower", "upper", "diagonal" }) |name| {
                        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(@field(planes[0], name)), std.mem.sliceAsBytes(@field(planes[1], name)));
                    }
                    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(&expected_estimates), std.mem.sliceAsBytes(&estimates));
                    for (schedule.scratch) |entry| try testing.expectEqual(@as(f64, 0), entry);
                }
            }
        }
    }
    try testing.expect(split >= 20);
    try testing.expect(piped >= 20);
}
