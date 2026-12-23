//! What a Newton assembly is pulled by: the pull maps of a circuit's `G`,
//! `C`, `f` and `q` in; the iteration plane's terms at the slots of the Newton
//! matrix, and the grouped tables of the matrix and of the residual, out.
//! Built once per topology.
//! Cites: build brief 4.2 ("Two value planes"); docs/DECISIONS.md A1, GA1.
//!
//! Contents:
//! - `pub const Jacobian = struct`: the iteration plane's terms over the slots they touch.
//! - `pub const Tables = struct`: the matrix's table, the residual's and the order of both.
//!     - `pub fn init(memory: Allocator, matrix: Table, rows: Table) Allocator.Error!Tables`
//!     - `pub fn main(tables: *const Tables) grouping.Order`
//!     - `pub fn columnOf(tables: *const Tables, k: usize) grouping.Order`
//!     - `pub fn scattered(tables: *const Tables) bool`
//! - `pub const Product = struct`: a product with a vector alone, by rows.
//! - `pub fn jacobianOf(memory: Allocator, gpa: Allocator, g_pull: PullMap, c_pull: PullMap, capacitance_slots: []const u32) Allocator.Error!Jacobian`
//! - `pub fn blockedOf(memory: Allocator, gpa: Allocator, layout: assembly.Layout, slot_count: u32, g_slots: []const u32, c_slots: []const u32, outer_slots: []const u32, g_list: Contributions, c_list: Contributions) Allocator.Error!Jacobian`
//! - `pub fn blockedRowsOf(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, f_list: Contributions, q_list: Contributions) Allocator.Error![2]PullMap`
//! - `pub fn matrixTable(memory: Allocator, gpa: Allocator, pull: Jacobian, slot_count: u32, from: []const u32, cuts: []const u32, zero: u32, laying: Laying) Allocator.Error!Table`
//! - `pub fn wholeTable(memory: Allocator, gpa: Allocator, pull: Jacobian, slot_count: u32, zero: u32, laying: Laying) Allocator.Error!Table`
//! - `pub fn rowsTable(memory: Allocator, gpa: Allocator, stepped: Subset, currents: PullMap, charges: PullMap, zero: u32, laying: Laying) Allocator.Error!Table`
//! - `pub fn productOf(memory: Allocator, gpa: Allocator, stepped: Subset, laying: Laying) Allocator.Error!Product`
//! - `pub fn chargesOf(memory: Allocator, gpa: Allocator, stepped: Subset, charges: PullMap, zero: u32) Allocator.Error!Product`
//! - `pub fn segmentOf(map: PullMap, slot: usize) []const Term`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const grouping = @import("kernel").grouping;
const Subset = core.pattern.Subset;
const Term = device.staging.Term;
const PullMap = device.staging.PullMap;
const Table = grouping.Table;
const Circuit = core.circuit.Circuit;
const Laying = grouping.Laying;
const assembly = @import("assembly");
const Contributions = @import("contributions.zig").Contributions;
const none = @import("contributions.zig").none;

/// The iteration plane's terms in the Newton matrix, over the slots they
/// touch: slot `slots[k]` sums segment `k` of `conductance` and, in a
/// transient, segment `k` of `capacitance`, the terms of the `C` slot lying
/// at it. Ascending.
pub const Jacobian = struct {
    slots: []const u32,
    conductance: PullMap,
    capacitance: PullMap,
};

/// What an assembly is pulled by: the matrix's table, the residual's, and the
/// chunks of both in the order they are taken, those past the matrix's first cut last.
pub const Tables = struct {
    matrix: Table,
    rows: Table,
    order: grouping.Order,

    /// Both tables in one order, which lives in `memory`.
    pub fn init(memory: Allocator, matrix: Table, rows: Table) Allocator.Error!Tables {
        return .{ .matrix = matrix, .rows = rows, .order = try grouping.inOrder(memory, matrix, rows) };
    }

    /// The order of the chunks every assembly pulls: the rows', and the matrix's but for the columns of sources.
    pub fn main(tables: *const Tables) grouping.Order {
        return tables.order.stretch(0, tables.matrix.chunk_ends[0] + tables.rows.chunks.len);
    }

    /// The order of the chunks of source `k`'s column alone.
    pub fn columnOf(tables: *const Tables, k: usize) grouping.Order {
        const ends = tables.matrix.chunk_ends;
        const past = tables.rows.chunks.len;
        return tables.order.stretch(past + ends[k], past + ends[k + 1]);
    }

    /// Whether most of the cells the matrix's groups read lie apart, each a word of its own. A
    /// circuit that repeats itself has neighbours there, eight to a word.
    pub fn scattered(tables: *const Tables) bool {
        return 2 * tables.matrix.words.len > tables.matrix.first.terms.len + tables.matrix.second.terms.len;
    }
};

/// A product with a vector alone, by rows.
pub const Product = struct { table: Table, order: grouping.Order };

/// Terms and the slots they are summed into.
const Entries = std.ArrayList(struct { slot: u32, term: Term });

/// The iteration plane of the Newton matrix over the slots of `G`'s pattern
/// it touches: each slot that `g_pull` (over `G`'s slots) or `c_pull`
/// (over `C`'s, lying at `capacitance_slots`) gives a term,
/// ascending, with both segments of terms in their pulls' order. In `memory`, scratch in `gpa`.
pub fn jacobianOf(memory: Allocator, gpa: Allocator, g_pull: PullMap, c_pull: PullMap, capacitance_slots: []const u32) Allocator.Error!Jacobian {
    const slot_count = g_pull.slotCount();
    assert(c_pull.slotCount() == capacitance_slots.len);
    // The slot of `C`'s pattern lying at each slot of `G`'s, `none` where none does.
    const capacitance_at = try gpa.alloc(u32, slot_count);
    defer gpa.free(capacitance_at);
    @memset(capacitance_at, none);
    for (capacitance_slots, 0..) |slot, inner| capacitance_at[slot] = @intCast(inner);
    var touched: u32 = 0;
    for (0..slot_count) |slot| touched += @intFromBool(segmentOf(g_pull, slot).len + capacitanceAt(c_pull, capacitance_at, slot).len != 0);
    const slots = try memory.alloc(u32, touched);
    const starts = try memory.alloc(u32, 2 * (@as(usize, touched) + 1));
    const conductance_terms = try memory.alloc(Term, g_pull.terms.len);
    const capacitance_terms = try memory.alloc(Term, c_pull.terms.len);
    var next: u32 = 0;
    var filled: [2]u32 = .{ 0, 0 };
    for (0..slot_count) |slot| {
        const segments = [2][]const Term{ segmentOf(g_pull, slot), capacitanceAt(c_pull, capacitance_at, slot) };
        if (segments[0].len + segments[1].len == 0) continue;
        slots[next] = @intCast(slot);
        for (segments, [2][]Term{ conductance_terms, capacitance_terms }, &filled, 0..) |segment, terms, *at, part| {
            starts[part * (touched + 1) + next] = at.*;
            for (terms[at.*..][0..segment.len], segment) |*copied, term| copied.* = term;
            at.* += @intCast(segment.len);
        }
        next += 1;
    }
    assert(next == touched);
    starts[touched] = filled[0];
    starts[2 * touched + 1] = filled[1];
    return .{
        .slots = slots,
        .conductance = .{ .segment_starts = starts[0 .. touched + 1], .terms = conductance_terms[0..filled[0]] },
        .capacitance = .{ .segment_starts = starts[touched + 1 ..], .terms = capacitance_terms[0..filled[1]] },
    };
}

/// What the matrix's table of a stage that replays is built from: as `jacobianOf`, but
/// an instance that has a block (`assembly.Blocked`) gives a slot its one
/// entry there, `G + w C` already, in the conductance's segment, and no
/// partial in either. `g_slots` holds the slot of each contribution of
/// `g_list` in a pattern of `slot_count`, `c_slots` that of `c_list` in
/// `C`'s, whose slots lie at `outer_slots`.
pub fn blockedOf(memory: Allocator, gpa: Allocator, layout: assembly.Layout, slot_count: u32, g_slots: []const u32, c_slots: []const u32, outer_slots: []const u32, g_list: Contributions, c_list: Contributions) Allocator.Error!Jacobian {
    assert(g_slots.len == g_list.rows.len and c_slots.len == c_list.rows.len);
    var made: [2]Entries = @splat(.empty);
    defer for (&made) |*entries| entries.deinit(gpa);
    // Where each batch's outputs begin in the two lists: they were written batch by batch,
    // output by output, instance by instance, place by place.
    const charges = c_list.rows.len > 0;
    var next: [2]usize = .{ 0, 0 };
    for (layout.staged, layout.offsets, layout.blocked_of) |staged, offsets, place| {
        const count: usize = offsets.instance_count;
        const first = next;
        var firsts: [256]u32 = undefined;
        for (staged.outputs, 0..) |output, index| {
            const which: usize = switch (output.plane) {
                .g => 0,
                .c => if (charges) 1 else continue,
                .f, .q => continue,
            };
            if (place != assembly.Layout.unblocked) firsts[index] = @intCast(next[which]);
            next[which] += count * staged.place_counts[index];
        }
        if (place == assembly.Layout.unblocked) {
            for (&made, [2]Contributions{ g_list, c_list }, [2][]const u32{ g_slots, c_slots }, first, next, 0..) |*entries, list, slots, from, end, which| {
                for (list.kinds[from..end], list.terms[from..end], slots[from..end]) |kind, term, slot| {
                    if (kind == .iteration and slot != none) try entries.append(gpa, .{ .slot = if (which == 0) slot else outer_slots[slot], .term = term });
                }
            }
            continue;
        }
        const blocked = &layout.blocked[place];
        for (blocked.column, 0..) |columns, row| for (columns, 0..) |_, column| {
            const source = blocked.shape.sourceOf(row, column, charges) orelse continue;
            const conducts = staged.outputs[source.output].plane == .g;
            const slots = if (conducts) g_slots else c_slots;
            const places: usize = staged.place_counts[source.output];
            try made[0].ensureUnusedCapacity(gpa, count);
            for (0..count) |instance| {
                const slot = slots[firsts[source.output] + instance * places + source.place];
                if (slot != none) made[0].appendAssumeCapacity(.{ .slot = if (conducts) slot else outer_slots[slot], .term = .{ .cell = @intCast(blocked.cell(row, column, @intCast(instance))) } });
            }
        };
    }
    const maps = [2]PullMap{ try mapOf(gpa, gpa, slot_count, made[0].items), try mapOf(gpa, gpa, slot_count, made[1].items) };
    defer for (maps) |map| {
        gpa.free(map.segment_starts);
        gpa.free(map.terms);
    };
    const own = try counted(gpa, slot_count);
    defer gpa.free(own);
    return jacobianOf(memory, gpa, maps[0], maps[1], own);
}

/// The rows' terms where the transistors' row entries stand (`Blocked.rowCell`):
/// those and the other devices' currents, then the other devices' charges,
/// over the unknowns. The maps live in `memory`, scratch in `gpa`.
pub fn blockedRowsOf(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, f_list: Contributions, q_list: Contributions) Allocator.Error![2]PullMap {
    var made: [2]Entries = @splat(.empty);
    defer for (&made) |*entries| entries.deinit(gpa);
    // The lists were written batch by batch.
    for ([2]Contributions{ f_list, q_list }, [2]device.abi.Plane{ .f, .q }, &made) |list, plane, *entries| {
        var next: usize = 0;
        for (layout.staged, layout.offsets, layout.blocked_of) |staged, offsets, place| {
            const first = next;
            for (staged.outputs, staged.place_counts) |output, places| {
                if (output.plane == plane) next += @as(usize, offsets.instance_count) * places;
            }
            if (place != assembly.Layout.unblocked) continue;
            for (list.rows[first..next], list.kinds[first..next], list.terms[first..next]) |row, kind, term| {
                if (kind == .iteration and row != .none) try entries.append(gpa, .{ .slot = row.index(), .term = term });
            }
        }
        assert(next == list.rows.len);
    }
    for (layout.blocked) |*blocked| for (blocked.shape.unknown, 0..) |unknown, row| {
        if (!blocked.hasRow(row)) continue;
        for (0..blocked.instance_count) |at| {
            const instance: u32 = @intCast(at);
            const into = circuit.batches[blocked.batch].unknownOf(unknown, instance);
            if (into != .none) try made[0].append(gpa, .{ .slot = into.index(), .term = .{ .cell = @intCast(blocked.rowCell(row, instance)) } });
        }
    };
    return .{ try mapOf(memory, gpa, circuit.unknown_count, made[0].items), try mapOf(memory, gpa, circuit.unknown_count, made[1].items) };
}

/// The table of a plane whose entry `e` stands for slot `from[e]` of a
/// pattern of `slot_count` slots that `pull` adds to, with the cuts `cuts`.
pub fn matrixTable(memory: Allocator, gpa: Allocator, pull: Jacobian, slot_count: u32, from: []const u32, cuts: []const u32, zero: u32, laying: Laying) Allocator.Error!Table {
    const segment_of = try gpa.alloc(u32, slot_count);
    defer gpa.free(segment_of);
    @memset(segment_of, grouping.Lists.none);
    for (pull.slots, 0..) |slot, segment| segment_of[slot] = @intCast(segment);
    return grouping.build(memory, gpa, .{ .from = from, .segment_of = segment_of, .first = pull.conductance, .second = pull.capacitance, .zero = zero }, laying, cuts);
}

/// `matrixTable` of the whole pattern, each entry its own slot.
pub fn wholeTable(memory: Allocator, gpa: Allocator, pull: Jacobian, slot_count: u32, zero: u32, laying: Laying) Allocator.Error!Table {
    const own = try counted(gpa, slot_count);
    defer gpa.free(own);
    return matrixTable(memory, gpa, pull, slot_count, own, &.{slot_count}, zero, laying);
}

/// The residual's table: each row its product with the step-size plane on
/// the slots of `stepped`, then its terms of `currents` and of `charges`.
pub fn rowsTable(memory: Allocator, gpa: Allocator, stepped: Subset, currents: PullMap, charges: PullMap, zero: u32, laying: Laying) Allocator.Error!Table {
    assert(currents.slotCount() == stepped.pattern.unknownCount());
    var products: grouping.Products = try .init(gpa, stepped);
    defer products.deinit(gpa);
    const own = try counted(gpa, currents.slotCount());
    defer gpa.free(own);
    return grouping.build(memory, gpa, .{ .from = own, .segment_of = own, .first = currents, .second = charges, .products = products, .zero = zero }, laying, &.{currents.slotCount()});
}

/// The rows of the product of a plane that is zero but on the slots of
/// `stepped` with a vector, and their order, for `kernel.pull` at rest.
pub fn productOf(memory: Allocator, gpa: Allocator, stepped: Subset, laying: Laying) Allocator.Error!Product {
    const count = stepped.pattern.unknownCount();
    var products: grouping.Products = try .init(gpa, stepped);
    defer products.deinit(gpa);
    const own = try counted(gpa, count);
    defer gpa.free(own);
    const segment_of = try gpa.alloc(u32, count);
    defer gpa.free(segment_of);
    @memset(segment_of, none);
    const nothing: PullMap = .{ .segment_starts = &.{0}, .terms = &.{} };
    const table = try grouping.build(memory, gpa, .{ .from = own, .segment_of = segment_of, .first = nothing, .second = nothing, .products = products, .zero = 0 }, laying, &.{count});
    return .{ .table = table, .order = try grouping.inOrder(memory, .empty, table) };
}

/// The rows of `productOf` with their terms of `charges` beside them, for
/// `kernel.pull`'s charges alone; always grouped, as whoever asks pulls it every step.
pub fn chargesOf(memory: Allocator, gpa: Allocator, stepped: Subset, charges: PullMap, zero: u32) Allocator.Error!Product {
    const count = stepped.pattern.unknownCount();
    assert(charges.slotCount() == count);
    var products: grouping.Products = try .init(gpa, stepped);
    defer products.deinit(gpa);
    const own = try counted(gpa, count);
    defer gpa.free(own);
    const starts = try memory.alloc(u32, @as(usize, count) + 1);
    @memset(starts, 0);
    const table = try grouping.build(memory, gpa, .{ .from = own, .segment_of = own, .first = .{ .segment_starts = starts, .terms = &.{} }, .second = charges, .products = products, .zero = zero }, .grouped, &.{count});
    return .{ .table = table, .order = try grouping.inOrder(memory, .empty, table) };
}

/// The terms of slot `slot` of `map`.
pub fn segmentOf(map: PullMap, slot: usize) []const Term {
    return map.terms[map.segment_starts[slot]..map.segment_starts[slot + 1]];
}

// ---- private ----

/// The map of `entries` over `slot_count` slots, a slot's terms in their order.
fn mapOf(memory: Allocator, gpa: Allocator, slot_count: u32, entries: anytype) Allocator.Error!PullMap {
    const starts = try memory.alloc(u32, @as(usize, slot_count) + 1);
    errdefer memory.free(starts);
    @memset(starts, 0);
    for (entries) |entry| starts[entry.slot + 1] += 1;
    for (starts[1..], starts[0..slot_count]) |*end, start| end.* += start;
    const cursors = try gpa.dupe(u32, starts[0..slot_count]);
    defer gpa.free(cursors);
    const terms = try memory.alloc(Term, entries.len);
    for (entries) |entry| {
        terms[cursors[entry.slot]] = entry.term;
        cursors[entry.slot] += 1;
    }
    return .{ .segment_starts = starts, .terms = terms };
}

/// The numbers below `count`, from `gpa`.
fn counted(gpa: Allocator, count: u32) Allocator.Error![]u32 {
    const numbers = try gpa.alloc(u32, count);
    for (numbers, 0..) |*number, k| number.* = @intCast(k);
    return numbers;
}

/// The terms of the slot of `C` lying at slot `slot` of `G`, none where none lies there.
fn capacitanceAt(c_pull: PullMap, capacitance_at: []const u32, slot: usize) []const Term {
    const inner = capacitance_at[slot];
    return if (inner == none) &.{} else segmentOf(c_pull, inner);
}
