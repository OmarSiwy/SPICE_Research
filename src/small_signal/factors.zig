//! The factors a small-signal sweep solves with: one operating point of a
//! linearised circuit and a sweep of frequencies in; `G + jwC` at each,
//! factored as the lanes of one complex factor on `G`'s own pivot order, out.
//! Its stages are regions of the analysis that asks: the planes
//! (`schedule`), the order (`factor`), the admittances (`assemble`), the
//! factor (`factor`).
//! Cites: build brief 4.5; docs/DECISIONS.md (a lane's frequencies are the lanes of one factor).
//!
//! Contents:
//! - `pub const Factors = struct`
//!     - `pub fn init(factors: *Factors, gpa: Allocator, context: anytype, linearized: anytype, lane: usize, sweep: Sweep) Allocator.Error!void`
//!     - `pub fn deinit(factors: *Factors, gpa: Allocator) void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const probe = @import("probe");
const solver = @import("solver");
const admittance = @import("admittance.zig");
const Order = @import("order.zig").Order;
const Sweep = @import("sweep.zig").Sweep;
const sparse_lu = solver.linear.sparse_lu;

/// One lane's complex factors, lane `f` of `numeric` at `hertz[f]`.
pub const Factors = struct {
    hertz: []f64,
    /// The same in radians a second.
    omega: []f64,
    /// `numeric` points into it (the planes borrow its structure), so a `Factors` stays where it was made.
    order: Order,
    numeric: sparse_lu.ComplexNumeric,

    /// Factors `G + jwC` of lane `lane` of `linearized` at every frequency of `sweep` into `factors`, in
    /// place; a frequency without a factor is flagged in `numeric.singular`. `context` is an analysis's
    /// own. Caller must `deinit` it with `gpa`. Errors: `OutOfMemory`. Asserts a sparse factor.
    pub fn init(factors: *Factors, gpa: Allocator, context: anytype, linearized: anytype, lane: usize, sweep: Sweep) Allocator.Error!void {
        const site = context.site;
        const system = context.system;
        const count = linearized.lane_count;
        const frequencies = sweep.count();
        const slots: usize = system.conductance.pattern.slotCount();

        const gathered = probe.begin(site.io, site.ledger);
        const point_of_lane = try gpa.alloc(u32, frequencies);
        defer gpa.free(point_of_lane);
        factors.hertz = try gpa.alloc(f64, frequencies);
        errdefer gpa.free(factors.hertz);
        factors.omega = try gpa.alloc(f64, frequencies);
        errdefer gpa.free(factors.omega);
        const values = try sparse_lu.allocatePlane(gpa, .complex, slots * frequencies);
        defer sparse_lu.freePlane(gpa, values);
        factors.numeric = try .init(gpa, frequencies);
        errdefer factors.numeric.deinit(gpa);
        @memset(point_of_lane, @intCast(lane));
        for (factors.hertz, factors.omega, 0..) |*f, *w, index| {
            f.* = sweep.frequency(@intCast(index));
            w.* = 2 * std.math.pi * f.*;
        }
        probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, frequencies);

        const ordered = probe.begin(site.io, site.ledger);
        factors.order = try .init(gpa, context.linear.member.sparse_lu.symbolic, linearized.conductance(), lane, count, context.accuracy, context.pool);
        errdefer factors.order.deinit(gpa);
        probe.end(ordered, site.io, site.ledger, site.worker, site.query, .factor, slots);

        const assembled = probe.begin(site.io, site.ledger);
        admittance.fill(.{
            .point_count = count,
            .conductance_slots = @intCast(slots),
            .conductance = linearized.conductance(),
            .capacitance = linearized.capacitance(),
            .capacitance_slots = system.capacitance_slots,
            .delays = system.delays,
        }, point_of_lane, factors.omega, values);
        probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots) * frequencies);

        const factored = probe.begin(site.io, site.ledger);
        const pairs = try sparse_lu.factor(factors.order.symbolic(), &factors.numeric, .{ .re = values.re, .im = values.im }, .of(context.accuracy), gpa, context.pool, context.width);
        probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
    }

    /// Frees what `init` allocated, with the same `gpa`.
    pub fn deinit(factors: *Factors, gpa: Allocator) void {
        gpa.free(factors.hertz);
        gpa.free(factors.omega);
        factors.numeric.deinit(gpa);
        factors.order.deinit(gpa);
        factors.* = undefined;
    }
};
