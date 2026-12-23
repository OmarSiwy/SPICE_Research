//! A thin structure made ready to be laid out in lanes (`lanes.zig`): a
//! pattern in; its rows ordered by independent sets, each one's shape as
//! words, and their levels out. Rows of one level and one shape are
//! eliminated side by side, and every layout, for one worker or for several, is made from this.
//! Cites: docs/DECISIONS.md SO5, SO6 and SO9.
//!
//! Contents:
//! - `pub const Error`: why a pattern has no order.
//! - `pub const group_rows_min`, `pub const counted_rows`: the fewest rows of a group, and those it is counted at.
//! - `pub const Rows = struct`: the matrix by rows, factored in their order.
//!     - `pub fn init(arena: Allocator, pattern: Pattern) Error!Rows`
//!     - `pub fn lowerOf(rows: *const Rows, step: u32) []const u32`
//!     - `pub fn upperOf(rows: *const Rows, step: u32) []const u32`
//!     - `pub fn slotsOf(rows: *const Rows, step: u32) []const u32`
//! - `pub const Shapes = struct`: what each row does, as words.
//!     - `pub const header`: words before the places of A's entries.
//!     - `pub fn init(arena: Allocator, rows: *const Rows) Allocator.Error!Shapes`
//!     - `pub fn of(shapes: *const Shapes, step: u32) []const u32`
//!     - `pub fn operationsOf(shapes: *const Shapes, step: u32) u64`
//!     - `pub fn same(shapes: *const Shapes, a: u32, b: u32) bool`
//! - `pub const Levels = struct`: which rows may run at once.
//!     - `pub fn init(arena: Allocator, structure: *const Symbolic) Allocator.Error!Levels`
//! - `pub const ByShape = struct`: the order within a level.
//!     - `pub fn before(by: ByShape, a: u32, b: u32) bool`
//! - `pub const Order = struct`: the three of one pattern, and what its rows cost.
//!     - `pub fn init(gpa: Allocator, pattern: Pattern) Error!Order`
//!     - `pub fn deinit(order: *Order) void`
//!     - `pub fn setsOf(order: *const Order, arena: Allocator, units: u32) Allocator.Error![]u32`
//!     - `pub fn bySet(order: *const Order, arena: Allocator, set_of: []const u32, sets: usize) Allocator.Error![]u32`
//! - `pub fn groupEnd(shapes: *const Shapes, level: []const u32, at: usize, rows_max: usize) usize`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Pattern = core.pattern.Pattern;
const symbolic_step = @import("symbolic.zig");
const Symbolic = symbolic_step.Symbolic;

/// Why a pattern has no order.
pub const Error = symbolic_step.Error;

/// The fewest rows a wide group holds; a row with no fellow runs alone.
pub const group_rows_min = 2;

/// The rows a group is counted at, whatever the plan's width.
pub const counted_rows = 8;

/// A by rows in the lane order: the structure of `A^T`, whose columns are
/// A's rows, so its L is A's U and its U is A's L, both by row.
pub const Rows = struct {
    structure: Symbolic,
    row_of_step: []const u32,
    /// Row `r`'s entries, by ascending step of their column: the slot of each.
    starts: []const u32,
    slots: []const u32,

    /// The rows of `pattern`, ordered by independent sets. Lives in `arena`.
    /// Errors: `OutOfMemory`, `StructurallySingular`.
    pub fn init(arena: Allocator, pattern: Pattern) Error!Rows {
        const n = pattern.unknownCount();
        const rows: []const u32 = @ptrCast(pattern.row_of);
        const column_of_step = try arena.alloc(u32, n);
        const step_of_row = try arena.alloc(u32, n);
        try symbolic_step.sequence(arena, pattern, .independent_sets, column_of_step, step_of_row);
        const step_of_column = try arena.alloc(u32, n);
        const row_of_step = try arena.alloc(u32, n);
        for (column_of_step, 0..) |column, step| step_of_column[column] = @intCast(step);
        for (step_of_row, 0..) |step, row| row_of_step[step] = @intCast(row);

        const starts = try arena.alloc(u32, n + 1);
        @memset(starts, 0);
        for (rows) |row| starts[row + 1] += 1;
        for (1..n + 1) |row| starts[row] += starts[row - 1];
        const filled = try arena.dupe(u32, starts[0..n]);
        const slots = try arena.alloc(u32, rows.len);
        const columns = try arena.alloc(u32, rows.len);
        for (column_of_step) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = rows[slot];
            slots[filled[row]] = @intCast(slot);
            columns[filled[row]] = column;
            filled[row] += 1;
        };
        return .{
            .structure = try symbolic_step.structureOf(arena, starts, columns, try arena.dupe(u32, row_of_step), step_of_column),
            .row_of_step = row_of_step,
            .starts = starts,
            .slots = slots,
        };
    }

    /// The steps row `step`'s L entries name, ascending.
    pub fn lowerOf(rows: *const Rows, step: u32) []const u32 {
        return rows.structure.upper_steps[rows.structure.upper_starts[step]..rows.structure.upper_starts[step + 1]];
    }

    /// The steps row `step`'s U entries right of the diagonal name, ascending.
    pub fn upperOf(rows: *const Rows, step: u32) []const u32 {
        return rows.structure.lower_steps[rows.structure.lower_starts[step]..rows.structure.lower_starts[step + 1]];
    }

    /// The slots of row `step`'s entries of A, by ascending step of their column.
    pub fn slotsOf(rows: *const Rows, step: u32) []const u32 {
        const row = rows.row_of_step[step];
        return rows.slots[rows.starts[row]..rows.starts[row + 1]];
    }
};

/// Each row's shape as words: the counts of its A, L and U entries; the
/// place in the row of each entry of A; and per L entry the U entries it
/// subtracts, a count and their places. Rows of equal words are eliminated
/// by the same operations on other data.
pub const Shapes = struct {
    starts: []const u32,
    words: []const u32,
    hashes: []const u64,

    /// Words before the places of A's entries.
    pub const header = 3;

    /// The shapes of all of `rows`. Lives in `arena`.
    pub fn init(arena: Allocator, rows: *const Rows) Allocator.Error!Shapes {
        const structure = &rows.structure;
        const n = structure.n;
        const starts = try arena.alloc(u32, n + 1);
        const words = try arena.alloc(u32, header * @as(usize, n) + rows.slots.len + structure.upper_steps.len + structure.counts.pairs);
        const hashes = try arena.alloc(u64, n);
        const place_of = try arena.alloc(u32, n);
        var count: u32 = 0;
        for (0..n) |step_index| {
            const step: u32 = @intCast(step_index);
            starts[step] = count;
            const lower = rows.lowerOf(step);
            const upper = rows.upperOf(step);
            for (lower, 0..) |earlier, place| place_of[earlier] = @intCast(place);
            place_of[step] = @intCast(lower.len);
            for (upper, lower.len + 1..) |later, place| place_of[later] = @intCast(place);
            const row = rows.row_of_step[step];
            words[count..][0..header].* = .{ rows.starts[row + 1] - rows.starts[row], @intCast(lower.len), @intCast(upper.len) };
            count += header;
            for (rows.starts[row]..rows.starts[row + 1]) |entry| {
                words[count] = place_of[structure.step_of_slot[entry]];
                count += 1;
            }
            for (lower) |earlier| {
                const above = rows.upperOf(earlier);
                words[count] = @intCast(above.len);
                for (words[count + 1 ..][0..above.len], above) |*place, column| place.* = place_of[column];
                count += 1 + @as(u32, @intCast(above.len));
            }
            hashes[step] = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(words[starts[step]..count]));
        }
        starts[n] = count;
        assert(count == words.len);
        return .{ .starts = starts, .words = words, .hashes = hashes };
    }

    /// The words of row `step`.
    pub fn of(shapes: *const Shapes, step: u32) []const u32 {
        return shapes.words[shapes.starts[step]..shapes.starts[step + 1]];
    }

    /// What one row costs in the factor and both sweeps, in the unit of
    /// `Counts.operations`: its entries gathered, its updates, its L and U
    /// entries stored and swept, and `group_overhead`.
    pub fn operationsOf(shapes: *const Shapes, step: u32) u64 {
        const words = shapes.of(step);
        const fills = words[0];
        const lower = words[1];
        const upper = words[2];
        // Past the header: a place per entry of A, a count per L entry, a place per update.
        const updates = words.len - header - fills - lower;
        return fills + updates + 2 * (@as(u64, lower) + upper) + group_overhead;
    }

    /// Whether two rows are eliminated alike. Equal hashes are not enough.
    pub fn same(shapes: *const Shapes, a: u32, b: u32) bool {
        return shapes.hashes[a] == shapes.hashes[b] and std.mem.eql(u32, shapes.of(a), shapes.of(b));
    }
};

/// The steps by level, ascending within one: a step lies above every step
/// its L entries name and below every step its U entries name, so a level's
/// rows neither read each other nor are read back out of turn.
pub const Levels = struct {
    starts: []const u32,
    steps: []u32,
    level: []const u32,

    /// The levels of `structure`. Lives in `arena`.
    pub fn init(arena: Allocator, structure: *const Symbolic) Allocator.Error!Levels {
        const n = structure.n;
        const level = try arena.alloc(u32, n);
        @memset(level, 0);
        var highest: u32 = 0;
        // Steps ascend, and a U entry names a later step, so a step's level
        // is final when it is reached.
        for (0..n) |step| {
            for (structure.upper_steps[structure.upper_starts[step]..structure.upper_starts[step + 1]]) |earlier| level[step] = @max(level[step], level[earlier] + 1);
            for (structure.lower_steps[structure.lower_starts[step]..structure.lower_starts[step + 1]]) |later| level[later] = @max(level[later], level[step] + 1);
            highest = @max(highest, level[step]);
        }
        const starts = try arena.alloc(u32, highest + 2);
        @memset(starts, 0);
        for (level) |at| starts[at + 1] += 1;
        for (1..starts.len) |at| starts[at] += starts[at - 1];
        const filled = try arena.dupe(u32, starts);
        const steps = try arena.alloc(u32, n);
        for (level, 0..) |at, step| {
            steps[filled[at]] = @intCast(step);
            filled[at] += 1;
        }
        return .{ .starts = starts, .steps = steps, .level = level };
    }
};

/// Rows of one level by shape, then by where the first row they read lies,
/// then by step: a total order, so the plan is one for a pattern.
pub const ByShape = struct {
    hashes: []const u64,
    first_source: []const u32,

    /// Whether step `a` goes before `b`.
    pub fn before(by: ByShape, a: u32, b: u32) bool {
        if (by.hashes[a] != by.hashes[b]) return by.hashes[a] < by.hashes[b];
        if (by.first_source[a] != by.first_source[b]) return by.first_source[a] < by.first_source[b];
        return a < b;
    }
};

/// A thin structure ordered by independent sets, with its rows' levels and
/// shapes: what every plan of it is laid out from.
pub const Order = struct {
    arena: std.heap.ArenaAllocator,
    rows: Rows,
    shapes: Shapes,
    levels: Levels,
    /// Per step its operations, shared with up to `counted_rows` alike rows of its level.
    work: []const f64,
    /// All of them, counted by groups: the same for every width and every number of workers, so what is
    /// admitted on it is too.
    operations: u64,

    /// Orders `pattern`. Caller owns the result and must `deinit` it.
    /// Errors: `OutOfMemory`, `StructurallySingular`.
    pub fn init(gpa: Allocator, pattern: Pattern) Error!Order {
        var held: std.heap.ArenaAllocator = .init(gpa);
        errdefer held.deinit();
        const arena = held.allocator();
        const rows: Rows = try .init(arena, pattern);
        const shapes: Shapes = try .init(arena, &rows);
        const levels: Levels = try .init(arena, &rows.structure);
        const work = try arena.alloc(f64, rows.structure.n);
        const same = try arena.alloc(u32, rows.structure.n);
        @memset(same, 0);
        var operations: u64 = 0;
        for (levels.starts[0 .. levels.starts.len - 1], levels.starts[1..]) |from, to| {
            const level = levels.steps[from..to];
            std.mem.sortUnstable(u32, level, ByShape{ .hashes = shapes.hashes, .first_source = same }, ByShape.before);
            var at: usize = 0;
            while (at < level.len) {
                const end = groupEnd(&shapes, level, at, counted_rows);
                const own = shapes.operationsOf(level[at]);
                operations += own;
                for (level[at..end]) |step| work[step] = @as(f64, @floatFromInt(own)) / @as(f64, @floatFromInt(end - at));
                at = end;
            }
        }
        // Last: the arena is copied into the result.
        return .{ .arena = held, .rows = rows, .shapes = shapes, .levels = levels, .work = work, .operations = operations };
    }

    /// Frees it; the plans made of it stand.
    pub fn deinit(order: *Order) void {
        order.arena.deinit();
        order.* = undefined;
    }

    /// Per step its set, of a tree over `units` stretches of the matrix of
    /// even work: the lowest over every stretch that the rows it reads, and
    /// those they read, lie in. So a set reads itself and what is under it, a
    /// worker eliminates the rows it assembled, and rows numbered along a wire leave
    /// few to the sets above. Set `u` is stretch `u`, the ones above follow by height, the top is the last.
    /// Lives in `arena`. Asserts a power of two.
    pub fn setsOf(order: *const Order, arena: Allocator, units: u32) Allocator.Error![]u32 {
        assert(std.math.isPowerOfTwo(units));
        const rows = &order.rows;
        const n = rows.structure.n;
        const by_row = try arena.alloc(f64, n);
        var all: f64 = 0;
        for (rows.row_of_step, order.work) |row, own| {
            by_row[row] = own;
            all += own;
        }
        const stretch = try arena.alloc(u32, n);
        const share = all / @as(f64, @floatFromInt(units));
        var before: f64 = 0;
        for (stretch, by_row) |*to, own| {
            to.* = @min(units - 1, @as(u32, @intFromFloat((before + own / 2) / share)));
            before += own;
        }
        // The first and the last stretch under each step; a step is reached once all it reads are.
        const first = try arena.alloc(u32, n);
        const last = try arena.alloc(u32, n);
        for (first, last, rows.row_of_step) |*low, *high, row| {
            low.* = stretch[row];
            high.* = stretch[row];
        }
        for (0..n) |step_index| {
            const step: u32 = @intCast(step_index);
            for (rows.lowerOf(step)) |earlier| {
                first[step] = @min(first[step], first[earlier]);
                last[step] = @max(last[step], last[earlier]);
            }
            for (rows.upperOf(step)) |later| {
                first[later] = @min(first[later], first[step]);
                last[later] = @max(last[later], last[step]);
            }
        }
        for (first, last) |*set, high| {
            // Half as many sets a height, the stretches at height 0.
            const height: u5 = @intCast(32 - @clz(set.* ^ high));
            set.* = 2 * units - (2 * units >> height) + (set.* >> height);
        }
        return first;
    }

    /// The steps set by set, by level within one. Lives in `arena`.
    pub fn bySet(order: *const Order, arena: Allocator, set_of: []const u32, sets: usize) Allocator.Error![]u32 {
        const filled = try arena.alloc(u32, sets + 1);
        @memset(filled, 0);
        for (set_of) |set| filled[set + 1] += 1;
        for (1..filled.len) |at| filled[at] += filled[at - 1];
        const steps = try arena.alloc(u32, set_of.len);
        for (order.levels.steps) |step| {
            steps[filled[set_of[step]]] = step;
            filled[set_of[step]] += 1;
        }
        return steps;
    }
};

/// What one group costs beside its entries, in the same unit: the pivot's
/// division, the loops' set-up and the row's unknown.
const group_overhead = 8;

/// Where the group that starts at `level[at]` ends: `rows_max` alike rows
/// at most, or the one row where it has no fellow beside it.
pub fn groupEnd(shapes: *const Shapes, level: []const u32, at: usize, rows_max: usize) usize {
    var end = at + 1;
    while (end < level.len and end - at < rows_max and shapes.same(level[at], level[end])) end += 1;
    return if (end - at < group_rows_min) at + 1 else end;
}
