//! Which factor one lane solves behind: the weight of its step in, a held
//! factor, one of a solve's own matrix, or the exact one out, and what the
//! solves cost, from which it learns. Everything is decided by counts of
//! directions and by prices given once, never by a clock, so a run can be
//! repeated bit for bit.
//! Cites: `research/campaign/matrix/REPORT.md` ("Line for long steps",
//! "leaning"); `research/testbed/ideas/a-timed.cpp` (`Choice`);
//! docs/DECISIONS.md HF4 and HF5.
//!
//! Contents:
//! - `pub const Options = struct`: the campaign's settings.
//! - `pub const Price = struct`: what an exact solve and a direction cost.
//!     - `pub fn direction(price: Price, sweep_entries: u64, matrix_entries: u64, unknowns: u64) f64`
//! - `pub const vectors_a_direction`: the vector entries of a direction, an unknown.
//! - `pub const Using = union(enum)`: what a lane solves behind.
//! - `pub const Hands = struct`: who makes a held factor.
//! - `pub const Made = struct`: factors made.
//! - `pub const Shelf = struct`: one lane's factors and what it learnt.
//!     - `pub fn deinit(shelf: *Shelf, gpa: Allocator) void`
//!     - `pub fn count(shelf: *const Shelf) Made`
//!     - `pub fn sweeps(shelf: *const Shelf) *Sweeps`
//!     - `pub fn choose(shelf: *Shelf, gpa: Allocator, structure: *const Structure, options: Options, price: ?Price, values: Values, lane: usize, weight: f64, hands: Hands) Allocator.Error!u64`
//!     - `pub fn own(shelf: *Shelf, gpa: Allocator, structure: *const Structure, options: Options, values: Values, lane: usize, why: enum { tired, failed }) Allocator.Error!bool`
//!     - `pub fn learn(shelf: *Shelf, used: u32) void`, `pub fn settle(shelf: *Shelf, solved: bool) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const system = @import("../system.zig");
const nodes = @import("nodes.zig");
const thinned = @import("thinned.zig");
const Crew = @import("../sparse_lu/root.zig").team.Crew;
const Stop = @import("gcr.zig").Stop;
const Structure = @import("structure.zig").Structure;
const Sweeps = @import("sweeps.zig").Sweeps;
const Values = system.Values;

/// The settings, each the campaign's choice by a line written before its runs.
pub const Options = struct {
    /// Entries of a thinned factor under this are left out.
    cut: f64 = 1e-3,
    stop: Stop = .{},
    /// Two steps within this factor of each other share a factor.
    same: f64 = 1.1,
    /// A new length may lean on a factor within this of it: one doubling.
    near: f64 = 2.1,
    /// What a held factor costs, in directions.
    lean: f64 = 40,
    /// What a factor of a solve's own matrix costs, in directions; 0 makes none.
    renew: u32 = 25,
    /// The same of one made again on its pattern by its numbers alone, and how often one pattern is used so.
    refill: u32 = 12,
    refills_max: u32 = 8,
    /// The most held factors kept.
    most: u32 = 40,
    /// The workers of a lone lane's solves; null for as many as they repay. It moves no bit.
    crew: ?u32 = null,
};

/// What an exact solve of this matrix costs on this host, and an entry of
/// each part of a direction, in nanoseconds on one thread.
pub const Price = struct {
    /// One factor and one solve.
    exact: f64,
    sweep_entry: f64,
    matrix_entry: f64,
    vector_entry: f64,

    /// One direction behind a factor of `sweep_entries` entries.
    pub fn direction(price: Price, sweep_entries: u64, matrix_entries: u64, unknowns: u64) f64 {
        return price.sweep_entry * @as(f64, @floatFromInt(sweep_entries)) + price.matrix_entry * @as(f64, @floatFromInt(matrix_entries)) + price.vector_entry * @as(f64, @floatFromInt(vectors_a_direction * unknowns));
    }
};

/// The vector entries an unknown takes part in, a direction, at about six directions a solve.
pub const vectors_a_direction = 20;

/// What a lane solves behind; an index into the shelf's lists.
pub const Using = union(enum) { none, held: usize, own: usize, exact };

/// Who makes a held factor, the crew's size set.
pub const Hands = struct { pool: *exec.Pool, crew: *Crew };

/// Factors made: of the matrix without the devices' state, and of a solve's own.
pub const Made = struct { held: u64 = 0, own: u64 = 0 };

/// One lane's factors and what it learnt from its solves.
pub const Shelf = struct {
    using: Using = .none,
    held: std.ArrayList(Held) = .empty,
    owned: std.ArrayList(Own) = .empty,
    leanings: std.ArrayList(Leaning) = .empty,
    lengths: std.ArrayList(Length) = .empty,
    /// The weight of the present step, its length and, where it leans, its leaning.
    weight: f64 = 0,
    length: usize = 0,
    leaning: ?usize = null,
    /// The price of a direction behind the factor in use; 0 without prices.
    direction: f64 = 0,
    /// What the present solve has cost, in nanoseconds.
    spent: f64 = 0,
    price: ?Price = null,
    structure_entries: u64 = 0,
    unknowns: u64 = 0,
    /// The passive matrix, on the pattern.
    passive: []f64 = &.{},
    made: Made = .{},

    /// Frees every factor.
    pub fn deinit(shelf: *Shelf, gpa: Allocator) void {
        for (shelf.held.items) |*held| held.sweeps.deinit(gpa);
        for (shelf.owned.items) |*own_factor| own_factor.sweeps.deinit(gpa);
        shelf.held.deinit(gpa);
        shelf.owned.deinit(gpa);
        shelf.leanings.deinit(gpa);
        shelf.lengths.deinit(gpa);
        gpa.free(shelf.passive);
        shelf.* = undefined;
    }

    /// The factors made so far.
    pub fn count(shelf: *const Shelf) Made {
        return shelf.made;
    }

    /// The factor in use. Asserts that it is one of the shelf's.
    pub fn sweeps(shelf: *const Shelf) *Sweeps {
        return switch (shelf.using) {
            .held => |index| &shelf.held.items[index].sweeps,
            .own => |index| &shelf.owned.items[index].sweeps,
            .none, .exact => unreachable,
        };
    }

    /// Decides what the next solve of lane `lane` goes behind, at the weight
    /// `weight` of its step, and makes the factor if there is none. Returns
    /// the products done. Errors: `OutOfMemory`. Asserts a positive weight.
    pub fn choose(shelf: *Shelf, gpa: Allocator, structure: *const Structure, options: Options, price: ?Price, values: Values, lane: usize, weight: f64, hands: Hands) Allocator.Error!u64 {
        assert(weight > 0);
        shelf.weight = weight;
        shelf.price = price;
        shelf.structure_entries = structure.slot_count;
        shelf.unknowns = structure.n;
        shelf.leaning = null;
        shelf.spent = 0;
        try shelf.meet(gpa, options.same);
        const before = shelf.made;
        var products: u64 = 0;
        if (shelf.lengths.items[shelf.length].exact) {
            shelf.using = .exact;
            return 0;
        }
        if (shelf.nearest(Own, shelf.owned.items, @sqrt(2.0))) |index| {
            shelf.using = .{ .own = index };
            const old = &shelf.owned.items[index];
            if (!old.tired) return shelf.priced(0);
            // Tired: another of its kind, unless the factor without devices has done as well at this length.
            const kept = shelf.nearest(Held, shelf.held.items, options.same);
            const cheaper = if (kept) |at| shelf.held.items[at].solves > 0 and shelf.held.items[at].mean * @as(f64, @floatFromInt(old.solves)) <= old.spent else false;
            if (!cheaper and try shelf.own(gpa, structure, options, values, lane, .tired)) {
                products = shelf.sweeps().products;
                return shelf.priced(products);
            }
            if (shelf.using == .own) shelf.drop(gpa, index);
        }
        const best = shelf.nearest(Held, shelf.held.items, @max(options.same, options.near));
        if (best) |index| {
            shelf.using = .{ .held = index };
            const held = &shelf.held.items[index];
            if (apart(weight, held.weight) <= @log(options.same)) return shelf.priced(products);
            if (held.solves > 0) {
                const leaning = shelf.nearest(Leaning, shelf.leanings.items, options.same) orelse blk: {
                    try shelf.leanings.append(gpa, .{ .weight = weight });
                    break :blk shelf.leanings.items.len - 1;
                };
                if (shelf.leanings.items[leaning].spent < options.lean) {
                    shelf.leaning = leaning;
                    return shelf.priced(products);
                }
            }
        }
        if (shelf.passive.len == 0) shelf.passive = try gpa.alloc(f64, structure.slot_count);
        const passive = values.passive.?;
        try passive.fill(passive.context, gpa, hands.pool, lane, weight, shelf.passive);
        const sweeps_of = try nodes.symmetric(gpa, structure, shelf.passive, options.cut, hands.pool, hands.crew) orelse {
            // No such factor of this matrix: the exact one, at this length for good.
            shelf.lengths.items[shelf.length].exact = true;
            shelf.using = .exact;
            return products;
        };
        errdefer {
            var lost = sweeps_of;
            lost.deinit(gpa);
        }
        if (shelf.held.items.len == options.most) {
            shelf.held.items[0].sweeps.deinit(gpa);
            _ = shelf.held.orderedRemove(0);
        }
        try shelf.held.append(gpa, .{ .weight = weight, .sweeps = sweeps_of });
        shelf.made.held += 1;
        shelf.using = .{ .held = shelf.held.items.len - 1 };
        assert(shelf.made.held == before.held + 1);
        return shelf.priced(products + sweeps_of.products);
    }

    /// Makes a factor of lane `lane`'s own matrix and puts it in use, in the
    /// place of an earlier solve's where that is what stood there. One that is only `tired` is made by its numbers alone,
    /// `refills_max` times between two whole ones. False where a pivot leaves the diagonal: none is then in use.
    /// Errors: `OutOfMemory`.
    pub fn own(shelf: *Shelf, gpa: Allocator, structure: *const Structure, options: Options, values: Values, lane: usize, why: enum { tired, failed }) Allocator.Error!bool {
        const lanes = values.weights.?.len;
        if (shelf.using == .own) {
            const old = &shelf.owned.items[shelf.using.own];
            if (why == .tired and old.refills < options.refills_max and try thinned.refill(gpa, structure, values.jacobian, lane, lanes, &old.sweeps)) {
                old.* = .{ .weight = shelf.weight, .sweeps = old.sweeps, .spent = @floatFromInt(options.refill), .refills = old.refills + 1 };
                shelf.made.own += 1;
                _ = shelf.priced(0);
                return true;
            }
            shelf.drop(gpa, shelf.using.own);
            shelf.using = .none;
        }
        var made = try thinned.whole(gpa, structure, values.jacobian, lane, lanes, options.cut) orelse return false;
        errdefer made.deinit(gpa);
        try shelf.owned.append(gpa, .{ .weight = shelf.weight, .sweeps = made, .spent = @floatFromInt(options.renew) });
        shelf.made.own += 1;
        shelf.using = .{ .own = shelf.owned.items.len - 1 };
        shelf.leaning = null;
        _ = shelf.priced(0);
        return true;
    }

    /// Takes in what a run of `used` directions on the factor in use has cost.
    pub fn learn(shelf: *Shelf, used: u32) void {
        const taken: f64 = @floatFromInt(used);
        switch (shelf.using) {
            .none, .exact => unreachable,
            .held => |index| {
                const held = &shelf.held.items[index];
                if (shelf.leaning) |at| {
                    shelf.leanings.items[at].spent += @max(0, taken - held.mean);
                } else {
                    held.solves += 1;
                    held.mean += (taken - held.mean) / @as(f64, @floatFromInt(held.solves));
                }
            },
            .own => |index| {
                const factor = &shelf.owned.items[index];
                factor.solves += 1;
                factor.spent += taken;
                factor.tired = taken * @as(f64, @floatFromInt(factor.solves)) > factor.spent;
            },
        }
        shelf.spent += taken * shelf.direction;
    }

    /// Ends a solve, `solved` or left to the exact factor: with prices, whether its length is solved exactly from now on.
    pub fn settle(shelf: *Shelf, solved: bool) void {
        const price = shelf.price orelse return;
        if (!solved) shelf.spent += price.exact;
        const length = &shelf.lengths.items[shelf.length];
        length.solves += 1;
        length.mean += (shelf.spent - length.mean) / @as(f64, @floatFromInt(length.solves));
        shelf.spent = 0;
        length.exact = length.solves >= tried_enough and length.mean > price.exact;
    }

    // ---- private ----

    /// Frees the own factor at `index` of the list.
    fn drop(shelf: *Shelf, gpa: Allocator, index: usize) void {
        shelf.owned.items[index].sweeps.deinit(gpa);
        _ = shelf.owned.orderedRemove(index);
    }

    /// The present step's length, a new one where none is within `same` of
    /// it. A new one starts as its nearest neighbour stands if that is a
    /// shorter step solved exactly: a longer step takes more directions.
    fn meet(shelf: *Shelf, gpa: Allocator, same: f64) Allocator.Error!void {
        if (shelf.nearest(Length, shelf.lengths.items, same)) |index| {
            shelf.length = index;
            return;
        }
        const exact = if (shelf.nearest(Length, shelf.lengths.items, std.math.inf(f64))) |index| shelf.lengths.items[index].exact and shelf.weight <= shelf.lengths.items[index].weight else false;
        try shelf.lengths.append(gpa, .{ .weight = shelf.weight, .exact = exact });
        shelf.length = shelf.lengths.items.len - 1;
    }

    /// The entry of `list` whose weight is nearest to the present one, if within a factor `within`.
    fn nearest(shelf: *const Shelf, comptime T: type, list: []const T, within: f64) ?usize {
        var best: ?usize = null;
        var least = @log(within);
        for (list, 0..) |item, index| {
            const off = apart(shelf.weight, item.weight);
            if (off > least or (best != null and off == least)) continue;
            least = off;
            best = index;
        }
        return best;
    }

    /// Notes the price of a direction behind the factor in use; gives `products` back.
    fn priced(shelf: *Shelf, products: u64) u64 {
        shelf.direction = if (shelf.price) |price| price.direction(shelf.sweeps().entries, shelf.structure_entries, shelf.unknowns) else 0;
        return products;
    }
};

/// Solves at a length before their mean is held against the exact price.
const tried_enough = 3;

/// A factor that no device's state entered, and the mean of the directions
/// that the solves at its own length took.
const Held = struct { weight: f64, sweeps: Sweeps, mean: f64 = 0, solves: u32 = 0 };

/// A factor of one solve's whole matrix, for steps within a factor of two:
/// the directions spent since, its own making included.
const Own = struct { weight: f64, sweeps: Sweeps, spent: f64, solves: u32 = 0, tired: bool = false, refills: u32 = 0 };

/// A length of step that leans on another's factor, and the directions that has cost it.
const Leaning = struct { weight: f64, spent: f64 = 0 };

/// A length of step, the mean price of its solves, and whether they are exact from now on.
const Length = struct { weight: f64, solves: u32 = 0, mean: f64 = 0, exact: bool = false };

// ---- private ----

/// How far two weights are apart: the logarithm of their ratio.
fn apart(a: f64, b: f64) f64 {
    return @abs(@log(a / b));
}
