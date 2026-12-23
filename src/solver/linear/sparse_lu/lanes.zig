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
//! values are stored (`lane_kernel.zig`).
//!
//! A batch of circuits on one plan runs the same rows a row at a time and
//! many circuits a vector, with the same bits (`lane_batch.zig`). The rows lie in the sets
//! a crew shares, each laid out by itself: one set for one worker, and again the same bits (`lane_crew.zig`).
//!
//! Rounding class: the elimination order is not the reference's. The bits
//! do not depend on the group width: each lane does its row's operations
//! in its row's order, and `Plan(1)` runs every row alone.
//! Cites: research round 5, `solver/REPORT.md` S1 (`lanes.h`) as corrected
//! by `check/REPORT.md` section 2 (`lanes_fixed.h`, `thinbuf.c`); Chen,
//! Wang and Yang's row-major up-looking factor (CKTSO, arXiv 2411.14082);
//! docs/DECISIONS.md SO5, SO6 and SO9.
//!
//! Contents:
//! - `pub const Error`: why a pattern has no plan.
//! - `pub const Group = struct`: the counts of one group's rows.
//!     - `pub fn valueCount(group: Group, width: u32) u32`
//! - `pub const Mark = struct`: where a set of rows begins in the planes and tapes.
//! - `pub const Counts = struct`: what a plan stores and costs.
//! - `pub const host_width`: the rows a group holds on this target.
//! - `pub const Order`: a thin structure in its order, before it is laid out (`lane_order.zig`).
//! - `pub fn Plan(comptime width: comptime_int) type`: a thin structure's groups and index tapes.
//!     - `pub fn init(gpa: Allocator, pattern: Pattern) Error!Self`
//!     - `pub fn of(gpa: Allocator, order: *const Order, units: u32) Allocator.Error!Self`
//!     - `pub fn deinit(plan: *Self) void`
//! - `pub const Numeric`: one circuit's factor on a plan (`lane_crew.zig`).

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Lanes = core.lanes.Lanes;
const Pattern = core.pattern.Pattern;
const front = @import("front.zig");
const kernel = @import("lane_kernel.zig");
const orders = @import("lane_order.zig");
const crews = @import("../held/crew.zig");
const Set = crews.Set;
const Shares = crews.Shares;
const Tree = @import("../held/tree.zig").Tree;
const Rows = orders.Rows;
const Shapes = orders.Shapes;
const ByShape = orders.ByShape;
const counted_rows = orders.counted_rows;
const groupEnd = orders.groupEnd;

/// The rows a group holds on this target: its widest vector of doubles.
pub const host_width = front.tileWidth(f64);

/// Why a pattern has no plan.
pub const Error = orders.Error;

/// A thin structure in its order: what every plan of it is laid out from.
pub const Order = orders.Order;

/// What every row of one group has, and how many there are.
pub const Group = struct {
    /// The counts its rows' loops run to.
    shape: kernel.Shape,
    /// Values an entry spans: the plan's width, or 1 for a row alone.
    lanes: u32,
    /// Its rows; the lanes past them hold copies of the first.
    rows: u32,

    /// Values the group takes in the plane, whole vectors of `width`, so
    /// that the next group is aligned whatever this one holds.
    pub fn valueCount(group: Group, width: u32) u32 {
        return std.mem.alignForward(u32, (group.shape.lower + 1 + group.shape.upper) * group.lanes, width);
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
    /// Vector operations of one factor and solve in groups of
    /// `counted_rows`: entries gathered, subtracted and swept, a row alone
    /// counted as one of them. The same at every width, so that what is
    /// admitted on it, and with it the order, is the same on every host.
    operations: u64 = 0,
    /// The longest way through the sets, each worker doing its own in turn: all of them where there is one.
    longest: u64 = 0,
};

/// Where a set of groups begins: in the groups, in each tape and in the
/// planes. The backward sweep's tape runs the other way, so there it is
/// where the groups before this place begin.
pub const Mark = struct { group: u32 = 0, factor: u32 = 0, forward: u32 = 0, backward: u32 = 0, value: u32 = 0, position: u32 = 0 };

/// One circuit's factor on a `Plan(width)`, by any number of workers.
pub const Numeric = @import("lane_crew.zig").Numeric;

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
        /// The rows in the sets that a crew shares, one for one worker, the groups lying set by set.
        shares: Shares,
        /// Where set `s` begins, and past the last one the end.
        marks: []const Mark,
        /// The columns whose unknowns set `s` solves: `columns[column_starts[s]..column_starts[s + 1]]`, ascending.
        columns: []const u32,
        column_starts: []const u32,
        /// Holds every table.
        arena: std.heap.ArenaAllocator,

        const Self = @This();

        /// The plan of `pattern` for one worker. Caller owns the result and must `deinit` it.
        /// Errors: `OutOfMemory`, `StructurallySingular`.
        pub fn init(gpa: Allocator, pattern: Pattern) Error!Self {
            var order: Order = try .init(gpa, pattern);
            defer order.deinit();
            return of(gpa, &order, 1);
        }

        /// Lays the rows of `order` out for a crew of up to `units`: the same rows
        /// by the same operations for any number, so the same bits (docs/DECISIONS.md SO7 and SO9).
        /// Caller owns the result and must `deinit` it. Asserts a power of two.
        pub fn of(gpa: Allocator, order: *const Order, units: u32) Allocator.Error!Self {
            var kept: std.heap.ArenaAllocator = .init(gpa);
            errdefer kept.deinit();
            const memory = kept.allocator();
            var scratch: std.heap.ArenaAllocator = .init(gpa);
            defer scratch.deinit();
            const arena = scratch.allocator();
            const rows = &order.rows;
            const shapes = &order.shapes;
            const n = rows.structure.n;
            const tree: Tree = try .bare(arena, units);
            const shares: Shares = try .init(memory, &tree, units);
            const set_of = try order.setsOf(arena, units);
            const steps = try order.bySet(arena, set_of, shares.sets.len);

            var build: Build = .{
                .arena = arena,
                .rows = rows,
                .shapes = shapes,
                .value_of_step = try arena.alloc(u32, n),
                .lanes_of_step = try arena.alloc(u32, n),
                .position_of_step = try arena.alloc(u32, n),
                .set_of = set_of,
                .sets = shares.sets,
            };
            const marks = try memory.alloc(Mark, shares.sets.len + 1);
            const first_source = try arena.alloc(u32, n);
            const by: ByShape = .{ .hashes = shapes.hashes, .first_source = first_source };
            // The longest way to the end of each set, each done by its owner once its branches are.
            const ends = try arena.alloc(u64, shares.sets.len);
            var from: usize = 0;
            for (shares.sets, ends, marks[0..ends.len], 0..) |set, *end, *mark, index| {
                mark.* = build.mark();
                end.* = 0;
                for (set.branches) |branch| end.* = @max(end.*, ends[branch]);
                while (from < n and set_of[steps[from]] == index) {
                    var to = from + 1;
                    while (to < n and set_of[steps[to]] == index and order.levels.level[steps[to]] == order.levels.level[steps[from]]) to += 1;
                    const level = steps[from..to];
                    from = to;
                    // The rows a level reads have their positions by now: alike
                    // rows that read neighbours go side by side.
                    for (level) |step| {
                        const lower = rows.lowerOf(step);
                        first_source[step] = if (lower.len == 0) step else build.position_of_step[lower[0]];
                    }
                    std.mem.sortUnstable(u32, level, by, ByShape.before);
                    var at: usize = 0;
                    while (at < level.len) {
                        const past = groupEnd(shapes, level, at, width);
                        try build.append(level[at..past]);
                        at = past;
                    }
                    at = 0;
                    while (at < level.len) : (at = groupEnd(shapes, level, at, counted_rows)) end.* += shapes.operationsOf(level[at]);
                }
            }
            assert(from == n);
            marks[ends.len] = build.mark();
            build.counts.operations = order.operations;
            build.counts.longest = ends[ends.len - 1];
            build.counts.levels = @intCast(order.levels.starts.len - 1);
            const backward_tape = try build.backwardTape(memory, marks);

            // Each set's columns, and every column's position.
            const position_of_column = try memory.alloc(u32, n);
            const columns = try memory.alloc(u32, n);
            const column_starts = try memory.alloc(u32, marks.len);
            const filled = try arena.alloc(u32, marks.len);
            @memset(filled, 0);
            for (set_of) |set| filled[set + 1] += 1;
            for (1..filled.len) |set| filled[set] += filled[set - 1];
            @memcpy(column_starts, filled);
            for (rows.structure.step_of_row, position_of_column, 0..) |step, *position, column| {
                position.* = build.position_of_step[step];
                columns[filled[set_of[step]]] = @intCast(column);
                filled[set_of[step]] += 1;
            }
            const groups = try memory.dupe(Group, build.groups.items);
            const factor_tape = try memory.dupe(u32, build.factor_tape.items);
            const forward_tape = try memory.dupe(u32, build.forward_tape.items);
            // Last: the arena is copied into the result, so nothing may allocate after it.
            return .{
                .n = n,
                .slot_count = @intCast(rows.slots.len),
                .groups = groups,
                .factor_tape = factor_tape,
                .forward_tape = forward_tape,
                .backward_tape = backward_tape,
                .position_of_column = position_of_column,
                .counts = build.counts,
                .shares = shares,
                .marks = marks,
                .columns = columns,
                .column_starts = column_starts,
                .arena = kept,
            };
        }

        /// Frees the tables.
        pub fn deinit(plan: *Self) void {
            plan.arena.deinit();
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
            set_of: []const u32,
            sets: []const Set,

            /// Whether a row of step `reader` may read what step `source` left: its set is that one's or lies over it.
            fn mayRead(build: *const Build, reader: u32, source: u32) bool {
                const over = build.sets[build.set_of[reader]];
                const under = build.sets[build.set_of[source]];
                return over.lo <= under.lo and under.hi <= over.hi;
            }

            /// Where the next group goes; `backwardTape` knows its place in the backward sweep.
            fn mark(build: *const Build) Mark {
                return .{
                    .group = @intCast(build.groups.items.len),
                    .factor = @intCast(build.factor_tape.items.len),
                    .forward = @intCast(build.forward_tape.items.len),
                    .value = build.counts.values,
                    .position = build.counts.positions,
                };
            }

            /// Lays out one group of `steps`, alike rows of one level.
            fn append(build: *Build, steps: []const u32) Allocator.Error!void {
                assert(steps.len >= 1 and steps.len <= width);
                const rows = build.rows;
                const counts = &build.counts;
                const alone = steps.len < orders.group_rows_min;
                const shape: kernel.Shape = .{
                    .fills = @intCast(rows.slotsOf(steps[0]).len),
                    .lower = @intCast(rows.lowerOf(steps[0]).len),
                    .upper = @intCast(rows.upperOf(steps[0]).len),
                };
                const group: Group = .{ .shape = shape, .lanes = if (alone) 1 else width, .rows = @intCast(steps.len) };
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
                for (0..group.shape.fills) |fill| {
                    try tape.append(build.arena, words[fill] * group.lanes);
                    for (members) |step| try tape.append(build.arena, rows.slotsOf(step)[fill]);
                }
                words = words[group.shape.fills..];
                for (0..group.shape.lower) |term| {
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
                    words = words[1 + updates ..];
                }
                assert(words.len == 0);

                for (members) |step| try build.forward_tape.append(build.arena, rows.row_of_step[step]);
                for (0..group.shape.lower) |term| for (members) |step| {
                    const position = build.position_of_step[rows.lowerOf(step)[term]];
                    assert(position < counts.positions);
                    assert(build.mayRead(step, rows.lowerOf(step)[term]));
                    try build.forward_tape.append(build.arena, position);
                };
                try build.groups.append(build.arena, group);
                counts.widest_row = @max(counts.widest_row, group.shape.lower + 1 + group.shape.upper);
                counts.rows_in_lanes += if (alone) 0 else @intCast(steps.len);
                counts.values += group.valueCount(width);
                counts.positions += width;
            }

            /// The backward sweep's tape in `memory`, the groups last to first, and its place in every mark.
            fn backwardTape(build: *const Build, memory: Allocator, marks: []Mark) Allocator.Error![]const u32 {
                const rows = build.rows;
                var backward: std.ArrayList(u32) = .empty;
                var end = build.members.items.len;
                var position = build.counts.positions;
                var index = build.groups.items.len;
                var sets = marks.len;
                while (index > 0) {
                    while (sets > 0 and marks[sets - 1].group == index) : (sets -= 1) marks[sets - 1].backward = @intCast(backward.items.len);
                    index -= 1;
                    const group = build.groups.items[index];
                    const members = build.members.items[end - group.lanes .. end];
                    end -= group.lanes;
                    position -= width;
                    for (0..group.shape.upper) |term| for (members) |step| {
                        const later = build.position_of_step[rows.upperOf(step)[term]];
                        // The rule's other half: solved before it is read back.
                        assert(later >= position + width);
                        assert(build.mayRead(rows.upperOf(step)[term], step));
                        try backward.append(build.arena, later);
                    };
                }
                assert(end == 0 and position == 0);
                for (marks[0..sets]) |*first| first.backward = @intCast(backward.items.len);
                return memory.dupe(u32, backward.items);
            }
        };
    };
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
    defer plan.deinit();
    counts.* = plan.counts;
    var numeric: Numeric(width) = try .init(gpa, &plan);
    defer numeric.deinit(gpa);
    // Whatever the planes held: a factor reads only what it wrote.
    @memset(numeric.memory, std.math.nan(f64));
    if (!numeric.factor(&plan, chain.values, 1e-13, null)) return false;
    @memcpy(x, chain.rhs);
    numeric.solve(&plan, x, null);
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
        const operations = counts.operations;
        inline for (.{ 2, 4, 8 }) |width| {
            try testing.expect(try solved(width, gpa, chain, wide, &counts));
            // What admission reads is the same on every host.
            try testing.expectEqual(operations, counts.operations);
            try testing.expectEqualSlices(u64, @ptrCast(one), @ptrCast(wide));
        }
        in_lanes += counts.rows_in_lanes;
        rows += n;
    }
    try testing.expect(4 * in_lanes > 3 * rows);
}

test "a circuit factored by a crew has the bits it has on one worker, however many share it" {
    // Oracle: the plan of one worker, itself checked above against the residual: solution,
    // verdict and growth bit for bit, for plans of 1 to 16 units on pools of 1 to 7
    // workers, which change between a factor and its solve and between two factors; and the same
    // step in a longer vector, whose other entries stay. Chains of 420 to 1,700 unknowns, wires and rails among them, numbered at
    // random or along the chain; every fifth has a NaN planted, which must fail the factor on any worker.
    const gpa = testing.allocator;
    const exec = @import("exec");
    var prng: std.Random.DefaultPrng = .init(0xc4e3);
    const random = prng.random();
    for (0..15) |draw| {
        const segments: u32 = @intCast(draw % 6);
        var chain: Chain = try .init(gpa, random, (420 + random.uintLessThan(u32, 1300)) / (segments + 1) + 1, segments, 1 + @as(u32, @intCast(draw % 3)));
        defer chain.deinit(gpa);
        const n: u32 = @intCast(chain.rhs.len);
        const spoiled = draw % 5 == 4;
        if (spoiled) chain.values[random.uintLessThan(usize, chain.values.len)] = std.math.nan(f64);
        var order: Order = try .init(gpa, chain.assembly.pattern);
        defer order.deinit();
        var plan: Plan(host_width) = try .of(gpa, &order, 1);
        defer plan.deinit();
        try testing.expectEqual(plan.counts.operations, plan.counts.longest);
        var alone: Numeric(host_width) = try .init(gpa, &plan);
        defer alone.deinit(gpa);
        const memory = try gpa.alloc(f64, 2 * n + 2 * (2 * n + 1));
        defer gpa.free(memory);
        const x = memory[0..n];
        const again = memory[n..][0..n];
        // Unknown k at 2 k + 1, a mark between any two.
        const long = memory[2 * n ..][0 .. 2 * n + 1];
        const residual = memory[4 * n + 1 ..];
        const places = try gpa.alloc(u32, n);
        defer gpa.free(places);
        for (places, chain.rhs, 0..) |*place, value, k| {
            place.* = @intCast(2 * k + 1);
            residual[place.*] = -value;
        }
        try testing.expectEqual(!spoiled, alone.factor(&plan, chain.values, 1e-13, null));
        @memcpy(x, chain.rhs);
        alone.solve(&plan, x, null);
        for ([_]u32{ 1, 2, 4, 16 }) |units| {
            var shared: Plan(host_width) = try .of(gpa, &order, units);
            defer shared.deinit();
            try testing.expectEqual(plan.counts.operations, shared.counts.operations);
            var many: Numeric(host_width) = try .init(gpa, &shared);
            defer many.deinit(gpa);
            for ([_]u32{ 1, 2, 3, 7 }) |workers| {
                var pool: exec.Pool = try .init(gpa, testing.io, workers);
                defer pool.deinit(gpa);
                for (0..3) |_| {
                    @memset(many.memory, std.math.nan(f64));
                    try testing.expectEqual(!spoiled, many.factor(&shared, chain.values, 1e-13, &pool));
                    if (spoiled) continue;
                    try testing.expectEqual(@as(u64, @bitCast(alone.growth)), @as(u64, @bitCast(many.growth)));
                    var fewer = pool.first(1 + random.uintLessThan(u32, workers));
                    @memcpy(again, chain.rhs);
                    many.solve(&shared, again, &fewer);
                    try testing.expectEqualSlices(u64, @ptrCast(x), @ptrCast(again));
                    @memset(long, 0.5);
                    many.solveStep(&shared, residual, places, long, &fewer);
                    for (places, x) |place, want| try testing.expectEqual(@as(u64, @bitCast(want)), @as(u64, @bitCast(long[place])));
                    for (0..n + 1) |k| try testing.expectEqual(0.5, long[2 * k]);
                }
            }
        }
    }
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
        defer plan.deinit();
        var numeric: Numeric(width) = try .init(gpa, &plan);
        defer numeric.deinit(gpa);
        try testing.expect(numeric.factor(&plan, &.{ 2, 1, 1, 1 }, 1e-13, null));
        try testing.expect(!numeric.factor(&plan, &.{ 1, 1, 1, 1 }, 1e-13, null));
        try testing.expect(!numeric.factor(&plan, &.{ 1e-12, 1, 1, 1e-2 }, 1e-13, null));
        for (0..4) |slot| {
            var values = [_]f64{ 2, 1, 1, 1 };
            values[slot] = std.math.nan(f64);
            try testing.expect(!numeric.factor(&plan, &values, 1e-13, null));
            values[slot] = std.math.inf(f64);
            try testing.expect(!numeric.factor(&plan, &values, 1e-13, null));
        }
    }
}

test "each lane of a batch has the bits of its circuit factored alone, refused lanes and all" {
    // Oracle: `Numeric` on the same plan, one circuit at a time: values, verdicts and growth
    // bit for bit, for batches past a block and past a chunk, at every width, on one
    // worker and on three. Every lane has its own values on one random pattern; one in
    // six has a NaN planted, which must fail there and nowhere else, its
    // right-hand side untouched.
    const gpa = testing.allocator;
    const batch = @import("lane_batch.zig");
    const exec = @import("exec");
    const laneIndex = core.lanes.laneIndex;
    var prng: std.Random.DefaultPrng = .init(0xba7c4);
    const random = prng.random();
    for ([_]u32{ 1, 3, 11, 75 }) |lane_count| for (0..6) |draw| {
        var chain: Chain = try .init(gpa, random, 2 + random.uintLessThan(u32, 30), @intCast(draw), 1);
        defer chain.deinit(gpa);
        const n = chain.rhs.len;
        const slots = chain.values.len;
        var plan: Plan(host_width) = try .init(gpa, chain.assembly.pattern);
        defer plan.deinit();
        const memory = try gpa.alloc(f64, (slots + 2 * n + 1) * lane_count + slots + n);
        defer gpa.free(memory);
        var rest = memory;
        const values = core.take(&rest, slots * lane_count);
        const rhs = core.take(&rest, n * lane_count);
        const x = core.take(&rest, n * lane_count);
        const growth = core.take(&rest, lane_count);
        const own_values = core.take(&rest, slots);
        const own_x = core.take(&rest, n);
        for (0..lane_count) |lane| {
            for (chain.values, 0..) |value, slot| values[laneIndex(slot, lane, lane_count)] = value * (1 + 0.5 * random.float(f64));
            for (chain.rhs, 0..) |value, row| rhs[laneIndex(row, lane, lane_count)] = value + random.float(f64);
            if (lane % 6 == 4) values[laneIndex(random.uintLessThan(usize, slots), lane, lane_count)] = std.math.nan(f64);
        }
        var alone: Numeric(host_width) = try .init(gpa, &plan);
        defer alone.deinit(gpa);
        for ([_]u32{ 1, 3 }) |workers| {
            var pool: exec.Pool = try .init(gpa, testing.io, workers);
            defer pool.deinit(gpa);
            for (std.enums.values(exec.Width)) |width| {
                var many: batch.Numeric(host_width) = try .init(gpa, &plan, lane_count);
                defer many.deinit(gpa);
                @memset(many.memory, std.math.nan(f64));
                many.factor(&plan, values, 1e-13, growth, &pool, width);
                @memcpy(x, rhs);
                many.solve(&plan, x, &pool, width);
                for (0..lane_count) |lane| {
                    for (own_values, 0..) |*value, slot| value.* = values[laneIndex(slot, lane, lane_count)];
                    for (own_x, 0..) |*value, row| value.* = rhs[laneIndex(row, lane, lane_count)];
                    const held = alone.factor(&plan, own_values, 1e-13, null);
                    try testing.expectEqual(held, !many.refused[lane]);
                    try testing.expectEqual(lane % 6 != 4, held);
                    if (held) {
                        alone.solve(&plan, own_x, null);
                        try testing.expectEqual(@as(u64, @bitCast(alone.growth)), @as(u64, @bitCast(growth[lane])));
                    }
                    for (own_x, 0..) |want, row| try testing.expectEqual(@as(u64, @bitCast(want)), @as(u64, @bitCast(x[laneIndex(row, lane, lane_count)])));
                }
            }
        }
    };
}
