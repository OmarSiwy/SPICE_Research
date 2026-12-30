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
//!     - `pub fn layOut(tables: *const Tables, base: []const f64, into: [2][]f64, lane_count: u32, pool: *exec.Pool) void`
//!     - `pub fn columnOf(tables: *const Tables, k: usize) grouping.Order`
//!     - `pub fn scattered(tables: *const Tables) bool`
//! - `pub fn jacobianOf(memory: Allocator, gpa: Allocator, g_pull: PullMap, c_pull: PullMap, capacitance_slots: []const u32) Allocator.Error!Jacobian`
//! - `pub fn blockedOf(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, slot_count: u32, slots: []const u32, entries: *const Entries, with_blocks: bool) Allocator.Error!Jacobian`
//! - `pub fn blockedRowsOf(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, with_blocks: bool) Allocator.Error![2]PullMap`
//! - `pub fn matrixTable(memory: Allocator, gpa: Allocator, pull: Jacobian, slot_count: u32, from: []const u32, cuts: []const u32, stepped: Subset, zero: u32, laying: Laying) Allocator.Error!Table`
//! - `pub fn wholeTable(memory: Allocator, gpa: Allocator, pull: Jacobian, slot_count: u32, stepped: Subset, zero: u32, laying: Laying) Allocator.Error!Table`
//! - `pub fn rowsTable(memory: Allocator, gpa: Allocator, stepped: Subset, currents: PullMap, charges: PullMap, closed: []const assembly.Blocked, zero: u32, laying: Laying) Allocator.Error!Table`
//! - `pub fn segmentOf(map: PullMap, slot: usize) []const Term`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const gather = @import("kernel").gather;
const grouping = @import("kernel").grouping;
const Subset = core.pattern.Subset;
const Term = device.staging.Term;
const PullMap = device.staging.PullMap;
const Table = grouping.Table;
const Circuit = core.circuit.Circuit;
const Laying = grouping.Laying;
const assembly = @import("assembly");
const contributions = @import("contributions.zig");
const Entries = contributions.Entries;
const Making = contributions.Making;
const none = contributions.none;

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

    /// What `base`, a step-size plane, holds where laid tables read it, in the order of either (`Table.laid`).
    pub fn layOut(tables: *const Tables, base: []const f64, into: [2][]f64, lane_count: u32, pool: *exec.Pool) void {
        for (into, [2][]const u32{ tables.matrix.laid, tables.rows.laid }) |values, slots| gather.run(pool, base, lane_count, slots, values);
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

/// The iteration plane of the Newton matrix over the slots of `G`'s pattern
/// it touches: each slot that `g_pull` (over `G`'s slots) or `c_pull`
/// (over `C`'s, lying at `capacitance_slots`) gives a term,
/// ascending, with both segments of terms in their pulls' order. It keeps the
/// terms of both pulls, which must outlive it; the rest is in `memory`, scratch in `gpa`.
/// Asserts that `capacitance_slots` ascends.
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
    var next: u32 = 0;
    // Where the last segment of `C` ended.
    var charged: u32 = 0;
    // The slots left out have no terms, so the segments kept lie end to end where they lay.
    for (0..slot_count) |slot| {
        const inner = capacitance_at[slot];
        if (segmentOf(g_pull, slot).len + capacitanceAt(c_pull, capacitance_at, slot).len == 0) continue;
        slots[next] = @intCast(slot);
        starts[next] = g_pull.segment_starts[slot];
        starts[touched + 1 + next] = if (inner == none) charged else c_pull.segment_starts[inner];
        if (inner != none) charged = c_pull.segment_starts[inner + 1];
        next += 1;
    }
    assert(next == touched);
    starts[touched] = @intCast(g_pull.terms.len);
    starts[2 * touched + 1] = @intCast(c_pull.terms.len);
    return .{
        .slots = slots,
        .conductance = .{ .segment_starts = starts[0 .. touched + 1], .terms = g_pull.terms },
        .capacitance = .{ .segment_starts = starts[touched + 1 ..], .terms = c_pull.terms },
    };
}

/// What the matrix's table of a stage that replays is built from: as `jacobianOf`, but
/// an instance that has a block (`assembly.Blocked`) gives a slot its one
/// entry there, `G + w C` already, in the conductance's segment, and no
/// partial in either; with `with_blocks` false only those closed over their inner nodes (`Layout.closedOf`). `slots` holds the slot of each of the devices' `entries` in a pattern of `slot_count`. In `memory`, scratch in `gpa`.
pub fn blockedOf(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, slot_count: u32, slots: []const u32, entries: *const Entries, with_blocks: bool) Allocator.Error!Jacobian {
    var conductances: Making = try .init(gpa, gpa, slot_count);
    defer conductances.deinit(gpa);
    defer gpa.free(conductances.starts);
    var capacitances: Making = try .init(gpa, gpa, slot_count);
    defer capacitances.deinit(gpa);
    defer gpa.free(capacitances.starts);
    for ([_]contributions.Pass{ .count, .fill }) |pass| {
        if (pass == .fill) {
            try conductances.counted(memory);
            try capacitances.counted(memory);
        }
        for (circuit.parts) |part| {
            const at = part.batch;
            const place = layout.blocked_of[at];
            if (circuit.batches[at].plane != .iteration) continue;
            if (place == assembly.Layout.unblocked or !with_blocks and layout.closedOf(at) == null) {
                for ([2]*Making{ &conductances, &capacitances }, [2]device.abi.Plane{ .g, .c }) |making, plane| {
                    if (pass == .count) entries.countFrom(making, part, plane, slots) else entries.fillFrom(making, layout, part, plane, slots);
                }
                continue;
            }
            const blocked = &layout.blocked[place];
            for (blocked.column, 0..) |columns, row| for (columns, 0..) |_, column| {
                const all = if (blocked.shape.node_count > 0) entries.closedColumn(at, row, column, slots) else entries.column(at, blocked.shape.sourceOf(row, column, true) orelse continue, slots);
                const own = all[part.first..][0..part.count];
                if (pass == .count) conductances.count(own, 1) else for (own, part.first..) |slot, instance| {
                    conductances.give(slot, .{ .cell = @intCast(blocked.cell(row, column, @intCast(instance))) });
                }
            };
        }
    }
    const every = try counted(gpa, slot_count);
    defer gpa.free(every);
    return jacobianOf(memory, gpa, conductances.made(), capacitances.made(), every);
}

/// The rows' terms where the transistors' row entries stand (`Blocked.rowCell`):
/// those and the other devices' currents, then the other devices' charges,
/// over the unknowns; with `with_blocks` false those closed over their inner nodes alone. The maps live in `memory`, scratch in `gpa`.
pub fn blockedRowsOf(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, with_blocks: bool) Allocator.Error![2]PullMap {
    var maps: [2]PullMap = undefined;
    // The batches whose rows are entries already.
    const left_out = try gpa.alloc(bool, circuit.batches.len);
    defer gpa.free(left_out);
    for (left_out, layout.blocked_of, 0..) |*out, place, at| out.* = place != assembly.Layout.unblocked and (with_blocks or layout.closedOf(at) != null);
    for (&maps, [2]device.abi.Plane{ .f, .q }) |*map, plane| {
        var making: Making = try .init(memory, gpa, circuit.unknown_count);
        defer making.deinit(gpa);
        inline for ([_]contributions.Pass{ .count, .fill }) |pass| {
            if (pass == .fill) try making.counted(memory);
            making.addRows(pass, circuit, layout, plane, .iteration, left_out);
            // Those closed over their inner nodes are the last of `layout.blocked`, and of the sums.
            if (plane == .f) for ([_]bool{ false, true }) |is_closed| for (circuit.parts) |part| {
                if (!left_out[part.batch] or (layout.closedOf(part.batch) != null) != is_closed) continue;
                const blocked = &layout.blocked[layout.blocked_of[part.batch]];
                for (blocked.terminals(), 0..) |unknown, row| if (blocked.hasRow(row)) for (part.first..part.first + part.count) |at| {
                    const instance: u32 = @intCast(at);
                    const into = circuit.batches[part.batch].unknownOf(unknown, instance);
                    if (into == .none) continue;
                    if (pass == .count) making.count(&.{into.index()}, 1) else making.give(into.index(), .{ .cell = @intCast(blocked.rowCell(row, instance)) });
                };
            };
        }
        map.* = making.made();
    }
    return maps;
}

/// The table of a plane whose entry `e` stands for slot `from[e]` of a
/// pattern of `slot_count` slots that `pull` adds to, with the cuts `cuts`; `stepped` are the slots that the step-size plane stamps.
pub fn matrixTable(memory: Allocator, gpa: Allocator, pull: Jacobian, slot_count: u32, from: []const u32, cuts: []const u32, stepped: Subset, zero: u32, laying: Laying) Allocator.Error!Table {
    const segment_of = try gpa.alloc(u32, slot_count);
    defer gpa.free(segment_of);
    const has_base = try gpa.alloc(bool, if (laying == .laid) slot_count else 0);
    defer gpa.free(has_base);
    @memset(has_base, false);
    if (laying == .laid) for (stepped.outer_slots) |slot| {
        has_base[slot] = true;
    };
    @memset(segment_of, grouping.Lists.none);
    for (pull.slots, 0..) |slot, segment| segment_of[slot] = @intCast(segment);
    return grouping.build(memory, gpa, .{ .from = from, .segment_of = segment_of, .first = pull.conductance, .second = pull.capacitance, .stepped = has_base, .zero = zero }, laying, cuts);
}

/// `matrixTable` of the whole pattern, each entry its own slot.
pub fn wholeTable(memory: Allocator, gpa: Allocator, pull: Jacobian, slot_count: u32, stepped: Subset, zero: u32, laying: Laying) Allocator.Error!Table {
    const own = try counted(gpa, slot_count);
    defer gpa.free(own);
    return matrixTable(memory, gpa, pull, slot_count, own, &.{slot_count}, stepped, zero, laying);
}

/// The residual's table: each row its product with the step-size plane on
/// the slots of `stepped`, then its terms of `currents` and of `charges`; without the rows of the inner nodes of `closed`.
pub fn rowsTable(memory: Allocator, gpa: Allocator, stepped: Subset, currents: PullMap, charges: PullMap, closed: []const assembly.Blocked, zero: u32, laying: Laying) Allocator.Error!Table {
    assert(currents.slotCount() == stepped.pattern.unknownCount());
    const products: grouping.Products = try .init(memory, stepped);
    const own = try counted(gpa, currents.slotCount());
    defer gpa.free(own);
    const segment_of = try gpa.dupe(u32, own);
    defer gpa.free(segment_of);
    for (closed) |*blocked| @memset(segment_of[blocked.first_node..][0 .. blocked.shape.node_count * blocked.instance_count], grouping.Lists.none);
    return grouping.build(memory, gpa, .{ .from = own, .segment_of = segment_of, .first = currents, .second = charges, .products = products, .zero = zero }, laying, &.{currents.slotCount()});
}

/// The terms of slot `slot` of `map`.
pub fn segmentOf(map: PullMap, slot: usize) []const Term {
    return map.terms[map.segment_starts[slot]..map.segment_starts[slot + 1]];
}

// ---- private ----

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
