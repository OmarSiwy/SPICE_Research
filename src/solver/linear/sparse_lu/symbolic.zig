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
//! 1988 (the reach); ESpice `main` `src/solver/lu_factor.zig` (the walk)
//! and `lu_census.zig` (levels and F) at 9578555; build brief 4.6 and 4.9
//! ("Features"); docs/DECISIONS.md, entries K1 to K3.
//!
//! Contents:
//! - `pub const Ordering = enum(u8)`: how the columns are ordered.
//! - `pub const wide_front: u32`: the order from which a front counts as wide.
//! - `pub const Counts = struct`: what one refactor stores and costs.
//! - `pub const Error`: why a pattern has no symbolic factor.
//! - `pub const Symbolic = struct`: the frozen structure every lane replays.
//!     - `pub fn init(gpa: Allocator, pattern: Pattern, ordering: Ordering) Error!Symbolic`
//!     - `pub fn deinit(symbolic: *Symbolic, gpa: Allocator) void`
//! - `pub const Walk = struct`: the column-by-column build both factors share.
//!     - `pub fn init(gpa: Allocator, n: u32) Allocator.Error!Walk`
//!     - `pub fn deinit(walk: *Walk, gpa: Allocator) void`
//!     - `pub fn begin(walk: *Walk, step: u32) void`
//!     - `pub fn reach(walk: *Walk, column_rows: []const u32, step_of_row: []const u32, step: u32) []const u32`
//!     - `pub fn reserve(walk: *Walk, gpa: Allocator, count: usize) Allocator.Error!void`
//!     - `pub fn finish(walk: *Walk, gpa: Allocator, column_starts: []const u32, rows: []const u32, column_of_step: []u32, step_of_row: []u32) Allocator.Error!Symbolic`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const transversal = @import("transversal.zig");
const minimum_degree = @import("minimum_degree.zig");
const Pattern = core.pattern.Pattern;

/// How the columns are ordered before the frozen pivot sequence is laid
/// on them. A choice of the symbolic step: nested dissection (registered
/// item 1) is one more tag here and one more arm in `Symbolic.init`.
pub const Ordering = enum(u8) {
    /// The pattern's own column order: the reference a fill-reducing order is measured against.
    natural,
    /// Approximate minimum degree on the matched pattern's A + A^T.
    minimum_degree,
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
    counts: Counts,

    /// The symbolic factor of `pattern` under `ordering`: the zero-free
    /// diagonal, the order, the frozen pivot sequence, the structure of L
    /// and U, the levels and the counts. Allocates every array from `gpa`
    /// and frees its scratch before it returns; the caller owns the result
    /// and must `deinit` it with `gpa`. Errors: `OutOfMemory`;
    /// `StructurallySingular` when no zero-free diagonal exists.
    /// Asserts that the pattern has at least one unknown.
    pub fn init(gpa: Allocator, pattern: Pattern, ordering: Ordering) Error!Symbolic {
        const n = pattern.unknownCount();
        assert(n >= 1);
        const rows: []const u32 = @ptrCast(pattern.row_of);
        const column_starts = pattern.column_starts;

        const row_of_column = try gpa.alloc(u32, n);
        defer gpa.free(row_of_column);
        try transversal.match(gpa, column_starts, rows, row_of_column);

        const column_of_step = try gpa.alloc(u32, n);
        errdefer gpa.free(column_of_step);
        const step_of_row = try gpa.alloc(u32, n);
        errdefer gpa.free(step_of_row);
        switch (ordering) {
            .natural => for (column_of_step, 0..) |*column, step| {
                column.* = @intCast(step);
            },
            .minimum_degree => try orderLeadingThenMinimumDegree(gpa, column_starts, rows, row_of_column, column_of_step),
        }
        for (column_of_step, 0..) |column, step| step_of_row[row_of_column[column]] = @intCast(step);

        var walk: Walk = try .init(gpa, n);
        defer walk.deinit(gpa);
        for (0..n) |step_index| {
            const step: u32 = @intCast(step_index);
            walk.begin(step);
            const column = column_of_step[step];
            const reached = walk.reach(rows[column_starts[column]..column_starts[column + 1]], step_of_row, step);
            try walk.reserve(gpa, reached.len);
            // U: the reached rows pivoted earlier, in reverse finish order.
            var at = reached.len;
            while (at > 0) {
                at -= 1;
                if (step_of_row[reached[at]] < step) walk.upper_steps.appendAssumeCapacity(step_of_row[reached[at]]);
            }
            // L: the reached rows pivoted later, in finish order.
            for (reached) |row| if (step_of_row[row] > step) walk.lower_rows.appendAssumeCapacity(row);
            assert(walk.lower_rows.items.len - walk.lower_starts[step] < reached.len);
        }
        return walk.finish(gpa, column_starts, rows, column_of_step, step_of_row);
    }

    /// Frees every array with the `gpa` that built it.
    pub fn deinit(symbolic: *Symbolic, gpa: Allocator) void {
        inline for (.{ "column_starts", "column_of_step", "step_of_row", "step_of_slot", "lower_starts", "lower_steps", "upper_starts", "upper_steps", "level_starts", "steps_by_level" }) |field| {
            gpa.free(@field(symbolic, field));
        }
        symbolic.* = undefined;
    }
};

/// The column-by-column build of a factor's structure, shared by the
/// frozen analysis and the fresh pivoted factor so that both lay out L and
/// U, and order U, identically: the reach of each column through the graph
/// of L, then `finish`. While it runs, L entries name rows; `finish` turns
/// them into steps. Scratch and lists are owned by the walk until `finish`.
pub const Walk = struct {
    n: u32,
    /// The step + 1 whose reach last visited each row.
    mark: []u32,
    /// The depth-first stack and each stacked row's scan position in its L column.
    stack: []u32,
    cursors: []u32,
    /// The reached rows of the current column, in finish order.
    reached: []u32,
    lower_starts: []u32,
    upper_starts: []u32,
    lower_rows: std.ArrayList(u32) = .empty,
    upper_steps: std.ArrayList(u32) = .empty,

    /// Allocates the scratch of an `n`-column build. Caller owns the result
    /// and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, n: u32) Allocator.Error!Walk {
        assert(n >= 1);
        const words = try gpa.alloc(u32, 4 * @as(usize, n) + 2 * (@as(usize, n) + 1));
        @memset(words, 0);
        var rest = words;
        return .{
            .n = n,
            .mark = take(&rest, n),
            .stack = take(&rest, n),
            .cursors = take(&rest, n),
            .reached = take(&rest, n),
            .lower_starts = take(&rest, n + 1),
            .upper_starts = take(&rest, n + 1),
        };
    }

    /// Frees the scratch and any list `finish` did not take.
    pub fn deinit(walk: *Walk, gpa: Allocator) void {
        gpa.free(walk.mark.ptr[0 .. 4 * @as(usize, walk.n) + 2 * (@as(usize, walk.n) + 1)]);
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
    /// leads on to the rows of its L column, any other row is a leaf. Every
    /// row of the column's L and U is among them. The result is valid until
    /// the next `reach`. O(entries visited).
    /// Asserts that `step` is the open step and every row is below `n`.
    pub fn reach(walk: *Walk, column_rows: []const u32, step_of_row: []const u32, step: u32) []const u32 {
        assert(walk.lower_starts[step] == walk.lower_rows.items.len);
        const stamp = step + 1;
        const lower = walk.lower_rows.items;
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
                const end = if (step_of_row[row] < step) walk.lower_starts[step_of_row[row] + 1] else 0;
                const descended = while (walk.cursors[depth] < end) {
                    const child = lower[walk.cursors[depth]];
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

    /// Makes room for one column's entries, at most `count` in each list,
    /// before any is appended, so an allocation failure leaves the lists whole.
    pub fn reserve(walk: *Walk, gpa: Allocator, count: usize) Allocator.Error!void {
        try walk.lower_rows.ensureUnusedCapacity(gpa, count);
        try walk.upper_steps.ensureUnusedCapacity(gpa, count);
    }

    /// Closes the build of a factor of the pattern `column_starts`, `rows`:
    /// turns L's rows into steps, maps every slot to its row's step, builds
    /// the level sets and the counts, and returns the `Symbolic`, which
    /// takes ownership of `column_of_step`, `step_of_row` and the lists (all
    /// allocated from `gpa`). On an allocation failure nothing is taken.
    /// Asserts that every step was built and every row pivots once.
    pub fn finish(walk: *Walk, gpa: Allocator, column_starts: []const u32, rows: []const u32, column_of_step: []u32, step_of_row: []u32) Allocator.Error!Symbolic {
        const n = walk.n;
        assert(column_of_step.len == n);
        assert(step_of_row.len == n);
        assert(column_starts.len == n + 1);
        walk.lower_starts[n] = @intCast(walk.lower_rows.items.len);
        walk.upper_starts[n] = @intCast(walk.upper_steps.items.len);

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
        var counts: Counts = .{ .nonzeros = walk.lower_rows.items.len + walk.upper_steps.items.len + n, .pairs = 0, .depth = depth, .widest_front = 0, .wide_pairs = 0 };
        for (0..n) |step| {
            const lower_count = lower_starts[step + 1] - lower_starts[step];
            const front = 1 + @max(lower_count, upper_row_count[step]);
            const pairs = @as(u64, lower_count) * upper_row_count[step];
            counts.pairs += pairs;
            counts.widest_front = @max(counts.widest_front, front);
            if (front >= wide_front) counts.wide_pairs += pairs;
        }

        const lower_steps = try walk.lower_rows.toOwnedSlice(gpa);
        for (lower_steps) |*entry| entry.* = step_of_row[entry.*];
        const upper_steps = walk.upper_steps.toOwnedSlice(gpa) catch |err| {
            gpa.free(lower_steps);
            return err;
        };
        for (step_of_slot, rows) |*step, row| step.* = step_of_row[row];
        for (step_of_row) |step| assert(step < n);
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
            .counts = counts,
        };
    }
};

/// No variable: a column already taken.
const none: u32 = std.math.maxInt(u32);

// ---- private ----

/// Writes the elimination order: first, as long as there is one, a column
/// whose only row not yet taken is its own pivot row, then the rest by
/// minimum degree on the matched matrix (row `c` the row column `c`
/// pivots on). A leading column creates no fill, and taking it first takes
/// its row out of every later column's candidates: a grounded source's
/// branch is one, and its supply's row, which every stage of a chain
/// touches, would otherwise gather the chain's gain as fill and fail as a
/// pivot (the leading block of a block triangular form; ESpice `order.zig`
/// takes it through Tarjan's blocks).
fn orderLeadingThenMinimumDegree(gpa: Allocator, column_starts: []const u32, rows: []const u32, row_of_column: []const u32, elimination: []u32) Allocator.Error!void {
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

    // The rest, relabelled 0 .. n - leading in column order, by minimum degree.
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
            const variable = local[column_of_row[row]];
            if (variable == none) continue;
            local_rows[entries] = variable;
            entries += 1;
        }
    }
    local_starts[at] = entries;
    assert(at == n - leading);
    const rest_order = elimination[leading..];
    try minimum_degree.order(gpa, local_starts[0 .. at + 1], local_rows[0..entries], rest_order);
    // Back to the pattern's columns: the k-th remaining column in column order.
    var remaining: u32 = 0;
    for (0..n) |column| {
        if (left[column] == 1) continue;
        queue[remaining] = @intCast(column);
        remaining += 1;
    }
    for (rest_order) |*column| column.* = queue[column.*];
}

/// Takes the first `len` words of `rest`.
fn take(rest: *[]u32, len: usize) []u32 {
    assert(rest.len >= len);
    const taken = rest.*[0..len];
    rest.* = rest.*[len..];
    return taken;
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

test "nonzeros, F, depth and the widest front equal a dense boolean elimination's on random patterns" {
    // Oracle: Gaussian elimination without pivoting on a dense boolean copy of P A Q
    // (the symbolic step's own row and column order): an outer product per step, which
    // shares no code with the reach. The fill, the pairs of each step (its L entries
    // times its U row), the longest chain of steps and the widest front follow from the
    // filled matrix. Every step's U names only steps of earlier levels.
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
        for ([_]Ordering{ .natural, .minimum_degree }) |ordering| {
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
        }
    }
}
