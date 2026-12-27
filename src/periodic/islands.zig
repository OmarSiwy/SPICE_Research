//! Harmonic balance beside nodes that only capacitors hold: the circuit, its guess's charges and the samples' planes in; the equation that says
//! where such an island stands out. Its currents sum to nothing at every instant whatever its volts, so over a period nothing says its level, and the
//! matrix of the mean has no factor. At every sample its charge is then the guess's, in the place of one of its rows, as at rest
//! (`operating_point.charged`); what that row had said is kept, and the balance is judged by it: a current into an island has no period.
//! Cites: docs/DECISIONS.md C19, C20.
//!
//! Contents:
//! - `pub const Islands = struct`: those of one balance.
//!     - `pub fn init(islands: *Islands, gpa: Allocator, context: anytype, siemens: []const f64, charges: []const f64, samples: u32) Allocator.Error!bool`
//!     - `pub fn deinit(islands: *Islands, gpa: Allocator) void`
//!     - `pub fn fill(islands: *Islands, siemens: []const f64, farads: []const f64) void`
//!     - `pub fn close(islands: *Islands, charges: []const f64, rhs: []f64) void`
//!     - `pub fn sums(islands: *const Islands, plane: []const f64, out: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const sparse_lu = @import("solver").linear.sparse_lu;
const operating_point = @import("operating_point");
const none = operating_point.adrift.no_island;

/// The islands of one harmonic balance. A plane holds every row's samples, `[row * samples + sample]`.
pub const Islands = struct {
    /// Holds all but `symbolic`.
    arena: std.heap.ArenaAllocator,
    samples: u32,
    island_of: []const u32,
    closed: operating_point.Closed,
    symbolic: sparse_lu.Symbolic,
    /// Per replaced row the island's charge in coulombs, and the capacitance the row is divided by.
    charge: []f64,
    scale: []f64,
    /// The period's mean of `G` with the charges in it, on `closed.pattern`.
    conductance: []f64,
    /// The slots of `C` whose rows stay, where each lies in `closed.pattern`, and its mean.
    stays: []const u32,
    slots: []const u32,
    capacitance: []f64,
    /// The right-hand side as the circuit's own rows have it.
    kept: []f64,

    /// Finds those of the circuit, whatever its volts, with the charge that `charges` has in the mean over the samples; `siemens` is one lane's `G`.
    /// False, with nothing to free, where there is none or one has no capacitor. Errors: `OutOfMemory`.
    pub fn init(islands: *Islands, gpa: Allocator, context: anytype, siemens: []const f64, charges: []const f64, samples: u32) Allocator.Error!bool {
        const system = context.system;
        const n: usize = system.unknown_count;
        assert(charges.len == n * samples);
        islands.arena = .init(gpa);
        var made = false;
        defer if (!made) islands.arena.deinit();
        const arena = islands.arena.allocator();
        const found = try operating_point.adrift.islandsOf(gpa, context.circuit, system.voltage, context.pool, context.site, null);
        defer gpa.free(found);
        if (std.mem.allEqual(u32, found, none)) return false;
        const c = system.capacitance.pattern;
        islands.samples = samples;
        islands.island_of = try arena.dupe(u32, found);
        islands.scale = try arena.alloc(f64, n);
        islands.closed = try .init(arena, system.conductance.pattern, c, siemens, found, islands.scale);
        islands.symbolic = sparse_lu.Symbolic.init(gpa, islands.closed.pattern, .minimum_degree) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.StructurallySingular => return false,
        };
        defer if (!made) islands.symbolic.deinit(gpa);

        var stays: std.ArrayList(u32) = try .initCapacity(arena, c.slotCount());
        var slots: std.ArrayList(u32) = try .initCapacity(arena, c.slotCount());
        for (c.row_of, system.capacitance_slots, 0..) |row, slot, own| if (!islands.closed.replaced[row.index()]) {
            stays.appendAssumeCapacity(@intCast(own));
            slots.appendAssumeCapacity(islands.closed.slots[slot]);
        };
        islands.stays = stays.items;
        islands.slots = slots.items;
        islands.capacitance = try arena.alloc(f64, stays.items.len);
        islands.conductance = try arena.alloc(f64, islands.closed.pattern.slotCount());
        islands.kept = try arena.alloc(f64, charges.len);
        islands.charge = try arena.alloc(f64, n);
        @memset(islands.charge, 0);
        for (found, 0..) |island, row| if (island != none) {
            for (charges[row * samples ..][0..samples]) |q| islands.charge[islands.closed.row_of_island[island]] += q / @as(f64, @floatFromInt(samples));
        };
        made = true;
        return true;
    }

    /// Frees what `init` allocated, with the same `gpa`.
    pub fn deinit(islands: *Islands, gpa: Allocator) void {
        islands.symbolic.deinit(gpa);
        islands.arena.deinit();
        islands.* = undefined;
    }

    /// The period's means `siemens` and `farads` into `conductance` and `capacitance`, and the `scale` of what follows.
    pub fn fill(islands: *Islands, siemens: []const f64, farads: []const f64) void {
        islands.closed.fill(siemens, farads, islands.scale, islands.conductance);
        for (islands.capacitance, islands.stays) |*value, own| value.* = farads[own];
    }

    /// Keeps `rhs` and writes into its replaced rows, in volts, the charge an island misses by `charges`.
    pub fn close(islands: *Islands, charges: []const f64, rhs: []f64) void {
        @memcpy(islands.kept, rhs);
        islands.sums(charges, rhs);
        for (islands.closed.replaced, islands.charge, islands.scale, 0..) |is, charge, farads, row| if (is) {
            for (rhs[row * islands.samples ..][0..islands.samples]) |*right| right.* = charge / farads - right.*;
        };
    }

    /// Writes into the replaced rows of `out` the sums of `plane`, charges or their slopes along a step, over their islands, each over its `scale`.
    pub fn sums(islands: *const Islands, plane: []const f64, out: []f64) void {
        const samples = islands.samples;
        assert(plane.len == out.len and plane.len == islands.island_of.len * samples);
        for (islands.closed.replaced, 0..) |is, row| if (is) @memset(out[row * samples ..][0..samples], 0);
        for (islands.island_of, 0..) |island, row| if (island != none) {
            const into = islands.closed.row_of_island[island];
            for (out[into * samples ..][0..samples], plane[row * samples ..][0..samples]) |*sum, q| sum.* += q / islands.scale[into];
        };
    }
};
