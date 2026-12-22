//! The thin factor in lanes: one circuit's factor and solve where fronts
//! are a few entries wide, eight rows at a time. A thin structure has no
//! supernode to vectorise inside, but its rows repeat: a chain's stages and
//! a wire's segments eliminate alike. A structure in once (`Plan`: rows
//! ordered by independent sets, sorted by level, grouped by shape, their
//! indices laid out in the order they are read); per iteration the slot
//! values in and the factor out (`factor`), a right-hand side in and the
//! solution out (`solve`).
//!
//! A is factored by rows, `A = L U` with U's diagonal one. Row `i` reads
//! the U rows its own entries before the diagonal name, so rows of one
//! level never read each other. The level rule counts L and U both: a row
//! stands above every row whose U it reads (the factor and the forward
//! sweep) and below every row that reads it back (the backward sweep). The
//! two agree only where L and U mirror each other, which matching off the
//! diagonal breaks: levels from one of them gave finite, wrong voltages on
//! 5 of 9 shuffled numberings of the research prototype.
//!
//! Rule O-NV (docs/DECISIONS.md): the new matrix is never written into the
//! factor's pattern and eliminated there. Every group is gathered into and
//! eliminated in a work buffer of one row's entries, and only its finished
//! values are stored.
//!
//! Rounding class: the elimination order is not the reference's. The bits
//! do not depend on the group width: each lane does its row's operations
//! in its row's order, and `Plan(1)` runs every row alone.
//! Cites: research round 5, `solver/REPORT.md` S1 (`lanes.h`) as corrected
//! by `check/REPORT.md` section 2 (`lanes_fixed.h`, `thinbuf.c`); Chen,
//! Wang and Yang's row-major up-looking factor (CKTSO, arXiv 2411.14082);
//! docs/DECISIONS.md SO5 and SO6.
//!
//! Contents:
//! - `pub const Error`: why a pattern has no plan.
//! - `pub const Group = struct`: the counts of one group's rows.
//! - `pub const Counts = struct`: what a plan stores and costs.
//! - `pub const host_width`: the rows a group holds on this target.
//! - `pub fn Plan(comptime width: comptime_int) type`: a thin structure's groups and index tapes.
//!     - `pub fn init(gpa: Allocator, pattern: Pattern) Error!Self`
//!     - `pub fn deinit(plan: *Self, gpa: Allocator) void`
//! - `pub fn Numeric(comptime width: comptime_int) type`: one circuit's factor on a plan.
//!     - `pub fn init(gpa: Allocator, plan: *const Plan(width)) Allocator.Error!Self`
//!     - `pub fn deinit(numeric: *Self, gpa: Allocator) void`
//!     - `pub fn factor(numeric: *Self, plan: *const Plan(width), values: []const f64, pivot_floor: f64) bool`
//!     - `pub fn solve(numeric: *Self, plan: *const Plan(width), rhs: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Lanes = core.lanes.Lanes;
const Pattern = core.pattern.Pattern;
const front = @import("front.zig");
const symbolic_step = @import("symbolic.zig");
const Symbolic = symbolic_step.Symbolic;

/// The rows a group holds on this target: its widest vector of doubles.
pub const host_width = front.tileWidth(f64);

/// Why a pattern has no plan.
pub const Error = symbolic_step.Error;

/// What every row of one group has: the counts the loops run to.
pub const Group = struct {
    /// Entries of the row's A.
    fills: u32,
    /// Entries of L, and of U right of its unit diagonal.
    lower: u32,
    upper: u32,
    /// Values an entry spans: the plan's width, or 1 for a row alone.
    lanes: u32,

    /// Values the group takes in the plane, whole vectors of `width`, so
    /// that the next group is aligned whatever this one holds.
    fn valueCount(group: Group, width: u32) u32 {
        return std.mem.alignForward(u32, (group.lower + 1 + group.upper) * group.lanes, width);
    }
};

/// What a plan stores and costs, for its admission.
pub const Counts = struct {
    /// Rows in groups of two and more.
    rows_in_lanes: u32 = 0,
    levels: u32 = 0,
    /// Values the factor's plane holds, and positions the sweeps' does.
    values: u32 = 0,
    positions: u32 = 0,
    /// The most entries one row holds, the diagonal included.
    widest_row: u32 = 0,
    /// Vector operations of one factor and solve: entries gathered,
    /// subtracted and swept, a row alone counted as one of them.
    operations: u64 = 0,
};

/// Bytes a vector of the factor's planes is aligned to: a cache line, so
/// that no full-width load straddles two.
const plane_alignment: std.mem.Alignment = .@"64";

/// The least share of a diagonal entry its pivot may be, or of a pivot its
/// diagonal entry: under it the subtraction left fewer than four of a
/// double's sixteen digits, or kept that few of the entry. No threshold
/// test on U: stages of gain multiply along a chain under this order, and a
/// large U entry there is the circuit's own transfer, exact to rounding.
/// Newton solves for its update from a residual computed apart, so a
/// factor good to four digits moves no answer, only the next iterate.
const digits_kept: f64 = 1e-12;

/// The fewest rows a wide group holds; a row with no fellow runs alone.
const group_rows_min = 2;

/// What one group costs beside its entries, in the same unit: the pivot's
/// division, the loops' set-up and the row's unknown.
const group_overhead = 8;

/// Doubles a cache line holds.
const vector_doubles = 8;

/// A by rows in the lane order: the structure of `A^T`, whose columns are
/// A's rows, so its L is A's U and its U is A's L, both by row.
const Rows = struct {
    structure: Symbolic,
    row_of_step: []const u32,
    /// Row `r`'s entries, by ascending step of their column: the slot of each.
    starts: []const u32,
    slots: []const u32,

    fn init(arena: Allocator, pattern: Pattern) Error!Rows {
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
    fn lowerOf(rows: *const Rows, step: u32) []const u32 {
        return rows.structure.upper_steps[rows.structure.upper_starts[step]..rows.structure.upper_starts[step + 1]];
    }

    /// The steps row `step`'s U entries right of the diagonal name, ascending.
    fn upperOf(rows: *const Rows, step: u32) []const u32 {
        return rows.structure.lower_steps[rows.structure.lower_starts[step]..rows.structure.lower_starts[step + 1]];
    }

    /// The slots of row `step`'s entries of A, by ascending step of their column.
    fn slotsOf(rows: *const Rows, step: u32) []const u32 {
        const row = rows.row_of_step[step];
        return rows.slots[rows.starts[row]..rows.starts[row + 1]];
    }
};

/// Each row's shape as words: the counts of its A, L and U entries; the
/// place in the row of each entry of A; and per L entry the U entries it
/// subtracts, a count and their places. Rows of equal words are eliminated
/// by the same operations on other data.
const Shapes = struct {
    starts: []const u32,
    words: []const u32,
    hashes: []const u64,

    /// Words before the places of A's entries.
    const header = 3;

    fn init(arena: Allocator, rows: *const Rows) Allocator.Error!Shapes {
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

    fn of(shapes: *const Shapes, step: u32) []const u32 {
        return shapes.words[shapes.starts[step]..shapes.starts[step + 1]];
    }

    /// Whether two rows are eliminated alike. Equal hashes are not enough.
    fn same(shapes: *const Shapes, a: u32, b: u32) bool {
        return shapes.hashes[a] == shapes.hashes[b] and std.mem.eql(u32, shapes.of(a), shapes.of(b));
    }
};

/// The steps by level, ascending within one: a step lies above every step
/// its L entries name and below every step its U entries name, so a level's
/// rows neither read each other nor are read back out of turn.
const Levels = struct {
    starts: []const u32,
    steps: []u32,

    fn init(arena: Allocator, structure: *const Symbolic) Allocator.Error!Levels {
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
        return .{ .starts = starts, .steps = steps };
    }
};

/// Rows of one level by shape, then by where the first row they read lies,
/// then by step: a total order, so the plan is one for a pattern.
const ByShape = struct {
    hashes: []const u64,
    first_source: []const u32,

    fn before(by: ByShape, a: u32, b: u32) bool {
        if (by.hashes[a] != by.hashes[b]) return by.hashes[a] < by.hashes[b];
        if (by.first_source[a] != by.first_source[b]) return by.first_source[a] < by.first_source[b];
        return a < b;
    }
};

/// The groups of a thin structure for lanes of `width` rows, and the tapes
/// its factor and sweeps read front to back. A group is `width` rows of one
/// level and one shape (a group short of rows is filled up with copies of
/// its first), or one row alone. The value plane holds a group's entries
/// in the order L, the pivot's inverse, U, each entry `lanes` values.
pub fn Plan(comptime width: comptime_int) type {
    comptime assert(width >= 1);
    return struct {
        n: u32,
        /// Slots of the pattern.
        slot_count: u32,
        /// In factor order.
        groups: []const Group,
        /// Per group: per entry of A its place in the buffer and per lane the
        /// slot to gather; then per L entry the count of U entries it
        /// subtracts and, for each, its place and per lane where the value lies.
        factor_tape: []const u32,
        /// Per group: per lane the row of the right-hand side, then per L
        /// entry and lane the position it reads.
        forward_tape: []const u32,
        /// Per group from the last to the first: per U entry and lane the position it reads.
        backward_tape: []const u32,
        /// The position each column's unknown is solved at.
        position_of_column: []const u32,
        counts: Counts,

        const Self = @This();

        /// Orders `pattern` by independent sets, finds its rows' levels and
        /// shapes, and lays out the tapes. Allocates the tapes from `gpa`;
        /// the caller owns the result and must `deinit` it with `gpa`.
        /// Errors: `OutOfMemory`, `StructurallySingular`.
        pub fn init(gpa: Allocator, pattern: Pattern) Error!Self {
            var scratch: std.heap.ArenaAllocator = .init(gpa);
            defer scratch.deinit();
            const arena = scratch.allocator();
            const rows: Rows = try .init(arena, pattern);
            const structure = &rows.structure;
            const n = structure.n;
            const shapes: Shapes = try .init(arena, &rows);
            const levels: Levels = try .init(arena, structure);

            var build: Build = .{
                .arena = arena,
                .rows = &rows,
                .shapes = &shapes,
                .value_of_step = try arena.alloc(u32, n),
                .lanes_of_step = try arena.alloc(u32, n),
                .position_of_step = try arena.alloc(u32, n),
            };
            const first_source = try arena.alloc(u32, n);
            for (levels.starts[0 .. levels.starts.len - 1], levels.starts[1..]) |from, to| {
                const level = levels.steps[from..to];
                // The rows a level reads have their positions by now: alike
                // rows that read neighbours go side by side.
                for (level) |step| {
                    const lower = rows.lowerOf(step);
                    first_source[step] = if (lower.len == 0) step else build.position_of_step[lower[0]];
                }
                const by: ByShape = .{ .hashes = shapes.hashes, .first_source = first_source };
                std.mem.sortUnstable(u32, level, by, ByShape.before);
                var at: usize = 0;
                while (at < level.len) {
                    var end = at + 1;
                    while (end < level.len and end - at < width and shapes.same(level[at], level[end])) end += 1;
                    if (end - at < group_rows_min) end = at + 1;
                    try build.append(level[at..end]);
                    at = end;
                }
            }
            return build.finish(gpa, @intCast(levels.starts.len - 1));
        }

        /// Frees the tapes with the `gpa` that built them.
        pub fn deinit(plan: *Self, gpa: Allocator) void {
            inline for (.{ plan.factor_tape, plan.forward_tape, plan.backward_tape, plan.position_of_column }) |tape| gpa.free(tape);
            gpa.free(plan.groups);
            plan.* = undefined;
        }

        // ---- private ----

        /// The tapes under construction, group by group in factor order.
        const Build = struct {
            arena: Allocator,
            rows: *const Rows,
            shapes: *const Shapes,
            /// Per step laid out: where its values start, the distance
            /// between two of its entries, and its unknown's position.
            value_of_step: []u32,
            lanes_of_step: []u32,
            position_of_step: []u32,
            groups: std.ArrayList(Group) = .empty,
            factor_tape: std.ArrayList(u32) = .empty,
            forward_tape: std.ArrayList(u32) = .empty,
            /// The step of every lane of every group.
            members: std.ArrayList(u32) = .empty,
            counts: Counts = .{},

            /// Lays out one group of `steps`, alike rows of one level.
            fn append(build: *Build, steps: []const u32) Allocator.Error!void {
                assert(steps.len >= 1 and steps.len <= width);
                const rows = build.rows;
                const counts = &build.counts;
                const alone = steps.len < group_rows_min;
                const group: Group = .{
                    .fills = @intCast(rows.slotsOf(steps[0]).len),
                    .lower = @intCast(rows.lowerOf(steps[0]).len),
                    .upper = @intCast(rows.upperOf(steps[0]).len),
                    .lanes = if (alone) 1 else width,
                };
                const first_member = build.members.items.len;
                for (0..group.lanes) |lane| {
                    const real = lane < steps.len;
                    const step = steps[if (real) lane else 0];
                    try build.members.append(build.arena, step);
                    if (!real) continue;
                    build.value_of_step[step] = counts.values + @as(u32, @intCast(lane));
                    build.lanes_of_step[step] = group.lanes;
                    build.position_of_step[step] = counts.positions + @as(u32, @intCast(lane));
                }
                const members = build.members.items[first_member..];

                // The shape's words are the factor tape's, one for every lane alike;
                // the slots and values to gather go between them.
                var words = build.shapes.of(steps[0])[Shapes.header..];
                const tape = &build.factor_tape;
                for (0..group.fills) |fill| {
                    try tape.append(build.arena, words[fill] * group.lanes);
                    for (members) |step| try tape.append(build.arena, rows.slotsOf(step)[fill]);
                }
                words = words[group.fills..];
                for (0..group.lower) |term| {
                    const updates = words[0];
                    try tape.append(build.arena, updates);
                    for (words[1..][0..updates], 0..) |place, update| {
                        try tape.append(build.arena, place * group.lanes);
                        for (members) |step| {
                            const source = rows.lowerOf(step)[term];
                            const entry: u32 = @intCast(rows.lowerOf(source).len + 1 + update);
                            const at = build.value_of_step[source] + entry * build.lanes_of_step[source];
                            // What the level rule is for: a row reads only finished groups.
                            assert(at < counts.values);
                            try tape.append(build.arena, at);
                        }
                    }
                    counts.operations += updates;
                    words = words[1 + updates ..];
                }
                assert(words.len == 0);

                for (members) |step| try build.forward_tape.append(build.arena, rows.row_of_step[step]);
                for (0..group.lower) |term| for (members) |step| {
                    const position = build.position_of_step[rows.lowerOf(step)[term]];
                    assert(position < counts.positions);
                    try build.forward_tape.append(build.arena, position);
                };
                try build.groups.append(build.arena, group);
                counts.operations += group.fills + 2 * @as(u64, group.lower + group.upper) + group_overhead;
                counts.widest_row = @max(counts.widest_row, group.lower + 1 + group.upper);
                counts.rows_in_lanes += if (alone) 0 else @intCast(steps.len);
                counts.values += group.valueCount(width);
                counts.positions += width;
            }

            /// The plan: the backward sweep's tape, the groups last to first,
            /// and every tape moved to `gpa`.
            fn finish(build: *Build, gpa: Allocator, levels: u32) Allocator.Error!Self {
                const rows = build.rows;
                build.counts.levels = levels;
                var backward: std.ArrayList(u32) = .empty;
                var end = build.members.items.len;
                var position = build.counts.positions;
                var index = build.groups.items.len;
                while (index > 0) {
                    index -= 1;
                    const group = build.groups.items[index];
                    const members = build.members.items[end - group.lanes .. end];
                    end -= group.lanes;
                    position -= width;
                    for (0..group.upper) |term| for (members) |step| {
                        const later = build.position_of_step[rows.upperOf(step)[term]];
                        // The rule's other half: solved before it is read back.
                        assert(later >= position + width);
                        try backward.append(build.arena, later);
                    };
                }
                assert(end == 0 and position == 0);
                const position_of_column = try gpa.alloc(u32, rows.structure.n);
                errdefer gpa.free(position_of_column);
                for (position_of_column, rows.structure.step_of_row) |*at, step| at.* = build.position_of_step[step];
                const factor_tape = try gpa.dupe(u32, build.factor_tape.items);
                errdefer gpa.free(factor_tape);
                const forward_tape = try gpa.dupe(u32, build.forward_tape.items);
                errdefer gpa.free(forward_tape);
                const backward_tape = try gpa.dupe(u32, backward.items);
                errdefer gpa.free(backward_tape);
                return .{
                    .n = rows.structure.n,
                    .slot_count = @intCast(rows.slots.len),
                    .groups = try gpa.dupe(Group, build.groups.items),
                    .factor_tape = factor_tape,
                    .forward_tape = forward_tape,
                    .backward_tape = backward_tape,
                    .position_of_column = position_of_column,
                    .counts = build.counts,
                };
            }
        };
    };
}

/// One circuit's factor on a `Plan(width)`, and the planes its solve uses:
/// one allocation, every group on a vector's boundary.
pub fn Numeric(comptime width: comptime_int) type {
    return struct {
        memory: []align(64) f64,
        /// L, the pivots' inverses and U, group by group.
        values: []align(64) f64,
        /// The unknowns by position while a solve runs.
        unknowns: []align(64) f64,
        /// One row's entries, `width` wide: where a group is eliminated (rule O-NV).
        buffer: []align(64) f64,
        /// The largest magnitude eliminated over the largest in A, of the last factor.
        growth: f64 = 0,

        const Self = @This();
        const Wide = Lanes(f64, width);
        const One = Lanes(f64, 1);

        /// Allocates the planes of `plan`. Caller owns the result and must
        /// `deinit` it with `gpa`.
        pub fn init(gpa: Allocator, plan: *const Plan(width)) Allocator.Error!Self {
            const values = std.mem.alignForward(usize, plan.counts.values, vector_doubles);
            const unknowns = std.mem.alignForward(usize, plan.counts.positions, vector_doubles);
            const memory = try gpa.alignedAlloc(f64, plane_alignment, values + unknowns + @as(usize, plan.counts.widest_row) * width);
            return .{
                .memory = memory,
                .values = memory[0..values],
                .unknowns = @alignCast(memory[values..][0..unknowns]),
                .buffer = @alignCast(memory[values + unknowns ..]),
            };
        }

        /// Frees the planes with the `gpa` that `init` allocated them from.
        pub fn deinit(numeric: *Self, gpa: Allocator) void {
            gpa.free(numeric.memory);
            numeric.* = undefined;
        }

        /// Factors the matrix whose slot values `values` holds. Returns
        /// false when a pivot is at or below `pivot_floor`, when it kept
        /// too little of its row's diagonal entry or the other way round
        /// (`digits_kept`), or when a pivot or an entry of L or U is not
        /// finite: the factor is then not to be used. Allocates nothing.
        /// Asserts that `values` holds every slot of the plan's pattern and
        /// that `numeric` was made for `plan`.
        pub fn factor(numeric: *Self, plan: *const Plan(width), values: []const f64, pivot_floor: f64) bool {
            assert(values.len == plan.slot_count);
            assert(numeric.values.len >= plan.counts.values);
            assert(pivot_floor >= 0);
            var pass: Elimination = .{ .tape = plan.factor_tape.ptr, .stored = numeric.values.ptr, .floor = pivot_floor };
            for (plan.groups) |group| {
                // The group's kind, and nothing of the values, decides the branch.
                if (group.lanes == 1)
                    pass.eliminate(One, group, values.ptr, numeric.values.ptr, numeric.buffer.ptr)
                else
                    pass.eliminate(Wide, group, values.ptr, numeric.values.ptr, numeric.buffer.ptr);
            }
            assert(pass.tape == plan.factor_tape.ptr + plan.factor_tape.len);
            numeric.growth = largestOf(Wide, pass.largest_factor) / largestOf(Wide, pass.largest_input);
            return !pass.failed;
        }

        /// Solves `A x = rhs` in place on the last factor. Allocates nothing.
        /// Asserts that `rhs` holds one entry per unknown.
        pub fn solve(numeric: *Self, plan: *const Plan(width), rhs: []f64) void {
            assert(rhs.len == plan.n);
            assert(numeric.unknowns.len >= plan.counts.positions);
            const unknowns = numeric.unknowns.ptr;
            var reads: [*]const u32 = plan.forward_tape.ptr;
            var stored: [*]const f64 = numeric.values.ptr;
            var own: [*]f64 = unknowns;
            for (plan.groups) |group| {
                if (group.lanes == 1) forward(One, group, reads, stored, rhs.ptr, unknowns, own) else forward(Wide, group, reads, stored, rhs.ptr, unknowns, own);
                reads += (1 + group.lower) * group.lanes;
                stored += group.valueCount(width);
                own += width;
            }
            reads = plan.backward_tape.ptr;
            var index = plan.groups.len;
            while (index > 0) {
                index -= 1;
                const group = plan.groups[index];
                stored -= group.valueCount(width);
                own -= width;
                if (group.lanes == 1) backward(One, group, reads, stored, unknowns, own) else backward(Wide, group, reads, stored, unknowns, own);
                reads += group.upper * group.lanes;
            }
            for (rhs, plan.position_of_column) |*x, position| x.* = unknowns[position];
        }

        // ---- private ----

        /// The factor's pass over the groups: where it reads the tape and
        /// writes values, and what it gathers on the way.
        const Elimination = struct {
            tape: [*]const u32,
            stored: [*]f64,
            /// The magnitude a pivot must exceed.
            floor: f64,
            largest_input: Wide.V = Wide.splat(0),
            largest_factor: Wide.V = Wide.splat(0),
            failed: bool = false,

            /// One group: gathered into the buffer, its L entries' rows
            /// subtracted in order, its pivots inverted, U scaled, and L, the
            /// inverse and U stored. A NaN fails whichever test it meets:
            /// every comparison with one is false.
            inline fn eliminate(pass: *Elimination, comptime F: type, group: Group, values: [*]const f64, plane: [*]const f64, buffer: [*]f64) void {
                const W = F.width;
                const entries = group.lower + 1 + group.upper;
                var tape = pass.tape;
                for (0..entries) |place| F.store(buffer, place * W, F.splat(0));
                var input = F.splat(0);
                for (0..group.fills) |_| {
                    const value = gather(F, values, tape + 1);
                    input = @max(input, @abs(value));
                    F.store(buffer, tape[0], value);
                    tape += 1 + W;
                }
                const unfinite = F.splat(std.math.inf(f64));
                const diagonal = @abs(F.load(buffer, group.lower * W));
                var bad = F.none;
                var factored = F.splat(0);
                for (0..group.lower) |term| {
                    const x = F.load(buffer, term * W);
                    bad = F.either(bad, F.not(F.cmp(.lt, @abs(x), unfinite)));
                    factored = @max(factored, @abs(x));
                    F.store(pass.stored, term * W, x);
                    const updates = tape[0];
                    tape += 1;
                    for (0..updates) |_| {
                        const from = gather(F, plane, tape + 1);
                        F.store(buffer, tape[0], F.load(buffer, tape[0]) - from * x);
                        tape += 1 + W;
                    }
                }
                const pivot = F.load(buffer, group.lower * W);
                const magnitude = @abs(pivot);
                bad = F.either(bad, F.not(F.both(F.cmp(.gt, magnitude, F.splat(pass.floor)), F.cmp(.lt, magnitude, unfinite))));
                const cancelled = F.cmp(.lt, magnitude, F.splat(digits_kept) * diagonal);
                const swamped = F.both(F.cmp(.lt, diagonal, F.splat(digits_kept) * magnitude), F.cmp(.gt, diagonal, F.splat(0)));
                bad = F.either(bad, F.either(cancelled, swamped));
                factored = @max(factored, magnitude);
                const inverse = F.splat(1) / pivot;
                F.store(pass.stored, group.lower * W, inverse);
                for (group.lower + 1..entries) |place| {
                    const u = F.load(buffer, place * W) * inverse;
                    bad = F.either(bad, F.not(F.cmp(.lt, @abs(u), unfinite)));
                    F.store(pass.stored, place * W, u);
                }
                pass.tape = tape;
                pass.stored += group.valueCount(width);
                pass.failed = pass.failed or F.any(bad);
                pass.largest_input = @max(pass.largest_input, widen(F, input));
                pass.largest_factor = @max(pass.largest_factor, widen(F, factored));
            }
        };

        /// One group of the forward sweep: its right-hand sides less what its
        /// L entries read, times the pivots' inverses.
        inline fn forward(comptime F: type, group: Group, reads: [*]const u32, stored: [*]const f64, rhs: [*]const f64, unknowns: [*]const f64, own: [*]f64) void {
            const W = F.width;
            var sum = gather(F, rhs, reads);
            for (0..group.lower) |term| sum -= F.load(stored, term * W) * gather(F, unknowns, reads + (1 + term) * W);
            F.store(own, 0, sum * F.load(stored, group.lower * W));
        }

        /// One group of the backward sweep: its unknowns less what its U entries read.
        inline fn backward(comptime F: type, group: Group, reads: [*]const u32, stored: [*]const f64, unknowns: [*]const f64, own: [*]f64) void {
            const W = F.width;
            var sum = F.load(own, 0);
            for (0..group.upper) |term| sum -= F.load(stored, (group.lower + 1 + term) * W) * gather(F, unknowns, reads + term * W);
            F.store(own, 0, sum);
        }

        /// The value a group of `F` found, in every lane of the pass's.
        inline fn widen(comptime F: type, v: F.V) Wide.V {
            return if (F.width == Wide.width) v else Wide.splat(v);
        }
    };
}

// ---- private ----

/// The values of `plane` at `indices`, one per lane of `F`.
inline fn gather(comptime F: type, plane: [*]const f64, indices: [*]const u32) F.V {
    if (F.width == 1) return plane[indices[0]];
    var values: [F.width]f64 = undefined;
    inline for (&values, 0..) |*value, lane| value.* = plane[indices[lane]];
    return values;
}

/// The largest lane of `v`.
fn largestOf(comptime F: type, v: F.V) f64 {
    return if (F.width == 1) v else @reduce(.Max, v);
}

// ---- tests ----

const testing = std.testing;

/// A random thin system shaped as modified nodal analysis, renumbered at
/// random: a chain of `stages` cells on a shared supply, each a gate that
/// (a gain of up to 20) drives a wire of resistors, its values over four decades, every node
/// with a conductance to ground; `sources` grounded sources, the supply's
/// first, each a branch with no diagonal.
const Chain = struct {
    assembly: core.pattern.Assembly,
    values: []f64,
    rhs: []f64,

    fn init(gpa: Allocator, random: std.Random, stages: u32, segments: u32, sources: u32) !Chain {
        const nodes = 2 + stages * (segments + 1);
        const n = nodes + sources;
        assert(sources >= 1 and sources <= nodes);
        const number = try gpa.alloc(u32, n);
        defer gpa.free(number);
        for (number, 0..) |*to, from| to.* = @intCast(from);
        random.shuffle(u32, number);
        var entries: std.AutoArrayHashMapUnmanaged([2]u32, f64) = .empty;
        defer entries.deinit(gpa);
        const Stamp = struct {
            fn add(map: *std.AutoArrayHashMapUnmanaged([2]u32, f64), memory: Allocator, column: u32, row: u32, value: f64) !void {
                const found = try map.getOrPut(memory, .{ column, row });
                found.value_ptr.* = value + if (found.found_existing) found.value_ptr.* else 0;
            }
            fn conductance(map: *std.AutoArrayHashMapUnmanaged([2]u32, f64), memory: Allocator, a: u32, b: u32, g: f64) !void {
                for ([_][3]f64{ .{ 0, 0, 1 }, .{ 1, 1, 1 }, .{ 0, 1, -1 }, .{ 1, 0, -1 } }) |term| {
                    try add(map, memory, if (term[0] == 0) a else b, if (term[1] == 0) a else b, term[2] * g);
                }
            }
        };
        for (0..nodes) |node| try Stamp.add(&entries, gpa, number[node], number[node], 1e-3 * random.float(f64) + 1e-6);
        var gate: u32 = 1;
        for (0..stages) |stage| {
            const out: u32 = @intCast(2 + stage * (segments + 1));
            const output = std.math.pow(f64, 10, -4 * random.float(f64));
            try Stamp.conductance(&entries, gpa, number[out], number[0], output);
            try Stamp.add(&entries, gpa, number[gate], number[out], 20 * output * random.float(f64));
            gate = out;
            for (0..segments) |segment| {
                const next = out + 1 + @as(u32, @intCast(segment));
                try Stamp.conductance(&entries, gpa, number[gate], number[next], std.math.pow(f64, 10, -2 * random.float(f64)));
                gate = next;
            }
        }
        for (0..sources) |source| {
            const node = if (source == 0) 0 else 1 + (source - 1) * (nodes - 1) / sources;
            const branch = nodes + source;
            try Stamp.add(&entries, gpa, number[branch], number[node], 1);
            try Stamp.add(&entries, gpa, number[node], number[branch], 1);
        }
        const rows = try gpa.alloc(core.UnknownId, entries.count());
        defer gpa.free(rows);
        const columns = try gpa.alloc(core.UnknownId, entries.count());
        defer gpa.free(columns);
        for (entries.keys(), rows, columns) |key, *row, *column| {
            column.* = .from(key[0]);
            row.* = .from(key[1]);
        }
        var assembly = try core.pattern.build(gpa, n, rows, columns);
        errdefer assembly.deinit(gpa);
        const values = try gpa.alloc(f64, entries.count());
        errdefer gpa.free(values);
        for (assembly.slot_map.cell_of, entries.values()) |cell, value| values[cell.index()] = value;
        const rhs = try gpa.alloc(f64, n);
        for (rhs) |*value| value.* = random.float(f64) - 0.5;
        return .{ .assembly = assembly, .values = values, .rhs = rhs };
    }

    fn deinit(chain: *Chain, gpa: Allocator) void {
        chain.assembly.deinit(gpa);
        gpa.free(chain.values);
        gpa.free(chain.rhs);
    }
};

/// Factors and solves `chain` in groups of `width` rows into `x`; whether the factor held.
fn solved(comptime width: comptime_int, gpa: Allocator, chain: Chain, x: []f64, counts: *Counts) !bool {
    var plan: Plan(width) = try .init(gpa, chain.assembly.pattern);
    defer plan.deinit(gpa);
    counts.* = plan.counts;
    var numeric: Numeric(width) = try .init(gpa, &plan);
    defer numeric.deinit(gpa);
    // Whatever the planes held: a factor reads only what it wrote.
    @memset(numeric.memory, std.math.nan(f64));
    if (!numeric.factor(&plan, chain.values, 1e-13)) return false;
    @memcpy(x, chain.rhs);
    numeric.solve(&plan, x);
    return true;
}

test "a thin system under any numbering solves to a small residual, and every group width gives the bits of width 1" {
    // Oracles. (1) The residual b - A x recomputed from the slots, row by row, against
    // the size of the row's own terms: no factor in it, so a row read before it was
    // solved shows at once. (2) The width-1 plan, which runs every row alone, bit for bit
    // at widths 2, 4 and 8. Chains of cells and wires, 1 to 40 stages, with one to four
    // sources, whose branches put the matching off the diagonal; each one's unknowns are
    // numbered at random. Most rows must run in groups at width 8, or nothing is shown.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x1a9e5);
    const random = prng.random();
    var in_lanes: u64 = 0;
    var rows: u64 = 0;
    for (0..200) |draw| {
        var chain: Chain = try .init(gpa, random, 1 + random.uintLessThan(u32, 40), @intCast(draw % 6), 1 + @as(u32, @intCast(draw % 4)) % 3);
        defer chain.deinit(gpa);
        const n = chain.rhs.len;
        const planes = try gpa.alloc(f64, 4 * n);
        defer gpa.free(planes);
        const one = planes[0..n];
        const wide = planes[n .. 2 * n];
        var counts: Counts = .{};
        try testing.expect(try solved(1, gpa, chain, one, &counts));
        const residual = planes[2 * n .. 3 * n];
        const terms = planes[3 * n ..];
        @memcpy(residual, chain.rhs);
        for (terms, chain.rhs) |*sum, b| sum.* = @abs(b);
        const pattern = chain.assembly.pattern;
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            residual[pattern.row_of[slot].index()] -= chain.values[slot] * one[column];
            terms[pattern.row_of[slot].index()] += @abs(chain.values[slot] * one[column]);
        };
        for (residual, terms) |left, sum| try testing.expect(@abs(left) <= 1e-9 * sum);
        inline for (.{ 2, 4, 8 }) |width| {
            try testing.expect(try solved(width, gpa, chain, wide, &counts));
            try testing.expectEqualSlices(u64, @ptrCast(one), @ptrCast(wide));
        }
        in_lanes += counts.rows_in_lanes;
        rows += n;
    }
    try testing.expect(4 * in_lanes > 3 * rows);
}

test "a pivot that fails its test, a zero one and a NaN each fail the factor at every width" {
    // Oracle: worked by hand on [a 1; 1 1] with nothing else. The rows are alike, so one is
    // the first eliminated whatever the order; at a = 1 the second pivot is 1 - 1 = 0, at
    // a = 2 both stand. In [1e-12 1; 1 1e-2] either pivot first leaves the other's
    // diagonal swamped: 1e-2 - 1e12, or 1e-12 - 1e2. A NaN or an infinity in any slot
    // reaches a pivot or an entry of L or U.
    const gpa = testing.allocator;
    var rows: [4]core.UnknownId = .{ .from(0), .from(1), .from(0), .from(1) };
    var columns: [4]core.UnknownId = .{ .from(0), .from(0), .from(1), .from(1) };
    var assembly = try core.pattern.build(gpa, 2, &rows, &columns);
    defer assembly.deinit(gpa);
    inline for (.{ 1, 4, 8 }) |width| {
        var plan: Plan(width) = try .init(gpa, assembly.pattern);
        defer plan.deinit(gpa);
        var numeric: Numeric(width) = try .init(gpa, &plan);
        defer numeric.deinit(gpa);
        try testing.expect(numeric.factor(&plan, &.{ 2, 1, 1, 1 }, 1e-13));
        try testing.expect(!numeric.factor(&plan, &.{ 1, 1, 1, 1 }, 1e-13));
        try testing.expect(!numeric.factor(&plan, &.{ 1e-12, 1, 1, 1e-2 }, 1e-13));
        for (0..4) |slot| {
            var values = [_]f64{ 2, 1, 1, 1 };
            values[slot] = std.math.nan(f64);
            try testing.expect(!numeric.factor(&plan, &values, 1e-13));
            values[slot] = std.math.inf(f64);
            try testing.expect(!numeric.factor(&plan, &values, 1e-13));
        }
    }
}

