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
//! With one lane eight destinations are summed side by side, each lane of
//! the vectors another destination: a row of their terms is one load where
//! the cells are neighbours, and gathered where they are not. With several
//! lanes each destination has vectors of its own, the lanes of one entry
//! adjacent, and a row is read once for all eight. In both a loop runs as
//! long as the one before it. A supply's row sums its
//! current and its charge over every device on the rail, each addition
//! waiting for the last; the two are summed together, which takes the time
//! of one. Every slot and row has one owner, and the workers take shares of equal
//! work. Host only.
//! Cites: build brief 4.2 ("Two value planes") and 4.3;
//! research/campaign/machine/REPORT.md (`cm-groups`); docs/DECISIONS.md A1, GA1.
//!
//! Contents:
//! - `pub const Dynamics = enum`: what a step's past has to do with the system.
//! - `pub const Matrix = struct`, `pub const Residual = struct`, `pub const Charges = struct`: the planes read and written.
//! - `pub inline fn system(pool: *exec.Pool, width: exec.Width, dynamics: Dynamics, order: Order, stage: []const f64, weights: []const f64, matrix: ?Matrix, residual: ?Residual, lane_count: u32) void`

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
const Row = grouping.Row;
const Lanes = core.lanes.Lanes;
const laneIndex = core.lanes.laneIndex;
const group = grouping.group;

/// Which system is pulled: a point at rest, without charges; a transient
/// step; or a step whose past is not known yet, its charges written but
/// left out of the residual.
pub const Dynamics = enum { rest, step, ahead };

/// The matrix: `base` holds the step-size value of every slot, `out` every entry of `table`. `laid` has those of `table.laid`, and with `stands`
/// the entries that no device touches are in `out` already.
pub const Matrix = struct { table: *const Table, base: []const f64, out: []f64, laid: []const f64 = &.{}, stands: bool = false };

/// The residual: its product is the step-size plane `values` times `x`,
/// `offset` its constant part, one entry a row. `laid` has those of `table.laid`. `charges` is read unless at rest.
pub const Residual = struct { table: *const Table, values: []const f64, laid: []const f64 = &.{}, x: []const f64, offset: []const f64, charges: ?Charges, out: []f64 };

/// The devices' charges: the step-size devices' at zero in, all devices'
/// out, and the past's part of `dq/dt`, read in a step alone.
pub const Charges = struct { offset: []const f64, history: []const f64, out: []f64 };

/// Which plane a destination belongs to.
const Plane = enum { matrix, residual };

/// What the lanes of a vector are: destinations at one lane, or lanes of one.
const Across = enum { members, lanes };

/// One destination's own lists: its products' slots and columns, then the terms.
const Alone = struct { slots: []const u32, columns: []const u32, first: []const Term, second: []const Term };

/// Work under which a share is not worth another worker: some barriers'.
const share_least = 8192;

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
pub inline fn system(pool: *exec.Pool, width: exec.Width, dynamics: Dynamics, order: Order, stage: []const f64, weights: []const f64, matrix: ?Matrix, residual: ?Residual, lane_count: u32) void {
    assert(lane_count >= 1);
    assert(stage.len % lane_count == 0);
    assert(dynamics == .rest or weights.len == lane_count);
    assert(order.work.len == order.refs.len + 1);
    if (matrix) |slots| assert(slots.laid.len == slots.table.laid.len * lane_count);
    assert(dynamics == .step or (matrix == null or matrix.?.laid.len == 0) and (residual == null or residual.?.laid.len == 0));
    if (residual) |rows| {
        assert(rows.laid.len == rows.table.laid.len * lane_count);
        assert(rows.out.len == rows.x.len and rows.out.len == rows.offset.len);
        assert(dynamics == .rest or rows.charges.?.out.len == rows.out.len);
        assert(dynamics != .step or rows.charges.?.history.len == rows.out.len);
    }
    if (order.refs.len == 0) return;
    const work = order.work[order.refs.len] - order.work[0];
    const active: u32 = @intCast(@min(pool.workerCount(), @max(1, work / share_least)));
    const context: Context = .{ .order = order, .stage = stage, .weights = weights, .matrix = matrix, .residual = residual, .lane_count = lane_count, .active = active };
    switch (dynamics) {
        inline else => |d| switch (width.built()) {
            inline else => |w| systemAt(comptime w.lanes(), d, pool, &context),
        },
    }
}

// ---- private ----

/// `system` at width `W`.
fn systemAt(comptime W: usize, comptime dynamics: Dynamics, pool: *exec.Pool, context: *const Context) void {
    pool.run(context.active, context, struct {
        fn share(given: *const Context, index: u32, _: u32) void {
            // A copy nothing else names: read through `given`, each slice would be loaded again after every value written.
            var shared = given.*;
            const end = cutAt(shared.order.work, index + 1, shared.active);
            const refs = shared.order.refs[cutAt(shared.order.work, index, shared.active)..end];
            // One lane, as nearly every run has, is compiled for itself: no loop over lanes, no product in an index.
            inline for ([_]bool{ true, false }) |one_lane| if (one_lane == (given.lane_count == 1)) {
                if (one_lane) shared.lane_count = 1;
                for (refs) |ref| switch (ref.rows) {
                    inline else => |of_rows| {
                        const plane: Plane = if (of_rows) .residual else .matrix;
                        const is_laid = if (of_rows) shared.residual.?.laid.len > 0 else shared.matrix.?.laid.len > 0;
                        // Compiled apart: only a step's tables are ever laid.
                        if (dynamics == .step and is_laid) chunk(W, dynamics, plane, true, &shared, ref.chunk) else chunk(W, dynamics, plane, false, &shared, ref.chunk);
                    },
                };
            };
        }
    }.share);
}

/// The first chunk of share `index` of `active`: the one whose middle lies
/// past that part of the work. `work` is an order's, or a stretch of one.
fn cutAt(work: []const u64, index: u32, active: u32) usize {
    assert(index <= active);
    if (index % active == 0) return if (index == 0) 0 else work.len - 1;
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
/// destinations of each in groups or one at a time.
inline fn chunk(comptime W: usize, comptime dynamics: Dynamics, comptime plane: Plane, comptime is_laid: bool, shared: *const Context, index: usize) void {
    // The lanes' types of eight inlined destinations.
    @setEvalBranchQuota(80_000);
    const lists = &@as(Table, (if (plane == .matrix) shared.matrix.?.table else shared.residual.?.table).*);
    const lanes = shared.lane_count;
    const wide_end = lanes / W * W;
    const part = lists.chunks[index];
    if (plane == .matrix and !shared.matrix.?.stands) for (lists.bare[part.bare[0]..part.bare[1]]) |stretch| {
        plusZero(W, shared.matrix.?.base, @as(usize, stretch.from) * lanes, shared.matrix.?.out, @as(usize, stretch.to) * lanes, @as(usize, stretch.count) * lanes);
    };
    // From here on what the next group reads of it.
    var laid = if (is_laid) (if (plane == .matrix) shared.matrix.?.laid else shared.residual.?.laid)[@as(usize, part.laid) * lanes ..] else &.{};
    for (lists.runs[part.runs[0]..part.runs[1]]) |run| {
        var at: usize = run.first;
        var word: usize = run.word;
        const end = at + run.count;
        if (run.rows == Run.listed) {
            while (at < end) : ({
                at += 1;
                word += 1;
            }) {
                const own = listedAt(plane, lists, lists.words[word]);
                var lane: usize = 0;
                while (lane < wide_end) : (lane += W) alone(W, dynamics, plane, shared, lists, own, at, lane);
                while (lane < lanes) : (lane += 1) alone(1, dynamics, plane, shared, lists, own, at, lane);
            }
        } else while (at < end) : (at += group) {
            if (lanes == 1) {
                sideBySide(W, .members, dynamics, plane, is_laid, shared, lists, run, word, laid, at, 0);
            } else {
                var lane: usize = 0;
                while (lane < wide_end) : (lane += W) sideBySide(W, .lanes, dynamics, plane, is_laid, shared, lists, run, word, laid, at, lane);
                while (lane < lanes) : (lane += 1) sideBySide(1, .lanes, dynamics, plane, is_laid, shared, lists, run, word, laid, at, lane);
            }
            word += run.size;
            if (is_laid) laid = laid[run.counts[0] * group * lanes ..];
        }
    }
}

/// How many vectors hold a group: `W` members in each, or a vector of lanes for each member.
fn partsOf(comptime W: usize, comptime across: Across) usize {
    return if (across == .members) group / W else group;
}

/// A group of `lists`, destinations `at ..`, at one lane or at lanes `lane
/// .. lane + W`, its words from `first_word` on, and its laid values the first of `laid`: every row once, for all members.
inline fn sideBySide(comptime W: usize, comptime across: Across, comptime dynamics: Dynamics, comptime plane: Plane, comptime is_laid: bool, shared: *const Context, lists: *const Table, run: Run, first_word: usize, laid: []const f64, at: usize, lane: usize) void {
    const F = Lanes(f64, W);
    const parts = comptime partsOf(W, across);
    const lanes = shared.lane_count;
    const rows = lists.rows[run.rows..][0..run.rowCount()];
    var word = first_word;
    var sums: [3][parts]F.V = @splat(@splat(F.splat(0)));
    var next: usize = 0;
    const members = if (across == .members) W else 1;
    // A slot without a base has its devices' alone: their sum is no negative zero, so nothing added changes no bit.
    if (plane == .matrix and (!is_laid or run.counts[0] > 0)) inline for (&sums[0], 0..) |*sum, part| {
        sum.* = if (is_laid) F.load(laid, laneIndex(part * members, lane, lanes)) else take(W, across, shared.matrix.?.base, lists.from[at + part * members ..][0..members], lane, lanes);
    };
    if (plane == .matrix) next = 2 * run.counts[0];
    if (plane == .residual) while (next < 2 * run.counts[0]) : (next += 2) {
        const slots = if (is_laid) neighbours: {
            var values: [parts]F.V = undefined;
            inline for (&values, 0..) |*value, part| value.* = F.load(laid, laneIndex(next / 2 * group + part * members, lane, lanes));
            break :neighbours values;
        } else eight(W, across, shared.residual.?.values, lists.words, rows[next], &word, lane, lanes);
        const factors = eight(W, across, shared.residual.?.x, lists.words, rows[next + 1], &word, lane, lanes);
        inline for (&sums[0], slots, factors) |*sum, slot, factor| sum.* += slot * factor;
    };
    inline for (sums[1..], run.counts[1..]) |*sum, count| {
        // In registers while the loop runs.
        var total = sum.*;
        for (rows[next..][0..count]) |row| {
            const cells = eight(W, across, shared.stage, lists.words, row, &word, lane, lanes);
            inline for (&total, cells) |*one, cell| one.* += cell;
        }
        sum.* = total;
        next += count;
    }
    inline for (0..parts) |part| {
        settle(W, across, dynamics, plane, shared, lists, at + part * members, lane, sums[0][part], .{ sums[1][part], sums[2][part] });
    }
}

/// The group's values of one row of words of `plane`, a negated one's sign
/// flipped, in vectors as `partsOf` says; `word` moves past the row.
inline fn eight(comptime W: usize, comptime across: Across, plane: []const f64, words: []const u32, row: Row, word: *usize, lane: usize, lanes: usize) [partsOf(W, across)]Lanes(f64, W).V {
    const F = Lanes(f64, W);
    const members = if (across == .members) W else 1;
    var values: [partsOf(W, across)]F.V = undefined;
    const first = word.*;
    word.* = first + row.words();
    if (row == .straight) {
        const term: Term = @bitCast(words[first]);
        const cells = plane[laneIndex(term.cell, lane, lanes)..];
        inline for (&values, 0..) |*value, part| value.* = reduce.signed(F, F.load(cells, part * members * lanes), term.negate);
        return values;
    }
    const signs: u8 = @truncate(words[first + group]);
    inline for (&values, 0..) |*value, part| {
        const found = take(W, across, plane, words[first + part * members ..][0..members], lane, lanes);
        const negated = signs >> @intCast(part * members);
        value.* = if (W == 1 or across == .lanes) reduce.signed(F, found, negated & 1 != 0) else F.select(@truncate(negated), -found, found);
    }
    return values;
}

/// The lists of a destination in a listed run: segment `segment` of either pull map, and of a residual the products of that row.
inline fn listedAt(comptime plane: Plane, lists: *const Table, segment: usize) Alone {
    const by_row = if (plane == .residual) lists.products.? else grouping.Products{ .starts = &.{ 0, 0 }, .slots = &.{}, .columns = &.{} };
    const row = if (plane == .residual) segment else 0;
    return .{
        .slots = by_row.slots[by_row.starts[row]..by_row.starts[row + 1]],
        .columns = by_row.columns[by_row.starts[row]..by_row.starts[row + 1]],
        .first = lists.first.terms[lists.first.segment_starts[segment]..lists.first.segment_starts[segment + 1]],
        .second = lists.second.terms[lists.second.segment_starts[segment]..lists.second.segment_starts[segment + 1]],
    };
}

/// Destination `at` of `lists`, summed by itself at lanes `lane .. lane +
/// W` from its own lists: both together, then what the longer has left.
inline fn alone(comptime W: usize, comptime dynamics: Dynamics, comptime plane: Plane, shared: *const Context, lists: *const Table, own: Alone, at: usize, lane: usize) void {
    const F = Lanes(f64, W);
    const lanes = shared.lane_count;
    var product = if (plane == .matrix) take(W, .lanes, shared.matrix.?.base, lists.from[at..][0..1], lane, lanes) else F.splat(0);
    if (plane == .residual) for (own.slots, own.columns) |slot, column| {
        product += F.load(shared.residual.?.values, laneIndex(slot, lane, lanes)) * F.load(shared.residual.?.x, laneIndex(column, lane, lanes));
    };
    const first, const second = .{ own.first, own.second };
    const both = @min(first.len, second.len);
    var sums: [2]F.V = @splat(F.splat(0));
    for (first[0..both], second[0..both]) |one, other| {
        sums[0] += reduce.signed(F, F.load(shared.stage, laneIndex(one.cell, lane, lanes)), one.negate);
        sums[1] += reduce.signed(F, F.load(shared.stage, laneIndex(other.cell, lane, lanes)), other.negate);
    }
    for (first[both..]) |one| sums[0] += reduce.signed(F, F.load(shared.stage, laneIndex(one.cell, lane, lanes)), one.negate);
    for (second[both..]) |other| sums[1] += reduce.signed(F, F.load(shared.stage, laneIndex(other.cell, lane, lanes)), other.negate);
    settle(W, .lanes, dynamics, plane, shared, lists, at, lane, product, sums);
}

/// Writes what `W` lanes hold, from `lane` on of destination `at` of
/// `lists` or at one lane of the destinations from `at` on, given the products, of a slot its base, and the sums of the two lists.
inline fn settle(
    comptime W: usize,
    comptime across: Across,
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
    const lanes = shared.lane_count;
    const count = if (across == .members) W else 1;
    const to = lists.to[at..][0..count];
    const weight = if (dynamics == .rest) {} else if (across == .members) F.splat(shared.weights[0]) else F.load(shared.weights, lane);
    if (plane == .matrix) {
        var value = product + sums[0];
        if (dynamics != .rest) value = value + weight * sums[1];
        return put(W, across, shared.matrix.?.out, to, lane, lanes, value);
    }
    const rows = &shared.residual.?;
    var value = (product + take(W, across, rows.offset, to, lane, lanes)) + sums[0];
    if (dynamics != .rest) {
        const charge = take(W, across, rows.charges.?.offset, to, lane, lanes) + sums[1];
        put(W, across, rows.charges.?.out, to, lane, lanes, charge);
        if (dynamics == .step) value = value + (weight * charge + take(W, across, rows.charges.?.history, to, lane, lanes));
    }
    put(W, across, rows.out, to, lane, lanes, value);
}

/// The values of `plane` at `entries`, one a lane of the vector, or lanes `lane ..` of the one entry.
inline fn take(comptime W: usize, comptime across: Across, plane: []const f64, entries: []const u32, lane: usize, lanes: usize) Lanes(f64, W).V {
    if (W == 1 or across == .lanes) return Lanes(f64, W).load(plane, laneIndex(entries[0], lane, lanes));
    var values: [W]f64 = undefined;
    for (&values, entries[0..W]) |*value, entry| value.* = plane[entry];
    return values;
}

/// Writes what `take` reads.
inline fn put(comptime W: usize, comptime across: Across, plane: []f64, entries: []const u32, lane: usize, lanes: usize, values: Lanes(f64, W).V) void {
    if (W == 1 or across == .lanes) return Lanes(f64, W).store(plane, laneIndex(entries[0], lane, lanes), values);
    for (@as([W]f64, values), entries[0..W]) |value, entry| plane[entry] = value;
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
    // The step-size plane is zero at most of the slots.
    const stepped = try memory.alloc(bool, slots);
    for (stepped) |*is_stepped| is_stepped.* = random.uintLessThan(u32, 3) == 0;
    for (std.enums.values(grouping.Laying)) |laying| {
        const matrix_table = try grouping.build(memory, std.testing.allocator, .{ .from = from, .segment_of = segment_of, .first = maps[0], .second = maps[1], .stepped = if (laying == .laid) stepped else &.{}, .zero = cells }, laying, &.{ cut, slots });
        const row_table = try grouping.build(memory, std.testing.allocator, .{ .from = own, .segment_of = own, .first = maps[2], .second = maps[3], .products = .{ .starts = starts, .slots = product_slots, .columns = product_columns }, .zero = cells }, laying, &.{rows});
        const order = try grouping.inOrder(memory, matrix_table, row_table);
        const always = matrix_table.chunk_ends[0] + row_table.chunks.len;
        for ([2]grouping.Table{ matrix_table, row_table }) |table| try std.testing.expectEqual(laying == .laid, table.laid.len > 0);
        try std.testing.expect(matrix_table.chunk_ends[0] >= 3 and row_table.chunks.len >= 3);

        for ([_]u32{ 1, 3, 8 }) |lanes| {
            const stage = try drawn(memory, random, (cells + 1) * lanes);
            @memset(stage[cells * lanes ..], 0);
            const base = try drawn(memory, random, slots * lanes);
            for (stepped, 0..) |is_stepped, slot| if (!is_stepped) @memset(base[slot * lanes ..][0..lanes], 0);
            const laid = [2][]f64{ try memory.alloc(f64, matrix_table.laid.len * lanes), try memory.alloc(f64, row_table.laid.len * lanes) };
            for (laid, [2][]const u32{ matrix_table.laid, row_table.laid }) |values, named| for (named, 0..) |slot, k| @memcpy(values[k * lanes ..][0..lanes], base[slot * lanes ..][0..lanes]);
            const weights = try drawn(memory, random, lanes);
            var planes: [4][]f64 = undefined;
            for (&planes) |*plane| plane.* = try drawn(memory, random, rows * lanes);
            const x, const offset, const charge_offset, const history = planes;
            for (std.enums.values(Dynamics)) |dynamics| for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
                if (laying == .laid and dynamics != .step) continue;
                var pool: exec.Pool = try .init(std.testing.allocator, std.testing.io, workers);
                defer pool.deinit(std.testing.allocator);
                var out: [3][]f64 = undefined;
                for (&out, [3]u32{ slots, rows, rows }) |*plane, count| {
                    plane.* = try memory.alloc(f64, count * lanes);
                    @memset(plane.*, std.math.nan(f64));
                }
                const matrix: Matrix = .{ .table = &matrix_table, .base = base, .out = out[0], .laid = laid[0] };
                const residual: Residual = .{ .table = &row_table, .values = base, .laid = laid[1], .x = x, .offset = offset, .charges = if (dynamics == .rest) null else .{ .offset = charge_offset, .history = history, .out = out[2] }, .out = out[1] };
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
}
