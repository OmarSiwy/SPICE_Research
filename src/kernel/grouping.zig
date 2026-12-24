//! The tables the Newton system is pulled by: which staged cells each slot
//! of the matrix and each row of the residual sums, in; the same lists out,
//! laid so that a loop's length never depends on the slot it is at. The
//! destinations of a plane are cut into chunks of about equal work; inside a
//! chunk they are sorted by the lengths of their lists, and eight of about one
//! shape lie side by side, so that eight sums are formed at once by loops that
//! end where the last ones did. (Slots of one to eighteen terms in the
//! matrix's own order end each loop at another place, which the branch
//! predictor misses about once a slot.) A list shorter than its group's
//! longest ends in a cell that holds zero. A sum begins at a positive zero, and
//! in round-to-nearest is then never a negative one (x + (-x) and +0 + -0 are
//! both +0), so adding that zero to it changes no bit; and every list keeps its order. So every sum keeps its bits.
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
//!     - `pub const mixed`: marks destinations of any shape, summed one at a time.
//!     - `pub const listed`: marks destinations summed from the pull maps themselves.
//!     - `pub inline fn rowCount(run: Run) usize`
//! - `pub const Stretch = struct`: entries no list belongs to, copied from slots side by side too.
//! - `pub const Chunk = struct`: runs and stretches one worker pulls.
//! - `pub const Table = struct`: one plane's destinations and lists.
//!     - `pub const empty`: the table of no entry.
//! - `pub const Order = struct`: the chunks of one assembly.
//!     - `pub const Ref = packed struct(u32)`: a chunk of either table.
//!     - `pub fn stretch(order: Order, first: usize, end: usize) Order`
//! - `pub const Laying = enum`: whether a table's destinations are grouped.
//! - `pub const Lists = struct`: what a plane is built from.
//!     - `pub const none`: no segment.
//! - `pub const Products = struct`: a matrix by rows.
//!     - `pub fn init(gpa: Allocator, subset: Subset) Allocator.Error!Products`
//!     - `pub fn deinit(products: *Products, gpa: Allocator) void`
//! - `pub fn build(memory: Allocator, gpa: Allocator, lists: Lists, laying: Laying, cuts: []const u32) Allocator.Error!Table`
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
/// group. A run whose `rows` is `mixed` holds destinations of any shape, one
/// after another, each its own three lengths and then its words, a term a
/// `staging.Term`; `counts` and `size` say nothing there. Nor in a run whose
/// `rows` is `listed`: its words are the segments of the pull maps the table
/// was built from, one a destination, and the lists are walked there.
pub const Run = struct {
    counts: [3]u32,
    first: u32,
    count: u32,
    word: u32,
    size: u32,
    rows: u32,

    /// Marks destinations of any shape, summed one at a time.
    pub const mixed = std.math.maxInt(u32);
    /// Marks destinations summed one at a time from the pull maps themselves.
    pub const listed = mixed - 1;

    /// Rows of a group.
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
    /// The pull maps it was built from, which outlive it: what `Run.listed` reads.
    first: PullMap,
    second: PullMap,

    /// The table of no entry, for an order of a residual alone.
    pub const empty: Table = .{ .to = &.{}, .from = &.{}, .words = &.{}, .rows = &.{}, .runs = &.{}, .bare = &.{}, .chunks = &.{}, .chunk_ends = &.{0}, .first = none, .second = none };

    const none: PullMap = .{ .segment_starts = &.{0}, .terms = &.{} };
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

/// Whether a table's destinations are grouped, or only listed: summed one at
/// a time from the pull maps, which costs next to nothing to build and two to three times as much to pull.
pub const Laying = enum { grouped, listed };

/// What a plane is built from. Entry `e` stands over slot `from[e]`; the
/// segments of its lists in `first` and `second` are `segment_of[from[e]]`,
/// `none` where it has neither. With `products` it has row `from[e]`'s too, and
/// a row without a segment is nobody's: the table leaves it as it is.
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

    /// The products of row `row`.
    fn productCount(lists: Lists, row: u32) u32 {
        const products = lists.products orelse return 0;
        return products.starts[row + 1] - products.starts[row];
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

/// A table while it is built. The lists that a word a term fills grow
/// where they stay, from a guess at their length: what they were copied
/// into cost as much as the sorting. The short ones grow in scratch.
const Maker = struct {
    memory: Allocator,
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
        inline for (.{ &maker.rows, &maker.runs, &maker.bare, &maker.chunks }) |list| list.deinit(maker.gpa);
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
    /// groups, those that make no group in a mixed run; returns their work.
    fn addDestinations(maker: *Maker, keys: []u64, entries: []const u32) Allocator.Error!u64 {
        std.sort.pdq(u64, keys, {}, std.sort.asc(u64));
        const first_run = maker.runs.items.len;
        var work: u64 = 0;
        var next: usize = 0;
        while (next < keys.len) {
            var members: [group]u32 = undefined;
            const taken = @min(group, keys.len - next);
            for (members[0..taken], keys[next..][0..taken]) |*entry, key| entry.* = entries[key % places_max];
            const grouped = taken == group and try maker.addGroup(members, first_run, &work);
            if (!grouped) work += try maker.addAlone(members[0], first_run);
            next += if (grouped) group else 1;
        }
        return work;
    }

    /// Adds `entries` as one group and its work to `work`, or, where one is
    /// long or their products are unlike, does nothing and says so.
    fn addGroup(maker: *Maker, entries: [group]u32, first_run: usize, work: *u64) Allocator.Error!bool {
        const lists = maker.lists;
        var slots: [group]u32 = undefined;
        var terms: [group][2][]const Term = undefined;
        for (&slots, &terms, entries) |*slot, *own, entry| {
            slot.* = lists.from[entry];
            own.* = lists.termsOf(slot.*);
        }
        const products = lists.productCount(slots[0]);
        var shape: [3]u32 = .{ products, 0, 0 };
        for (slots, terms) |slot, own| {
            if (lists.productCount(slot) != products or @max(own[0].len, own[1].len) >= long_from) return false;
            shape = .{ products, @max(shape[1], @as(u32, @intCast(own[0].len))), @max(shape[2], @as(u32, @intCast(own[1].len))) };
        }
        const word = maker.words.items.len;
        const first_row = maker.rows.items.len;
        const row_count = 2 * @as(usize, shape[0]) + shape[1] + shape[2];
        try maker.words.ensureUnusedCapacity(maker.memory, row_count * Row.words(.scattered));
        try maker.rows.ensureUnusedCapacity(maker.gpa, row_count);
        var row: [group]Term = undefined;
        for (0..products) |k| for ([2][]const u32{ lists.products.?.slots, lists.products.?.columns }) |names| {
            for (&row, slots) |*name, slot| name.* = .{ .cell = @intCast(names[lists.products.?.starts[slot] + k]) };
            maker.addRow(row);
        };
        for (0..2) |list| for (0..shape[1 + list]) |k| {
            for (&row, terms) |*name, own| name.* = if (k < own[list].len) own[list][k] else .{ .cell = @intCast(lists.zero) };
            maker.addRow(row);
        };
        try maker.to.appendSlice(maker.memory, &entries);
        try maker.from.appendSlice(maker.memory, &slots);
        const size: u32 = @intCast(maker.words.items.len - word);
        // Its eight destinations' loads and stores, and what its rows load.
        work.* += 24 + row_count + size;
        const rows = maker.rows.items[first_row..];
        // A run goes on while the rows are named alike.
        if (maker.runs.items.len > first_run) {
            const last = &maker.runs.items[maker.runs.items.len - 1];
            if (last.rows < Run.listed and std.meta.eql(last.counts, shape) and std.mem.eql(Row, maker.rows.items[last.rows..][0..rows.len], rows)) {
                maker.rows.shrinkRetainingCapacity(first_row);
                last.count += group;
                return true;
            }
        }
        try maker.runs.append(maker.gpa, .{ .counts = shape, .first = @intCast(maker.to.items.len - group), .count = group, .word = @intCast(word), .size = size, .rows = @intCast(first_row) });
        return true;
    }

    /// Adds a row of a group: straight where its cells are neighbours of one sign.
    fn addRow(maker: *Maker, row: [group]Term) void {
        var straight = true;
        var signs: u32 = 0;
        for (row, 0..) |term, member| {
            straight = straight and term.negate == row[0].negate and term.cell == @as(u64, row[0].cell) + member;
            signs |= @as(u32, @intFromBool(term.negate)) << @intCast(member);
        }
        maker.rows.appendAssumeCapacity(if (straight) .straight else .scattered);
        if (straight) return maker.words.appendAssumeCapacity(@bitCast(row[0]));
        for (maker.words.addManyAsArrayAssumeCapacity(group), row) |*word, term| word.* = term.cell;
        maker.words.appendAssumeCapacity(signs);
    }

    /// Adds `entry` to the chunk's last run, if that is one of its kind, or to
    /// a new one; returns its work. Its lists are copied beside the groups',
    /// but not where they are long: those are read where they are.
    fn addAlone(maker: *Maker, entry: u32, first_run: usize) Allocator.Error!u64 {
        const lists = maker.lists;
        const slot = lists.from[entry];
        const terms = lists.termsOf(slot);
        const products = lists.productCount(slot);
        const longest = @max(terms[0].len, terms[1].len);
        if (lists.products == null and longest >= long_from) return maker.addListed(entry, first_run);
        const size = 3 + 2 * @as(usize, products) + terms[0].len + terms[1].len;
        try maker.enter(entry, Run.mixed, first_run);
        const words = try maker.words.addManyAsSlice(maker.memory, size);
        words[0..3].* = .{ products, @intCast(terms[0].len), @intCast(terms[1].len) };
        if (products > 0) for (0..products, lists.products.?.starts[slot]..) |k, at| {
            words[3 + 2 * k ..][0..2].* = .{ lists.products.?.slots[at], lists.products.?.columns[at] };
        };
        const first = 3 + 2 * @as(usize, products);
        @memcpy(words[first..][0..terms[0].len], @as([]const u32, @ptrCast(terms[0])));
        @memcpy(words[first + terms[0].len ..], @as([]const u32, @ptrCast(terms[1])));
        return if (longest >= long_from) 4 * longest else 8 + 2 * (size - 3);
    }

    /// Adds `entry` by the segment of its lists; returns its work. Asserts that it has some and no products.
    fn addListed(maker: *Maker, entry: u32, first_run: usize) Allocator.Error!u64 {
        const slot = maker.lists.from[entry];
        const terms = maker.lists.termsOf(slot);
        assert(maker.lists.products == null);
        assert(maker.lists.segment_of[slot] != Lists.none);
        try maker.enter(entry, Run.listed, first_run);
        try maker.words.append(maker.memory, maker.lists.segment_of[slot]);
        return 8 + 4 * @max(terms[0].len, terms[1].len);
    }

    /// Names `entry` in the chunk's last run, if that is one of `kind`, or in a new one.
    fn enter(maker: *Maker, entry: u32, kind: u32, first_run: usize) Allocator.Error!void {
        const goes_on = maker.runs.items.len > first_run and maker.runs.items[maker.runs.items.len - 1].rows == kind;
        if (!goes_on) try maker.runs.append(maker.gpa, .{ .counts = @splat(0), .first = @intCast(maker.to.items.len), .count = 0, .word = @intCast(maker.words.items.len), .size = 0, .rows = kind });
        maker.runs.items[maker.runs.items.len - 1].count += 1;
        try maker.to.append(maker.memory, entry);
        try maker.from.append(maker.memory, maker.lists.from[entry]);
    }
};

/// The table of the plane `lists` describes, in `memory`, scratch
/// in `gpa`. No chunk holds entries of both sides of a cut; `cuts` ascend and end
/// with the entry count. What lies past the first cut is read seldom (a held
/// column, while its source moves), so it is not grouped: its destinations
/// are listed whatever `laying` says of the others. Asserts that the lists' sizes agree.
pub fn build(memory: Allocator, gpa: Allocator, lists: Lists, laying: Laying, cuts: []const u32) Allocator.Error!Table {
    assert(cuts.len >= 1 and cuts[cuts.len - 1] == lists.from.len);
    assert(lists.first.slotCount() == lists.second.slotCount());
    const chunk_ends = try memory.alloc(u32, cuts.len);
    var maker: Maker = .{ .memory = memory, .gpa = gpa, .lists = lists };
    defer maker.deinit();
    const product_words = if (lists.products) |by_row| 2 * by_row.slots.len else 0;
    // Every entry may have a list; a scattered row takes nine words for eight, and some are padded.
    try maker.to.ensureTotalCapacityPrecise(memory, lists.from.len);
    try maker.from.ensureTotalCapacityPrecise(memory, lists.from.len);
    if (laying == .grouped) try maker.words.ensureTotalCapacityPrecise(memory, (product_words + lists.first.terms.len + lists.second.terms.len) / 4 * 5);
    const scratch = try gpa.alloc(u32, places_max);
    defer gpa.free(scratch);
    const keys = try gpa.alloc(u64, places_max);
    defer gpa.free(keys);
    var entry: u32 = 0;
    for (cuts, chunk_ends, 0..) |cut, *chunk_end, stretch| {
        assert(entry <= cut);
        while (entry < cut) {
            const first_run = maker.runs.items.len;
            const first_bare = maker.bare.items.len;
            var expected: u64 = 0;
            var copied: u64 = 0;
            var places: u32 = 0;
            var work: u64 = 0;
            while (entry < cut and expected + copied / group < work_per_chunk and places < places_max) : (entry += 1) {
                const slot = lists.from[entry];
                if (lists.segment_of[slot] == Lists.none) {
                    if (lists.products != null) continue;
                    try maker.addBare(entry, slot, first_bare);
                    copied += 1;
                    continue;
                }
                const terms = lists.termsOf(slot);
                const products = lists.productCount(slot);
                expected += 4 + 2 * @as(u64, products) + terms[0].len + terms[1].len;
                if (stretch > 0 or laying == .listed) {
                    work += if (lists.products == null) try maker.addListed(entry, first_run) else try maker.addAlone(entry, first_run);
                    continue;
                }
                scratch[places] = entry;
                keys[places] = keyOf(products, terms, places);
                places += 1;
            }
            work += try maker.addDestinations(keys[0..places], scratch[0..places]);
            try maker.chunks.append(gpa, .{
                .runs = .{ @intCast(first_run), @intCast(maker.runs.items.len) },
                .bare = .{ @intCast(first_bare), @intCast(maker.bare.items.len) },
                .work = @intCast(work + copied / group + 1),
            });
        }
        chunk_end.* = @intCast(maker.chunks.items.len);
    }
    return .{
        .to = maker.to.items,
        .from = maker.from.items,
        .words = maker.words.items,
        .rows = try memory.dupe(Row, maker.rows.items),
        .runs = try memory.dupe(Run, maker.runs.items),
        .bare = try memory.dupe(Stretch, maker.bare.items),
        .chunks = try memory.dupe(Chunk, maker.chunks.items),
        .chunk_ends = chunk_ends,
        .first = lists.first,
        .second = lists.second,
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

/// The sort key of the destination at `place` of its chunk: the long ones
/// last, then by lengths, by the first cell read, and by place.
fn keyOf(products: u32, terms: [2][]const Term, place: u32) u64 {
    assert(place < places_max);
    var key: u64 = @intFromBool(@max(terms[0].len, terms[1].len) >= long_from);
    for ([3]usize{ products, terms[0].len, terms[1].len }) |count| key = key << 8 | @min(count, 255);
    const cell: u64 = if (terms[0].len > 0) terms[0][0].cell else if (terms[1].len > 0) terms[1][0].cell else 0;
    // Its low bits: the order is for neighbours and binds nothing.
    return (key << 27 | cell % (1 << 27)) << 12 | place;
}
