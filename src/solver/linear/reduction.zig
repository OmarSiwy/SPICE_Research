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
//! Devices may have solved for inner nodes of their own in what they give the
//! matrix (`Own`): those leave it too, with nothing but the way their step comes back.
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
//!     - `pub fn init(gpa: Allocator, whole: Pattern, sources: []const Held, own: []const Own) Allocator.Error!Reduction`
//!     - `pub fn deinit(reduction: *Reduction) void`
//!     - `pub fn entryCount(reduction: *const Reduction) u32`
//!     - `pub fn columnOf(reduction: *const Reduction, source: usize) [2]u32`
//!     - `pub fn enter(reduction: *const Reduction, jacobian: []const f64, rhs: []const f64, inner: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn leave(reduction: *const Reduction, jacobian: []const f64, inner: []f64, rhs: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn giveOwn(reduction: *const Reduction, devices: []const f64, iterate: []const f64, x: []f64, pool: *exec.Pool) void`
//!     - `pub fn negated(reduction: *const Reduction, residual: []const f64, x: []f64) void`
//!     - `pub fn anyMoves(reduction: *const Reduction, rhs: []const f64) bool`
//!     - `pub fn leaveStep(reduction: *const Reduction, jacobian: []const f64, residual: []const f64, x: []f64) void`
//! - `pub const Held = struct`: one source against ground.
//! - `pub const Own = struct`: the inner nodes of one batch of devices.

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

/// The inner nodes of one batch of devices, for which each device has solved
/// already: the whole pattern has no entry of theirs. Their volts after the step follow from the
/// terminals' by the devices' plane, whose cells `first_cell ..`, `cell_step` on for each instance, hold in vectors as long
/// as the least of 4 and 8 that holds the nodes their volts against the last terminal where all terminals are
/// there, then their slopes along each other terminal, all negated.
pub const Own = struct {
    /// The whole system's unknown of the first instance's first node: a column of instances a node.
    first_node: u32,
    node_count: u8,
    instance_count: u32,
    /// Per terminal, the unknown of each instance, the unknown count for ground. Borrowed.
    terminals: [4][]const u32,
    first_cell: u32,
    cell_step: u32,
};

/// The reduction of one pattern. Immutable; every slice lives in `arena`, but for what `own` borrows.
pub const Reduction = struct {
    arena: std.heap.ArenaAllocator,
    own: []const Own,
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
    pub fn init(gpa: Allocator, whole: Pattern, sources: []const Held, own: []const Own) Allocator.Error!Reduction {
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
        var inner: usize = 0;
        for (own) |batch| {
            const count = @as(usize, batch.node_count) * batch.instance_count;
            @memset(number[batch.first_node..][0..count], none);
            inner += count;
        }
        const unknowns = try memory.alloc(u32, n - 2 * sources.len - inner);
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
        const kept_own = try memory.dupe(Own, own);
        // Last: the arena is copied into the result, so nothing may allocate after it.
        return .{
            .arena = arena,
            .own = kept_own,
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
                const split = shared.reduction;
                for (split.stretches) |each| shared.copy(F, shared.rhs, each.whole, shared.inner, each.inner, each.count, first);
                for (split.sources, 0..) |source, k| {
                    const step = shared.stepOf(F, source, first);
                    const moves = F.cmp(.neq, step, F.splat(0));
                    if (!F.any(moves)) continue;
                    for (split.column_starts[k]..split.column_starts[k + 1], split.columnRows(k)) |entry, row| {
                        if (row >= split.unknowns.len) continue;
                        // A lane that stands keeps its bits, a negative zero's sign too, whatever its neighbours do.
                        const before = shared.load(F, shared.inner, row, first);
                        shared.store(F, shared.inner, row, first, F.select(moves, before - shared.load(F, shared.jacobian, entry, first) * step, before));
                    }
                }
            }
        }.group);
    }

    /// The whole step in place of `rhs`: the remaining unknowns' from
    /// `inner`, each held node's from its source's row, and each branch
    /// current's from its node's row of `jacobian`. As `enter` otherwise.
    pub fn leave(reduction: *const Reduction, jacobian: []const f64, inner: []f64, rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
        const context: Context = .init(reduction, jacobian, rhs, inner);
        groups.run(pool, width, context.lanes, &context, struct {
            fn group(comptime F: type, shared: *const Context, first: usize) void {
                for (shared.reduction.stretches) |each| shared.copy(F, shared.inner, each.inner, shared.rhs, each.whole, each.count, first);
                shared.giveHeld(F, first);
            }
        }.group);
    }

    /// The steps from `iterate` of the devices' own nodes into `x`, which holds the whole
    /// step but for them, from `devices`, the plane the assembly read the
    /// devices' entries from. Allocates nothing.
    pub fn giveOwn(reduction: *const Reduction, devices: []const f64, iterate: []const f64, x: []f64, pool: *exec.Pool) void {
        if (reduction.own.len == 0) return;
        assert(iterate.len == x.len);
        var giving: Giving = .{ .reduction = reduction, .devices = devices, .iterate = iterate, .x = x, .lanes = @divExact(x.len, reduction.whole_count) };
        for (reduction.own) |own| giving.elements += own.instance_count * giving.lanes;
        giving.pieces = @intCast(std.math.clamp(giving.elements / Giving.piece_least, 1, pool.workerCount()));
        pool.run(giving.pieces, &giving, Giving.piece);
    }

    /// `-residual` into `x` at the unknowns a solve under this split reads: the remaining ones and each source's two. The
    /// devices' own nodes, nine in ten of an extracted circuit's, `giveOwn` writes unread. Asserts one length.
    pub fn negated(reduction: *const Reduction, residual: []const f64, x: []f64) void {
        assert(residual.len == x.len);
        const lanes = @divExact(x.len, reduction.whole_count);
        for (reduction.stretches) |each| {
            const first = each.whole * lanes;
            for (x[first..][0 .. each.count * lanes], residual[first..][0 .. each.count * lanes]) |*entry, right| entry.* = -right;
        }
        for (reduction.sources) |source| for ([_]u32{ source.node, source.branch }) |unknown| {
            const first = @as(usize, unknown) * lanes;
            for (x[first..][0..lanes], residual[first..][0..lanes]) |*entry, right| entry.* = -right;
        };
    }

    /// Whether a source moves its node in the one lane `rhs` is of: only then does `enter` change a row.
    pub fn anyMoves(reduction: *const Reduction, rhs: []const f64) bool {
        assert(rhs.len == reduction.whole_count);
        for (reduction.sources) |source| {
            if (rhs[source.branch] != 0) return true;
        }
        return false;
    }

    /// `leave` of one lane whose right-hand side is less `residual`, once a solve has written the
    /// remaining unknowns' step where they lie in `x`. Asserts the sizes.
    pub fn leaveStep(reduction: *const Reduction, jacobian: []const f64, residual: []const f64, x: []f64) void {
        assert(residual.len == x.len);
        for (reduction.sources) |source| {
            x[source.node] = -residual[source.node];
            x[source.branch] = -residual[source.branch];
        }
        const context: Context = .init(reduction, jacobian, x, x[0..reduction.unknowns.len]);
        assert(context.lanes == 1);
        context.giveHeld(core.lanes.Lanes(f64, 1), 0);
    }

    // ---- private ----

    fn rowColumns(reduction: *const Reduction, source: usize) []const u32 {
        const first = reduction.row_starts[0];
        return reduction.row_columns[reduction.row_starts[source] - first .. reduction.row_starts[source + 1] - first];
    }

    fn columnRows(reduction: *const Reduction, source: usize) []const u32 {
        const first = reduction.column_starts[0];
        return reduction.column_rows[reduction.column_starts[source] - first .. reduction.column_starts[source + 1] - first];
    }
};

/// No entry of the reduction's plane, or no unknown of the remaining system.
const none = std.math.maxInt(u32);

/// The way back of the devices' own nodes, a stretch of all their elements a worker.
const Giving = struct {
    reduction: *const Reduction,
    devices: []const f64,
    iterate: []const f64,
    x: []f64,
    lanes: usize,
    /// Those of all batches together, and the pieces they are cut into.
    elements: usize = 0,
    pieces: u32 = 1,

    /// The least that a piece holds.
    const piece_least = 256;

    /// One walk over the batches a piece: with a batch a transistor, a search for each batch grew with their pairs (DECISIONS UC1).
    fn piece(giving: *const Giving, index: u32, _: u32) void {
        const from = giving.elements * index / giving.pieces;
        const until = giving.elements * (index + 1) / giving.pieces;
        var before: usize = 0;
        for (giving.reduction.own) |*own| {
            const first = from -| before;
            const end = @min(own.instance_count * giving.lanes, until - before);
            before += own.instance_count * giving.lanes;
            if (first < end) switch (own.node_count) {
                0 => {},
                1...4 => giving.range(4, own, first, end),
                5...8 => giving.range(8, own, first, end),
                else => unreachable,
            };
            if (before >= until) return;
        }
    }

    /// Elements `from .. end`, one after the other: `room` numbers hold a vector of a device's own nodes.
    fn range(giving: *const Giving, comptime room: usize, own: *const Own, from: usize, end: usize) void {
        const V = @Vector(room, f64);
        const lanes = giving.lanes;
        for (from..end) |element| {
            const instance = if (lanes == 1) element else element / lanes;
            const lane = if (lanes == 1) 0 else element % lanes;
            const first = own.first_cell + instance * own.cell_step;
            const base = giving.after(own.terminals[3][instance], lane);
            var volts = @as(V, @splat(base)) - giving.vector(room, first, lane);
            inline for (own.terminals[0..3], 1..) |terminal, k| {
                volts -= giving.vector(room, first + room * k, lane) * @as(V, @splat(giving.after(terminal[instance], lane) - base));
            }
            const after_step: [room]f64 = volts;
            for (after_step[0..own.node_count], 0..) |value, node| {
                const at = laneIndex(own.first_node + node * own.instance_count + instance, lane, lanes);
                giving.x[at] = value - giving.iterate[at];
            }
        }
    }

    /// The devices' numbers from cell `cell` on.
    inline fn vector(giving: *const Giving, comptime room: usize, cell: usize, lane: usize) @Vector(room, f64) {
        if (giving.lanes == 1) return giving.devices[cell..][0..room].*;
        var values: [room]f64 = undefined;
        for (&values, cell..) |*value, at| value.* = giving.devices[laneIndex(at, lane, giving.lanes)];
        return values;
    }

    /// The volts of `unknown` after the step; ground's stay zero.
    inline fn after(giving: *const Giving, unknown: u32, lane: usize) f64 {
        if (unknown == giving.reduction.whole_count) return 0;
        const at = laneIndex(unknown, lane, giving.lanes);
        return giving.iterate[at] + giving.x[at];
    }
};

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

    /// The held nodes' steps and their sources' currents into `rhs`, where the remaining unknowns' steps are.
    inline fn giveHeld(context: *const Context, comptime F: type, first: usize) void {
        const split = context.reduction;
        // A row's columns are remaining unknowns, whose steps are in place.
        for (split.sources, 0..) |source, k| {
            const step = context.stepOf(F, source, first);
            var left = context.load(F, context.rhs, source.node, first);
            for (split.row_starts[k]..split.row_starts[k + 1], split.rowColumns(k)) |entry, column| {
                left -= context.load(F, context.jacobian, entry, first) * context.load(F, context.rhs, column, first);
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
        var reduction: Reduction = try .init(gpa, whole.pattern, sources[0..held], &.{});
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
            _ = try dense_lu.solveDense(m, matrix, own);
            for (own, 0..) |value, at| inner[laneIndex(at, lane, lanes)] = value;
        }
        reduction.leave(plane, inner, step, &pool, .w2);
        for (0..lanes) |lane| {
            @memcpy(whole_matrix, dense[lane * n * n ..][0 .. n * n]);
            for (want, 0..) |*value, at| value.* = rhs[laneIndex(at, lane, lanes)];
            _ = try dense_lu.solveDense(n, whole_matrix, want);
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
    var reduction: Reduction = try .init(gpa, whole.pattern, &.{.{ .node = 0, .branch = 2, .negative = false }}, &.{});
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

test "the negated residual stands wherever a solve reads it, and the devices' own nodes are left alone" {
    // Oracle: by hand. Node 0 is held by branch 5, nodes 1 and 2 remain, nodes 3 and 4 are two devices' own; two lanes.
    const gpa = testing.allocator;
    const rows = [_]core.UnknownId{ .from(0), .from(1), .from(2), .from(1), .from(0), .from(5) };
    const columns = [_]core.UnknownId{ .from(0), .from(1), .from(2), .from(2), .from(5), .from(0) };
    var whole = try core.pattern.build(gpa, 6, &rows, &columns);
    defer whole.deinit(gpa);
    const ground = [_]u32{ 6, 6 };
    const own = [_]Own{.{ .first_node = 3, .node_count = 1, .instance_count = 2, .terminals = @splat(&ground), .first_cell = 0, .cell_step = 4 }};
    var reduction: Reduction = try .init(gpa, whole.pattern, &.{.{ .node = 0, .branch = 5, .negative = false }}, &own);
    defer reduction.deinit();
    const residual = [_]f64{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, -11, 0 };
    var x: [12]f64 = @splat(99);
    reduction.negated(&residual, &x);
    for ([_]f64{ -1, -2, -3, -4, -5, -6, 99, 99, 99, 99, 11, -0.0 }, x) |want, got| try testing.expectEqual(@as(u64, @bitCast(want)), @as(u64, @bitCast(got)));
}

test "a batch a device gives the inner nodes back as one batch does, in eight times the time for eight times the batches" {
    // Oracle: one batch of all of them, whose nodes and cells lie where theirs do; and arithmetic: work that grows with the batches takes eight times as long,
    // with their pairs 64 times, and the bound is twice the first, in the thread's own time (DECISIONS UC1).
    const gpa = testing.allocator;
    const least = 1000;
    const n = 8 * least;
    // Node 0 is held by branch 1, node 2 remains, then a node inside each device.
    const rows = [_]core.UnknownId{ .from(0), .from(2), .from(0), .from(1) };
    const columns = [_]core.UnknownId{ .from(0), .from(2), .from(1), .from(0) };
    var whole = try core.pattern.build(gpa, n + 3, &rows, &columns);
    defer whole.deinit(gpa);
    const drain: [n]u32 = @splat(2);
    const ground: [n]u32 = @splat(n + 3);
    const devices = try gpa.alloc(f64, 16 * n);
    defer gpa.free(devices);
    for (devices, 0..) |*cell, at| cell.* = @floatFromInt(at % 101);
    var one = [_]Own{.{ .first_node = 3, .node_count = 1, .instance_count = n, .terminals = .{ &drain, &ground, &ground, &ground }, .first_cell = 0, .cell_step = 16 }};
    const apart = try gpa.alloc(Own, n);
    defer gpa.free(apart);
    for (apart, 0..) |*own, device| own.* = .{ .first_node = @intCast(3 + device), .node_count = 1, .instance_count = 1, .terminals = .{ drain[device..], ground[device..], ground[device..], ground[device..] }, .first_cell = @intCast(16 * device), .cell_step = 16 };
    const planes = try gpa.alloc(f64, 3 * (n + 3));
    defer gpa.free(planes);
    const iterate, const together, const given = .{ planes[0 .. n + 3], planes[n + 3 ..][0 .. n + 3], planes[2 * (n + 3) ..] };
    for (iterate, 0..) |*volt, unknown| volt.* = @floatFromInt(unknown % 7);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var crew: exec.Pool = try .init(gpa, testing.io, 3);
    defer crew.deinit(gpa);
    var spent: [2]i96 = undefined;
    for (&spent, [2]usize{ least, n }) |*time, count| {
        one[0].instance_count = @intCast(count);
        var expected: Reduction = try .init(gpa, whole.pattern, &.{.{ .node = 0, .branch = 1, .negative = false }}, &one);
        defer expected.deinit();
        @memset(together, 5);
        expected.giveOwn(devices, iterate, together, &pool);
        var reduction: Reduction = try .init(gpa, whole.pattern, &.{.{ .node = 0, .branch = 1, .negative = false }}, apart[0..count]);
        defer reduction.deinit();
        for ([_]*exec.Pool{ &crew, &pool }) |workers| {
            @memset(given, 5);
            const start = std.Io.Clock.cpu_thread.now(testing.io);
            for (0..4) |_| reduction.giveOwn(devices, iterate, given, workers);
            time.* = start.durationTo(std.Io.Clock.cpu_thread.now(testing.io)).nanoseconds;
            try testing.expectEqualSlices(u64, @ptrCast(together), @ptrCast(given));
        }
    }
    errdefer std.debug.print("{d} and {d} us\n", .{ @divTrunc(spent[0], 1000), @divTrunc(spent[1], 1000) });
    try testing.expect(spent[1] < 16 * spent[0]);
}
