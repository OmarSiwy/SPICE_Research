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
//! walked together: a supply's row sums its current and its charge over every
//! device on the rail, each addition waiting for the last, and two such
//! chains take the time of one. Every slot and row has one owner, and the
//! workers take shares of equal work. Host only.
//! Cites: build brief 4.2 ("Two value planes") and 4.3;
//! research/campaign/machine/REPORT.md (`cm-groups`); docs/DECISIONS.md A1, GA1.
//!
//! Contents:
//! - `pub const Dynamics = enum`: what a step's past has to do with the system.
//! - `pub const Matrix = struct`, `pub const Residual = struct`, `pub const Charges = struct`: the planes read and written.
//! - `pub fn system(pool: *exec.Pool, width: exec.Width, dynamics: Dynamics, order: Order, stage: []const f64, weights: []const f64, matrix: Matrix, residual: ?Residual, lane_count: u32) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const grouping = @import("grouping.zig");
const reduce = @import("reduce.zig");
const Term = @import("device").staging.Term;

/// The lists the pull walks, eight of one shape side by side, built once per topology.
pub const table = @import("pull/table.zig");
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

/// What every worker is given.
const Context = struct {
    order: Order,
    stage: []const f64,
    weights: []const f64,
    matrix: Matrix,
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
pub fn system(pool: *exec.Pool, width: exec.Width, dynamics: Dynamics, order: Order, stage: []const f64, weights: []const f64, matrix: Matrix, residual: ?Residual, lane_count: u32) void {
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
            for (shared.order.refs[cutAt(shared.order.work, index, shared.active)..end]) |ref| {
                if (ref.rows) chunk(W, dynamics, .residual, shared, ref.chunk) else chunk(W, dynamics, .matrix, shared, ref.chunk);
            }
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
/// destinations of each in groups and then one at a time.
fn chunk(comptime W: usize, comptime dynamics: Dynamics, comptime plane: Plane, shared: *const Context, index: usize) void {
    const lists = if (plane == .matrix) shared.matrix.table else shared.residual.?.table;
    const lanes = shared.lane_count;
    const wide_end = lanes / W * W;
    const part = lists.chunks[index];
    if (plane == .matrix) for (lists.bare[part.bare[0]..part.bare[1]]) |stretch| {
        plusZero(W, shared.matrix.base, @as(usize, stretch.from) * lanes, shared.matrix.out, @as(usize, stretch.to) * lanes, @as(usize, stretch.count) * lanes);
    };
    for (lists.runs[part.runs[0]..part.runs[1]]) |run| {
        const size = run.wordCount();
        const grouped = run.count / group * group;
        var first: usize = 0;
        while (first < grouped) : (first += group) {
            const words = lists.words[run.word + first * size ..][0 .. group * size];
            var member: usize = 0;
            if (W > 1 and lanes == 1) {
                while (member < group) : (member += W) destination(W, true, dynamics, plane, group, shared, lists, run, words, member, run.first + first + member, 0);
            } else while (member < group) : (member += 1) {
                var lane: usize = 0;
                while (lane < wide_end) : (lane += W) destination(W, false, dynamics, plane, group, shared, lists, run, words, member, run.first + first + member, lane);
                while (lane < lanes) : (lane += 1) destination(1, false, dynamics, plane, group, shared, lists, run, words, member, run.first + first + member, lane);
            }
        }
        while (first < run.count) : (first += 1) {
            const words = lists.words[run.word + first * size ..][0..size];
            var lane: usize = 0;
            while (lane < wide_end) : (lane += W) destination(W, false, dynamics, plane, 1, shared, lists, run, words, 0, run.first + first, lane);
            while (lane < lanes) : (lane += 1) destination(1, false, dynamics, plane, 1, shared, lists, run, words, 0, run.first + first, lane);
        }
    }
}

/// Destination `at` of `lists` at lanes `lane .. lane + W`, or, `gathered`,
/// destinations `at .. at + W` at their one lane. Word `w` of a
/// destination is `words[w * stride + member]`.
inline fn destination(
    comptime W: usize,
    comptime gathered: bool,
    comptime dynamics: Dynamics,
    comptime plane: Plane,
    comptime stride: usize,
    shared: *const Context,
    lists: *const Table,
    run: Run,
    words: []const u32,
    member: usize,
    at: usize,
    lane: usize,
) void {
    const F = Lanes(f64, W);
    const each: Access(W, gathered) = .{ .lane = lane, .lanes = shared.lane_count };
    const from = lists.from[at..];
    const to = lists.to[at..];
    var word = member;
    var product = F.splat(0);
    if (plane == .residual) for (0..run.counts[0]) |_| {
        product += each.load(shared.residual.?.values, words[word..]) * each.load(shared.residual.?.x, words[word + stride ..]);
        word += 2 * stride;
    };
    // The two lists together, then what the longer has left.
    var sums: [2]F.V = @splat(F.splat(0));
    const second = word + run.counts[1] * stride;
    const both = @min(run.counts[1], run.counts[2]);
    for (0..both) |k| {
        sums[0] += each.term(shared.stage, words[word + k * stride ..]);
        sums[1] += each.term(shared.stage, words[second + k * stride ..]);
    }
    for (both..@max(both, run.counts[1])) |k| sums[0] += each.term(shared.stage, words[word + k * stride ..]);
    for (both..@max(both, run.counts[2])) |k| sums[1] += each.term(shared.stage, words[second + k * stride ..]);

    const weight = if (dynamics == .rest) {} else if (gathered) F.splat(shared.weights[0]) else F.load(shared.weights, lane);
    if (plane == .matrix) {
        var value = each.load(shared.matrix.base, from) + sums[0];
        if (dynamics != .rest) value = value + weight * sums[1];
        return each.store(shared.matrix.out, to, value);
    }
    const rows = shared.residual.?;
    var value = (product + each.load(rows.offset, to)) + sums[0];
    if (dynamics != .rest) {
        const charge = each.load(rows.charges.?.offset, to) + sums[1];
        each.store(rows.charges.?.out, to, charge);
        if (dynamics == .step) value = value + (weight * charge + each.load(rows.charges.?.history, to));
    }
    each.store(rows.out, to, value);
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

        /// The staged cells the terms at `words` name, a negated one's sign flipped.
        inline fn term(each: Each, stage: []const f64, words: []const u32) F.V {
            if (!gathered) {
                const only: Term = @bitCast(words[0]);
                return reduce.signed(F, F.load(stage, laneIndex(only.cell, each.lane, each.lanes)), only.negate);
            }
            var values: [W]f64 = undefined;
            for (&values, words[0..W]) |*value, word| value.* = stage[@as(Term, @bitCast(word)).cell];
            const wide: @Vector(W, u64) = @as(@Vector(W, u32), words[0..W].*);
            const signs = (wide >> @splat(31)) << @splat(63);
            return @bitCast(@as(@Vector(W, u64), @bitCast(values)) ^ signs);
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
    assert(@bitOffsetOf(Term, "negate") == 31);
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
