//! The unknowns ideal sources fix, taken out of the Newton matrix. A source
//! against ground gives its node's voltage by its own row and its branch
//! current by its node's row, so neither is solved for: a pattern and the
//! (node, branch) pairs of such sources in; the pattern of the unknowns
//! that remain out, and beside it the held nodes' rows, which give the
//! currents, and columns, which a source that moves needs. The step it
//! solves for is the whole system's on every unknown, the held ones and
//! their branch currents included, so a caller's vectors, its convergence
//! test and what it publishes do not change; the bits do, since the factor
//! eliminates in another order (DECISIONS AS1).
//!
//! In delta form, with node `s`, branch `b` and incidence `g` (1 for a
//! source whose plus is the node, else -1): row `b` is `g dx_s = rhs_b`;
//! row `s` is `J_s dx + g dx_b = rhs_s`; the other rows are `J dx = rhs`
//! less `dx_s` times the held columns. A source at its value has
//! `dx_s = 0`, exactly, and its column is not read.
//!
//! The matrix is one plane in the reduction's numbering (`from` names each
//! entry's slot of the whole pattern): the remaining pattern's slots first,
//! so the factor reads the plane as it lies; then the held rows, source by
//! source; then the held columns, source by source.
//! Cites: research round 5 `small/REPORT.md` S3; ngspice's branch rows
//! (`vsrcload.c`), whose test on the current the caller keeps.
//!
//! Contents:
//! - `pub const Reduction = struct`: one pattern's.
//!     - `pub fn init(gpa: Allocator, whole: Pattern, sources: []const Held) Allocator.Error!Reduction`
//!     - `pub fn deinit(reduction: *Reduction) void`
//!     - `pub fn entryCount(reduction: *const Reduction) u32`
//!     - `pub fn columnOf(reduction: *const Reduction, source: usize) [2]u32`
//!     - `pub fn enter(reduction: *const Reduction, jacobian: []const f64, rhs: []const f64, inner: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn leave(reduction: *const Reduction, jacobian: []const f64, inner: []f64, rhs: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn anyMoves(reduction: *const Reduction, rhs: []const f64) bool`
//!     - `pub fn enterInPlace(reduction: *const Reduction, jacobian: []const f64, rhs: []f64) void`
//!     - `pub fn leaveInPlace(reduction: *const Reduction, jacobian: []const f64, rhs: []f64, scratch: []f64, pool: *exec.Pool) void`
//! - `pub const Held = struct`: one source against ground.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const laneIndex = core.lanes.laneIndex;
const Pattern = core.pattern.Pattern;
const groups = @import("../groups.zig");

/// One ideal source against ground that alone holds its node.
pub const Held = struct {
    node: u32,
    branch: u32,
    /// Whether the node is the source's minus: its incidence is then -1.
    negative: bool,
};

/// The reduction of one pattern. Immutable; every slice lives in `arena`.
pub const Reduction = struct {
    arena: std.heap.ArenaAllocator,
    /// Unknowns of the whole system.
    whole_count: u32,
    sources: []const Held,
    /// The pattern the factor is built on, over the remaining unknowns, and each one's own number in the whole system.
    pattern: Pattern,
    unknowns: []const u32,
    /// `unknowns` as stretches of consecutive numbers: one more than the held unknowns' at most.
    stretches: []const Stretch,
    /// Per entry of the plane, its slot of the whole pattern.
    from: []const u32,
    /// Per slot of the whole pattern, its entry, or `maxInt` for a branch's incidence.
    entry_of: []const u32,
    /// Source `k`'s row of `J`: entries `row_starts[k] .. row_starts[k + 1]`, and each one's column in the whole system.
    row_starts: []const u32,
    row_columns: []const u32,
    /// Source `k`'s column of `J`: entries `column_starts[k] .. column_starts[k + 1]`,
    /// and each one's row: a remaining unknown's number, or, past those, a held node's source.
    column_starts: []const u32,
    column_rows: []const u32,

    /// Splits `whole`. Allocates the result into its own arena, with
    /// scratch from `gpa`. Caller owns it and must `deinit` it. Asserts
    /// that no node or branch is held twice and that something remains.
    pub fn init(gpa: Allocator, whole: Pattern, sources: []const Held) Allocator.Error!Reduction {
        const n = whole.unknownCount();
        assert(sources.len >= 1);
        assert(2 * sources.len < n);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const memory = arena.allocator();
        // Per unknown its number among those that remain, and the source that holds it as a node.
        const scratch = try gpa.alloc(u32, 2 * @as(usize, n));
        defer gpa.free(scratch);
        const number = scratch[0..n];
        const held_by = scratch[n..];
        @memset(number, 0);
        @memset(held_by, none);
        for (sources, 0..) |source, k| {
            assert(held_by[source.node] == none and number[source.branch] == 0);
            assert(source.node != source.branch);
            held_by[source.node] = @intCast(k);
            number[source.branch] = none;
        }
        for (sources) |source| number[source.node] = none;
        const unknowns = try memory.alloc(u32, n - 2 * sources.len);
        var next: u32 = 0;
        for (number, 0..) |*named, unknown| {
            if (named.* == none) continue;
            unknowns[next] = @intCast(unknown);
            named.* = next;
            next += 1;
        }
        assert(next == unknowns.len);

        // Count: the slots that remain, then each source's row and column. An
        // entry with both ends held is the column's.
        const slot_count = whole.slotCount();
        const row_starts = try memory.alloc(u32, sources.len + 1);
        const column_starts = try memory.alloc(u32, sources.len + 1);
        @memset(row_starts, 0);
        @memset(column_starts, 0);
        var inside: u32 = 0;
        for (0..n) |column| for (whole.column_starts[column]..whole.column_starts[column + 1]) |slot| {
            const row = whole.row_of[slot].index();
            switch (kindOf(number, held_by, row, column)) {
                .inside => inside += 1,
                .row => row_starts[held_by[row] + 1] += 1,
                .column => column_starts[held_by[column] + 1] += 1,
                .incidence => {},
            }
        };
        row_starts[0] = inside;
        for (1..row_starts.len) |k| row_starts[k] += row_starts[k - 1];
        column_starts[0] = row_starts[sources.len];
        for (1..column_starts.len) |k| column_starts[k] += column_starts[k - 1];
        const entry_count = column_starts[sources.len];

        const from = try memory.alloc(u32, entry_count);
        const entry_of = try memory.alloc(u32, slot_count);
        @memset(entry_of, none);
        const starts = try memory.alloc(u32, unknowns.len + 1);
        const rows = try memory.alloc(core.UnknownId, inside);
        const row_columns = try memory.alloc(u32, row_starts[sources.len] - inside);
        const column_rows = try memory.alloc(u32, entry_count - column_starts[0]);
        const cursors = try gpa.dupe(u32, row_starts);
        defer gpa.free(cursors);
        const column_cursors = try gpa.dupe(u32, column_starts);
        defer gpa.free(column_cursors);
        var filled: u32 = 0;
        var remaining: usize = 0;
        for (0..n) |column| {
            if (number[column] != none) {
                starts[remaining] = filled;
                remaining += 1;
            }
            for (whole.column_starts[column]..whole.column_starts[column + 1]) |slot| {
                const row = whole.row_of[slot].index();
                const entry = switch (kindOf(number, held_by, row, column)) {
                    .inside => inner: {
                        rows[filled] = .from(number[row]);
                        filled += 1;
                        break :inner filled - 1;
                    },
                    .row => held: {
                        const cursor = &cursors[held_by[row]];
                        row_columns[cursor.* - inside] = @intCast(column);
                        cursor.* += 1;
                        break :held cursor.* - 1;
                    },
                    .column => held: {
                        const cursor = &column_cursors[held_by[column]];
                        column_rows[cursor.* - column_starts[0]] = if (held_by[row] == none) number[row] else @intCast(unknowns.len + held_by[row]);
                        cursor.* += 1;
                        break :held cursor.* - 1;
                    },
                    .incidence => continue,
                };
                from[entry] = @intCast(slot);
                entry_of[slot] = entry;
            }
        }
        starts[remaining] = filled;
        assert(filled == inside and remaining == unknowns.len);
        const pattern: Pattern = .{ .column_starts = starts, .row_of = rows };
        assert(pattern.unknownCount() == unknowns.len);
        const stretches = try stretchesOf(memory, unknowns);
        const kept = try memory.dupe(Held, sources);
        // Last: the arena is copied into the result, so nothing may allocate after it.
        return .{
            .arena = arena,
            .whole_count = n,
            .sources = kept,
            .pattern = pattern,
            .unknowns = unknowns,
            .stretches = stretches,
            .from = from,
            .entry_of = entry_of,
            .row_starts = row_starts,
            .row_columns = row_columns,
            .column_starts = column_starts,
            .column_rows = column_rows,
        };
    }

    /// Frees everything the reduction holds.
    pub fn deinit(reduction: *Reduction) void {
        reduction.arena.deinit();
        reduction.* = undefined;
    }

    /// Entries of the plane, per lane.
    pub fn entryCount(reduction: *const Reduction) u32 {
        return @intCast(reduction.from.len);
    }

    /// The entries of source `source`'s column, read only where it moves.
    pub fn columnOf(reduction: *const Reduction, source: usize) [2]u32 {
        return .{ reduction.column_starts[source], reduction.column_starts[source + 1] };
    }

    /// The remaining system's right-hand side into `inner`: the whole
    /// one's, `rhs`, less each moving source's step times its column of
    /// `jacobian`, the plane, which must hold the column of every source
    /// that moves in some lane. Every plane has the lanes of an entry
    /// adjacent. Allocates nothing. Asserts the sizes.
    pub fn enter(reduction: *const Reduction, jacobian: []const f64, rhs: []const f64, inner: []f64, pool: *exec.Pool, width: exec.Width) void {
        const context: Context = .init(reduction, jacobian, @constCast(rhs), inner);
        groups.run(pool, width, context.lanes, &context, struct {
            fn group(comptime F: type, shared: *const Context, first: usize) void {
                for (shared.reduction.stretches) |each| shared.copy(F, shared.rhs, each.whole, shared.inner, each.inner, each.count, first);
                shared.takeSteps(F, shared.inner, null, first);
            }
        }.group);
    }

    /// Whether a source moves its node in the one lane `rhs` is of: only then does `enter` change a row.
    pub fn anyMoves(reduction: *const Reduction, rhs: []const f64) bool {
        assert(rhs.len == reduction.whole_count);
        for (reduction.sources) |source| {
            if (rhs[source.branch] != 0) return true;
        }
        return false;
    }

    /// `enter` of one lane for a solve that reads the remaining unknowns
    /// where they lie in the whole vector (`unknowns`): nothing is copied.
    /// Asserts the sizes.
    pub fn enterInPlace(reduction: *const Reduction, jacobian: []const f64, rhs: []f64) void {
        const context: Context = .oneLane(reduction, jacobian, rhs);
        context.takeSteps(OneLane, rhs, reduction.unknowns, 0);
    }

    /// `leave` of one lane whose remaining unknowns' step a solve has
    /// written where they lie in the whole vector. Long rows are summed on
    /// the workers of `pool`, a value a block into `scratch` where it is long enough; the bits are
    /// the same without. Asserts the sizes.
    pub fn leaveInPlace(reduction: *const Reduction, jacobian: []const f64, rhs: []f64, scratch: []f64, pool: *exec.Pool) void {
        var context: Context = .oneLane(reduction, jacobian, rhs);
        var blocks: usize = 0;
        for (0..reduction.sources.len) |k| blocks += reduction.blocksOf(k);
        if (pool.workerCount() > 1 and pool.awake() and blocks >= shared_blocks_min and blocks <= scratch.len) {
            context.inner = scratch[0..blocks];
            const sharing: Sharing = .{ .context = &context, .shares = pool.workerCount() };
            pool.run(sharing.shares, &sharing, Sharing.sum);
            return context.giveHeld(OneLane, 0, context.inner);
        }
        context.giveHeld(OneLane, 0, null);
    }

    /// The whole step in place of `rhs`: the remaining unknowns' from
    /// `inner`, each held node's from its source's row, and each branch
    /// current's from its node's row of `jacobian`. As `enter` otherwise.
    pub fn leave(reduction: *const Reduction, jacobian: []const f64, inner: []f64, rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
        const context: Context = .init(reduction, jacobian, rhs, inner);
        groups.run(pool, width, context.lanes, &context, struct {
            fn group(comptime F: type, shared: *const Context, first: usize) void {
                for (shared.reduction.stretches) |each| shared.copy(F, shared.inner, each.inner, shared.rhs, each.whole, each.count, first);
                shared.giveHeld(F, first, null);
            }
        }.group);
    }

    // ---- private ----

    /// The blocks source `source`'s row is summed in.
    fn blocksOf(reduction: *const Reduction, source: usize) usize {
        return std.math.divCeil(usize, reduction.row_starts[source + 1] - reduction.row_starts[source], block_entries) catch unreachable;
    }

    fn columnRows(reduction: *const Reduction, source: usize) []const u32 {
        const first = reduction.column_starts[0];
        return reduction.column_rows[reduction.column_starts[source] - first .. reduction.column_starts[source + 1] - first];
    }
};

const OneLane = core.lanes.Lanes(f64, 1);

/// Entries of a held row whose products are summed side by side, and how
/// many such groups make a block: what one worker sums. Neither may follow a
/// host or a number of workers, or the bits would.
const lanes_summed = 8;
const block_entries = 8 * lanes_summed;

/// The fewest blocks that repay a run of the pool: 2,048 entries, whose lines come from two cores' caches.
const shared_blocks_min = 32;

/// No entry of the reduction's plane, or no unknown of the remaining system.
const none = std.math.maxInt(u32);

/// Remaining unknowns `inner ..` that are the whole system's `whole ..`, `count` of them.
const Stretch = struct { whole: u32, inner: u32, count: u32 };

/// The planes of one solve.
const Context = struct {
    reduction: *const Reduction,
    jacobian: []const f64,
    /// `enter` only reads it.
    rhs: []f64,
    inner: []f64,
    lanes: u32,

    fn init(reduction: *const Reduction, jacobian: []const f64, rhs: []f64, inner: []f64) Context {
        const lanes = @divExact(rhs.len, reduction.whole_count);
        assert(jacobian.len >= reduction.from.len * lanes);
        assert(inner.len == reduction.unknowns.len * lanes);
        return .{ .reduction = reduction, .jacobian = jacobian, .rhs = rhs, .inner = inner, .lanes = @intCast(lanes) };
    }

    /// One lane, solved in the whole vector.
    fn oneLane(reduction: *const Reduction, jacobian: []const f64, rhs: []f64) Context {
        assert(rhs.len == reduction.whole_count);
        assert(jacobian.len >= reduction.from.len);
        return .{ .reduction = reduction, .jacobian = jacobian, .rhs = rhs, .inner = &.{}, .lanes = 1 };
    }

    /// Lanes `first ..` of `entry` of `plane`.
    inline fn load(context: *const Context, comptime F: type, plane: []const f64, entry: usize, first: usize) F.V {
        return F.load(plane, laneIndex(entry, first, context.lanes));
    }

    inline fn store(context: *const Context, comptime F: type, plane: []f64, entry: usize, first: usize, value: F.V) void {
        F.store(plane, laneIndex(entry, first, context.lanes), value);
    }

    /// Lanes `first ..` of `count` entries of `source` from entry `from` on into `target` from `to` on.
    inline fn copy(context: *const Context, comptime F: type, source: []const f64, from: usize, target: []f64, to: usize, count: usize, first: usize) void {
        const lanes = context.lanes;
        if (lanes == F.width) return @memcpy(target[to * lanes ..][0 .. count * lanes], source[from * lanes ..][0 .. count * lanes]);
        for (0..count) |k| context.store(F, target, to + k, first, context.load(F, source, from + k, first));
    }

    /// Takes each moving source's step times its column off the remaining rows of `target`, each at its
    /// number, or where `places` says it lies.
    inline fn takeSteps(context: *const Context, comptime F: type, target: []f64, places: ?[]const u32, first: usize) void {
        const split = context.reduction;
        for (split.sources, 0..) |source, k| {
            const step = context.stepOf(F, source, first);
            const moves = F.cmp(.neq, step, F.splat(0));
            if (!F.any(moves)) continue;
            for (split.column_starts[k]..split.column_starts[k + 1], split.columnRows(k)) |entry, row| {
                if (row >= split.unknowns.len) continue;
                const place = if (places) |known| known[row] else row;
                // A lane that stands keeps its bits, a negative zero's sign too, whatever its neighbours do.
                const before = context.load(F, target, place, first);
                context.store(F, target, place, first, F.select(moves, before - context.load(F, context.jacobian, entry, first) * step, before));
            }
        }
    }

    /// The products of block `block` of `source`'s row with the step, summed
    /// in eight lanes that are folded in one order: the same operations for a lone lane, whose eight
    /// lie side by side in a vector, and for a lane of a batch.
    inline fn blockSum(context: *const Context, comptime F: type, source: usize, block: usize, first: usize) F.V {
        const split = context.reduction;
        const from = split.row_starts[source] + block * block_entries;
        const to = @min(from + block_entries, split.row_starts[source + 1]);
        const columns = split.row_columns[from - split.row_starts[0] ..][0 .. to - from];
        const Wide = core.lanes.Lanes(f64, lanes_summed);
        var sums: [lanes_summed]F.V = @splat(F.splat(0));
        var at: usize = 0;
        var wide = Wide.splat(0);
        if (F.width == 1) while (at + lanes_summed <= columns.len) : (at += lanes_summed) {
            var step: [lanes_summed]f64 = undefined;
            for (&step, columns[at..][0..lanes_summed]) |*value, column| value.* = context.rhs.ptr[column * context.lanes + first];
            var entries: [lanes_summed]f64 = undefined;
            if (context.lanes == 1) entries = context.jacobian[from + at ..][0..lanes_summed].* else for (&entries, 0..) |*value, k| value.* = context.load(F, context.jacobian, from + at + k, first);
            wide += @as(Wide.V, entries) * @as(Wide.V, step);
        };
        if (F.width == 1) sums = wide;
        while (at < columns.len) : (at += 1) sums[at % lanes_summed] += context.load(F, context.jacobian, from + at, first) * context.load(F, context.rhs, columns[at], first);
        return ((sums[0] + sums[4]) + (sums[2] + sums[6])) + ((sums[1] + sums[5]) + (sums[3] + sums[7]));
    }

    /// The held nodes' steps and their sources' currents into `rhs`, where the remaining unknowns' steps are;
    /// `sums` holds every block's where they were made before.
    inline fn giveHeld(context: *const Context, comptime F: type, first: usize, sums: ?[]const f64) void {
        const split = context.reduction;
        var next: usize = 0;
        // A row's columns are remaining unknowns, whose steps are in place.
        for (split.sources, 0..) |source, k| {
            const step = context.stepOf(F, source, first);
            var left = context.load(F, context.rhs, source.node, first);
            for (0..split.blocksOf(k)) |block| {
                left -= if (sums) |known| F.splat(known[next]) else context.blockSum(F, k, block, first);
                next += 1;
            }
            context.store(F, context.rhs, source.node, first, step);
            context.store(F, context.rhs, source.branch, first, left);
        }
        for (split.sources, 0..) |source, k| {
            const step = context.load(F, context.rhs, source.node, first);
            const moves = F.cmp(.neq, step, F.splat(0));
            if (!F.any(moves)) continue;
            for (split.column_starts[k]..split.column_starts[k + 1], split.columnRows(k)) |entry, row| {
                if (row < split.unknowns.len) continue;
                const branch = split.sources[row - split.unknowns.len].branch;
                const before = context.load(F, context.rhs, branch, first);
                context.store(F, context.rhs, branch, first, F.select(moves, before - context.load(F, context.jacobian, entry, first) * step, before));
            }
        }
        for (split.sources) |source| {
            if (source.negative) context.store(F, context.rhs, source.branch, first, -context.load(F, context.rhs, source.branch, first));
        }
    }

    /// How far `source` moves its node: its branch row's right-hand side over the incidence.
    inline fn stepOf(context: *const Context, comptime F: type, source: Held, first: usize) F.V {
        const right = context.load(F, context.rhs, source.branch, first);
        return if (source.negative) -right else right;
    }
};

/// The held rows' blocks shared out to `shares` workers, each a run of them.
const Sharing = struct {
    context: *const Context,
    shares: u32,

    fn sum(sharing: *const Sharing, share: u32, _: u32) void {
        const context = sharing.context;
        const split = context.reduction;
        const from = context.inner.len * share / sharing.shares;
        const to = context.inner.len * (@as(usize, share) + 1) / sharing.shares;
        var first: usize = 0;
        for (0..split.sources.len) |source| {
            const count = split.blocksOf(source);
            defer first += count;
            for (@max(from, first)..@max(from, first, @min(to, first + count))) |block| context.inner[block] = context.blockSum(OneLane, source, block - first, 0);
        }
    }
};

/// Where a slot of the whole pattern goes.
const Kind = enum { inside, row, column, incidence };

// ---- private ----

/// The kind of the slot at (`row`, `column`): `number` names the unknowns
/// that remain, `held_by` the source of each held node; an unknown in
/// neither is a held source's branch.
fn kindOf(number: []const u32, held_by: []const u32, row: usize, column: usize) Kind {
    const row_held = held_by[row] != none;
    const column_held = held_by[column] != none;
    const branch = (number[row] == none and !row_held) or (number[column] == none and !column_held);
    if (branch) {
        // Only the source's two incidences may touch its branch.
        assert(row_held or column_held);
        return .incidence;
    }
    return if (column_held) .column else if (row_held) .row else .inside;
}

/// The stretches of consecutive numbers in `unknowns`, which ascend, from `memory`.
fn stretchesOf(memory: Allocator, unknowns: []const u32) Allocator.Error![]const Stretch {
    var count: usize = 0;
    for (unknowns, 0..) |unknown, k| count += @intFromBool(k == 0 or unknown != unknowns[k - 1] + 1);
    const stretches = try memory.alloc(Stretch, count);
    var filled: usize = 0;
    for (unknowns, 0..) |unknown, k| {
        if (k == 0 or unknown != unknowns[k - 1] + 1) {
            stretches[filled] = .{ .whole = unknown, .inner = @intCast(k), .count = 0 };
            filled += 1;
        }
        stretches[filled - 1].count += 1;
    }
    assert(filled == count);
    return stretches;
}

// ---- tests ----

const testing = std.testing;
const dense_lu = @import("dense_lu.zig");

test "the reduced step is the whole system's, held nodes and branch currents included, whichever sources move" {
    // Oracle: dense elimination of the whole matrix. Random diagonally dominant systems of
    // 6 to 20 nodes with two to four grounded sources, either terminal the node, some moving and
    // some at their value, and one floating source, whose branch stays, sometimes from a held node; three lanes; the
    // remaining system solved densely too. The lanes past a full vector and those in one agree.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5e1d);
    const random = prng.random();
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    const lanes = 3;
    for (0..60) |draw| {
        const nodes = 6 + random.uintLessThan(u32, 15);
        const held = 2 + random.uintLessThan(u32, 3);
        const n = nodes + held + 1;
        const dense = try gpa.alloc(f64, n * n * lanes);
        defer gpa.free(dense);
        @memset(dense, 0);
        const present = try gpa.alloc(bool, n * n);
        defer gpa.free(present);
        @memset(present, false);
        for (0..nodes) |row| for (0..nodes) |column| {
            if (row != column and random.float(f64) > 0.3) continue;
            present[row * n + column] = true;
            for (0..lanes) |lane| dense[lane * n * n + row * n + column] = if (row == column) 12 + random.float(f64) else random.float(f64) - 0.5;
        };
        // Source `k` holds node `k`; the last branch floats, between two free nodes or from a held one.
        var sources: [4]Held = undefined;
        for (sources[0..held], 0..) |*source, k| {
            source.* = .{ .node = @intCast(k), .branch = @intCast(nodes + k), .negative = random.boolean() };
            const sign: f64 = if (source.negative) -1 else 1;
            for ([_]usize{ source.node * n + source.branch, source.branch * n + source.node }) |at| {
                present[at] = true;
                for (0..lanes) |lane| dense[lane * n * n + at] = sign;
            }
        }
        const ends = [2]usize{ if (draw % 2 == 0) held else 0, held + 1 };
        for ([_]f64{ 1, -1 }, ends) |sign, end| for ([_]usize{ end * n + n - 1, (n - 1) * n + end }) |at| {
            present[at] = true;
            for (0..lanes) |lane| dense[lane * n * n + at] = sign;
        };
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (present, 0..) |here, at| if (here) {
            try rows.append(gpa, .from(at / n));
            try columns.append(gpa, .from(at % n));
        };
        var whole = try core.pattern.build(gpa, n, rows.items, columns.items);
        defer whole.deinit(gpa);
        var reduction: Reduction = try .init(gpa, whole.pattern, sources[0..held]);
        defer reduction.deinit();
        const m = reduction.unknowns.len;
        try testing.expectEqual(n - 2 * held, m);

        const plane = try gpa.alloc(f64, reduction.entryCount() * lanes);
        defer gpa.free(plane);
        for (0..n) |column| for (whole.pattern.column_starts[column]..whole.pattern.column_starts[column + 1]) |slot| {
            const entry = reduction.entry_of[slot];
            if (entry == none) continue;
            try testing.expectEqual(slot, reduction.from[entry]);
            for (0..lanes) |lane| plane[laneIndex(entry, lane, lanes)] = dense[lane * n * n + whole.pattern.row_of[slot].index() * n + column];
        };
        const rhs = try gpa.alloc(f64, n * lanes);
        defer gpa.free(rhs);
        for (rhs) |*value| value.* = random.float(f64) - 0.5;
        // Some sources stand still in every lane, some in one; their columns are then never read.
        for (sources[0..held], 0..) |source, k| {
            for (0..lanes) |lane| if ((draw + k) % 3 == 0 or lane == k) {
                rhs[laneIndex(source.branch, lane, lanes)] = 0;
            };
            if ((draw + k) % 3 != 0) continue;
            const span = reduction.columnOf(k);
            @memset(plane[span[0] * lanes .. span[1] * lanes], std.math.nan(f64));
        }
        const want = try gpa.alloc(f64, n);
        defer gpa.free(want);
        const whole_matrix = try gpa.alloc(f64, n * n);
        defer gpa.free(whole_matrix);
        const inner = try gpa.alloc(f64, m * lanes);
        defer gpa.free(inner);
        const step = try gpa.dupe(f64, rhs);
        defer gpa.free(step);
        reduction.enter(plane, step, inner, &pool, .w2);
        const entered = try gpa.dupe(f64, inner);
        defer gpa.free(entered);
        for (0..lanes) |lane| {
            const matrix = try gpa.alloc(f64, m * m);
            defer gpa.free(matrix);
            const own = try gpa.alloc(f64, m);
            defer gpa.free(own);
            @memset(matrix, 0);
            for (0..m) |column| for (reduction.pattern.column_starts[column]..reduction.pattern.column_starts[column + 1]) |slot| {
                matrix[reduction.pattern.row_of[slot].index() * m + column] = plane[laneIndex(slot, lane, lanes)];
            };
            for (own, 0..) |*value, at| value.* = inner[laneIndex(at, lane, lanes)];
            try dense_lu.solveDense(m, matrix, own);
            for (own, 0..) |value, at| inner[laneIndex(at, lane, lanes)] = value;
        }
        reduction.leave(plane, inner, step, &pool, .w2);
        // Each lane in its whole vector, nothing copied: the same bits on the way in and out.
        const own_plane = try gpa.alloc(f64, reduction.entryCount());
        defer gpa.free(own_plane);
        const own_rhs = try gpa.alloc(f64, n);
        defer gpa.free(own_rhs);
        for (0..lanes) |lane| {
            for (own_plane, 0..) |*value, entry| value.* = plane[laneIndex(entry, lane, lanes)];
            for (own_rhs, 0..) |*value, at| value.* = rhs[laneIndex(at, lane, lanes)];
            reduction.enterInPlace(own_plane, own_rhs);
            for (reduction.unknowns, 0..) |unknown, at| {
                try testing.expectEqual(@as(u64, @bitCast(entered[laneIndex(at, lane, lanes)])), @as(u64, @bitCast(own_rhs[unknown])));
                own_rhs[unknown] = inner[laneIndex(at, lane, lanes)];
            }
            reduction.leaveInPlace(own_plane, own_rhs, &.{}, &pool);
            for (own_rhs, 0..) |value, at| try testing.expectEqual(@as(u64, @bitCast(step[laneIndex(at, lane, lanes)])), @as(u64, @bitCast(value)));
        }
        for (0..lanes) |lane| {
            @memcpy(whole_matrix, dense[lane * n * n ..][0 .. n * n]);
            for (want, 0..) |*value, at| value.* = rhs[laneIndex(at, lane, lanes)];
            try dense_lu.solveDense(n, whole_matrix, want);
            for (want, 0..) |value, at| try testing.expectApproxEqAbs(value, step[laneIndex(at, lane, lanes)], 1e-12);
        }
    }
}

test "a lane whose source stands keeps its right-hand side's bits beside one whose source moves" {
    // Oracle: by hand. Node 0 is held by branch 2 and couples to node 1 with -1. Lane 0
    // steps the source by 1, so its right-hand side gains 1; lane 1 does not, and its
    // negative zero, less -1 times zero, would turn positive.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const rows = [_]core.UnknownId{ .from(0), .from(1), .from(0), .from(1), .from(0), .from(2) };
    const columns = [_]core.UnknownId{ .from(0), .from(0), .from(1), .from(1), .from(2), .from(0) };
    var whole = try core.pattern.build(gpa, 3, &rows, &columns);
    defer whole.deinit(gpa);
    var reduction: Reduction = try .init(gpa, whole.pattern, &.{.{ .node = 0, .branch = 2, .negative = false }});
    defer reduction.deinit();
    const plane = try gpa.alloc(f64, reduction.entryCount() * 2);
    defer gpa.free(plane);
    @memset(plane, -1);
    var inner: [2]f64 = undefined;
    const rhs = [_]f64{ 0, 0, -0.0, -0.0, 1, 0 };
    for (std.enums.values(exec.Width)) |width| {
        reduction.enter(plane, &rhs, &inner, &pool, width);
        try testing.expectEqual(@as(f64, 1), inner[0]);
        try testing.expectEqual(@as(u64, @bitCast(@as(f64, -0.0))), @as(u64, @bitCast(inner[1])));
    }
}

test "a held row's sum has the same bits on any number of workers, alone and as a lane, and is the plain sum to rounding" {
    // Oracle: plain summation of the products entry by entry, within what rounding may
    // move it, n eps times the sum of magnitudes; then the lone lane on one worker, bit for bit, on two and
    // three and as each lane of a batch of five at every width. One source holds node 0, which couples to
    // 5,001 others, past whole blocks and whole lanes.
    const gpa = testing.allocator;
    const n = 5003;
    const others = n - 2;
    var rows: std.ArrayList(core.UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(core.UnknownId) = .empty;
    defer columns.deinit(gpa);
    for (1..others + 1) |other| {
        try rows.appendSlice(gpa, &.{ .from(0), .from(other) });
        try columns.appendSlice(gpa, &.{ .from(other), .from(other) });
    }
    try rows.appendSlice(gpa, &.{ .from(0), .from(0), .from(n - 1) });
    try columns.appendSlice(gpa, &.{ .from(0), .from(n - 1), .from(0) });
    var whole = try core.pattern.build(gpa, n, rows.items, columns.items);
    defer whole.deinit(gpa);
    var reduction: Reduction = try .init(gpa, whole.pattern, &.{.{ .node = 0, .branch = n - 1, .negative = false }});
    defer reduction.deinit();
    const entries = reduction.entryCount();
    const lanes = 5;
    const memory = try gpa.alloc(f64, (entries + 2 * n) * (lanes + 1) + n);
    defer gpa.free(memory);
    var rest = memory;
    const plane = core.take(&rest, entries * lanes);
    const step = core.take(&rest, n * lanes);
    const inner = core.take(&rest, reduction.unknowns.len * lanes);
    const own_plane = core.take(&rest, entries);
    const own = core.take(&rest, n);
    const scratch = core.take(&rest, n);
    var prng: std.Random.DefaultPrng = .init(0x50a);
    const random = prng.random();
    for (plane) |*value| value.* = std.math.pow(f64, 10, -6 * random.float(f64)) * (random.float(f64) - 0.5);
    for (step) |*value| value.* = random.float(f64) - 0.5;
    for (0..lanes) |lane| step[laneIndex(n - 1, lane, lanes)] = 0;
    const before = try gpa.dupe(f64, step);
    defer gpa.free(before);
    for (reduction.unknowns, 0..) |unknown, at| for (0..lanes) |lane| {
        inner[laneIndex(at, lane, lanes)] = step[laneIndex(unknown, lane, lanes)];
    };
    for ([_]u32{ 1, 2, 3 }) |workers| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        for (std.enums.values(exec.Width)) |width| {
            @memcpy(step, before);
            reduction.leave(plane, inner, step, &pool, width);
            for (0..lanes) |lane| {
                for (own_plane, 0..) |*value, entry| value.* = plane[laneIndex(entry, lane, lanes)];
                for (own, 0..) |*value, at| value.* = before[laneIndex(at, lane, lanes)];
                var plain = own[0];
                var size = @abs(own[0]);
                for (0..others) |k| {
                    const product = own_plane[reduction.row_starts[0] + k] * own[1 + k];
                    plain -= product;
                    size += @abs(product);
                }
                reduction.leaveInPlace(own_plane, own, scratch, &pool);
                try testing.expectApproxEqAbs(plain, own[n - 1], n * std.math.floatEps(f64) * size);
                for (own, 0..) |value, at| try testing.expectEqual(@as(u64, @bitCast(value)), @as(u64, @bitCast(step[laneIndex(at, lane, lanes)])));
            }
        }
    }
}
