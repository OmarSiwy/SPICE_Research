//! The symbolic step of the sparse LU, once per sparsity pattern and shared
//! by every lane: a pattern in; the column order, the frozen pivot
//! sequence, the nonzero pattern of L and U in the order the replay walks
//! it, the level sets the replay runs in, and the counts the planner
//! prices out. The frozen pivot sequence is a zero-free diagonal
//! (`transversal.zig`) under a fill-reducing order: the sequence threshold
//! partial pivoting with diagonal preference takes whenever every pivot
//! passes its test, fixed before any value is seen so that no lane's
//! pivots depend on another lane's values. A lane where a pivot fails gets
//! a fresh pivoted factor of its own (`pivot.zig`), whose structure is a
//! `Symbolic` too, built by the same `Walk`.
//! Cites: Gilbert and Peierls, "Sparse partial pivoting in time
//! proportional to arithmetic operations", SIAM J. Sci. Stat. Comput. 9(5),
//! 1988 (the reach); Demmel, Eisenstat, Gilbert, Li and Liu, "A
//! supernodal approach to sparse partial pivoting", SIAM J. Matrix Anal.
//! Appl. 20(3), 1999 (supernodes of L); Eisenstat and Liu, "Exploiting
//! structural symmetry in a sparse partial pivoting code", SIAM J. Sci.
//! Comput. 14(1), 1993 (symmetric pruning, as KLU does it); ESpice `main`
//! `src/solver/lu_factor.zig` (the walk), `lu_census.zig` (levels and F)
//! and `lu_panel.zig` (a supernode run subtracts per row in step order) at
//! 9578555; build brief 4.6 and 4.9 ("Features"); docs/DECISIONS.md,
//! entries K1 to K3 and K11.
//!
//! Contents:
//! - `pub const Ordering = enum(u8)`: how the columns are ordered.
//! - `pub const wide_front: u32`: the order from which a front counts as wide.
//! - `pub const Counts = struct`: what one refactor stores and costs.
//! - `pub const Error`: why a pattern has no symbolic factor.
//! - `pub const Symbolic = struct`: the frozen structure every lane replays.
//!     - `pub fn init(gpa: Allocator, pattern: Pattern, ordering: Ordering) Error!Symbolic`
//!     - `pub fn initOn(gpa: Allocator, pattern: Pattern, pivots: Pivots) Allocator.Error!Symbolic`
//!     - `pub fn deinit(symbolic: *Symbolic, gpa: Allocator) void`
//! - `pub const Pivots = struct`: the frozen pivot sequence alone.
//!     - `pub fn init(gpa: Allocator, pattern: Pattern, ordering: Ordering) Error!Pivots`
//!     - `pub fn deinit(pivots: *Pivots, gpa: Allocator) void`
//! - `pub fn sequence(gpa: Allocator, pattern: Pattern, ordering: Ordering, column_of_step: []u32, step_of_row: []u32) Error!void`: the frozen pivots.
//! - `pub fn structureOf(gpa: Allocator, column_starts: []const u32, rows: []const u32, column_of_step: []u32, step_of_row: []u32) Allocator.Error!Symbolic`: L and U under given pivots.
//! - `pub const Walk = struct`: the column-by-column build both factors share.
//!     - `pub const prune_length: u32`, `pub const never: u32`: the L columns worth pruning, and none.
//!     - `pub fn init(gpa: Allocator, n: u32, prune_from: u32) Allocator.Error!Walk`
//!     - `pub fn deinit(walk: *Walk, gpa: Allocator) void`
//!     - `pub fn begin(walk: *Walk, step: u32) void`
//!     - `pub fn reach(walk: *Walk, column_rows: []const u32, step_of_row: []const u32, step: u32) []const u32`
//!     - `pub fn prune(walk: *Walk, step: u32, pivot_row: u32, step_of_row: []const u32) void`
//!     - `pub fn reserve(walk: *Walk, gpa: Allocator, count: usize) Allocator.Error!void`
//!     - `pub fn finish(walk: *Walk, gpa: Allocator, column_starts: []const u32, rows: []const u32, column_of_step: []u32, step_of_row: []u32, lower_order: ?[]u32) Allocator.Error!Symbolic`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const transversal = @import("transversal.zig");
const Pairs = @import("pairs.zig").Pairs;
const numbering = @import("numbering.zig");
const minimum_degree = @import("minimum_degree.zig");
const nested_dissection = @import("nested_dissection/root.zig");
const independent_sets = @import("independent_sets.zig");
const etree = @import("etree.zig");
const Pattern = core.pattern.Pattern;

/// How the columns are ordered before the frozen pivot sequence is laid
/// on them: a choice of the symbolic step, which the planner makes per
/// block from the counts each order gives (`plan.Ordering`).
pub const Ordering = enum(u8) {
    /// The pattern's own column order: the reference a fill-reducing order is measured against.
    natural,
    /// Approximate minimum degree on the matched pattern's A + A^T.
    minimum_degree,
    /// The same on the pattern's own numbering alone, for a matrix factored once: the second numbering (`numbering.zig`) repays itself in 15 factors.
    minimum_degree_once,
    /// Nested dissection on the matched pattern's A + A^T, minimum degree on its leaves (registered item 1).
    nested_dissection,
    /// Rounds of independent sets on the matched pattern's A + A^T: the lane factor's shallow order (`lanes.zig`).
    independent_sets,
};

/// The order from which a front counts as wide (brief 2.5: "columns at least 256 wide").
pub const wide_front: u32 = 256;

/// What one numeric refactor stores and costs, for the planner.
pub const Counts = struct {
    /// nnz(L + U): the entries of both factors, the diagonal once.
    nonzeros: u64,
    /// F: the multiply-subtract pairs of one refactor, one per L entry of
    /// each step a U entry names. Divisions are not counted.
    pairs: u64,
    /// Levels: the longest chain of steps each of which waits on the one before.
    depth: u32,
    /// The order of the widest front: one plus the most entries of one
    /// step's L column or U row.
    widest_front: u32,
    /// The pairs of F that update from a step whose front is at least `wide_front`.
    wide_pairs: u64,
    /// Fundamental supernodes: maximal runs of steps whose L columns nest.
    supernodes: u32,
    /// The widest supernode, in steps: the order of the largest pivot block.
    widest_supernode: u32,
};

/// Why a pattern has no symbolic factor.
pub const Error = Allocator.Error || transversal.Error;

/// The frozen structure of a factor `P A Q = L U`: every array is built
/// once and read by every lane's replay and solve. Indices are plain `u32`
/// because the replay's body also runs as a GPU entry, where a handle's
/// assertion cannot.
pub const Symbolic = struct {
    /// Rows and columns.
    n: u32,
    /// The pattern's column starts, copied: the replay scatters A column by column.
    column_starts: []const u32,
    /// The A column factored at each pivot step.
    column_of_step: []const u32,
    /// The pivot step of each A row.
    step_of_row: []const u32,
    /// The pivot step of each slot's row: where the replay scatters its value.
    step_of_slot: []const u32,
    /// L below a unit diagonal, by pivot step: step `k`'s entries are
    /// `lower_starts[k] .. lower_starts[k + 1]`, each naming its row's step.
    lower_starts: []const u32,
    lower_steps: []const u32,
    /// U above the diagonal, by pivot step, each step's entries in the
    /// topological order the replay must take them in.
    upper_starts: []const u32,
    upper_steps: []const u32,
    /// The steps by level, ascending within a level: level `v` holds
    /// `steps_by_level[level_starts[v] .. level_starts[v + 1]]`, and every
    /// step a U entry names lies in an earlier level.
    level_starts: []const u32,
    steps_by_level: []const u32,
    /// The fundamental supernodes: supernode `s` holds steps
    /// `supernode_starts[s] .. supernode_starts[s + 1]`. Each step's L
    /// column is the steps after it in its supernode, then the rows below
    /// the supernode, which every column of it shares, in one order.
    supernode_starts: []const u32,
    /// The supernode of each step.
    supernode_of_step: []const u32,
    counts: Counts,

    /// The symbolic factor of `pattern` under `ordering`: the zero-free
    /// diagonal, the order, the frozen pivot sequence, the structure of L
    /// and U, the levels and the counts. Allocates every array from `gpa`
    /// and frees its scratch before it returns; the caller owns the result
    /// and must `deinit` it with `gpa`. Errors: `OutOfMemory`;
    /// `StructurallySingular` when no zero-free diagonal exists.
    /// Asserts that the pattern has at least one unknown.
    pub fn init(gpa: Allocator, pattern: Pattern, ordering: Ordering) Error!Symbolic {
        var pivots: Pivots = try .init(gpa, pattern, ordering);
        errdefer pivots.deinit(gpa);
        return initOn(gpa, pattern, pivots);
    }

    /// `init` on the pivot sequence of `pattern` found before, whose tables
    /// the result then owns; on an error they stay the caller's.
    pub fn initOn(gpa: Allocator, pattern: Pattern, pivots: Pivots) Allocator.Error!Symbolic {
        return structureOf(gpa, pattern.column_starts, @ptrCast(pattern.row_of), pivots.column_of_step, pivots.step_of_row);
    }

    /// Frees every array with the `gpa` that built it.
    pub fn deinit(symbolic: *Symbolic, gpa: Allocator) void {
        inline for (.{ "column_starts", "column_of_step", "step_of_row", "step_of_slot", "lower_starts", "lower_steps", "upper_starts", "upper_steps", "level_starts", "steps_by_level", "supernode_starts", "supernode_of_step" }) |field| {
            gpa.free(@field(symbolic, field));
        }
        symbolic.* = undefined;
    }
};

/// The frozen pivot sequence of a pattern alone, before any structure: for
/// a caller that counts what an order would cost before it builds on it.
pub const Pivots = struct {
    /// The column of each step.
    column_of_step: []u32,
    /// The step of each row.
    step_of_row: []u32,

    /// `sequence` into tables of its own. The caller owns them: `deinit`,
    /// or hand them to `Symbolic.initOn`. Asserts at least one unknown.
    pub fn init(gpa: Allocator, pattern: Pattern, ordering: Ordering) Error!Pivots {
        const n = pattern.unknownCount();
        assert(n >= 1);
        const column_of_step = try gpa.alloc(u32, n);
        errdefer gpa.free(column_of_step);
        const step_of_row = try gpa.alloc(u32, n);
        errdefer gpa.free(step_of_row);
        try sequence(gpa, pattern, ordering, column_of_step, step_of_row);
        return .{ .column_of_step = column_of_step, .step_of_row = step_of_row };
    }

    /// Frees both tables with the `gpa` that built them.
    pub fn deinit(pivots: *Pivots, gpa: Allocator) void {
        gpa.free(pivots.column_of_step);
        gpa.free(pivots.step_of_row);
        pivots.* = undefined;
    }
};

/// The column-by-column build of a factor's structure, shared by the
/// frozen analysis and the fresh pivoted factor so that both lay out L and
/// U, and order U, identically: the reach of each column through the graph
/// of L, then `finish`. While it runs, L entries name rows; `finish` turns
/// them into steps. The search follows `edges`, L's rows cut by symmetric
/// pruning: once a later step's pivot row lies in an L column and that
/// column's step in the later step's U, every row below is reached through
/// the later step too, and the search need not see it twice. Scratch and
/// lists are owned by the walk until `finish`.
pub const Walk = struct {
    n: u32,
    /// The shortest L column `prune` cuts.
    prune_from: u32,
    /// The step + 1 whose reach last visited each row.
    mark: []u32,
    /// The depth-first stack and each stacked row's scan position in its L column.
    stack: []u32,
    cursors: []u32,
    /// The reached rows of the current column, in finish order.
    reached: []u32,
    lower_starts: []u32,
    upper_starts: []u32,
    /// Where each step's edges end; they start where its L column does.
    edge_ends: []u32,
    /// 1 where a step's edges are cut already.
    pruned: []u32,
    lower_rows: std.ArrayList(u32) = .empty,
    upper_steps: std.ArrayList(u32) = .empty,
    /// What the search follows: L's rows, column for column in the same
    /// place, each cut column's kept rows first.
    edges: std.ArrayList(u32) = .empty,

    /// The L column length from which cutting repays the search for the
    /// pivot row: a search passes over a shorter column in as much time.
    pub const prune_length: u32 = 8;
    /// A walk that cuts nothing, whose caller changes L after a step.
    pub const never: u32 = std.math.maxInt(u32);

    /// Words of scratch a row or step takes, and the two tables' one word more.
    const words_per_row = 8;

    /// Allocates the scratch of an `n`-column build that cuts L columns of
    /// `prune_from` rows and more (`prune_length`, or `never`). Caller owns
    /// the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, n: u32, prune_from: u32) Allocator.Error!Walk {
        assert(n >= 1);
        const words = try gpa.alloc(u32, words_per_row * @as(usize, n) + 2);
        @memset(words, 0);
        var rest = words;
        return .{
            .n = n,
            .prune_from = prune_from,
            .mark = take(&rest, n),
            .stack = take(&rest, n),
            .cursors = take(&rest, n),
            .reached = take(&rest, n),
            .lower_starts = take(&rest, n + 1),
            .upper_starts = take(&rest, n + 1),
            .edge_ends = take(&rest, n),
            .pruned = take(&rest, n),
        };
    }

    /// Frees the scratch and any list `finish` did not take.
    pub fn deinit(walk: *Walk, gpa: Allocator) void {
        gpa.free(walk.mark.ptr[0 .. words_per_row * @as(usize, walk.n) + 2]);
        walk.edges.deinit(gpa);
        walk.lower_rows.deinit(gpa);
        walk.upper_steps.deinit(gpa);
        walk.* = undefined;
    }

    /// Opens step `step`: its L and U entries start where the lists end.
    /// Asserts that steps open in order.
    pub fn begin(walk: *Walk, step: u32) void {
        assert(step < walk.n);
        if (step > 0) assert(walk.lower_starts[step] <= walk.lower_rows.items.len);
        walk.lower_starts[step] = @intCast(walk.lower_rows.items.len);
        walk.upper_starts[step] = @intCast(walk.upper_steps.items.len);
    }

    /// The rows reachable from `column_rows` (one column of A) through the
    /// graph of L, in depth-first finish order: a row pivoted before `step`
    /// leads on to its step's edges, any other row is a leaf. Every
    /// row of the column's L and U is among them. The result is valid until
    /// the next `reach`. O(entries visited).
    /// Asserts that `step` is the open step and every row is below `n`.
    pub fn reach(walk: *Walk, column_rows: []const u32, step_of_row: []const u32, step: u32) []const u32 {
        assert(walk.lower_starts[step] == walk.lower_rows.items.len);
        const stamp = step + 1;
        // A walk that never cuts follows L itself.
        const cuts = walk.prune_from != never;
        const edges = if (cuts) walk.edges.items else walk.lower_rows.items;
        const edge_ends = if (cuts) walk.edge_ends else walk.lower_starts[1..];
        var count: usize = 0;
        for (column_rows) |root| {
            assert(root < walk.n);
            if (walk.mark[root] == stamp) continue;
            walk.mark[root] = stamp;
            walk.stack[0] = root;
            walk.cursors[0] = if (step_of_row[root] < step) walk.lower_starts[step_of_row[root]] else 0;
            var depth: usize = 0;
            // Each pass pushes a row not yet marked for this step or finishes
            // the top one, so it ends within twice the row count.
            var passes: usize = 0;
            while (true) : (passes += 1) {
                assert(passes <= 2 * walk.n);
                const row = walk.stack[depth];
                const end = if (step_of_row[row] < step) edge_ends[step_of_row[row]] else 0;
                const descended = while (walk.cursors[depth] < end) {
                    const child = edges[walk.cursors[depth]];
                    walk.cursors[depth] += 1;
                    if (walk.mark[child] == stamp) continue;
                    walk.mark[child] = stamp;
                    depth += 1;
                    walk.stack[depth] = child;
                    walk.cursors[depth] = if (step_of_row[child] < step) walk.lower_starts[step_of_row[child]] else 0;
                    break true;
                } else false;
                if (descended) continue;
                walk.reached[count] = row;
                count += 1;
                if (depth == 0) break;
                depth -= 1;
            }
        }
        assert(count <= walk.n);
        return walk.reached[0..count];
    }

    /// Closes step `step`, whose L and U entries are appended and whose
    /// pivot is row `pivot_row`: its L rows become its edges, and every
    /// step its U names whose L column holds `pivot_row` keeps as edges only
    /// the rows pivoted by now (`step_of_row` at most `step`), once, since
    /// the rows left out lie in this step's L column too. Which rows
    /// `reach` returns is unchanged; their order is not. Nothing to do in a
    /// walk that never cuts. O(entries of the columns looked through), each
    /// of which the caller's elimination walks as well.
    /// Asserts that `step` is open and `reserve` made the room.
    pub fn prune(walk: *Walk, step: u32, pivot_row: u32, step_of_row: []const u32) void {
        if (walk.prune_from == never) return;
        const start = walk.lower_starts[step];
        assert(walk.edges.items.len == start);
        assert(step_of_row[pivot_row] == step);
        walk.edges.appendSliceAssumeCapacity(walk.lower_rows.items[start..]);
        walk.edge_ends[step] = @intCast(walk.edges.items.len);
        for (walk.upper_steps.items[walk.upper_starts[step]..]) |earlier| {
            const edges = walk.edges.items[walk.lower_starts[earlier]..walk.edge_ends[earlier]];
            if (walk.pruned[earlier] == 1 or edges.len < walk.prune_from) continue;
            if (std.mem.findScalar(u32, edges, pivot_row) == null) continue;
            var kept: u32 = 0;
            for (edges) |row| {
                edges[kept] = row;
                kept += @intFromBool(step_of_row[row] <= step);
            }
            assert(kept >= 1);
            walk.edge_ends[earlier] = walk.lower_starts[earlier] + kept;
            walk.pruned[earlier] = 1;
        }
    }

    /// Makes room for one column's entries, at most `count` in each list,
    /// before any is appended, so an allocation failure leaves the lists whole.
    pub fn reserve(walk: *Walk, gpa: Allocator, count: usize) Allocator.Error!void {
        try walk.lower_rows.ensureUnusedCapacity(gpa, count);
        try walk.upper_steps.ensureUnusedCapacity(gpa, count);
        if (walk.prune_from != never) try walk.edges.ensureUnusedCapacity(gpa, count);
    }

    /// Closes the build of a factor of the pattern `column_starts`, `rows`:
    /// turns L's rows into steps and sorts each L and U column by step,
    /// maps every slot to its row's step, finds the fundamental supernodes,
    /// builds the level sets and the counts, and returns the `Symbolic`,
    /// which takes ownership of `column_of_step`, `step_of_row` and the
    /// lists (all allocated from `gpa`). When `lower_order` is given (one
    /// word per L entry) it receives, for each stored L entry, the index of
    /// the entry the walk appended there, so a factor that appended values
    /// beside the rows can put them in the same order; such a factor
    /// appends each U column by ascending step already. On an allocation
    /// failure nothing is taken.
    /// Asserts that every step was built and every row pivots once.
    pub fn finish(walk: *Walk, gpa: Allocator, column_starts: []const u32, rows: []const u32, column_of_step: []u32, step_of_row: []u32, lower_order: ?[]u32) Allocator.Error!Symbolic {
        const n = walk.n;
        assert(column_of_step.len == n);
        assert(step_of_row.len == n);
        assert(column_starts.len == n + 1);
        walk.lower_starts[n] = @intCast(walk.lower_rows.items.len);
        walk.upper_starts[n] = @intCast(walk.upper_steps.items.len);
        if (lower_order) |order| assert(order.len == walk.lower_rows.items.len);

        const starts = try gpa.dupe(u32, column_starts);
        errdefer gpa.free(starts);
        const step_of_slot = try gpa.alloc(u32, rows.len);
        errdefer gpa.free(step_of_slot);
        const lower_starts = try gpa.dupe(u32, walk.lower_starts);
        errdefer gpa.free(lower_starts);
        const upper_starts = try gpa.dupe(u32, walk.upper_starts);
        errdefer gpa.free(upper_starts);
        const steps_by_level = try gpa.alloc(u32, n);
        errdefer gpa.free(steps_by_level);
        const supernode_of_step = try gpa.alloc(u32, n);
        errdefer gpa.free(supernode_of_step);

        // Every column by ascending step: a column's rows are distinct, so
        // their order changes no value. U before the fresh factor's values
        // are read needs no order kept; L's is kept for them.
        const lower = walk.lower_rows.items;
        for (lower) |*entry| entry.* = step_of_row[entry.*];
        if (lower_order == null) {
            try sortColumns(gpa, n, upper_starts, walk.upper_steps.items, null);
        } else if (std.debug.runtime_safety) {
            for (upper_starts[0..n], upper_starts[1..]) |first, end| assert(std.sort.isSorted(u32, walk.upper_steps.items[first..end], {}, std.sort.asc(u32)));
        }
        try sortColumns(gpa, n, lower_starts, lower, lower_order);

        // Fundamental supernodes: step k continues the supernode of k - 1
        // when L(:, k - 1) is k followed by exactly L(:, k).
        var supernode_count: u32 = 0;
        var widest_supernode: u32 = 0;
        var width: u32 = 0;
        for (0..n) |step| {
            const continues = step > 0 and nests(lower, lower_starts, @intCast(step));
            supernode_count += @intFromBool(!continues);
            width = if (continues) width + 1 else 1;
            widest_supernode = @max(widest_supernode, width);
            supernode_of_step[step] = supernode_count - 1;
        }
        const supernode_starts = try gpa.alloc(u32, @as(usize, supernode_count) + 1);
        errdefer gpa.free(supernode_starts);
        for (supernode_of_step, 0..) |supernode, step| {
            if (step == 0 or supernode_of_step[step - 1] != supernode) supernode_starts[supernode] = @intCast(step);
        }
        supernode_starts[supernode_count] = n;

        // Levels: a step waits on every step its U names.
        const level = walk.stack;
        var depth: u32 = 0;
        for (0..n) |step| {
            var highest: u32 = 0;
            for (walk.upper_steps.items[upper_starts[step]..upper_starts[step + 1]]) |earlier| {
                assert(earlier < step);
                highest = @max(highest, level[earlier] + 1);
            }
            level[step] = highest;
            depth = @max(depth, highest + 1);
        }
        const level_starts = try gpa.alloc(u32, @as(usize, depth) + 1);
        errdefer gpa.free(level_starts);
        @memset(level_starts, 0);
        for (level[0..n]) |at| level_starts[at + 1] += 1;
        for (1..level_starts.len) |at| level_starts[at] += level_starts[at - 1];
        const filled = walk.cursors;
        @memcpy(filled[0..depth], level_starts[0..depth]);
        for (level[0..n], 0..) |at, step| {
            steps_by_level[filled[at]] = @intCast(step);
            filled[at] += 1;
        }
        assert(level_starts[depth] == n);

        // Fronts and F, from each step's L column and U row.
        const upper_row_count = walk.cursors;
        @memset(upper_row_count, 0);
        for (walk.upper_steps.items) |step| upper_row_count[step] += 1;
        var counts: Counts = .{
            .nonzeros = walk.lower_rows.items.len + walk.upper_steps.items.len + n,
            .pairs = 0,
            .depth = depth,
            .widest_front = 0,
            .wide_pairs = 0,
            .supernodes = supernode_count,
            .widest_supernode = widest_supernode,
        };
        for (0..n) |step| {
            const lower_count = lower_starts[step + 1] - lower_starts[step];
            const front = 1 + @max(lower_count, upper_row_count[step]);
            const pairs = @as(u64, lower_count) * upper_row_count[step];
            counts.pairs += pairs;
            counts.widest_front = @max(counts.widest_front, front);
            if (front >= wide_front) counts.wide_pairs += pairs;
        }

        const lower_steps = try walk.lower_rows.toOwnedSlice(gpa);
        const upper_steps = walk.upper_steps.toOwnedSlice(gpa) catch |err| {
            gpa.free(lower_steps);
            return err;
        };
        for (step_of_slot, rows) |*step, row| step.* = step_of_row[row];
        if (std.debug.runtime_safety) for (step_of_row) |step| assert(step < n);
        return .{
            .n = n,
            .column_starts = starts,
            .column_of_step = column_of_step,
            .step_of_row = step_of_row,
            .step_of_slot = step_of_slot,
            .lower_starts = lower_starts,
            .lower_steps = lower_steps,
            .upper_starts = upper_starts,
            .upper_steps = upper_steps,
            .level_starts = level_starts,
            .steps_by_level = steps_by_level,
            .supernode_starts = supernode_starts,
            .supernode_of_step = supernode_of_step,
            .counts = counts,
        };
    }
};

/// No variable: a column already taken.
const none: u32 = std.math.maxInt(u32);

/// Writes the frozen pivot sequence of `pattern` under `ordering`: the
/// column of each step and the step of each row, a zero-free diagonal laid
/// on the order. Scratch from `gpa`, freed before it returns. Errors:
/// `OutOfMemory`; `StructurallySingular` when no zero-free diagonal exists.
/// Asserts one entry of each table per unknown.
pub fn sequence(gpa: Allocator, pattern: Pattern, ordering: Ordering, column_of_step: []u32, step_of_row: []u32) Error!void {
    const n = pattern.unknownCount();
    assert(column_of_step.len == n);
    assert(step_of_row.len == n);
    const rows: []const u32 = @ptrCast(pattern.row_of);
    const column_starts = pattern.column_starts;
    const row_of_column = try gpa.alloc(u32, n);
    defer gpa.free(row_of_column);
    try transversal.match(gpa, column_starts, rows, row_of_column);
    switch (ordering) {
        .natural => for (column_of_step, 0..) |*column, step| {
            column.* = @intCast(step);
        },
        .minimum_degree, .minimum_degree_once, .nested_dissection, .independent_sets => try orderLeadingThenRest(gpa, ordering, column_starts, rows, row_of_column, column_of_step),
    }
    for (column_of_step, 0..) |column, step| step_of_row[row_of_column[column]] = @intCast(step);
    // The same fill, with each subtree's steps contiguous (K25).
    if (ordering != .natural and ordering != .independent_sets) try etree.postorderSteps(gpa, column_starts, rows, column_of_step, step_of_row);
}

/// The structure of L and U of the pattern `column_starts`, `rows` under a
/// pivot sequence (`column_of_step`, `step_of_row`), the levels and the
/// counts. The result owns both tables, allocated from `gpa`; on an error
/// they stay the caller's. Errors: `OutOfMemory`.
/// Asserts that every step's pivot is an entry of the pattern.
pub fn structureOf(gpa: Allocator, column_starts: []const u32, rows: []const u32, column_of_step: []u32, step_of_row: []u32) Allocator.Error!Symbolic {
    const n: u32 = @intCast(column_of_step.len);
    const row_of_step = try gpa.alloc(u32, n);
    defer gpa.free(row_of_step);
    for (step_of_row, 0..) |step, row| row_of_step[step] = @intCast(row);
    var walk: Walk = try .init(gpa, n, Walk.prune_length);
    defer walk.deinit(gpa);
    for (0..n) |step_index| {
        const step: u32 = @intCast(step_index);
        walk.begin(step);
        const column = column_of_step[step];
        const reached = walk.reach(rows[column_starts[column]..column_starts[column + 1]], step_of_row, step);
        try walk.reserve(gpa, reached.len);
        // U and L: the reached rows pivoted earlier and later; `finish`
        // sorts each column by step.
        for (reached) |row| if (step_of_row[row] < step) walk.upper_steps.appendAssumeCapacity(step_of_row[row]);
        for (reached) |row| if (step_of_row[row] > step) walk.lower_rows.appendAssumeCapacity(row);
        assert(walk.lower_rows.items.len - walk.lower_starts[step] < reached.len);
        walk.prune(step, row_of_step[step], step_of_row);
    }
    return walk.finish(gpa, column_starts, rows, column_of_step, step_of_row, null);
}

// ---- private ----

/// Writes the elimination order: first, as long as there is one, a column
/// whose only row not yet taken is its own pivot row, then the rest by
/// `ordering` on the matched matrix
/// (row `c` the row column `c` pivots on), the columns whose pivot row
/// holds them alone moved to its front. A leading column creates no fill, and taking it first takes
/// its row out of every later column's candidates: a grounded source's
/// branch is one, and its supply's row, which every stage of a chain
/// touches, would otherwise gather the chain's gain as fill and fail as a
/// pivot (the leading block of a block triangular form; ESpice `order.zig`
/// takes it through Tarjan's blocks). The source's equation holds the
/// supply's voltage alone, and every stage reads that voltage: left where
/// the ordering puts it (last, by its degree), its column gathers the
/// chain's gain as growth (22.6 a stage on a BSIM4 chain at zero bias,
/// 1e60 after fifty) until the threshold rule leaves the source's unit
/// pivot for it and the last pivot cancels below `pivtol`, which ended
/// plain Newton at its second iteration (docs/DECISIONS.md PA3).
fn orderLeadingThenRest(gpa: Allocator, ordering: Ordering, column_starts: []const u32, rows: []const u32, row_of_column: []u32, elimination: []u32) Allocator.Error!void {
    assert(ordering != .natural);
    const n = elimination.len;
    const words = try gpa.alloc(u32, 6 * n + 2 + 2 * rows.len);
    defer gpa.free(words);
    var rest = words;
    const left = take(&rest, n);
    const column_of_row = take(&rest, n);
    const local = take(&rest, n);
    const row_starts = take(&rest, n + 1);
    const local_starts = take(&rest, n + 1);
    const columns_of_row = take(&rest, rows.len);
    const local_rows = take(&rest, rows.len);
    const queue = take(&rest, n);
    for (row_of_column, 0..) |row, column| column_of_row[row] = @intCast(column);

    // The columns holding each row, and each column's rows not yet taken.
    @memset(row_starts, 0);
    for (rows) |row| row_starts[row + 1] += 1;
    for (1..n + 1) |at| row_starts[at] += row_starts[at - 1];
    @memcpy(local[0..n], row_starts[0..n]);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| {
        columns_of_row[local[row]] = @intCast(column);
        local[row] += 1;
    };
    var queued: usize = 0;
    for (left, 0..) |*count, column| {
        count.* = column_starts[column + 1] - column_starts[column];
        if (count.* == 1) {
            queue[queued] = @intCast(column);
            queued += 1;
        }
    }
    // Each taken column takes its pivot row out of the columns that hold it.
    var leading: usize = 0;
    while (leading < queued) : (leading += 1) {
        const column = queue[leading];
        elimination[leading] = column;
        const row = row_of_column[column];
        for (columns_of_row[row_starts[row]..row_starts[row + 1]]) |other| {
            if (other == column or left[other] <= 1) continue;
            left[other] -= 1;
            if (left[other] == 1) {
                queue[queued] = other;
                queued += 1;
            }
        }
    }
    @memset(left, 0);
    for (queue[0..leading]) |column| left[column] = 1;
    if (leading == n) return;

    // The currents of sources between nodes, which are eliminated beside one of them (DECISIONS SO13): the ordering sees the symmetric pattern.
    const given: @import("pairs.zig").Given = .{ .column_starts = column_starts, .rows = rows, .row_starts = row_starts, .columns_of_row = columns_of_row, .row_of_column = row_of_column, .column_of_row = column_of_row, .led = left };
    var pairs: ?Pairs = try .init(gpa, given);
    defer if (pairs) |*found| found.deinit(gpa);

    // The rest, relabelled 0 .. n - leading in column order, by the ordering.
    var count: u32 = 0;
    for (left, 0..) |taken, column| {
        local[column] = if (taken == 1) none else count;
        count += @intFromBool(taken == 0);
    }
    var entries: u32 = 0;
    var at: u32 = 0;
    for (0..n) |column| {
        if (left[column] == 1) continue;
        local_starts[at] = entries;
        at += 1;
        for (rows[column_starts[column]..column_starts[column + 1]]) |row| {
            const variable = local[if (pairs != null and pairs.?.natural[row]) row else column_of_row[row]];
            if (variable == none) continue;
            local_rows[entries] = variable;
            entries += 1;
        }
    }
    local_starts[at] = entries;
    assert(at == n - leading);
    const rest_order = elimination[leading..];
    switch (ordering) {
        .natural => unreachable,
        .minimum_degree => try numbering.order(gpa, local_starts[0 .. at + 1], local_rows[0..entries], rest_order),
        .minimum_degree_once => _ = try minimum_degree.order(gpa, local_starts[0 .. at + 1], local_rows[0..entries], rest_order),
        .nested_dissection => try nested_dissection.order(gpa, local_starts[0 .. at + 1], local_rows[0..entries], rest_order),
        .independent_sets => try independent_sets.order(gpa, local_starts[0 .. at + 1], local_rows[0..entries], rest_order),
    }
    // Back to the pattern's columns: the k-th remaining column in column order.
    var remaining: u32 = 0;
    for (0..n) |column| {
        if (left[column] == 1) continue;
        queue[remaining] = @intCast(column);
        remaining += 1;
    }
    for (rest_order) |*column| column.* = queue[column.*];
    if (pairs) |*found| try found.arrange(gpa, given, rest_order, row_of_column);

    // A column whose pivot row holds nothing else leads the rest, the
    // rest's order otherwise kept: its step updates no later row, so it
    // creates no fill wherever it stands, and taken first its column
    // gathers no growth from the steps the ordering put before it.
    var front: usize = 0;
    for (rest_order) |column| {
        const row = row_of_column[column];
        if (row_starts[row + 1] - row_starts[row] == 1) {
            queue[front] = column;
            front += 1;
        }
    }
    var back = front;
    for (rest_order) |column| {
        const row = row_of_column[column];
        if (row_starts[row + 1] - row_starts[row] == 1) continue;
        queue[back] = column;
        back += 1;
    }
    assert(back == rest_order.len);
    @memcpy(rest_order, queue[0..back]);
}

/// Sorts the entries of each column (`entries[starts[c] .. starts[c + 1]]`,
/// steps below `n`) by ascending step in two linear passes: the entries
/// bucketed by step, then dealt back to their columns step by step. When
/// `order` is given it receives, for each sorted position, the index the
/// entry had before. Scratch from `gpa`, freed before it returns.
fn sortColumns(gpa: Allocator, n: u32, starts: []const u32, entries: []u32, order: ?[]u32) Allocator.Error!void {
    assert(starts.len == @as(usize, n) + 1);
    assert(starts[n] == entries.len);
    const words = try gpa.alloc(u32, 3 * entries.len + 2 * @as(usize, n) + 1);
    defer gpa.free(words);
    var rest = words;
    const by_step = take(&rest, entries.len);
    const column_of = take(&rest, entries.len);
    const sorted = take(&rest, entries.len);
    const bucket = take(&rest, @as(usize, n) + 1);
    const cursor = take(&rest, n);
    @memset(bucket, 0);
    for (entries) |step| bucket[step + 1] += 1;
    for (1..bucket.len) |at| bucket[at] += bucket[at - 1];
    for (0..n) |column| for (starts[column]..starts[column + 1]) |entry| {
        column_of[entry] = @intCast(column);
        by_step[bucket[entries[entry]]] = @intCast(entry);
        bucket[entries[entry]] += 1;
    };
    // Dealt in ascending step, each column receives its entries in order.
    @memcpy(cursor, starts[0..n]);
    for (by_step) |entry| {
        const position = cursor[column_of[entry]];
        cursor[column_of[entry]] += 1;
        sorted[position] = entries[entry];
        if (order) |from| from[position] = entry;
    }
    if (std.debug.runtime_safety) for (cursor, starts[1..]) |end, next| assert(end == next);
    @memcpy(entries, sorted);
}

/// Whether L(:, step - 1), sorted, is `step` followed by exactly L(:, step):
/// the two columns belong to one fundamental supernode.
fn nests(lower: []const u32, lower_starts: []const u32, step: u32) bool {
    assert(step > 0);
    const before = lower[lower_starts[step - 1]..lower_starts[step]];
    const here = lower[lower_starts[step]..lower_starts[step + 1]];
    if (before.len != here.len + 1) return false;
    return before[0] == step and std.mem.eql(u32, before[1..], here);
}

// ---- tests ----

const testing = std.testing;

/// The assembled pattern with entry (row, column) wherever `has(context, row, column)` holds.
fn assembledOf(gpa: Allocator, n: u32, context: anytype, comptime has: fn (@TypeOf(context), usize, usize) bool) !core.pattern.Assembly {
    var rows: std.ArrayList(core.UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(core.UnknownId) = .empty;
    defer columns.deinit(gpa);
    for (0..n) |column| for (0..n) |row| if (has(context, row, column)) {
        try rows.append(gpa, .from(row));
        try columns.append(gpa, .from(column));
    };
    return core.pattern.build(gpa, n, rows.items, columns.items);
}

/// The five-point stencil of a `side` by `side` grid, nodes in row-major order.
const Grid = struct {
    fn has(side: usize, row: usize, column: usize) bool {
        const distance = if (row > column) row - column else column - row;
        const same_line = row / side == column / side;
        return distance == 0 or distance == side or (distance == 1 and same_line);
    }
};

/// An arrow whose hub is unknown 0: the hub touches every other unknown.
const Arrow = struct {
    fn has(_: void, row: usize, column: usize) bool {
        return row == column or row == 0 or column == 0;
    }
};

test "ordered once, a matrix keeps the numbering's own luck: never cheaper than the better of two, and dearer on one numbering of four" {
    // Oracle: a metamorphic relation. `minimum_degree` keeps the cheaper of two orders of which the first is `minimum_degree_once`'s, so it is never
    // the dearer; on a thick grid under random numbers the second one must win somewhere, or both would be the same.
    const gpa = testing.allocator;
    const side = 40;
    const n = side * side;
    var prng: std.Random.DefaultPrng = .init(0x0dce);
    var number: [n]u32 = undefined;
    for (&number, 0..) |*to, from| to.* = @intCast(from);
    var dearer: u32 = 0;
    for (0..4) |_| {
        prng.random().shuffle(u32, &number);
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (0..n) |at| for ([_]?usize{ at, if (at % side + 1 < side) at + 1 else null, if (at + side < n) at + side else null }) |maybe| if (maybe) |other| {
            try rows.appendSlice(gpa, &.{ .from(number[at]), .from(number[other]) });
            try columns.appendSlice(gpa, &.{ .from(number[other]), .from(number[at]) });
        };
        var assembled = try core.pattern.build(gpa, n, rows.items, columns.items);
        defer assembled.deinit(gpa);
        var pairs: [2]u64 = undefined;
        for (&pairs, [_]Ordering{ .minimum_degree, .minimum_degree_once }) |*count, ordering| {
            var symbolic: Symbolic = try .init(gpa, assembled.pattern, ordering);
            defer symbolic.deinit(gpa);
            count.* = symbolic.counts.pairs;
        }
        try testing.expect(pairs[0] <= pairs[1]);
        dearer += @intFromBool(pairs[0] < pairs[1]);
    }
    try testing.expect(dearer > 0);
}

test "minimum degree against the natural order: a grid's full band and an arrow's complete fill, known answers" {
    // Oracle: closed forms. A k by k grid in natural order fills its band of half-width k
    // (two unknowns within k are joined through earlier ones: up a line, along it, down),
    // except between two unknowns of the first line more than one apart, which no earlier
    // unknown joins. So L holds min(k, n - 1 - j) entries in column j, less
    // max(0, k - 2 - j) on the first line; U the same by symmetry; F is the sum of their
    // squares; each step waits on the one before (depth n); the widest front is k + 1.
    // An arrow with its hub first fills completely in natural order (n^2 entries, F the
    // sum of (n - 1 - j)^2) and not at all when the hub is eliminated after all but one
    // spoke, as minimum degree must: 3n - 2 entries and F = n - 1.
    const gpa = testing.allocator;
    const side = 12;
    const n = side * side;
    var grid = try assembledOf(gpa, n, @as(usize, side), Grid.has);
    defer grid.deinit(gpa);
    var natural: Symbolic = try .init(gpa, grid.pattern, .natural);
    defer natural.deinit(gpa);
    var band_entries: u64 = 0;
    var band_pairs: u64 = 0;
    for (0..n) |column| {
        const first_line_gap: u64 = if (column + 2 < side) side - 2 - column else 0;
        const below: u64 = @min(side, n - 1 - column) - first_line_gap;
        band_entries += below;
        band_pairs += below * below;
    }
    try testing.expectEqual(n + 2 * band_entries, natural.counts.nonzeros);
    try testing.expectEqual(band_pairs, natural.counts.pairs);
    try testing.expectEqual(@as(u32, n), natural.counts.depth);
    try testing.expectEqual(@as(u32, side + 1), natural.counts.widest_front);
    var ordered: Symbolic = try .init(gpa, grid.pattern, .minimum_degree);
    defer ordered.deinit(gpa);
    try testing.expect(ordered.counts.nonzeros < natural.counts.nonzeros);
    try testing.expect(ordered.counts.pairs < natural.counts.pairs);

    const spokes = 30;
    var arrow = try assembledOf(gpa, spokes, {}, Arrow.has);
    defer arrow.deinit(gpa);
    var full: Symbolic = try .init(gpa, arrow.pattern, .natural);
    defer full.deinit(gpa);
    var full_pairs: u64 = 0;
    for (0..spokes) |column| full_pairs += (spokes - 1 - column) * (spokes - 1 - column);
    try testing.expectEqual(@as(u64, spokes * spokes), full.counts.nonzeros);
    try testing.expectEqual(full_pairs, full.counts.pairs);
    var lean: Symbolic = try .init(gpa, arrow.pattern, .minimum_degree);
    defer lean.deinit(gpa);
    try testing.expectEqual(@as(u64, 3 * spokes - 2), lean.counts.nonzeros);
    try testing.expectEqual(@as(u64, spokes - 1), lean.counts.pairs);
}

test "nonzeros, F, depth, the widest front and the supernodes equal a dense boolean elimination's on random patterns" {
    // Oracle: Gaussian elimination without pivoting on a dense boolean copy of P A Q
    // (the symbolic step's own row and column order): an outer product per step, which
    // shares no code with the reach. The fill, the pairs of each step (its L entries
    // times its U row), the longest chain of steps and the widest front follow from the
    // filled matrix. Every step's U names only steps of earlier levels. Steps k - 1 and k
    // share a supernode exactly when the filled matrix's column k - 1 below the diagonal
    // is row k and then column k's rows below; every stored L and U column ascends.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5f11);
    const random = prng.random();
    for (0..50) |trial| {
        const n: u32 = 1 + @as(u32, @intCast(trial % 40));
        var present: [40 * 40]bool = undefined;
        // A permuted diagonal guarantees a zero-free diagonal exists without giving it away.
        var hidden: [40]u32 = undefined;
        for (hidden[0..n], 0..) |*row, column| row.* = @intCast(column);
        random.shuffle(u32, hidden[0..n]);
        for (0..n) |column| for (0..n) |row| {
            present[column * n + row] = row == hidden[column] or random.float(f64) < 0.08;
        };
        const Drawn = struct {
            present: *const [40 * 40]bool,
            n: usize,
            fn has(drawn: @This(), row: usize, column: usize) bool {
                return drawn.present[column * drawn.n + row];
            }
        };
        const drawn: Drawn = .{ .present = &present, .n = n };
        var assembled = try assembledOf(gpa, n, drawn, Drawn.has);
        defer assembled.deinit(gpa);
        for ([_]Ordering{ .natural, .minimum_degree, .nested_dissection }) |ordering| {
            var symbolic: Symbolic = try .init(gpa, assembled.pattern, ordering);
            defer symbolic.deinit(gpa);
            var filled: [40 * 40]bool = undefined;
            var row_of_step: [40]u32 = undefined;
            for (symbolic.step_of_row, 0..) |step, row| row_of_step[step] = @intCast(row);
            for (0..n) |i| for (0..n) |j| {
                filled[i * n + j] = present[symbolic.column_of_step[j] * n + row_of_step[i]];
            };
            var pairs: u64 = 0;
            var widest: u32 = 0;
            var level: [40]u32 = undefined;
            var depth: u32 = 0;
            for (0..n) |k| {
                try testing.expect(filled[k * n + k]);
                var below: u32 = 0;
                var right: u32 = 0;
                for (k + 1..n) |i| below += @intFromBool(filled[i * n + k]);
                for (k + 1..n) |j| right += @intFromBool(filled[k * n + j]);
                pairs += @as(u64, below) * right;
                widest = @max(widest, 1 + @max(below, right));
                for (k + 1..n) |i| if (filled[i * n + k]) for (k + 1..n) |j| {
                    if (filled[k * n + j]) filled[i * n + j] = true;
                };
            }
            var entries: u64 = 0;
            for (filled[0 .. n * n]) |here| entries += @intFromBool(here);
            for (0..n) |j| {
                level[j] = 0;
                for (0..j) |i| if (filled[i * n + j]) {
                    level[j] = @max(level[j], level[i] + 1);
                };
                depth = @max(depth, level[j] + 1);
            }
            try testing.expectEqual(entries, symbolic.counts.nonzeros);
            try testing.expectEqual(pairs, symbolic.counts.pairs);
            try testing.expectEqual(depth, symbolic.counts.depth);
            try testing.expectEqual(widest, symbolic.counts.widest_front);
            for (0..symbolic.counts.depth) |at| for (symbolic.steps_by_level[symbolic.level_starts[at]..symbolic.level_starts[at + 1]]) |step| {
                try testing.expectEqual(@as(u32, @intCast(at)), level[step]);
            };
            var widest_supernode: u32 = 1;
            var width: u32 = 1;
            for (1..n) |k| {
                var nest = filled[k * n + (k - 1)];
                for (k + 1..n) |i| nest = nest and filled[i * n + (k - 1)] == filled[i * n + k];
                try testing.expectEqual(nest, symbolic.supernode_of_step[k] == symbolic.supernode_of_step[k - 1]);
                width = if (nest) width + 1 else 1;
                widest_supernode = @max(widest_supernode, width);
            }
            try testing.expectEqual(widest_supernode, symbolic.counts.widest_supernode);
            try testing.expectEqual(symbolic.supernode_of_step[n - 1] + 1, symbolic.counts.supernodes);
            for (0..n) |step| {
                try testing.expect(std.sort.isSorted(u32, symbolic.lower_steps[symbolic.lower_starts[step]..symbolic.lower_starts[step + 1]], {}, std.sort.asc(u32)));
                try testing.expect(std.sort.isSorted(u32, symbolic.upper_steps[symbolic.upper_starts[step]..symbolic.upper_starts[step + 1]], {}, std.sort.asc(u32)));
            }
        }
    }
}

test "a walk that cuts L's columns reaches the same rows as one that never does, and builds the same structure" {
    // Oracle: the walk with nothing cut, whose search passes over every entry of L. Twelve
    // grids and random unsymmetric patterns with their diagonal, under minimum degree;
    // every step's reached rows as a set, and the finished structure entry for entry,
    // with every column cut and with the length the factors use.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x9a4e);
    const random = prng.random();
    var cut_total: usize = 0;
    for (0..12) |draw| {
        const n: u32 = 40 + 30 * @as(u32, @intCast(draw));
        const present = try gpa.alloc(bool, @as(usize, n) * n);
        defer gpa.free(present);
        const share = 3.0 / @as(f64, @floatFromInt(n));
        for (present, 0..) |*here, at| here.* = at % (@as(usize, n) + 1) == 0 or random.float(f64) < share;
        if (draw % 2 == 0) for (0..n) |a| for (0..a) |b| {
            present[a * n + b] = present[b * n + a];
        };
        const Drawn = struct { present: []const bool, n: usize };
        const drawn: Drawn = .{ .present = present, .n = n };
        var assembled = try assembledOf(gpa, n, drawn, struct {
            fn has(context: Drawn, row: usize, column: usize) bool {
                return context.present[row * context.n + column];
            }
        }.has);
        defer assembled.deinit(gpa);
        const rows: []const u32 = @ptrCast(assembled.pattern.row_of);
        const column_starts = assembled.pattern.column_starts;
        var expected: Symbolic = try .init(gpa, assembled.pattern, .minimum_degree);
        defer expected.deinit(gpa);
        const row_of_step = try gpa.alloc(u32, n);
        defer gpa.free(row_of_step);
        for (expected.step_of_row, 0..) |step, row| row_of_step[step] = @intCast(row);

        var walks: [3]Walk = undefined;
        for (&walks, [_]u32{ Walk.never, 1, Walk.prune_length }) |*walk, prune_from| walk.* = try .init(gpa, n, prune_from);
        defer for (&walks) |*walk| walk.deinit(gpa);
        for (expected.column_of_step, 0..) |column, step_index| {
            const step: u32 = @intCast(step_index);
            for (&walks) |*walk| {
                walk.begin(step);
                const reached = walk.reach(rows[column_starts[column]..column_starts[column + 1]], expected.step_of_row, step);
                try walk.reserve(gpa, reached.len);
                std.mem.sort(u32, walk.reached[0..reached.len], {}, std.sort.asc(u32));
                try testing.expectEqualSlices(u32, walks[0].reached[0..reached.len], reached);
                for (reached) |row| if (expected.step_of_row[row] < step) walk.upper_steps.appendAssumeCapacity(expected.step_of_row[row]);
                for (reached) |row| if (expected.step_of_row[row] > step) walk.lower_rows.appendAssumeCapacity(row);
                walk.prune(step, row_of_step[step], expected.step_of_row);
            }
        }
        for (&walks) |*walk| {
            var finished = try walk.finish(gpa, column_starts, rows, try gpa.dupe(u32, expected.column_of_step), try gpa.dupe(u32, expected.step_of_row), null);
            defer finished.deinit(gpa);
            try testing.expectEqualSlices(u32, expected.lower_steps, finished.lower_steps);
            try testing.expectEqualSlices(u32, expected.upper_steps, finished.upper_steps);
        }
        for (walks[2].pruned) |cut| cut_total += cut;
    }
    try testing.expect(cut_total > 0);
}
