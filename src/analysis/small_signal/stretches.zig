//! A sweep's frequencies cut into stretches whose factors fit a core's cache:
//! one operating point of a linearised circuit, its frequencies and a
//! function in; the function called once a stretch, on one worker, with
//! `G + jwC` at the stretch's frequencies factored there as the lanes of one
//! complex factor on `G`'s own pivot order, out. The cut hangs on the circuit
//! alone and a frequency's bytes on its own values, so neither hangs on the
//! workers. Its stages are regions of the analysis that asks: the order
//! (`factor`), and of each stretch the admittances (`assemble`) and the factor.
//! Cites: build brief 4.5; docs/DECISIONS.md SS3 (the order), SS14 (the cut) and SS16.
//!
//! Contents:
//! - `pub const Stretch = struct`: some adjacent frequencies, their factors and what works on them.
//! - `pub fn run(gpa: Allocator, context: anytype, linearized: anytype, point: usize, hertz: []const f64, shared: anytype, comptime body: fn (@TypeOf(shared), Stretch) Allocator.Error!void) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const assembly = @import("assembly");
const exec = @import("exec");
const probe = @import("probe");
const solver = @import("solver");
const admittance = @import("admittance.zig");
const Order = @import("order.zig").Order;
const sparse_lu = solver.linear.sparse_lu;

/// Some adjacent frequencies of a sweep, and what works on them: one worker, in whose cache their factors are.
pub const Stretch = struct {
    /// That worker's memory, in its cache from the stretch before, and the caller's behind it.
    gpa: Allocator,
    /// The first of them in the sweep, and how many they are.
    first: usize,
    count: u32,
    /// Their factors, a lane each.
    numeric: *sparse_lu.ComplexNumeric,
    /// Of that worker alone.
    pool: *exec.Pool,
    width: exec.Width,
    /// Its regions are charged to that worker.
    site: assembly.Site,
};

/// The most frequencies a stretch holds, one host chunk of lanes (`groups.lanes_per_chunk`), and the bytes its factors
/// stay under, a quarter of a core's second cache; constants, so the cut depends on neither the machine nor the workers.
const count_max = 64;
const bytes_max = 128 << 10;

/// Calls `body(shared, stretch)` for every stretch of the frequencies `hertz` at operating point `point` of `linearized`,
/// on the workers of the context's pool, several at once: a body writes what is its frequencies' alone. Whether every
/// frequency had a factor; one without has no number. `context` is an analysis's own. Errors: `OutOfMemory`, a body's too.
/// Asserts a sparse factor and a frequency.
pub fn run(gpa: Allocator, context: anytype, linearized: anytype, point: usize, hertz: []const f64, shared: anytype, comptime body: fn (@TypeOf(shared), Stretch) Allocator.Error!void) Allocator.Error!bool {
    const site = context.site;
    const symbolic = context.linear.member.sparse_lu.symbolic;
    assert(hertz.len >= 1);
    // The count holds a diagonal for every unknown.
    assert(symbolic.counts.nonzeros >= 1);
    const length: usize = @intCast(std.math.clamp(bytes_max / (8 * 16 * symbolic.counts.nonzeros) * 8, 8, count_max));
    const stretches = std.math.divCeil(usize, hertz.len, length) catch unreachable;
    const flags = try gpa.alloc(bool, 2 * stretches);
    defer gpa.free(flags);
    @memset(flags, false);
    const buffers = try gpa.alloc([]align(64) u8, context.pool.workerCount());
    defer gpa.free(buffers);
    @memset(buffers, &.{});
    defer for (buffers) |buffer| gpa.free(buffer);

    const ordered = probe.begin(site.io, site.ledger);
    var order: Order = try .init(gpa, symbolic, linearized.conductance(), point, linearized.lane_count, context.accuracy, context.pool);
    defer order.deinit(gpa);
    probe.end(ordered, site.io, site.ledger, site.worker, site.query, .factor, context.system.conductance.pattern.slotCount());

    const Job = struct {
        gpa: Allocator,
        /// Per worker the memory of a stretch whose frequencies all replay the order, asked for with its first one.
        buffers: [][]align(64) u8,
        context: @TypeOf(context),
        linearized: @TypeOf(linearized),
        point: u32,
        order: *const Order,
        hertz: []const f64,
        length: usize,
        shared: @TypeOf(shared),
        /// Per stretch: some frequency had no factor; memory ran out.
        singular: []bool,
        failed: []bool,

        fn stretch(job: *const @This(), index: u32, worker: u32) void {
            job.solve(index, worker) catch {
                job.failed[index] = true;
            };
        }

        fn solve(job: *const @This(), index: u32, worker: u32) !void {
            const system = job.context.system;
            const slots: usize = system.conductance.pattern.slotCount();
            if (job.buffers[worker].len == 0) {
                // The matrix, its factors, their work, what the body solves for, and some tables a lane.
                const entries = slots + @as(usize, @intCast(job.order.symbolic().counts.nonzeros)) + 2 * (@as(usize, system.unknown_count) + 1);
                job.buffers[worker] = try job.gpa.alignedAlloc(u8, .@"64", 2 * @sizeOf(f64) * @min(job.length, job.hertz.len) * entries + (8 << 10));
            }
            var buffered: std.heap.BufferFirstAllocator = .init(job.buffers[worker], job.gpa);
            const memory = buffered.allocator();
            const first = index * job.length;
            const count: u32 = @intCast(@min(job.length, job.hertz.len - first));
            var solo: exec.Pool = try .init(memory, job.context.site.io, 1);
            defer solo.deinit(memory);
            var own = job.context.site;
            own.worker = worker;

            const assembled = probe.begin(own.io, own.ledger);
            const values = try sparse_lu.allocatePlane(memory, .complex, slots * count);
            defer sparse_lu.freePlane(memory, values);
            var points: [count_max]u32 = @splat(job.point);
            var omega: [count_max]f64 = undefined;
            for (omega[0..count], job.hertz[first..][0..count]) |*w, f| w.* = 2 * std.math.pi * f;
            admittance.fill(.{
                .point_count = job.linearized.lane_count,
                .conductance_slots = @intCast(slots),
                .conductance = job.linearized.conductance(),
                .capacitance = job.linearized.capacitance(),
                .capacitance_slots = system.capacitance_slots,
                .delays = system.delays,
            }, points[0..count], omega[0..count], values);
            probe.end(assembled, own.io, own.ledger, worker, own.query, .assemble, @as(u64, slots) * count);

            const factored = probe.begin(own.io, own.ledger);
            var numeric: sparse_lu.ComplexNumeric = try .init(memory, count);
            defer numeric.deinit(memory);
            const pairs = try sparse_lu.factor(job.order.symbolic(), &numeric, .{ .re = values.re, .im = values.im }, .of(job.context.accuracy), memory, &solo, job.context.width);
            probe.end(factored, own.io, own.ledger, worker, own.query, .factor, pairs);
            job.singular[index] = std.mem.findScalar(bool, numeric.singular, true) != null;

            try body(job.shared, .{ .gpa = memory, .first = first, .count = count, .numeric = &numeric, .pool = &solo, .width = job.context.width, .site = own });
        }
    };
    const job: Job = .{ .gpa = gpa, .buffers = buffers, .context = context, .linearized = linearized, .point = @intCast(point), .order = &order, .hertz = hertz, .length = length, .shared = shared, .singular = flags[0..stretches], .failed = flags[stretches..] };
    context.pool.run(@intCast(stretches), &job, Job.stretch);
    if (std.mem.findScalar(bool, job.failed, true) != null) return error.OutOfMemory;
    return std.mem.findScalar(bool, job.singular, true) == null;
}
