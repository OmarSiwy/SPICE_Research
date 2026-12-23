//! The Newton system's pull, one run of the team: a step-size plane, the
//! staged device cells and the tables of `grouping.zig` in; the Newton
//! matrix, the residual and the devices' charges out. A matrix entry is its
//! step-size value plus its conductance terms and, in a transient, plus the
//! lane's weight times its capacitance terms; an entry no iteration device
//! stamps is the step-size value plus zero, which gives it the bits a sum of no
//! terms gave, a negative zero included. A row of the residual is its product
//! of the step-size plane with the iterate, plus the constant part, plus the
//! devices' currents, and in a transient plus the lane's weight times the
//! devices' charges plus the step's history. Every list is summed from zero
//! in its own order, so the bytes are those of the sums written one after
//! another, whatever the width and the workers.
//!
//! With one lane eight destinations of one shape are summed side by side,
//! each lane of the vector another destination, its terms gathered; with
//! several, a destination at a time and the lanes of one entry adjacent. In both
//! a loop runs as long as the one before it. The two lists of a destination are
//! walked together. A supply's row sums its current and its charge over every
//! device on the rail, each addition waiting for the last: at one lane those
//! two chains run beside the groups, a few terms each time, and fill the
//! processor's idle additions instead of its time. Every slot and row has one owner, and the
//! workers take shares of equal work. Host only.
//! Cites: build brief 4.2 ("Two value planes") and 4.3;
//! research/campaign/machine/REPORT.md (`cm-groups`); docs/DECISIONS.md A1, GA1.
//!
//! Contents:
//! - `pub const Dynamics = enum`: what a step's past has to do with the system.
//! - `pub const Matrix = struct`, `pub const Residual = struct`, `pub const Charges = struct`: the planes read and written.
//! - `pub fn system(pool: *exec.Pool, width: exec.Width, dynamics: Dynamics, order: Order, stage: []const f64, weights: []const f64, matrix: ?Matrix, residual: ?Residual, lane_count: u32) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const grouping = @import("grouping.zig");
const reduce = @import("reduce.zig");
const staging = @import("device").staging;
const PullMap = staging.PullMap;
const Term = staging.Term;

const Table = grouping.Table;
const Order = grouping.Order;
const Run = grouping.Run;
const Lanes = core.lanes.Lanes;
const laneIndex = core.lanes.laneIndex;
const group = grouping.group;

/// Which system is pulled: a point at rest, without charges; a transient
/// step; or a step whose past is not known yet, its charges written but
/// left out of the residual.
pub const Dynamics = enum { rest, step, ahead };

/// The matrix: `base` holds the step-size value of every slot, `out` every entry of `table`.
pub const Matrix = struct { table: *const Table, base: []const f64, out: []f64 };

/// The residual: its product is the step-size plane `values` times `x`,
/// `offset` its constant part, one entry a row. `charges` is read unless at rest.
pub const Residual = struct { table: *const Table, values: []const f64, x: []const f64, offset: []const f64, charges: ?Charges, out: []f64 };

/// The devices' charges: the step-size devices' at zero in, all devices'
/// out, and the past's part of `dq/dt`, read in a step alone.
pub const Charges = struct { offset: []const f64, history: []const f64, out: []f64 };

/// Which plane a destination belongs to.
const Plane = enum { matrix, residual };

/// Terms a long sum moves on beside each row of a group's words: two
/// additions wait as long as eight terms side by side take.
const pace = 2;

/// What every worker is given.
const Context = struct {
    order: Order,
    stage: []const f64,
    weights: []const f64,
    matrix: ?Matrix,
    residual: ?Residual,
    lane_count: u32,
    active: u32,
};

/// Writes the entries and rows of `order`'s chunks: `(base + conductance
/// terms) + weight * capacitance terms`, and `(product + offset) +
/// currents`, in a step `+ (weight * charge + history)`, with each charge
/// `offset + its terms`. At rest there is no weight term. All planes hold
/// `lane_count` lanes an entry, adjacent. Allocates nothing. Asserts one
/// weight a lane, unless at rest, and the planes `order` and `dynamics` need.
pub fn system(pool: *exec.Pool, width: exec.Width, dynamics: Dynamics, order: Order, stage: []const f64, weights: []const f64, matrix: ?Matrix, residual: ?Residual, lane_count: u32) void {
    assert(lane_count >= 1);
    assert(stage.len % lane_count == 0);
    assert(dynamics == .rest or weights.len == lane_count);
    assert(order.work.len == order.refs.len + 1);
    if (residual) |rows| {
        assert(rows.out.len == rows.x.len and rows.out.len == rows.offset.len);
        assert(dynamics == .rest or rows.charges.?.out.len == rows.out.len);
        assert(dynamics != .step or rows.charges.?.history.len == rows.out.len);
    }
    if (order.refs.len == 0) return;
    // A worker for each chunk's worth of work, at most.
    const work = order.work[order.refs.len] - order.work[0];
    const active: u32 = @intCast(@min(pool.workerCount(), @max(1, work / grouping.work_per_chunk)));
    const context: Context = .{ .order = order, .stage = stage, .weights = weights, .matrix = matrix, .residual = residual, .lane_count = lane_count, .active = active };
    switch (dynamics) {
        inline else => |d| switch (width) {
            inline else => |w| systemAt(comptime w.lanes(), d, pool, &context),
        },
    }
}

// ---- private ----

/// `system` at width `W`.
fn systemAt(comptime W: usize, comptime dynamics: Dynamics, pool: *exec.Pool, context: *const Context) void {
    pool.run(context.active, context, struct {
        fn share(shared: *const Context, index: u32, _: u32) void {
            const end = cutAt(shared.order.work, index + 1, shared.active);
            const refs = shared.order.refs[cutAt(shared.order.work, index, shared.active)..end];
            var chain: Chain(dynamics) = .{ .shared = shared, .refs = refs };
            // Several lanes, and the scalar form, sum a long destination in its place.
            const apart = W > 1 and shared.lane_count == 1;
            if (apart) chain.open();
            for (refs) |ref| {
                if (ref.rows) chunk(W, dynamics, .residual, shared, ref.chunk, apart, &chain) else chunk(W, dynamics, .matrix, shared, ref.chunk, apart, &chain);
            }
            while (chain.run != null) chain.advance(std.math.maxInt(u32));
        }
    }.share);
}

/// The first chunk of share `index` of `active`: the one whose middle lies
/// past that part of the work. `work` is an order's, or a stretch of one.
fn cutAt(work: []const u64, index: u32, active: u32) usize {
    assert(index <= active);
    if (index == active) return work.len - 1;
    var low: usize = 0;
    var high = work.len - 1;
    while (low < high) {
        const middle = (low + high) / 2;
        const passed = work[middle] + work[middle + 1] - 2 * work[0];
        if (passed * active < 2 * index * (work[work.len - 1] - work[0])) low = middle + 1 else high = middle;
    }
    return low;
}

/// Chunk `index` of `plane`'s table: its stretches, then its runs, the
/// destinations of each in groups and then one at a time; its long ones
/// only if they are not `apart`. `chain` moves on beside every group.
fn chunk(comptime W: usize, comptime dynamics: Dynamics, comptime plane: Plane, shared: *const Context, index: usize, apart: bool, chain: *Chain(dynamics)) void {
    const lists = if (plane == .matrix) shared.matrix.?.table else shared.residual.?.table;
    const lanes = shared.lane_count;
    const wide_end = lanes / W * W;
    const part = lists.chunks[index];
    if (plane == .matrix) for (lists.bare[part.bare[0]..part.bare[1]]) |stretch| {
        plusZero(W, shared.matrix.?.base, @as(usize, stretch.from) * lanes, shared.matrix.?.out, @as(usize, stretch.to) * lanes, @as(usize, stretch.count) * lanes);
    };
    for (lists.runs[part.runs[0]..part.runs[if (apart) 1 else 2]]) |run| {
        const size = run.wordCount();
        const grouped = run.count / group * group;
        var first: usize = 0;
        while (first < grouped) : (first += group) {
            const at = run.first + first;
            const words = run.word + first * size;
            var member: usize = 0;
            if (W > 1 and lanes == 1) {
                while (member < group) : (member += W) destination(W, true, dynamics, plane, group, shared, lists, run, words, member, at, 0);
                if (chain.run != null) chain.advance(pace * size);
            } else while (member < group) : (member += 1) {
                var lane: usize = 0;
                while (lane < wide_end) : (lane += W) destination(W, false, dynamics, plane, group, shared, lists, run, words, member, at, lane);
                while (lane < lanes) : (lane += 1) destination(1, false, dynamics, plane, group, shared, lists, run, words, member, at, lane);
            }
        }
        while (first < run.count) : (first += 1) {
            const at = run.first + first;
            const words = run.word + first * size;
            var lane: usize = 0;
            while (lane < wide_end) : (lane += W) destination(W, false, dynamics, plane, 1, shared, lists, run, words, 0, at, lane);
            while (lane < lanes) : (lane += 1) destination(1, false, dynamics, plane, 1, shared, lists, run, words, 0, at, lane);
        }
    }
}

/// Destination `first + member` of `lists` at lanes `lane .. lane + W`,
/// or, `gathered`, the `W` destinations from it at their one lane. Word
/// `w` of a destination is word `words + w * stride + member` of the table.
inline fn destination(
    comptime W: usize,
    comptime gathered: bool,
    comptime dynamics: Dynamics,
    comptime plane: Plane,
    comptime stride: usize,
    shared: *const Context,
    lists: *const Table,
    run: Run,
    words: usize,
    member: usize,
    first: usize,
    lane: usize,
) void {
    const F = Lanes(f64, W);
    const each: Access(W, gathered) = .{ .lane = lane, .lanes = shared.lane_count };
    var word = words;
    var product = F.splat(0);
    if (plane == .residual) for (0..run.counts[0]) |_| {
        const rows = &shared.residual.?;
        product += each.load(rows.values, lists.words[word + member ..]) * each.load(rows.x, lists.words[word + stride + member ..]);
        word += 2 * stride;
    };
    // The two lists together, then what the longer has left.
    var sums: [2]F.V = @splat(F.splat(0));
    const second = word + run.counts[1] * stride;
    const both = @min(run.counts[1], run.counts[2]);
    for (0..both) |k| {
        sums[0] += each.term(stride, shared.stage, lists, word + k * stride, member);
        sums[1] += each.term(stride, shared.stage, lists, second + k * stride, member);
    }
    for (both..@max(both, run.counts[1])) |k| sums[0] += each.term(stride, shared.stage, lists, word + k * stride, member);
    for (both..@max(both, run.counts[2])) |k| sums[1] += each.term(stride, shared.stage, lists, second + k * stride, member);
    settle(W, gathered, dynamics, plane, shared, lists, first + member, lane, product, sums);
}

/// Writes destination `at` of `lists`, as `destination` counts lanes and
/// destinations, from its product and the sums of its two lists.
inline fn settle(
    comptime W: usize,
    comptime gathered: bool,
    comptime dynamics: Dynamics,
    comptime plane: Plane,
    shared: *const Context,
    lists: *const Table,
    at: usize,
    lane: usize,
    product: Lanes(f64, W).V,
    sums: [2]Lanes(f64, W).V,
) void {
    const F = Lanes(f64, W);
    const each: Access(W, gathered) = .{ .lane = lane, .lanes = shared.lane_count };
    const to = lists.to[at..];
    const weight = if (dynamics == .rest) {} else if (gathered) F.splat(shared.weights[0]) else F.load(shared.weights, lane);
    if (plane == .matrix) {
        var value = each.load(shared.matrix.?.base, lists.from[at..]) + sums[0];
        if (dynamics != .rest) value = value + weight * sums[1];
        return each.store(shared.matrix.?.out, to, value);
    }
    const rows = &shared.residual.?;
    var value = (product + each.load(rows.offset, to)) + sums[0];
    if (dynamics != .rest) {
        const charge = each.load(rows.charges.?.offset, to) + sums[1];
        each.store(rows.charges.?.out, to, charge);
        if (dynamics == .step) value = value + (weight * charge + each.load(rows.charges.?.history, to));
    }
    each.store(rows.out, to, value);
}

/// The long destinations of one worker's chunks at one lane, one after
/// another: a sum that waits for each of its additions, a few of which are
/// begun beside every group, so that the wait is spent on the groups.
fn Chain(comptime dynamics: Dynamics) type {
    return struct {
        shared: *const Context,
        /// The chunks whose long destinations are still to come, from run `skip` of the first's on.
        refs: []const Order.Ref,
        skip: u32 = 0,
        /// The destination being summed, null when none is left, and its table.
        run: ?Run = null,
        lists: *const Table = undefined,
        rows: bool = false,
        product: f64 = 0,
        /// Terms summed of each list, and their sums.
        done: u32 = 0,
        sums: [2]f64 = @splat(0),

        const Each = Access(1, false);

        /// Opens the next long destination, if one is left.
        fn open(chain: *@This()) void {
            chain.run = null;
            while (chain.refs.len > 0) {
                const ref = chain.refs[0];
                const lists = if (ref.rows) chain.shared.residual.?.table else chain.shared.matrix.?.table;
                const runs = lists.chunks[ref.chunk].runs;
                const next = runs[1] + chain.skip;
                if (next == runs[2]) {
                    chain.refs = chain.refs[1..];
                    chain.skip = 0;
                    continue;
                }
                chain.skip += 1;
                const run = lists.runs[next];
                assert(run.count == 1);
                chain.* = .{ .shared = chain.shared, .refs = chain.refs, .skip = chain.skip, .run = run, .lists = lists, .rows = ref.rows };
                if (ref.rows) for (0..run.counts[0]) |k| {
                    const pair = lists.words[run.word + 2 * k ..][0..2];
                    chain.product += chain.shared.residual.?.values[pair[0]] * chain.shared.residual.?.x[pair[1]];
                };
                return;
            }
        }

        /// Adds up to `steps` terms to each sum of the open destination; writes it when it has them all.
        fn advance(chain: *@This(), steps: usize) void {
            const run = chain.run.?;
            const each: Each = .{ .lane = 0, .lanes = 1 };
            const stage = chain.shared.stage;
            const lists = chain.lists;
            const first = run.word + 2 * @as(usize, run.counts[0]);
            const second = first + run.counts[1];
            const both = @min(run.counts[1], run.counts[2]);
            const longer = @intFromBool(run.counts[2] > run.counts[1]);
            var sums = chain.sums;
            if (chain.done < both) {
                const end = chain.done + @min(steps, both - chain.done);
                for (chain.done..end) |k| {
                    sums[0] += each.term(1, stage, lists, first + k, 0);
                    sums[1] += each.term(1, stage, lists, second + k, 0);
                }
                chain.done = @intCast(end);
            } else {
                const end = chain.done + @min(steps, @max(run.counts[1], run.counts[2]) - chain.done);
                const list = if (longer == 1) second else first;
                var sum = sums[longer];
                for (chain.done..end) |k| sum += each.term(1, stage, lists, list + k, 0);
                sums[longer] = sum;
                chain.done = @intCast(end);
            }
            chain.sums = sums;
            if (chain.done < @max(run.counts[1], run.counts[2])) return;
            if (chain.rows) {
                settle(1, false, dynamics, .residual, chain.shared, lists, run.first, 0, chain.product, sums);
            } else settle(1, false, dynamics, .matrix, chain.shared, lists, run.first, 0, 0, sums);
            chain.open();
        }
    };
}

/// How `W` values of a plane are reached: the lanes `lane ..` of one
/// entry, or, `gathered`, one lane of `W` entries.
fn Access(comptime W: usize, comptime gathered: bool) type {
    return struct {
        lane: usize,
        lanes: u32,

        const F = Lanes(f64, W);
        const Each = @This();

        inline fn load(each: Each, plane: []const f64, entries: []const u32) F.V {
            if (!gathered) return F.load(plane, laneIndex(entries[0], each.lane, each.lanes));
            var values: [W]f64 = undefined;
            for (&values, entries[0..W]) |*value, entry| value.* = plane[entry];
            return values;
        }

        inline fn store(each: Each, plane: []f64, entries: []const u32, values: F.V) void {
            if (!gathered) return F.store(plane, laneIndex(entries[0], each.lane, each.lanes), values);
            for (@as([W]f64, values), entries[0..W]) |value, entry| plane[entry] = value;
        }

        /// The staged cells that the words from `row + member` on name, a
        /// negated one's sign flipped. A row of a group is a multiple of `group`.
        inline fn term(each: Each, comptime stride: usize, stage: []const f64, lists: *const Table, row: usize, member: usize) F.V {
            const values = each.load(stage, lists.words[row + member ..]);
            const signs = if (stride == group) lists.signs[@divExact(row, group)] >> @intCast(member) else lists.signs[row / group] >> @intCast(row % group);
            if (!gathered) return reduce.signed(F, values, signs & 1 != 0);
            return F.select(@truncate(signs), -values, values);
        }
    };
}

/// `out[to ..] = base[from ..] + 0` for `count` elements, `W` at a time
/// and one at a time past the last full group.
fn plusZero(comptime W: usize, base: []const f64, from: usize, out: []f64, to: usize, count: usize) void {
    assert(from + count <= base.len);
    assert(to + count <= out.len);
    const wide_end = count / W * W;
    var element: usize = 0;
    while (element < wide_end) : (element += W) Lanes(f64, W).store(out, to + element, Lanes(f64, W).load(base, from + element) + Lanes(f64, W).splat(0));
    while (element < count) : (element += 1) out[to + element] = base[from + element] + 0;
}

comptime {
    // A group is a whole number of vectors at every width.
    for (std.enums.values(exec.Width)) |width| assert(group % width.lanes() == 0);
}

// ---- tests ----

test cutAt {
    // Oracle: the definition. The shares tile the chunks in order for every worker count, and
    // none is heavier than an even share by more than the heaviest chunk.
    const work = [_]u64{ 7, 10, 11, 60, 64, 65, 66, 90, 91 };
    const whole = work[work.len - 1] - work[0];
    for (1..12) |active| {
        var next: usize = 0;
        for (0..active) |index| {
            try std.testing.expectEqual(next, cutAt(&work, @intCast(index), @intCast(active)));
            next = cutAt(&work, @intCast(index + 1), @intCast(active));
        }
        try std.testing.expectEqual(work.len - 1, next);
        for (0..active) |index| {
            const share = work[cutAt(&work, @intCast(index + 1), @intCast(active))] - work[cutAt(&work, @intCast(index), @intCast(active))];
            try std.testing.expect(share <= whole / active + 49);
        }
    }
}

/// A random pull map of `count` segments of up to eighteen terms, one of `long`, over `cells` cells.
fn drawnMap(memory: std.mem.Allocator, random: std.Random, count: u32, cells: u32, long: u32) !PullMap {
    const starts = try memory.alloc(u32, count + 1);
    starts[0] = 0;
    for (starts[0..count], starts[1..], 0..) |start, *end, segment| end.* = start + if (segment == count / 3) long else random.uintAtMost(u32, 18);
    const terms = try memory.alloc(Term, starts[count]);
    for (terms) |*term| term.* = .{ .cell = @intCast(random.uintLessThan(u32, cells)), .negate = random.boolean() };
    return .{ .segment_starts = starts, .terms = terms };
}

/// `count` values over ten decades, signed, some zeros of either sign.
fn drawn(memory: std.mem.Allocator, random: std.Random, count: usize) ![]f64 {
    const values = try memory.alloc(f64, count);
    for (values) |*value| {
        const magnitude = if (random.uintLessThan(u8, 9) == 0) 0 else std.math.pow(f64, 10, 10 * random.float(f64) - 5);
        value.* = if (random.boolean()) magnitude else -magnitude;
    }
    return values;
}

/// The terms of segment `segment` of `map` one after another, from zero, at one lane.
fn summed(map: PullMap, segment: u32, stage: []const f64, lane: usize, lanes: usize) f64 {
    var total: f64 = 0;
    for (map.terms[map.segment_starts[segment]..map.segment_starts[segment + 1]]) |term| {
        const value = stage[laneIndex(term.cell, lane, lanes)];
        total += if (term.negate) -value else value;
    }
    return total;
}

test "eight lists side by side give the bits of each list summed alone, whatever the lanes, the width and the workers" {
    // Oracle: a reference implementation with plain scalar loops over the lists as they
    // were before they were laid out. Lists of 0 to 18 terms and one of 3,000, over several
    // chunks; entries over slots in a shuffled order, a third of them without a list and a
    // stretch of them long; a cut inside; a slot outside every chunk that is asked for keeps its NaN.
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    var prng: std.Random.DefaultPrng = .init(0x6a1);
    const random = prng.random();
    const slots = 9000;
    const segments = 6000;
    const rows = 5000;
    const cells = 7000;
    const none = grouping.Lists.none;
    const from = try memory.alloc(u32, slots);
    for (from, 0..) |*slot, entry| slot.* = @intCast(entry);
    random.shuffle(u32, from[0 .. slots / 2]);
    const segment_of = try memory.alloc(u32, slots);
    for (segment_of, 0..) |*segment, k| segment.* = if (k < segments) @intCast(k) else none;
    random.shuffle(u32, segment_of[0..7000]);
    const maps = [4]PullMap{
        try drawnMap(memory, random, segments, cells, 3000), try drawnMap(memory, random, segments, cells, 2000),
        try drawnMap(memory, random, rows, cells, 3000),     try drawnMap(memory, random, rows, cells, 3001),
    };
    // Up to five products a row, their columns ascending.
    const starts = try memory.alloc(u32, rows + 1);
    starts[0] = 0;
    for (starts[0..rows], starts[1..]) |start, *end| end.* = start + random.uintAtMost(u32, 5);
    const pairs = try memory.alloc([2]u32, starts[rows]);
    for (pairs, 0..) |*pair, k| pair.* = .{ random.uintLessThan(u32, slots), @intCast(k % rows) };
    const product_slots = try memory.alloc(u32, pairs.len);
    const product_columns = try memory.alloc(u32, pairs.len);
    for (pairs, product_slots, product_columns) |pair, *slot, *column| slot.*, column.* = pair;
    const own = try memory.alloc(u32, rows);
    for (own, 0..) |*row, k| row.* = @intCast(k);

    const cut = 8200;
    const matrix_table = try grouping.build(memory, std.testing.allocator, .{ .from = from, .segment_of = segment_of, .first = maps[0], .second = maps[1] }, &.{ cut, slots });
    const row_table = try grouping.build(memory, std.testing.allocator, .{ .from = own, .segment_of = own, .first = maps[2], .second = maps[3], .products = .{ .starts = starts, .slots = product_slots, .columns = product_columns } }, &.{rows});
    const order = try grouping.inOrder(memory, matrix_table, row_table);
    const always = matrix_table.chunk_ends[0] + row_table.chunks.len;
    try std.testing.expect(matrix_table.chunk_ends[0] >= 3 and row_table.chunks.len >= 3);

    for ([_]u32{ 1, 3, 8 }) |lanes| {
        const stage = try drawn(memory, random, cells * lanes);
        const base = try drawn(memory, random, slots * lanes);
        const weights = try drawn(memory, random, lanes);
        var planes: [4][]f64 = undefined;
        for (&planes) |*plane| plane.* = try drawn(memory, random, rows * lanes);
        const x, const offset, const charge_offset, const history = planes;
        for (std.enums.values(Dynamics)) |dynamics| for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
            var pool: exec.Pool = try .init(std.testing.allocator, std.testing.io, workers);
            defer pool.deinit(std.testing.allocator);
            var out: [3][]f64 = undefined;
            for (&out, [3]u32{ slots, rows, rows }) |*plane, count| {
                plane.* = try memory.alloc(f64, count * lanes);
                @memset(plane.*, std.math.nan(f64));
            }
            const matrix: Matrix = .{ .table = &matrix_table, .base = base, .out = out[0] };
            const residual: Residual = .{ .table = &row_table, .values = base, .x = x, .offset = offset, .charges = if (dynamics == .rest) null else .{ .offset = charge_offset, .history = history, .out = out[2] }, .out = out[1] };
            const given = if (dynamics == .rest) &.{} else weights;
            for ([_]bool{ false, true }) |past| {
                if (past) {
                    system(&pool, width, dynamics, order.stretch(always, order.refs.len), stage, given, matrix, null, lanes);
                } else system(&pool, width, dynamics, order.stretch(0, always), stage, given, matrix, residual, lanes);
                for (from, 0..) |slot, entry| for (0..lanes) |lane| {
                    const got = out[0][laneIndex(entry, lane, lanes)];
                    if (entry >= cut and !past) {
                        try std.testing.expect(std.math.isNan(got));
                        continue;
                    }
                    const segment = segment_of[slot];
                    var want = base[laneIndex(slot, lane, lanes)] + if (segment == none) 0 else summed(maps[0], segment, stage, lane, lanes);
                    if (dynamics != .rest and segment != none) want = want + weights[lane] * summed(maps[1], segment, stage, lane, lanes);
                    try std.testing.expectEqual(@as(u64, @bitCast(want)), @as(u64, @bitCast(got)));
                };
            }
            for (0..rows) |row| for (0..lanes) |lane| {
                const at = laneIndex(row, lane, lanes);
                var product: f64 = 0;
                for (pairs[starts[row]..starts[row + 1]]) |pair| product += base[laneIndex(pair[0], lane, lanes)] * x[laneIndex(pair[1], lane, lanes)];
                var want = (product + offset[at]) + summed(maps[2], @intCast(row), stage, lane, lanes);
                if (dynamics != .rest) {
                    const charge = charge_offset[at] + summed(maps[3], @intCast(row), stage, lane, lanes);
                    try std.testing.expectEqual(@as(u64, @bitCast(charge)), @as(u64, @bitCast(out[2][at])));
                    if (dynamics == .step) want = want + (weights[lane] * charge + history[at]);
                }
                try std.testing.expectEqual(@as(u64, @bitCast(want)), @as(u64, @bitCast(out[1][at])));
            };
        };
    }
}
