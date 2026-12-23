//! The tables the Newton system is pulled by: which staged cells each slot
//! of the matrix and each row of the residual sums, in; the same lists out,
//! laid so that a loop's length never depends on the slot it is at. The
//! destinations of a plane are cut into chunks of about equal work; inside a
//! chunk they are sorted by the lengths of their lists, and eight of about one
//! shape lie side by side, so that eight sums are formed at once by loops that
//! end where the last ones did. (Slots of one to eighteen terms in the
//! matrix's own order end each loop at another place, which the branch
//! predictor misses about once a slot.) A list shorter than its group's
//! longest ends in a cell that holds zero. A sum begins at a positive zero, so
//! it is never a negative one, and adding a zero to it changes no bit; and
//! every list keeps its order. So every sum keeps its bits.
//!
//! Where circuits repeat, the eight cells that a group reads for one term of
//! its lists lie side by side in the staging plane too: eight neighbours of
//! one array of one batch. Such a row is one word, and one load; any other is
//! eight words and their signs. Sorted by their first cell within a shape, the
//! slots of a chain of gates are nearly all such rows, those of a memory
//! array four in five, those of random logic none.
//!
//! An `Order` puts the chunks of a matrix and of a residual in one row, at
//! equal shares of each plane's work, for one run of the team to cut by work.
//! Nothing here depends on the workers. Built once per topology; never written after.
//! Cites: research/campaign/machine/REPORT.md (`cm-groups`); docs/DECISIONS.md GA1.
//!
//! Contents:
//! - `pub const group: u32`: destinations laid side by side.
//! - `pub const work_per_chunk: u64`: when a chunk ends.
//! - `pub const Row = enum(u8)`: how a group's eight values of one plane are named.
//!     - `pub inline fn words(row: Row) usize`
//! - `pub const Run = struct`: neighbours in a chunk of one shape.
//!     - `pub const alone`: marks destinations summed one at a time.
//!     - `pub inline fn rowCount(run: Run) usize`
//! - `pub const Stretch = struct`: entries no list belongs to, copied from slots side by side too.
//! - `pub const Chunk = struct`: runs and stretches one worker pulls.
//! - `pub const Table = struct`: one plane's destinations and lists.
//!     - `pub const empty`: the table of no entry.
//! - `pub const Order = struct`: the chunks of one assembly.
//!     - `pub const Ref = packed struct(u32)`: a chunk of either table.
//!     - `pub fn stretch(order: Order, first: usize, end: usize) Order`
//! - `pub const Lists = struct`: what a plane is built from.
//!     - `pub const none`: no segment.
//! - `pub const Products = struct`: a matrix by rows.
//!     - `pub fn init(gpa: Allocator, subset: Subset) Allocator.Error!Products`
//!     - `pub fn deinit(products: *Products, gpa: Allocator) void`
//! - `pub fn build(memory: Allocator, gpa: Allocator, lists: Lists, cuts: []const u32) Allocator.Error!Table`
//! - `pub fn inOrder(memory: Allocator, matrix: Table, rows: Table) Allocator.Error!Order`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const staging = @import("device").staging;
const PullMap = staging.PullMap;
const Term = staging.Term;
const Subset = core.pattern.Subset;

/// Destinations laid side by side: the lanes of the widest `exec.Width`.
pub const group: u32 = 8;

/// Terms and four for each destination after which a chunk ends: some 1,500
/// slots of an MOS circuit, whose results fill a quarter of a first-level cache.
pub const work_per_chunk: u64 = 16_384;

/// How a group's eight values of one plane are named.
pub const Row = enum(u8) {
    /// Eight neighbours, by the first: one word.
    straight,
    /// Eight words, then one whose bit `m` says that member `m`'s value is negated.
    scattered,

    /// Words the row takes.
    pub inline fn words(row: Row) usize {
        return if (row == .straight) 1 else group + 1;
    }
};

/// Destinations from `first` on, `count` of them, whose lists have the
/// lengths `counts`: products, then the first and the second list's terms.
/// A product is a row of slots and one of columns, a term a row of cells.
/// A run of groups has a `Row` for each, from `rows` on, and `size` words a
/// group; a run without (`rows` is `alone`) sums one destination at a time,
/// `size` words each. A word of one cell is a `staging.Term`.
pub const Run = struct {
    counts: [3]u32,
    first: u32,
    count: u32,
    word: u32,
    size: u32,
    rows: u32,

    /// Marks destinations summed one at a time.
    pub const alone = std.math.maxInt(u32);

    /// Rows of one destination or group.
    pub inline fn rowCount(run: Run) usize {
        return 2 * @as(usize, run.counts[0]) + run.counts[1] + run.counts[2];
    }
};

/// Entries `to ..` of a plane that are the slots `from ..` in the same order, `count` of them.
pub const Stretch = struct { from: u32, to: u32, count: u32 };

/// Runs `runs[0] .. runs[1]` and stretches `bare[0] .. bare[1]` of a table; `work` is about a cycle a unit.
pub const Chunk = struct { runs: [2]u32, bare: [2]u32, work: u32 };

/// One plane's destinations: destination `d` is written at entry `to[d]`
/// over what the step-size plane holds at `from[d]`. No entry is named twice.
pub const Table = struct {
    to: []const u32,
    from: []const u32,
    /// Slots, columns and staged cells, as `Run` and `Row` lay them.
    words: []const u32,
    rows: []const Row,
    runs: []const Run,
    bare: []const Stretch,
    chunks: []const Chunk,
    /// The first chunk past each cut the table was built with.
    chunk_ends: []const u32,

    /// The table of no entry, for an order of a residual alone.
    pub const empty: Table = .{ .to = &.{}, .from = &.{}, .words = &.{}, .rows = &.{}, .runs = &.{}, .bare = &.{}, .chunks = &.{}, .chunk_ends = &.{0} };
};

/// Chunks in the order a team shares them: a worker takes neighbours.
/// `work[k]` is what lies before `refs[k]`, its last item the whole.
pub const Order = struct {
    refs: []const Ref,
    work: []const u64,

    /// Chunk `chunk` of the matrix's table, or of the residual's.
    pub const Ref = packed struct(u32) { chunk: u31, rows: bool };

    /// Chunks `first .. end` of the order as one of their own.
    pub fn stretch(order: Order, first: usize, end: usize) Order {
        return .{ .refs = order.refs[first..end], .work = order.work[first .. end + 1] };
    }
};

/// What a plane is built from. Entry `e` stands over slot `from[e]`; the
/// segments of its lists in `first` and `second` are `segment_of[from[e]]`,
/// `none` where it has neither. With `products` it has row `from[e]`'s too.
pub const Lists = struct {
    from: []const u32,
    segment_of: []const u32,
    first: PullMap,
    second: PullMap,
    products: ?Products = null,
    /// A cell of the staging plane that holds zero.
    zero: u32,

    /// No segment.
    pub const none = std.math.maxInt(u32);

    /// The terms of slot `slot` in either list.
    fn termsOf(lists: Lists, slot: u32) [2][]const Term {
        const segment = lists.segment_of[slot];
        if (segment == none) return .{ &.{}, &.{} };
        var terms: [2][]const Term = undefined;
        for (&terms, [2]PullMap{ lists.first, lists.second }) |*part, map| part.* = map.terms[map.segment_starts[segment]..map.segment_starts[segment + 1]];
        return terms;
    }

    fn countsOf(lists: Lists, slot: u32) [3]u32 {
        const segment = lists.segment_of[slot];
        return .{
            if (lists.products) |products| products.starts[slot + 1] - products.starts[slot] else 0,
            if (segment == none) 0 else lists.first.segment_starts[segment + 1] - lists.first.segment_starts[segment],
            if (segment == none) 0 else lists.second.segment_starts[segment + 1] - lists.second.segment_starts[segment],
        };
    }
};

/// Some slots of a pattern by rows, a row's columns ascending: its product
/// with a vector then adds what a walk by columns adds, in the same order.
pub const Products = struct {
    starts: []const u32,
    slots: []const u32,
    columns: []const u32,

    /// The slots of `subset`, named as in the outer pattern. Caller owns
    /// the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, subset: Subset) Allocator.Error!Products {
        const pattern = subset.pattern;
        const n = pattern.unknownCount();
        const starts = try gpa.alloc(u32, @as(usize, n) + 2);
        errdefer gpa.free(starts);
        const words = try gpa.alloc(u32, 2 * @as(usize, pattern.slotCount()));
        const slots = words[0..pattern.slotCount()];
        const columns = words[pattern.slotCount()..];
        // `starts[row + 1]` runs over the row while it is filled.
        @memset(starts, 0);
        for (pattern.row_of) |row| starts[row.index() + 2] += 1;
        for (starts[1..], starts[0 .. starts.len - 1]) |*end, start| end.* += start;
        for (0..n) |column| {
            for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |inner| {
                const at = &starts[pattern.row_of[inner].index() + 1];
                slots[at.*] = subset.outer_slots[inner];
                columns[at.*] = @intCast(column);
                at.* += 1;
            }
        }
        assert(starts[n] == slots.len);
        return .{ .starts = starts, .slots = slots, .columns = columns };
    }

    /// Frees it with the `gpa` of `init`.
    pub fn deinit(products: *Products, gpa: Allocator) void {
        gpa.free(products.slots.ptr[0 .. 2 * products.slots.len]);
        gpa.free(products.starts);
        products.* = undefined;
    }
};

/// Terms in one list from which a destination is a long one: summed alone,
/// at the latency of its additions.
const long_from = 256;

/// Entries with lists that a chunk may hold: a place takes 12 bits of a sort key.
const places_max = 1 << 12;

/// A table while it is built, in scratch memory: its lists grow.
const Maker = struct {
    gpa: Allocator,
    lists: Lists,
    to: std.ArrayList(u32) = .empty,
    from: std.ArrayList(u32) = .empty,
    words: std.ArrayList(u32) = .empty,
    rows: std.ArrayList(Row) = .empty,
    runs: std.ArrayList(Run) = .empty,
    bare: std.ArrayList(Stretch) = .empty,
    chunks: std.ArrayList(Chunk) = .empty,

    fn deinit(maker: *Maker) void {
        inline for (.{ &maker.to, &maker.from, &maker.words, &maker.rows, &maker.runs, &maker.bare, &maker.chunks }) |list| list.deinit(maker.gpa);
    }

    /// Adds an entry without a list to the chunk's last stretch, or begins one.
    fn addBare(maker: *Maker, entry: u32, slot: u32, first_bare: usize) Allocator.Error!void {
        if (maker.bare.items.len > first_bare) {
            const last = &maker.bare.items[maker.bare.items.len - 1];
            if (last.to + last.count == entry and last.from + last.count == slot) {
                last.count += 1;
                return;
            }
        }
        try maker.bare.append(maker.gpa, .{ .from = slot, .to = entry, .count = 1 });
    }

    /// Adds the destinations `entries`, in the order of `keys`, as runs of
    /// groups, those that make no group alone; returns their work.
    fn addDestinations(maker: *Maker, keys: []u64, entries: []const u32) Allocator.Error!u64 {
        std.sort.pdq(u64, keys, {}, std.sort.asc(u64));
        const first_run = maker.runs.items.len;
        var work: u64 = 0;
        var next: usize = 0;
        while (next < keys.len) {
            var members: [group]u32 = undefined;
            const taken = @min(group, keys.len - next);
            for (members[0..taken], keys[next..][0..taken]) |*entry, key| entry.* = entries[key % places_max];
            if (maker.shapeOf(members[0..taken])) |shape| {
                work += try maker.addGroup(members, shape, first_run);
                next += group;
            } else {
                work += try maker.addAlone(members[0], first_run);
                next += 1;
            }
        }
        return work;
    }

    /// The lengths that hold the lists of all of `entries`, or null where
    /// they make no group: fewer than eight, a long one, or unlike products.
    fn shapeOf(maker: *const Maker, entries: []const u32) ?[3]u32 {
        if (entries.len < group) return null;
        var shape = maker.lists.countsOf(maker.lists.from[entries[0]]);
        for (entries) |entry| {
            const counts = maker.lists.countsOf(maker.lists.from[entry]);
            if (isLong(counts) or counts[0] != shape[0]) return null;
            shape = .{ shape[0], @max(shape[1], counts[1]), @max(shape[2], counts[2]) };
        }
        return shape;
    }

    fn addGroup(maker: *Maker, entries: [group]u32, shape: [3]u32, first_run: usize) Allocator.Error!u64 {
        const lists = maker.lists;
        const word = maker.words.items.len;
        const first_row = maker.rows.items.len;
        var slots: [group]u32 = undefined;
        for (&slots, entries) |*slot, entry| slot.* = lists.from[entry];
        var row: [group]Term = undefined;
        if (lists.products) |products| for (0..shape[0]) |k| for ([2][]const u32{ products.slots, products.columns }) |names| {
            for (&row, slots) |*name, slot| name.* = .{ .cell = @intCast(names[products.starts[slot] + k]) };
            try maker.addRow(row);
        };
        for (shape[1..], 0..) |length, list| for (0..length) |k| {
            for (&row, slots) |*name, slot| {
                const terms = lists.termsOf(slot)[list];
                name.* = if (k < terms.len) terms[k] else .{ .cell = @intCast(lists.zero) };
            }
            try maker.addRow(row);
        };
        try maker.to.appendSlice(maker.gpa, &entries);
        try maker.from.appendSlice(maker.gpa, &slots);
        const size: u32 = @intCast(maker.words.items.len - word);
        const rows = maker.rows.items[first_row..];
        // A run goes on while the rows are named alike.
        if (maker.runs.items.len > first_run) {
            const last = &maker.runs.items[maker.runs.items.len - 1];
            if (last.rows != Run.alone and std.meta.eql(last.counts, shape) and std.mem.eql(Row, maker.rows.items[last.rows..][0..rows.len], rows)) {
                maker.rows.shrinkRetainingCapacity(first_row);
                last.count += group;
                return groupWork(size, rows.len);
            }
        }
        try maker.runs.append(maker.gpa, .{ .counts = shape, .first = @intCast(maker.to.items.len - group), .count = group, .word = @intCast(word), .size = size, .rows = @intCast(first_row) });
        return groupWork(size, rows.len);
    }

    /// Adds a row of a group: straight where its cells are neighbours of one sign.
    fn addRow(maker: *Maker, row: [group]Term) Allocator.Error!void {
        var straight = true;
        var signs: u32 = 0;
        for (row, 0..) |term, member| {
            straight = straight and term.negate == row[0].negate and term.cell == @as(u64, row[0].cell) + member;
            signs |= @as(u32, @intFromBool(term.negate)) << @intCast(member);
        }
        try maker.rows.append(maker.gpa, if (straight) .straight else .scattered);
        if (straight) return maker.words.append(maker.gpa, @bitCast(row[0]));
        for (row) |term| try maker.words.append(maker.gpa, term.cell);
        try maker.words.append(maker.gpa, signs);
    }

    fn addAlone(maker: *Maker, entry: u32, first_run: usize) Allocator.Error!u64 {
        const slot = maker.lists.from[entry];
        const counts = maker.lists.countsOf(slot);
        const word = maker.words.items.len;
        if (maker.lists.products) |products| for (products.starts[slot]..products.starts[slot + 1]) |k| {
            try maker.words.appendSlice(maker.gpa, &.{ products.slots[k], products.columns[k] });
        };
        for (maker.lists.termsOf(slot)) |terms| try maker.words.appendSlice(maker.gpa, @ptrCast(terms));
        try maker.to.append(maker.gpa, entry);
        try maker.from.append(maker.gpa, slot);
        const work = if (isLong(counts)) 4 * @as(u64, @max(counts[1], counts[2])) else 8 + 2 * (maker.words.items.len - word);
        if (maker.runs.items.len > first_run) {
            const last = &maker.runs.items[maker.runs.items.len - 1];
            if (last.rows == Run.alone and std.meta.eql(last.counts, counts)) {
                last.count += 1;
                return work;
            }
        }
        try maker.runs.append(maker.gpa, .{ .counts = counts, .first = @intCast(maker.to.items.len - 1), .count = 1, .word = @intCast(word), .size = @intCast(maker.words.items.len - word), .rows = Run.alone });
        return work;
    }
};

/// The table of the plane `lists` describes, in `memory`, scratch in `gpa`.
/// No chunk holds entries of both sides of a cut; `cuts` ascend and end
/// with the entry count. Asserts that the lists' sizes agree.
pub fn build(memory: Allocator, gpa: Allocator, lists: Lists, cuts: []const u32) Allocator.Error!Table {
    assert(cuts.len >= 1 and cuts[cuts.len - 1] == lists.from.len);
    assert(lists.first.slotCount() == lists.second.slotCount());
    const chunk_ends = try memory.alloc(u32, cuts.len);
    var maker: Maker = .{ .gpa = gpa, .lists = lists };
    defer maker.deinit();
    const scratch = try gpa.alloc(u32, places_max);
    defer gpa.free(scratch);
    const keys = try gpa.alloc(u64, places_max);
    defer gpa.free(keys);
    var entry: u32 = 0;
    for (cuts, chunk_ends) |cut, *chunk_end| {
        assert(entry <= cut);
        while (entry < cut) {
            const first_run = maker.runs.items.len;
            const first_bare = maker.bare.items.len;
            var expected: u64 = 0;
            var copied: u64 = 0;
            var places: u32 = 0;
            while (entry < cut and expected + copied / group < work_per_chunk and places < places_max) : (entry += 1) {
                const slot = lists.from[entry];
                if (lists.segment_of[slot] == Lists.none and lists.products == null) {
                    try maker.addBare(entry, slot, first_bare);
                    copied += 1;
                    continue;
                }
                const counts = lists.countsOf(slot);
                scratch[places] = entry;
                keys[places] = keyOf(lists, slot, counts, places);
                places += 1;
                expected += 4 + 2 * @as(u64, counts[0]) + counts[1] + counts[2];
            }
            const work = try maker.addDestinations(keys[0..places], scratch[0..places]);
            try maker.chunks.append(gpa, .{
                .runs = .{ @intCast(first_run), @intCast(maker.runs.items.len) },
                .bare = .{ @intCast(first_bare), @intCast(maker.bare.items.len) },
                .work = @intCast(work + copied / group + 1),
            });
        }
        chunk_end.* = @intCast(maker.chunks.items.len);
    }
    return .{
        .to = try memory.dupe(u32, maker.to.items),
        .from = try memory.dupe(u32, maker.from.items),
        .words = try memory.dupe(u32, maker.words.items),
        .rows = try memory.dupe(Row, maker.rows.items),
        .runs = try memory.dupe(Run, maker.runs.items),
        .bare = try memory.dupe(Stretch, maker.bare.items),
        .chunks = try memory.dupe(Chunk, maker.chunks.items),
        .chunk_ends = chunk_ends,
    };
}

/// The order of an assembly: the chunks of `matrix` up to its first cut and
/// all of `rows`, each table's in its own order, the next always of the one
/// with the smaller share of its work behind it, so that what a worker takes of the
/// one lies near what it takes of the other; then the matrix's chunks past
/// the cut, for `Order.stretch`. In `memory`.
pub fn inOrder(memory: Allocator, matrix: Table, rows: Table) Allocator.Error!Order {
    const always = matrix.chunk_ends[0];
    const parts = [2][]const Chunk{ matrix.chunks[0..always], rows.chunks };
    const count = matrix.chunks.len + rows.chunks.len;
    const refs = try memory.alloc(Order.Ref, count);
    const work = try memory.alloc(u64, count + 1);
    var whole: [2]u64 = .{ 0, 0 };
    for (parts, &whole) |chunks, *sum| for (chunks) |chunk| {
        sum.* += chunk.work;
    };
    var next: [2]u32 = .{ 0, 0 };
    var behind: [2]u64 = .{ 0, 0 };
    work[0] = 0;
    for (refs, work[0..count], work[1..]) |*ref, before, *after| {
        const past = next[0] + next[1] >= always + rows.chunks.len;
        // Shares compared without a division: behind[1] / whole[1] against behind[0] / whole[0].
        const second = !past and (next[0] == always or
            (next[1] < rows.chunks.len and @as(u128, behind[1]) * whole[0] < @as(u128, behind[0]) * whole[1]));
        const which = @intFromBool(second);
        const chunk = if (second) rows.chunks[next[1]] else matrix.chunks[next[0]];
        ref.* = .{ .chunk = @intCast(next[which]), .rows = second };
        after.* = before + chunk.work;
        behind[which] += chunk.work;
        next[which] += 1;
    }
    assert(next[0] == matrix.chunks.len);
    assert(next[1] == rows.chunks.len);
    return .{ .refs = refs, .work = work };
}

comptime {
    assert(@sizeOf(Run) == 32);
    assert(@sizeOf(Chunk) == 20);
    assert(@sizeOf(Row) == 1);
    assert(@sizeOf(Order.Ref) == 4);
    assert(@sizeOf(Term) == @sizeOf(u32));
}

// ---- private ----

/// Whether a destination is a long one.
fn isLong(counts: [3]u32) bool {
    return @max(counts[1], counts[2]) >= long_from;
}

/// The work of a group of `size` words in `rows` rows: its eight
/// destinations' loads and stores, and what its rows load.
fn groupWork(size: usize, rows: usize) u64 {
    return 24 + rows + size;
}

/// The sort key of the destination at `place` of its chunk, over `slot`: the
/// long ones last, then by lengths, by the first cell read, and by place.
fn keyOf(lists: Lists, slot: u32, counts: [3]u32, place: u32) u64 {
    assert(place < places_max);
    var key: u64 = @intFromBool(isLong(counts));
    for (counts) |count| key = key << 8 | @min(count, 255);
    const terms = lists.termsOf(slot);
    const cell: u64 = if (terms[0].len > 0) terms[0][0].cell else if (terms[1].len > 0) terms[1][0].cell else 0;
    // Its low bits: the order is for neighbours and binds nothing.
    return (key << 27 | cell % (1 << 27)) << 12 | place;
}
