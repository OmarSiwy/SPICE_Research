//! A held factor as it is solved with: the columns of L in, its two sweeps
//! laid out for a number of workers out. The columns are kept, so that a factor
//! can be laid out again: how many workers a solve gets may change from one
//! step to the next, and a layout for two costs one worker 3 to 5% of a
//! solve. Every number met gets a layout of its own at its first use, by as many workers.
//!
//! A whole matrix's factor may join the parts of the tree, so its sweeps are
//! one worker's in every layout; the rows outside them are shared out like any other's.
//!
//! All layouts of a factor give the same bits.
//! Cites: docs/DECISIONS.md HF2, HF6, HF8 and HF18.
//!
//! Contents:
//! - `pub const Lists = struct`: one node's columns, and its triangle's inverse.
//! - `pub const Layout = struct`: the sweeps for one number of workers.
//!     - `pub fn apply(layout: *const Layout, w: []f32, aside: []f32) void`
//! - `pub const Whole = struct`: a whole matrix's factor as it was made.
//! - `pub const Sweeps = struct`: a factor.
//!     - `pub fn whole(gpa: Allocator, structure: *const Structure, lower: Rows, upper: Rows, pivots: []const f64, products: u64) Allocator.Error!Sweeps`
//!     - `pub fn deinit(sweeps: *Sweeps, gpa: Allocator) void`
//!     - `pub fn layoutFor(sweeps: *Sweeps, gpa: Allocator, structure: *const Structure, pool: *exec.Pool, units: u32) Allocator.Error!*const Layout`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const Shares = @import("../sparse_lu/root.zig").team.Shares;
const Rows = @import("rows.zig").Rows;
const slices = @import("slices.zig");
const Sides = @import("sides.zig").Sides;
const Structure = @import("structure.zig").Structure;

/// One node's columns of L below the diagonal, by step; of a node above the
/// parts its own triangle's inverse too, by columns of places in it, its sign turned.
pub const Lists = struct {
    own: Rows = .{},
    inverse: Rows = .{},

    /// Frees both.
    pub fn deinit(lists: *Lists, gpa: Allocator) void {
        lists.own.deinit(gpa);
        lists.inverse.deinit(gpa);
        lists.* = undefined;
    }
};

/// The two sweeps cut into the sets of `shares`: going down L every set
/// after its branches, going up after what is over it.
pub const Layout = struct {
    /// Holds the shares; every set's sides have an arena of their own.
    arena: std.heap.ArenaAllocator,
    shares: Shares,
    /// One a set of `shares`; where one worker sweeps `alone`, the factor's own pair and no more.
    sides: []Sides,
    alone: bool,
    /// `1 / D`, the factor's.
    inverse: []const f32,

    /// `w = (L D U)^-1 w` in place, on this thread, with scratch as long as
    /// `w`. Asserts the vector's zero past the unknowns.
    pub fn apply(layout: *const Layout, w: []f32, aside: []f32) void {
        const n = layout.inverse.len;
        assert(w.len > n and w[n] == 0);
        for (layout.sides) |*sides| sides.rise(w, aside);
        slices.times(f32, w[0..n], layout.inverse, w[0..n]);
        var set = layout.sides.len;
        while (set > 0) {
            set -= 1;
            layout.sides[set].fall(w, aside);
        }
    }

    // ---- private ----

    fn deinit(layout: *Layout) void {
        if (!layout.alone) for (layout.sides) |*sides| sides.deinit();
        layout.arena.deinit();
        layout.* = undefined;
    }
};

/// A whole matrix's factor: its one pair of sweeps, and its rows, on whose pattern `thinned.refill` makes it again.
pub const Whole = struct { sides: [1]Sides, lower: Rows, upper: Rows };

/// A factor `L D U` with unit triangles.
pub const Sweeps = struct {
    /// `1 / D`.
    inverse: []f32,
    /// Per node of the tree; none for a whole matrix's factor, which has `alone`.
    lists: []Lists = &.{},
    alone: ?*Whole = null,
    layouts: std.ArrayList(Layout) = .empty,
    /// Twice the entries of L, what a direction is priced by whatever form
    /// the sweeps take, and the products its making took.
    entries: u32,
    products: u64,

    /// The factor of a whole matrix made by rows, its sweeps one worker's. Takes `lower` and `upper` over
    /// unless it fails. Caller owns the result and must `deinit` it with `gpa`.
    pub fn whole(gpa: Allocator, structure: *const Structure, lower: Rows, upper: Rows, pivots: []const f64, products: u64) Allocator.Error!Sweeps {
        const inverse = try gpa.alloc(f32, pivots.len);
        errdefer gpa.free(inverse);
        for (inverse, pivots) |*value, pivot| value.* = @floatCast(1 / pivot);
        const made = try gpa.create(Whole);
        errdefer gpa.destroy(made);
        made.* = .{ .sides = .{try .whole(gpa, structure.n, &lower, &upper)}, .lower = lower, .upper = upper };
        return .{ .inverse = inverse, .alone = made, .entries = @intCast(lower.others.items.len + upper.others.items.len), .products = products };
    }

    /// Frees the factor and its layouts, with the `gpa` they came from.
    pub fn deinit(sweeps: *Sweeps, gpa: Allocator) void {
        for (sweeps.layouts.items) |*layout| layout.deinit();
        sweeps.layouts.deinit(gpa);
        for (sweeps.lists) |*lists| lists.deinit(gpa);
        gpa.free(sweeps.lists);
        if (sweeps.alone) |made| {
            made.sides[0].deinit();
            made.lower.deinit(gpa);
            made.upper.deinit(gpa);
            gpa.destroy(made);
        }
        gpa.free(sweeps.inverse);
        sweeps.* = undefined;
    }

    /// The layout for `units` workers, made now by as many of `pool` if there
    /// is none. Valid until the next layout is made. Errors: `OutOfMemory`, the factor then as it was.
    /// Asserts that `units` is no more than the tree's parts and `pool`'s workers.
    pub fn layoutFor(sweeps: *Sweeps, gpa: Allocator, structure: *const Structure, pool: *exec.Pool, units: u32) Allocator.Error!*const Layout {
        for (sweeps.layouts.items) |*layout| if (layout.shares.units == units) return layout;
        assert(units >= 1 and units <= structure.tree.parts and units <= pool.workerCount());
        try sweeps.layouts.ensureUnusedCapacity(gpa, 1);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        var shares: Shares = try .init(arena.allocator(), &structure.tree, units);
        if (sweeps.alone) |made| {
            sweeps.layouts.appendAssumeCapacity(.{ .arena = arena, .shares = shares, .sides = &made.sides, .alone = true, .inverse = sweeps.inverse });
            return &sweeps.layouts.items[sweeps.layouts.items.len - 1];
        }
        const sides = try arena.allocator().alloc(Sides, shares.sets.len);
        const laid = try gpa.alloc(bool, sides.len);
        defer gpa.free(laid);
        @memset(laid, false);
        errdefer for (sides, laid) |*own, there| if (there) own.deinit();
        var laying: Laying = .{ .gpa = gpa, .structure = structure, .lists = sweeps.lists, .shares = &shares, .sides = sides, .laid = laid };
        if (units == 1) laying.work(0, 0) else pool.run(units, &laying, Laying.work);
        for (laid) |there| if (!there) return error.OutOfMemory;
        sweeps.layouts.appendAssumeCapacity(.{ .arena = arena, .shares = shares, .sides = sides, .alone = false, .inverse = sweeps.inverse });
        return &sweeps.layouts.items[sweeps.layouts.items.len - 1];
    }
};

/// One layout in the making. Every set is its owner's, and none waits.
const Laying = struct {
    gpa: Allocator,
    structure: *const Structure,
    lists: []const Lists,
    shares: *const Shares,
    sides: []Sides,
    laid: []bool,

    fn work(laying: *Laying, unit: u32, _: u32) void {
        for (laying.shares.sets, laying.sides, laying.laid) |*set, *own, *there| {
            if (set.owner != unit) continue;
            own.* = Sides.init(laying.gpa, laying.structure.n, &laying.structure.tree, set, laying.lists) catch continue;
            there.* = true;
        }
    }
};
