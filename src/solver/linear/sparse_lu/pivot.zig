//! A fresh factor of one lane with threshold partial pivoting: the
//! symbolic step's result (the pattern, the column order and the row each
//! column prefers) and one lane's slot values in; that lane's own
//! structure (a `Symbolic`, built by the same `Walk`), its L, U and pivots,
//! and its estimates out. Left-looking, column by column: the reach of the
//! column through L, the sparse triangular solve in the reach's
//! topological order, then the pivot. A column keeps its preferred row
//! while that entry is above `absolute` and at least `relative` times the
//! largest candidate; otherwise it takes the largest, and the column that
//! preferred that row inherits the row given up. A tie for the largest goes
//! to the lowest row, whatever order the walk met them in. It is every lane's first
//! factor, whose pivot sequence the lane then keeps, and what a lane whose
//! replay fails falls back to; and it is the replay's oracle, since its
//! numbers come from its own elimination, not from `replay.zig`. A lane
//! whose replay just failed may hand that replay in: the steps a fresh
//! factor would repeat are taken from it (`resume.zig`), bit for bit the
//! same factor. Real or
//! complex as the values are (`element.zig`); a complex column compares
//! `|re| + |im|`.
//! Cites: Gilbert and Peierls 1988; ESpice `main` `src/solver/lu_factor.zig`
//! at 9578555 (`factorPass`: the walk, the threshold test with diagonal
//! preference, the hand-off of a wanted row, the not-finite flag); ngspice
//! 44 manual 11.1.2 (`pivrel`, `pivtol`).
//!
//! Contents:
//! - `pub const Pivoting = struct`: the two pivot thresholds of the accuracy set.
//! - `pub const Deviation`: a step whose pivot is not the row its column wanted.
//! - `pub fn Factor(comptime kind: element.Kind) type`: one lane's own factor.
//!     - `pub fn deinit(fresh: *Self, gpa: Allocator) void`
//!     - `pub fn intoSymbolic(fresh: *Self, gpa: Allocator) Symbolic`
//! - `pub const Error`: why no factor came out.
//! - `pub fn factor(gpa: Allocator, ordered: *const Symbolic, values: anytype, lane: u32, lane_count: u32, pivoting: Pivoting, replayed: ?Replayed(element.kindOf(@TypeOf(values)))) Error!Factor(element.kindOf(@TypeOf(values)))`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const symbolic_step = @import("symbolic.zig");
const element = @import("element.zig");
const resuming = @import("resume.zig");
const Replayed = resuming.Replayed;
const lengthOf = element.lengthOf;
const Symbolic = symbolic_step.Symbolic;

/// The two pivot thresholds of the accuracy set (`pivrel`, `pivtol`): a
/// pivot is kept while it is above `absolute` and at least `relative`
/// times the largest magnitude left in its column.
pub const Pivoting = struct {
    relative: f64,
    absolute: f64,

    /// The thresholds `accuracy` holds.
    pub fn of(accuracy: core.Accuracy) Pivoting {
        assert(accuracy.pivrel > 0);
        assert(accuracy.pivrel < 1);
        return .{ .relative = accuracy.pivrel, .absolute = accuracy.pivtol };
    }
};

/// A step whose pivot is not the row its column wanted (`resume.zig`).
pub const Deviation = resuming.Deviation;

/// Why no factor came out.
pub const Error = Allocator.Error || error{
    /// A column had no candidate above `absolute`, or an entry of L or U
    /// was not finite.
    Singular,
};

/// A row no step has pivoted yet.
const none: u32 = std.math.maxInt(u32);

/// One lane's own factor of `kind`: its structure, its values with one
/// lane per entry, and its estimates. Every array is the factor's.
pub fn Factor(comptime kind: element.Kind) type {
    return struct {
        symbolic: Symbolic,
        lower: element.Plane(kind),
        upper: element.Plane(kind),
        diagonal: element.Plane(kind),
        /// Scratch of the lane's replay and solve: the work plane, then a copy of its right-hand side.
        work: element.Plane(kind),
        /// Scratch of the lane's replay: its slot values, gathered from the batch's plane.
        values: element.Plane(kind),
        /// The steps whose pivot is not the row their column wanted, ascending.
        deviations: []Deviation,
        /// The largest over the smallest pivot magnitude.
        condition: f64,
        /// The largest magnitude in U over the largest in A.
        growth: f64,
        /// The multiply-add pairs eliminated here: the factor's, less the steps taken from a replay.
        pairs: u64,

        const Self = @This();

        /// Frees every array with the `gpa` that `factor` allocated them from.
        pub fn deinit(fresh: *Self, gpa: Allocator) void {
            fresh.symbolic.deinit(gpa);
            fresh.freeValues(gpa);
        }

        /// Frees the values and scratch and returns the structure, which the
        /// caller then owns and must `deinit` with `gpa`.
        pub fn intoSymbolic(fresh: *Self, gpa: Allocator) Symbolic {
            const structure = fresh.symbolic;
            fresh.freeValues(gpa);
            return structure;
        }

        // ---- private ----

        fn freeValues(fresh: *Self, gpa: Allocator) void {
            inline for (.{ fresh.lower, fresh.upper, fresh.diagonal, fresh.work, fresh.values }) |plane| element.free(gpa, plane);
            gpa.free(fresh.deviations);
            fresh.* = undefined;
        }
    };
}

/// Factors lane `lane` of `values` (`values[laneIndex(slot, lane, lane_count)]`,
/// the slots of `ordered`'s pattern; real, or complex as an `element.Split`)
/// with threshold partial pivoting, in the column order of `ordered`,
/// preferring the rows its pivot sequence gives. Where every pivot is that
/// row, the structure equals `ordered`'s. `replayed`, when given, is a
/// replay of the same values on the structure of an earlier factor from
/// `ordered` (or on `ordered` itself): the steps this factor would repeat
/// (`sameSteps`) are copied from it, which changes no bit of the result.
/// Allocates the result and its scratch from `gpa`; the caller owns the
/// result and must `deinit` it with `gpa`. Errors: `OutOfMemory`,
/// `Singular`, with nothing left allocated.
/// Asserts that `values` holds every slot of `ordered` and that `lane < lane_count`.
pub fn factor(gpa: Allocator, ordered: *const Symbolic, values: anytype, lane: u32, lane_count: u32, pivoting: Pivoting, replayed: ?Replayed(element.kindOf(@TypeOf(values)))) Error!Factor(element.kindOf(@TypeOf(values))) {
    const kind = comptime element.kindOf(@TypeOf(values));
    assert(lane < lane_count);
    assert(lengthOf(values) == ordered.step_of_slot.len * lane_count);
    var elimination: Elimination(kind) = try .init(gpa, ordered);
    defer elimination.deinit(gpa);
    const source: Source(@TypeOf(values)) = .{ .column_starts = ordered.column_starts, .values = values, .lane = lane, .lane_count = lane_count };
    var first: u32 = 0;
    if (replayed) |*replay| {
        first = replay.sameSteps(pivoting.relative, pivoting.absolute);
        try elimination.copy(gpa, source, replay, first);
    }
    for (first..ordered.n) |step| try elimination.eliminate(gpa, source, pivoting, @intCast(step));
    return elimination.finish(gpa, ordered);
}

// ---- private ----

/// The lane's slot values and where each column's begin.
fn Source(comptime Values: type) type {
    return struct { column_starts: []const u32, values: Values, lane: u32, lane_count: u32 };
}

/// A fresh factor under way: the choices of the steps done and their L, U
/// and pivots, rows named as the pattern names them.
fn Elimination(comptime kind: element.Kind) type {
    return struct {
        walk: symbolic_step.Walk,
        /// One slab: the five tables below it.
        words: []u32,
        /// The row each column wants and its inverse.
        row_wanted_by: []u32,
        column_wanting: []u32,
        /// The row each step done pivoted on, and the row its column wanted.
        pivot_row: []u32,
        wanted_row: []u32,
        /// The row of each slot of the pattern.
        rows: []u32,
        /// What the result takes over: empty once it has.
        column_of_step: []u32,
        step_of_row: []u32,
        diagonal: Plane,
        /// By row while the factor is under way.
        work: Plane,
        own_values: Plane,
        lower: element.List(kind) = .{},
        upper: element.List(kind) = .{},
        largest_input: f64 = 0,
        largest_factor: f64 = 0,
        largest_pivot: f64 = 0,
        smallest_pivot: f64 = std.math.inf(f64),
        /// The bits of `x - x`: zero for a finite `x`, a NaN's otherwise.
        not_finite: u64 = 0,
        pairs: u64 = 0,

        const Self = @This();
        const Plane = element.Plane(kind);
        const E = element.Of(core.lanes.Lanes(f64, 1), Plane);

        fn init(gpa: Allocator, ordered: *const Symbolic) Allocator.Error!Self {
            const n = ordered.n;
            var walk: symbolic_step.Walk = try .init(gpa, n, symbolic_step.Walk.prune_length);
            errdefer walk.deinit(gpa);
            const words = try gpa.alloc(u32, 4 * @as(usize, n) + ordered.step_of_slot.len);
            errdefer gpa.free(words);
            const column_of_step = try gpa.dupe(u32, ordered.column_of_step);
            errdefer gpa.free(column_of_step);
            const step_of_row = try gpa.alloc(u32, n);
            errdefer gpa.free(step_of_row);
            const diagonal = try element.allocate(gpa, kind, n);
            errdefer element.free(gpa, diagonal);
            const work = try element.allocate(gpa, kind, 2 * @as(usize, n));
            errdefer element.free(gpa, work);
            const own_values = try element.allocate(gpa, kind, ordered.step_of_slot.len);
            var rest = words;
            const elimination: Self = .{
                .walk = walk,
                .words = words,
                .row_wanted_by = core.take(&rest, n),
                .column_wanting = core.take(&rest, n),
                .pivot_row = core.take(&rest, n),
                .wanted_row = core.take(&rest, n),
                .rows = rest,
                .column_of_step = column_of_step,
                .step_of_row = step_of_row,
                .diagonal = diagonal,
                .work = work,
                .own_values = own_values,
            };
            const row_of_step = elimination.pivot_row;
            for (ordered.step_of_row, 0..) |step, row| {
                elimination.row_wanted_by[ordered.column_of_step[step]] = @intCast(row);
                elimination.column_wanting[row] = ordered.column_of_step[step];
                row_of_step[step] = @intCast(row);
            }
            for (elimination.rows, ordered.step_of_slot) |*row, step| row.* = row_of_step[step];
            @memset(step_of_row, none);
            for (0..2 * @as(usize, n)) |at| E.store(work, at, E.zero());
            return elimination;
        }

        /// Frees the scratch and what `finish` did not hand over.
        fn deinit(elimination: *Self, gpa: Allocator) void {
            elimination.walk.deinit(gpa);
            elimination.lower.deinit(gpa);
            elimination.upper.deinit(gpa);
            inline for (.{ elimination.diagonal, elimination.work, elimination.own_values }) |plane| element.free(gpa, plane);
            inline for (.{ elimination.words, elimination.column_of_step, elimination.step_of_row }) |table| gpa.free(table);
            elimination.* = undefined;
        }

        /// Takes steps `0 .. steps` from `replayed`, whose pivots a fresh
        /// factor repeats there: everything `eliminate` would leave behind.
        fn copy(elimination: *Self, gpa: Allocator, source: anytype, replayed: *const Replayed(kind), steps: u32) Allocator.Error!void {
            const structure = replayed.structure;
            assert(steps <= structure.n);
            if (std.debug.runtime_safety) assert(std.mem.eql(u32, structure.column_of_step, elimination.column_of_step));
            const lower_count = structure.lower_starts[steps];
            const upper_count = structure.upper_starts[steps];
            try elimination.walk.reserve(gpa, @max(lower_count, upper_count));
            try elimination.lower.ensureUnusedCapacity(gpa, lower_count);
            try elimination.upper.ensureUnusedCapacity(gpa, upper_count);
            // Rows by the replay's steps: the pivot rows of the steps taken, and the L rows below them.
            const row_of_step = elimination.pivot_row;
            for (structure.step_of_row, 0..) |step, row| row_of_step[step] = @intCast(row);
            for (0..steps) |step_index| {
                const step: u32 = @intCast(step_index);
                elimination.walk.begin(step);
                for (source.column_starts[elimination.column_of_step[step]]..source.column_starts[elimination.column_of_step[step] + 1]) |slot| {
                    elimination.largest_input = @max(elimination.largest_input, E.magnitude(E.load(source.values, laneIndex(slot, source.lane, source.lane_count))));
                }
                for (structure.upper_starts[step]..structure.upper_starts[step + 1]) |entry| {
                    const value = E.load(replayed.upper, replayed.at(entry));
                    elimination.walk.upper_steps.appendAssumeCapacity(structure.upper_steps[entry]);
                    elimination.upper.appendAssumeCapacity(value);
                    elimination.largest_factor = @max(elimination.largest_factor, E.magnitude(value));
                }
                for (structure.lower_starts[step]..structure.lower_starts[step + 1]) |entry| {
                    elimination.walk.lower_rows.appendAssumeCapacity(row_of_step[structure.lower_steps[entry]]);
                    elimination.lower.appendAssumeCapacity(E.load(replayed.lower, replayed.at(entry)));
                }
                elimination.choose(step, row_of_step[step], E.load(replayed.diagonal, replayed.at(step)));
                elimination.walk.prune(step, row_of_step[step], elimination.step_of_row);
            }
        }

        /// One step: the column's reach, its triangular solve by ascending
        /// step (each U entry final before the L column it names is
        /// subtracted), its pivot and its L.
        fn eliminate(elimination: *Self, gpa: Allocator, source: anytype, pivoting: Pivoting, step: u32) Error!void {
            const walk = &elimination.walk;
            const step_of_row = elimination.step_of_row;
            const work = elimination.work;
            const column = elimination.column_of_step[step];
            const slots = .{ source.column_starts[column], source.column_starts[column + 1] };
            walk.begin(step);
            const reached = walk.reach(elimination.rows[slots[0]..slots[1]], step_of_row, step);
            try walk.reserve(gpa, reached.len);
            try elimination.lower.ensureUnusedCapacity(gpa, reached.len);
            try elimination.upper.ensureUnusedCapacity(gpa, reached.len);
            for (slots[0]..slots[1]) |slot| {
                const value = E.load(source.values, laneIndex(slot, source.lane, source.lane_count));
                elimination.largest_input = @max(elimination.largest_input, E.magnitude(value));
                E.store(work, elimination.rows[slot], value);
            }
            const upper_first = walk.upper_steps.items.len;
            for (reached) |row| if (step_of_row[row] < step) walk.upper_steps.appendAssumeCapacity(step_of_row[row]);
            std.mem.sortUnstable(u32, walk.upper_steps.items[upper_first..], {}, std.sort.asc(u32));
            const lower_values = elimination.lower.view();
            for (walk.upper_steps.items[upper_first..]) |earlier| {
                const x = E.load(work, elimination.pivot_row[earlier]);
                elimination.upper.appendAssumeCapacity(x);
                elimination.largest_factor = @max(elimination.largest_factor, E.magnitude(x));
                const lower_rows = walk.lower_rows.items[walk.lower_starts[earlier]..walk.lower_starts[earlier + 1]];
                for (lower_rows, walk.lower_starts[earlier]..) |below, entry| {
                    E.store(work, below, E.sub(E.load(work, below), E.mul(E.load(lower_values, entry), x)));
                }
                elimination.pairs += lower_rows.len;
            }

            const pivot_row = try elimination.search(reached, pivoting, column);
            const pivot = E.load(work, pivot_row);
            elimination.choose(step, pivot_row, pivot);
            // L: the candidates left; every reached row's work is cleared.
            for (reached) |row| {
                const v = E.load(work, row);
                elimination.not_finite |= @as(u64, @bitCast(E.residue(v)));
                if (step_of_row[row] == none) {
                    const l = E.div(v, pivot);
                    elimination.not_finite |= @as(u64, @bitCast(E.residue(l)));
                    walk.lower_rows.appendAssumeCapacity(row);
                    elimination.lower.appendAssumeCapacity(l);
                }
                E.store(work, row, E.zero());
            }
            walk.prune(step, pivot_row, step_of_row);
        }

        /// The row `column` pivots on: the one it wants while that passes
        /// the threshold test, else the largest candidate. A tie goes to
        /// the lowest row, which does not depend on the order the rows were
        /// reached in; NaN is never larger.
        fn search(elimination: *const Self, reached: []const u32, pivoting: Pivoting, column: u32) error{Singular}!u32 {
            const step_of_row = elimination.step_of_row;
            var largest: f64 = 0;
            var chosen: u32 = none;
            for (reached) |row| {
                if (step_of_row[row] != none) continue;
                const magnitude = E.magnitude(E.load(elimination.work, row));
                if (magnitude > largest or (magnitude == largest and row < chosen)) {
                    largest = magnitude;
                    chosen = row;
                }
            }
            if (chosen == none or !(largest > pivoting.absolute) or !std.math.isFinite(largest)) return error.Singular;
            const want = elimination.row_wanted_by[column];
            const kept = E.magnitude(E.load(elimination.work, want));
            const keeps = step_of_row[want] == none and kept > pivoting.absolute and kept >= pivoting.relative * largest;
            return if (keeps) want else chosen;
        }

        /// Records `chosen`, whose value is `pivot`, as step `step`'s row. The
        /// column that wanted it inherits the row this column gave up, so one
        /// off-diagonal pivot does not cascade through the columns whose
        /// rows it takes.
        fn choose(elimination: *Self, step: u32, chosen: u32, pivot: E.V) void {
            assert(elimination.step_of_row[chosen] == none);
            const want = elimination.row_wanted_by[elimination.column_of_step[step]];
            elimination.wanted_row[step] = want;
            if (chosen != want) {
                const heir = elimination.column_wanting[chosen];
                elimination.row_wanted_by[heir] = want;
                elimination.column_wanting[want] = heir;
            }
            E.store(elimination.diagonal, step, pivot);
            elimination.step_of_row[chosen] = step;
            elimination.pivot_row[step] = chosen;
            const magnitude = E.magnitude(pivot);
            elimination.largest_factor = @max(elimination.largest_factor, magnitude);
            elimination.largest_pivot = @max(elimination.largest_pivot, magnitude);
            elimination.smallest_pivot = @min(elimination.smallest_pivot, magnitude);
        }

        /// The factor of a finished elimination, L and U sorted by step; the
        /// elimination keeps nothing of it. Allocates from `gpa`.
        fn finish(elimination: *Self, gpa: Allocator, ordered: *const Symbolic) Error!Factor(kind) {
            if (elimination.not_finite != 0) return error.Singular;
            const lower_count = elimination.walk.lower_rows.items.len;
            const lower_values = try element.allocate(gpa, kind, lower_count);
            errdefer element.free(gpa, lower_values);
            const lower_order = try gpa.alloc(u32, lower_count);
            defer gpa.free(lower_order);
            const upper_values = try elimination.upper.toOwned(gpa);
            errdefer element.free(gpa, upper_values);
            var deviation_count: usize = 0;
            for (elimination.pivot_row, elimination.wanted_row) |chosen, want| deviation_count += @intFromBool(chosen != want);
            const deviations = try gpa.alloc(Deviation, deviation_count);
            errdefer gpa.free(deviations);
            // Last: `finish` takes the step tables, so nothing may fail after it.
            const structure = try elimination.walk.finish(gpa, ordered.column_starts, elimination.rows, elimination.column_of_step, elimination.step_of_row, lower_order);
            elimination.column_of_step = &.{};
            elimination.step_of_row = &.{};
            for (lower_order, 0..) |from, entry| E.store(lower_values, entry, E.load(elimination.lower.view(), from));
            assert(lengthOf(lower_values) == structure.lower_steps.len);
            assert(lengthOf(upper_values) == structure.upper_steps.len);
            var next: usize = 0;
            for (elimination.pivot_row, elimination.wanted_row, 0..) |chosen, want, step| {
                if (chosen == want) continue;
                const column = structure.lower_steps[structure.lower_starts[step]..structure.lower_starts[step + 1]];
                const at = std.mem.findScalar(u32, column, structure.step_of_row[want]);
                deviations[next] = .{ .step = @intCast(step), .wanted = if (at) |offset| @intCast(structure.lower_starts[step] + offset) else resuming.unwanted };
                next += 1;
            }
            assert(next == deviation_count);
            const made: Factor(kind) = .{
                .symbolic = structure,
                .lower = lower_values,
                .upper = upper_values,
                .diagonal = elimination.diagonal,
                .work = elimination.work,
                .values = elimination.own_values,
                .deviations = deviations,
                .condition = elimination.largest_pivot / elimination.smallest_pivot,
                .growth = elimination.largest_factor / elimination.largest_input,
                .pairs = elimination.pairs,
            };
            inline for (.{ "diagonal", "work", "own_values" }) |plane| @field(elimination, plane) = element.empty(kind);
            return made;
        }
    };
}

// ---- tests ----

const testing = std.testing;

/// Factors the 2 by 2 matrix [a c; b d] (every entry in the pattern) in natural order.
fn factorTwoByTwo(gpa: Allocator, a: f64, b: f64, c: f64, d: f64) Error!Factor(.real) {
    var rows: [4]core.UnknownId = .{ .from(0), .from(1), .from(0), .from(1) };
    var columns: [4]core.UnknownId = .{ .from(0), .from(0), .from(1), .from(1) };
    var assembled = try core.pattern.build(gpa, 2, &rows, &columns);
    defer assembled.deinit(gpa);
    var ordered = Symbolic.init(gpa, assembled.pattern, .natural) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => unreachable,
    };
    defer ordered.deinit(gpa);
    const values = [_]f64{ a, b, c, d };
    return factor(gpa, &ordered, @as([]const f64, &values), 0, 1, .of(.{}), null);
}

test "the preferred row is kept down to pivrel times the column, and below it the largest row pivots" {
    // Oracle: the rule of ngspice's pivrel, worked by hand at its boundary. Column 0 of
    // [p 1; 1 1] prefers row 0: at p = 1e-3 = pivrel * 1 it is kept, at p = 0.999e-3 the
    // larger row 1 pivots and column 1 inherits row 0.
    const gpa = testing.allocator;
    var kept = try factorTwoByTwo(gpa, 1e-3, 1, 1, 1);
    defer kept.deinit(gpa);
    try testing.expectEqualSlices(u32, &.{ 0, 1 }, kept.symbolic.step_of_row);
    try testing.expectEqual(@as(f64, 1e-3), kept.diagonal[0]);
    var swapped = try factorTwoByTwo(gpa, 0.999e-3, 1, 1, 1);
    defer swapped.deinit(gpa);
    try testing.expectEqualSlices(u32, &.{ 1, 0 }, swapped.symbolic.step_of_row);
    try testing.expectEqual(@as(f64, 1), swapped.diagonal[0]);
}

test "a column with no candidate above pivtol, or a NaN, gives no factor" {
    // Oracle: worked by hand. [1 1; 1 1] leaves 1 - 1 * 1 = 0 for step 1, which is not
    // above pivtol; a NaN never compares larger, so a column of NaN has no candidate; a NaN
    // off the pivot reaches L, which the not-finite flag refuses.
    const gpa = testing.allocator;
    try testing.expectError(error.Singular, factorTwoByTwo(gpa, 1, 1, 1, 1));
    const nan = std.math.nan(f64);
    try testing.expectError(error.Singular, factorTwoByTwo(gpa, nan, nan, 1, 1));
    try testing.expectError(error.Singular, factorTwoByTwo(gpa, 1, nan, 1, 1));
}
