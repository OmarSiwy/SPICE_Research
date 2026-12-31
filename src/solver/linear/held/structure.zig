//! What the held solver keeps of one topology: the pattern of the Newton
//! matrix and an elimination order in; the matrix's rows in that order, cut
//! into slices for the product, and the lower triangle of its symmetric
//! part, which every held factor is made on, out. The solver's vectors are
//! in elimination order throughout, so a sweep needs no permutation.
//! Cites: `research/campaign/matrix/REPORT.md` (the solver this is the core's
//! form of); docs/DECISIONS.md HF1.
//!
//! Contents:
//! - `pub const Structure = struct`: one topology's.
//!     - `pub fn init(gpa: Allocator, pattern: Pattern, unknown_of: []const u32) Allocator.Error!?Structure`
//!     - `pub fn cut(structure: *Structure, gpa: Allocator, pattern: Pattern, starts: []const u32, rows: []const u32, parts: u32) Allocator.Error!void`
//!     - `pub fn deinit(structure: *Structure) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Matrix = @import("slices.zig").Matrix;
const Tree = @import("../sparse_lu/root.zig").tree.Tree;
const Pattern = core.pattern.Pattern;

/// One topology's structure. Immutable; every slice lives in `arena`.
pub const Structure = struct {
    arena: std.heap.ArenaAllocator,
    n: u32,
    slot_count: u32,
    /// The unknown eliminated at each step.
    unknown_of: []const u32,
    /// Per step, the slot of its diagonal.
    diagonal: []const u32,
    /// The matrix by rows, columns ascending: `row_starts[i] .. row_starts[i + 1]`.
    row_starts: []const u32,
    columns: []const u32,
    slots: []const u32,
    /// The pairs of the symmetric part, by the earlier step `j`: the later
    /// ones, ascending, and a slot at which the matrix holds the pair, the
    /// other half's where the pattern has only one.
    lower_starts: []const u32,
    lower_rows: []const u32,
    lower_slots: []const u32,
    matrix: Matrix,
    /// The unknowns cut into parts, `tree`'s rows the steps.
    tree: Tree,

    /// The structure of `pattern` eliminated in the order `unknown_of`, or
    /// null where an unknown has no diagonal slot: a branch, which this
    /// solver does not take. Allocates into its own arena, scratch in `gpa`;
    /// caller owns the result and must `deinit` it.
    /// Asserts an order of every unknown.
    pub fn init(gpa: Allocator, pattern: Pattern, unknown_of: []const u32) Allocator.Error!?Structure {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const made = try build(&arena, gpa, pattern, unknown_of, null);
        if (made == null) arena.deinit();
        return made;
    }

    /// Cuts the unknowns into `parts` parts by a factor made on this
    /// structure, whose column `j` holds `rows[starts[j] .. starts[j + 1]]`:
    /// another order with the same fill, and its tree. `pattern` is the one
    /// given to `init`. Errors: `OutOfMemory`, the structure then as it was.
    pub fn cut(structure: *Structure, gpa: Allocator, pattern: Pattern, starts: []const u32, rows: []const u32, parts: u32) Allocator.Error!void {
        const n: usize = structure.n;
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const extra = try gpa.alloc(f64, n);
        defer gpa.free(extra);
        for (extra, structure.row_starts[0..n], structure.row_starts[1..]) |*work, from, to| work.* = vector_work + matrix_work * @as(f64, @floatFromInt(to - from));
        const words = try gpa.alloc(u32, 2 * n);
        defer gpa.free(words);
        const order = words[0..n];
        const tree: Tree = try .cut(arena.allocator(), gpa, starts, rows, extra, .{ .starts = structure.row_starts, .columns = structure.columns }, parts, order);
        const unknown_of = words[n..];
        for (unknown_of, order) |*unknown, step| unknown.* = structure.unknown_of[step];
        const made = (try build(&arena, gpa, pattern, unknown_of, tree)).?;
        structure.deinit();
        structure.* = made;
    }

    /// Frees everything the structure holds.
    pub fn deinit(structure: *Structure) void {
        structure.arena.deinit();
        structure.* = undefined;
    }

    // ---- private ----

    /// The structure on `arena`, which holds the tree if there is one and
    /// is copied into the result; the caller frees it where there is none.
    fn build(arena: *std.heap.ArenaAllocator, gpa: Allocator, pattern: Pattern, unknown_of: []const u32, made: ?Tree) Allocator.Error!?Structure {
        const n = pattern.unknownCount();
        assert(unknown_of.len == n);
        const memory = arena.allocator();
        const scratch = try gpa.alloc(u32, 2 * @as(usize, n));
        defer gpa.free(scratch);
        const step_of = scratch[0..n];
        const cursors = scratch[n..];
        for (unknown_of, 0..) |unknown, step| step_of[unknown] = @intCast(step);

        // Rows: a count, then the columns in ascending steps.
        const row_starts = try memory.alloc(u32, @as(usize, n) + 1);
        @memset(row_starts, 0);
        for (pattern.row_of) |row| row_starts[step_of[row.index()] + 1] += 1;
        for (0..n) |i| row_starts[i + 1] += row_starts[i];
        @memcpy(cursors, row_starts[0..n]);
        const columns = try memory.alloc(u32, pattern.slotCount());
        const slots = try memory.alloc(u32, pattern.slotCount());
        const diagonal = try memory.alloc(u32, n);
        @memset(diagonal, none);
        for (unknown_of, 0..) |unknown, j| for (pattern.column_starts[unknown]..pattern.column_starts[unknown + 1]) |slot| {
            const i = step_of[pattern.row_of[slot].index()];
            columns[cursors[i]] = @intCast(j);
            slots[cursors[i]] = @intCast(slot);
            cursors[i] += 1;
            if (i == j) diagonal[i] = @intCast(slot);
        };
        if (std.mem.findScalar(u32, diagonal, none) != null) return null;

        // The pairs of step `j`: the later columns of its row and the later rows of its column.
        const lower_starts = try memory.alloc(u32, @as(usize, n) + 1);
        lower_starts[0] = 0;
        var pairs: std.ArrayList(Pair) = .empty;
        defer pairs.deinit(gpa);
        const met = cursors;
        @memset(met, none);
        for (unknown_of, 0..) |unknown, j| {
            const first = pairs.items.len;
            for (row_starts[j]..row_starts[j + 1]) |k| if (columns[k] > j) {
                met[columns[k]] = @intCast(j);
                try pairs.append(gpa, .{ .row = columns[k], .slot = slots[k] });
            };
            for (pattern.column_starts[unknown]..pattern.column_starts[unknown + 1]) |slot| {
                const i = step_of[pattern.row_of[slot].index()];
                if (i <= j or met[i] == j) continue;
                try pairs.append(gpa, .{ .row = i, .slot = @intCast(slot) });
            }
            std.sort.pdq(Pair, pairs.items[first..], {}, Pair.before);
            lower_starts[j + 1] = @intCast(pairs.items.len);
        }
        const lower_rows = try memory.alloc(u32, pairs.items.len);
        const lower_slots = try memory.alloc(u32, pairs.items.len);
        for (pairs.items, lower_rows, lower_slots) |pair, *row, *slot| {
            row.* = pair.row;
            slot.* = pair.slot;
        }
        const tree: Tree = made orelse try .single(memory, n);
        const matrix: Matrix = try .init(memory, row_starts, columns, slots, tree.spans);
        const kept = try memory.dupe(u32, unknown_of);
        // Last: the arena is copied into the result, so nothing may allocate after it.
        return .{
            .arena = arena.*,
            .n = n,
            .slot_count = pattern.slotCount(),
            .unknown_of = kept,
            .diagonal = diagonal,
            .row_starts = row_starts,
            .columns = columns,
            .slots = slots,
            .lower_starts = lower_starts,
            .lower_rows = lower_rows,
            .lower_slots = lower_slots,
            .matrix = matrix,
            .tree = tree,
        };
    }
};

/// A later step that meets an earlier one, and where the matrix says so.
const Pair = struct {
    row: u32,
    slot: u32,

    fn before(_: void, a: Pair, b: Pair) bool {
        return a.row < b.row;
    }
};

const none = std.math.maxInt(u32);

/// What a row costs a direction outside the sweeps, in entries of a sweep: its vectors, and an entry of its own.
const vector_work = 3;
const matrix_work = 0.5;
