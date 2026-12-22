//! The one driver of a frequency sweep: `G + jwC` at one operating point,
//! factored and solved at every frequency, frequencies as lanes. A sweep's
//! drives (each a right-hand side of one entry, solved with `Y` or with
//! `Y^T`) in; per segment of frequencies the solutions, handed to the
//! analysis while they are in cache, out. AC, noise, two-port and AC
//! sensitivity sweeps differ only in their drives and in what they do with
//! a segment.
//!
//! The frequencies are cut into segments of one host chunk, whose planes
//! fit a core's cache on the bench's circuits, and dealt to the workers in
//! contiguous blocks. A worker's planes are allocated once, at its first
//! segment, and kept: every segment is laid out at the same lane count, a
//! short last one filled up with copies of the last frequency. Nothing of
//! one segment's factor reaches the next (`forget`), so a frequency's bytes
//! depend on its own values alone, not on the cut or the workers.
//! Cites: build brief 4.2 and 4.3; research round 5, `audit-linear/REPORT.md`
//! section 3, items 2 and 3 (noise and S-parameters held every frequency's
//! planes at once: 115 page faults a frequency, a third of the sweep);
//! docs/DECISIONS.md SO8.
//!
//! Contents:
//! - `pub const segment_lanes`: the frequencies one segment holds.
//! - `pub const Side = enum(u8)`, `pub const Drive = struct`: one right-hand side.
//! - `pub const Sweep = struct`: what one sweep factors and solves.
//! - `pub const Segment = struct`: the solutions of one segment.
//!     - `pub fn solution(segment: Segment, drive: usize) Split([]const f64)`
//! - `pub fn run(gpa: Allocator, pool: *exec.Pool, width: exec.Width, site: assembly.Site, sweep: Sweep, context: anytype, comptime publish: fn (@TypeOf(context), Segment) void) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const solver = @import("solver");
const assembly = @import("assembly");
const admittance = @import("admittance.zig");
const laneIndex = core.lanes.laneIndex;
const sparse_lu = solver.linear.sparse_lu;
const Split = sparse_lu.Split;

/// The frequencies one segment of a sweep holds: one host chunk of lanes
/// (`groups.lanes_per_chunk`), one group at the target's full width; a
/// constant, so the cut does not depend on the workers.
pub const segment_lanes = 64;

/// Which system a drive is solved with: `Y x = b`, or `Y^T x = b`.
pub const Side = enum(u8) { direct, transposed };

/// A right-hand side with one entry, `value` (real) at `row`.
pub const Drive = struct { side: Side = .direct, row: u32, value: f64 = 1 };

/// What one sweep factors and solves: the operating point `point` of
/// `points`, the pivot order its frequencies prefer (`order.zig`), their
/// angular frequencies, and the drives solved at each.
pub const Sweep = struct {
    points: admittance.Points,
    point: u32,
    order: *const sparse_lu.Symbolic,
    pivoting: sparse_lu.Pivoting,
    omega: []const f64,
    drives: []const Drive,
    /// Doubles of scratch each worker's `publish` finds in its segment.
    scratch: usize = 0,
};

/// One segment solved: frequencies `first .. first + count` of the sweep,
/// at lanes `0 .. count` of planes of `lanes` lanes.
pub const Segment = struct {
    first: usize,
    count: usize,
    lanes: usize,
    /// The drives' solutions, one after the other: `unknowns` rows each,
    /// then one of zeros for ground.
    solutions: Split([]const f64),
    unknowns: usize,
    /// The worker's own, undefined on entry.
    scratch: []f64,

    /// Drive `drive`'s solution: unknown `u` of lane `l` at `laneIndex(u, l, lanes)`, ground (zero) past the last.
    pub fn solution(segment: Segment, drive: usize) Split([]const f64) {
        const size = (segment.unknowns + 1) * segment.lanes;
        return .{ .re = segment.solutions.re[drive * size ..][0..size], .im = segment.solutions.im[drive * size ..][0..size] };
    }
};

/// One worker's planes, kept from segment to segment. On its own cache
/// line, since workers write theirs at once.
const Worker = struct {
    ready: bool align(std.atomic.cache_line) = false,
    solo: exec.Pool = undefined,
    values: Split([]f64) = undefined,
    solutions: Split([]f64) = undefined,
    scratch: []f64 = &.{},
    numeric: sparse_lu.ComplexNumeric = undefined,

    fn init(worker: *Worker, gpa: Allocator, io: std.Io, sweep: Sweep, lanes: u32) !void {
        assert(!worker.ready);
        const n: usize = sweep.order.n;
        worker.solo = try .init(gpa, io, 1);
        errdefer worker.solo.deinit(gpa);
        worker.values = try sparse_lu.allocatePlane(gpa, .complex, @as(usize, sweep.points.conductance_slots) * lanes);
        errdefer sparse_lu.freePlane(gpa, worker.values);
        worker.solutions = try sparse_lu.allocatePlane(gpa, .complex, sweep.drives.len * (n + 1) * lanes);
        errdefer sparse_lu.freePlane(gpa, worker.solutions);
        worker.scratch = try gpa.alloc(f64, sweep.scratch);
        errdefer gpa.free(worker.scratch);
        worker.numeric = try .init(gpa, lanes);
        worker.ready = true;
    }

    fn deinit(worker: *Worker, gpa: Allocator) void {
        if (!worker.ready) return;
        worker.numeric.deinit(gpa);
        gpa.free(worker.scratch);
        sparse_lu.freePlane(gpa, worker.solutions);
        sparse_lu.freePlane(gpa, worker.values);
        worker.solo.deinit(gpa);
        worker.ready = false;
    }
};

/// Factors and solves every frequency of `sweep` on `pool` at `width` and
/// calls `publish(context, segment)` once per segment, on the worker that
/// solved it and in no order: it may write only what belongs to the
/// segment's frequencies. Opens the regions `assemble`, `factor`, `solve`
/// and `output` (`publish`) of `site`'s query. Returns whether every
/// frequency had a factor; the solutions of one that had none are garbage.
/// Allocates each worker's planes from `gpa`, which must be safe to use
/// from every worker, and frees them before it returns. Errors:
/// `OutOfMemory`, after which some segments were not published.
/// Asserts at least one frequency and one drive inside the system.
pub fn run(gpa: Allocator, pool: *exec.Pool, width: exec.Width, site: assembly.Site, sweep: Sweep, context: anytype, comptime publish: fn (@TypeOf(context), Segment) void) Allocator.Error!bool {
    assert(sweep.omega.len >= 1);
    assert(sweep.drives.len >= 1);
    for (sweep.drives) |drive| assert(drive.row < sweep.order.n);
    const segment_count: u32 = @intCast(@divCeil(sweep.omega.len, segment_lanes));
    const workers = try gpa.alloc(Worker, pool.workerCount());
    defer gpa.free(workers);
    @memset(workers, .{});
    defer for (workers) |*worker| worker.deinit(gpa);
    // Per segment: some frequency had no factor; memory ran out.
    const flags = try gpa.alloc(bool, 2 * @as(usize, segment_count));
    defer gpa.free(flags);
    @memset(flags, false);

    const Shared = struct {
        gpa: Allocator,
        width: exec.Width,
        site: assembly.Site,
        sweep: Sweep,
        workers: []Worker,
        singular: []bool,
        failed: []bool,
        context: @TypeOf(context),

        fn segment(shared: *const @This(), index: u32, at: u32) void {
            const worker = &shared.workers[at];
            solve(shared.gpa, shared.width, shared.site, shared.sweep, worker, index, at, &shared.singular[index], shared.context, publish) catch {
                shared.failed[index] = true;
            };
        }
    };
    const shared: Shared = .{ .gpa = gpa, .width = width, .site = site, .sweep = sweep, .workers = workers, .singular = flags[0..segment_count], .failed = flags[segment_count..], .context = context };
    pool.run(segment_count, &shared, Shared.segment);
    if (std.mem.findScalar(bool, shared.failed, true) != null) return error.OutOfMemory;
    return std.mem.findScalar(bool, shared.singular, true) == null;
}

// ---- private ----

/// Segment `index` of `sweep` on `worker`'s planes, its regions charged to
/// worker `at`. Errors: `OutOfMemory`, or what a pool that cannot start gives.
fn solve(gpa: Allocator, width: exec.Width, shared_site: assembly.Site, sweep: Sweep, worker: *Worker, index: u32, at: u32, singular: *bool, context: anytype, comptime publish: fn (@TypeOf(context), Segment) void) !void {
    const n: usize = sweep.order.n;
    const first = @as(usize, index) * segment_lanes;
    const count = @min(segment_lanes, sweep.omega.len - first);
    // Every segment of the sweep at one lane count, so the planes stay.
    const lanes: usize = @min(segment_lanes, sweep.omega.len);
    assert(count >= 1 and count <= lanes);
    var site = shared_site;
    site.worker = at;

    const assembled = probe.begin(site.io);
    if (!worker.ready) try worker.init(gpa, site.io, sweep, @intCast(lanes));
    var omega: [segment_lanes]f64 = @splat(sweep.omega[first + count - 1]);
    @memcpy(omega[0..count], sweep.omega[first..][0..count]);
    admittance.fillPoint(sweep.points, sweep.point, omega[0..lanes], worker.values);
    @memset(worker.solutions.re, 0);
    @memset(worker.solutions.im, 0);
    for (sweep.drives, 0..) |drive, which| {
        @memset(worker.solutions.re[(which * (n + 1) + drive.row) * lanes ..][0..lanes], drive.value);
    }
    probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, sweep.points.conductance_slots + sweep.drives.len * n) * count);

    const factored = probe.begin(site.io);
    worker.numeric.forget(gpa);
    const pairs = try sparse_lu.factor(sweep.order, &worker.numeric, .{ .re = worker.values.re, .im = worker.values.im }, sweep.pivoting, gpa, &worker.solo, width);
    probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);

    const solved = probe.begin(site.io);
    for (sweep.drives, 0..) |drive, which| {
        const rhs: Split([]f64) = .{ .re = worker.solutions.re[which * (n + 1) * lanes ..][0 .. n * lanes], .im = worker.solutions.im[which * (n + 1) * lanes ..][0 .. n * lanes] };
        switch (drive.side) {
            .direct => sparse_lu.solve(&worker.numeric, rhs, &worker.solo, width),
            .transposed => sparse_lu.solveTransposed(&worker.numeric, rhs, &worker.solo, width),
        }
    }
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, sweep.drives.len * count);

    const published = probe.begin(site.io);
    publish(context, .{
        .first = first,
        .count = count,
        .lanes = lanes,
        .solutions = .{ .re = worker.solutions.re, .im = worker.solutions.im },
        .unknowns = n,
        .scratch = worker.scratch,
    });
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, sweep.drives.len * n * count * 2 * @sizeOf(f64));
    singular.* = std.mem.findScalar(bool, worker.numeric.singular[0..count], true) != null;
}

// ---- tests ----

const testing = std.testing;

test "every frequency of a sweep satisfies its own system, whatever the workers, and a short last segment too" {
    // Oracle: the residual of `(G + jwC) x = b` and of its transpose, recomputed from G
    // and C by a plain loop, per frequency and drive; and one worker's solutions bit for bit
    // on three. A ladder of 9 nodes with a conductance and a capacitor each, the second of
    // two operating points, 1, 64, 65 and 200 frequencies.
    const gpa = testing.allocator;
    const n = 9;
    var rows: [3 * n]core.UnknownId = undefined;
    var columns: [3 * n]core.UnknownId = undefined;
    var g_dense: [n * n]f64 = @splat(0);
    var c_dense: [n * n]f64 = @splat(0);
    var entries: usize = 0;
    for (0..n) |node| {
        for ([_]?usize{ node, if (node > 0) node - 1 else null, if (node + 1 < n) node + 1 else null }) |maybe| if (maybe) |other| {
            rows[entries] = .from(node);
            columns[entries] = .from(other);
            entries += 1;
            // Off the diagonal the two directions differ, so the transpose is another system.
            const at: f64 = @floatFromInt(node * n + other);
            g_dense[node * n + other] = if (node == other) 4 + 0.1 * at else -1 - 0.01 * at;
            if (node == other) c_dense[node * n + other] = 1e-3 * (1 + at);
        };
    }
    var assembly_ = try core.pattern.build(gpa, n, rows[0..entries], columns[0..entries]);
    defer assembly_.deinit(gpa);
    const pattern = assembly_.pattern;
    var conductance: [2 * 3 * n]f64 = undefined;
    var capacitance: [2 * n]f64 = undefined;
    var capacitance_slots: [n]u32 = undefined;
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        conductance[2 * slot] = std.math.nan(f64);
        conductance[2 * slot + 1] = g_dense[row * n + column];
        if (row != column) continue;
        capacitance_slots[column] = @intCast(slot);
        capacitance[2 * column] = std.math.nan(f64);
        capacitance[2 * column + 1] = c_dense[row * n + column];
    };
    var order: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer order.deinit(gpa);
    const drives = [_]Drive{ .{ .row = 2, .value = 3 }, .{ .side = .transposed, .row = 7 } };
    for ([_]usize{ 1, segment_lanes, segment_lanes + 1, 200 }) |count| {
        const omega = try gpa.alloc(f64, count);
        defer gpa.free(omega);
        for (omega, 0..) |*w, index| w.* = 10 * @as(f64, @floatFromInt(index + 1));
        const size = drives.len * n * count * 2;
        const kept = try gpa.alloc(f64, 2 * size);
        defer gpa.free(kept);
        const Keep = struct {
            fn publish(out: []f64, segment: Segment) void {
                for (0..drives.len) |drive| for (0..n) |unknown| for (0..segment.count) |lane| {
                    const at = 2 * ((segment.first + lane) * drives.len * n + drive * n + unknown);
                    out[at] = segment.solution(drive).re[laneIndex(unknown, lane, segment.lanes)];
                    out[at + 1] = segment.solution(drive).im[laneIndex(unknown, lane, segment.lanes)];
                };
            }
        };
        for ([_]u32{ 1, 3 }, 0..) |workers, which| {
            var pool: exec.Pool = try .init(gpa, testing.io, workers);
            defer pool.deinit(gpa);
            var ledger: probe.Ledger = try .init(gpa, workers, 1);
            defer ledger.deinit(gpa);
            const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };
            const whole = try run(gpa, &pool, .w8, site, .{
                .points = .{ .point_count = 2, .conductance_slots = pattern.slotCount(), .conductance = conductance[0 .. 2 * pattern.slotCount()], .capacitance = &capacitance, .capacitance_slots = &capacitance_slots },
                .point = 1,
                .order = &order,
                .pivoting = .of(.{}),
                .omega = omega,
                .drives = &drives,
            }, kept[which * size ..][0..size], Keep.publish);
            try testing.expect(whole);
        }
        try testing.expectEqualSlices(u64, @ptrCast(kept[0..size]), @ptrCast(kept[size..]));
        for (omega, 0..) |w, frequency| for (drives, 0..) |drive, which| for (0..n) |row| {
            var residual: std.math.Complex(f64) = .init(if (row == drive.row) -drive.value else 0, 0);
            for (0..n) |column| {
                const at = if (drive.side == .direct) row * n + column else column * n + row;
                const x = kept[2 * (frequency * drives.len * n + which * n + column) ..][0..2];
                residual = residual.add(std.math.Complex(f64).init(g_dense[at], w * c_dense[at]).mul(.init(x[0], x[1])));
            }
            try testing.expect(residual.magnitude() <= 1e-13);
        };
    }
}
