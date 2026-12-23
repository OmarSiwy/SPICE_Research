//! What a Newton assembly is pulled by: the pull maps of a circuit's `G`,
//! `C`, `f` and `q` in; the iteration plane's terms at the slots of the Newton
//! matrix, and the grouped tables of the matrix and of the residual, out.
//! Built once per topology.
//! Cites: build brief 4.2 ("Two value planes"); docs/DECISIONS.md A1, GA1.
//!
//! Contents:
//! - `pub const Jacobian = struct`: the iteration plane's terms over the slots they touch.
//! - `pub const Product = struct`: a product with a vector alone, by rows.
//! - `pub fn jacobianOf(memory: Allocator, gpa: Allocator, g_pull: PullMap, c_pull: PullMap, capacitance_slots: []const u32) Allocator.Error!Jacobian`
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
const Laying = grouping.Laying;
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

/// A product with a vector alone, by rows.
pub const Product = struct { table: Table, order: grouping.Order };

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
