//! The host's rows of a machine file: this machine's processor in; its
//! identity, stream rate, sparse factor's pair price, width and thread
//! gain, and each device model's evaluation rows out, each measured through
//! the core's own code (the sum kernel, the sparse LU, the device stage of
//! the spine), never a stand-in.
//! Cites: build brief 4.9 ("Machine file": per host, sockets, memory
//! channels, NUMA nodes, thread-scaling rows, the measured lane width per
//! kernel); docs/REQUESTS.md request 18.
//!
//! Contents:
//! - `pub const Sizes = struct`: what the host part times, and how often.
//! - `pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, sizes: Sizes) !Host`
//! - `pub fn passTime(gpa: Allocator, io: std.Io, kind: device.Kind, count: u32, pool: *exec.Pool, width: exec.Width, repeats: u32) !timing.Timed`
//! - `pub const pivoting`: the pivot thresholds every timed factor uses.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const solver = @import("solver");
const assembly = @import("assembly");
const plan = @import("plan");
const timing = @import("timing.zig");
const problems = @import("problems.zig");
const hardware = @import("hardware.zig");
const machine = plan.machine;
const Host = machine.Host;
const Known = machine.Known;
const sparse_lu = solver.linear.sparse_lu;

/// What the host part times, and how often.
pub const Sizes = struct {
    /// Instances per evaluation pass, ascending: one row of each model per count.
    instances: []const u32,
    /// The side of the grid whose factor sets the thin fronts' pair price; its fronts are not wide.
    factor_side: u32,
    /// Unknowns of the clique whose factor sets the wide fronts' pair price: twice `sparse_lu.wide_front`, so that most pairs are wide.
    factor_front: u32,
    /// Elements of each of the three columns of the stream kernel.
    stream_elements: usize,
    /// Timed runs of each measurement.
    repeats: u32,
    /// Timed runs a short pass of a model may take: a shared host disturbs it more.
    short_repeats: u32,
};

/// SPICE's pivot thresholds (`pivrel`, `pivtol`): every factor the
/// calibration times uses them, as a session at default accuracy does.
pub const pivoting: sparse_lu.Pivoting = .{ .relative = 1e-3, .absolute = 1e-13 };

/// Lanes the factor's width is chosen on: one group of the widest width.
const width_lanes = 8;
/// The most instances a model's width is chosen on.
const width_instances = 1000;
/// Instances from which a pass is long, and repeats `Sizes.repeats` times.
const long_instances = 100_000;

/// Measures the host: its identity from the operating system, then every
/// rate on its own cores. Every slice of the result lives in `arena`;
/// `gpa` holds nothing on return.
/// Errors: allocation, a pool that does not start, a production card VerA refuses.
/// Asserts that the sizes ascend.
pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, sizes: Sizes) !Host {
    if (std.debug.runtime_safety) for (sizes.instances[0 .. sizes.instances.len - 1], sizes.instances[1..]) |lower, upper| assert(lower < upper);
    assert(sizes.repeats >= 1);
    const cpuinfo = hardware.cpuinfo(gpa, io);
    defer if (cpuinfo) |text| gpa.free(text);
    const cores = hardware.coreCount(cpuinfo);
    var all: exec.Pool = try .init(gpa, io, cores);
    defer all.deinit(gpa);
    var one: exec.Pool = try .init(gpa, io, 1);
    defer one.deinit(gpa);
    return .{
        .name = try hardware.cpuName(arena, cpuinfo),
        .cores = .{ .value = cores, .evidence = .measured },
        .sockets = if (cpuinfo) |text| sockets(text) else null,
        .numa_nodes = numaNodes(io),
        .stream_gigabytes_per_second = try stream(gpa, io, &all, sizes),
        .factor = try factor(gpa, arena, io, &one, &all, sizes),
        .models = try models(gpa, arena, io, &one, &all, sizes),
    };
}

/// One evaluation pass of `count` instances of `kind` on `pool` at `width`:
/// the spine's device stage (`assembly.linearize`, every value plane, the
/// limiting kernels of a limiting model included) on one lane, timed
/// `repeats` times.
/// Errors: allocation and a production card VerA refuses.
pub fn passTime(gpa: Allocator, io: std.Io, kind: device.Kind, count: u32, pool: *exec.Pool, width: exec.Width, repeats: u32) !timing.Timed {
    var circuit = try problems.models(gpa, kind, count);
    defer circuit.deinit();
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var stage: assembly.Stage = try .init(gpa, &circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    const x = try problems.unknownPlane(gpa, layout.entry_count, 0x0e1a + count);
    defer gpa.free(x);
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), 1);
    defer ledger.deinit(gpa);
    assembly.seedLimits(&circuit, layout, &stage, x, pool);
    const Pass = struct {
        circuit: *const core.circuit.Circuit,
        layout: assembly.Layout,
        stage: *assembly.Stage,
        x: []const f64,
        pool: *exec.Pool,
        width: exec.Width,
        site: assembly.Site,

        fn run(pass: *const @This()) error{}!void {
            for (std.enums.values(core.circuit.ValuePlane)) |plane| {
                assembly.linearize(plane, pass.circuit, pass.layout, pass.stage, pass.x, pass.pool, pass.width, pass.site);
            }
        }
    };
    const pass: Pass = .{
        .circuit = &circuit,
        .layout = layout,
        .stage = &stage,
        .x = x,
        .pool = pool,
        .width = width,
        .site = .{ .io = io, .ledger = &ledger, .worker = 0, .query = .from(0) },
    };
    return timing.time(io, repeats, &pass, Pass.run);
}

// ---- private ----

/// Distinct `physical id` values of `/proc/cpuinfo`, or null when it lists none.
fn sockets(text: []const u8) ?Known(u32) {
    var seen: std.bit_set.Integer(256) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "physical id")) continue;
        const colon = std.mem.findScalar(u8, line, ':') orelse continue;
        const id = std.fmt.parseInt(u8, std.mem.trim(u8, line[colon + 1 ..], " \t"), 10) catch continue;
        seen.set(id);
    }
    const count: u32 = @intCast(seen.count());
    return if (count == 0) null else .{ .value = count, .evidence = .measured };
}

/// The `node<N>` directories of `/sys/devices/system/node`, or null when
/// the system does not list them.
fn numaNodes(io: std.Io) ?Known(u32) {
    var directory = std.Io.Dir.openDirAbsolute(io, "/sys/devices/system/node", .{ .iterate = true }) catch return null;
    defer directory.close(io);
    var count: u32 = 0;
    var entries = directory.iterate();
    while (entries.next(io) catch return null) |entry| {
        const digits = if (std.mem.startsWith(u8, entry.name, "node")) entry.name["node".len..] else continue;
        _ = std.fmt.parseInt(u32, digits, 10) catch continue;
        count += 1;
    }
    return if (count == 0) null else .{ .value = count, .evidence = .measured };
}

/// The rate of the core's two-column sum on every core, counting the
/// stream's own bytes: two columns read and one written per element.
fn stream(gpa: Allocator, io: std.Io, pool: *exec.Pool, sizes: Sizes) !Known(f64) {
    const K = kernel.sum.Sum(2);
    const n = sizes.stream_elements;
    const columns = try gpa.alloc(f64, 3 * n);
    defer gpa.free(columns);
    for (columns, 0..) |*value, index| value.* = @floatFromInt(index % 1024);
    const Stream = struct {
        pool: *exec.Pool,
        args: exec.HostArgs(K),
        fn run(work: *const @This()) error{}!void {
            exec.map(K, work.pool, exec.width_suggested, work.args);
        }
    };
    const work: Stream = .{ .pool = pool, .args = .{ .inputs = .{ columns[0..n], columns[n..][0..n] }, .outputs = .{columns[2 * n ..]}, .params = .{} } };
    const timed = try timing.time(io, sizes.repeats, &work, Stream.run);
    return .{ .value = 24 * @as(f64, @floatFromInt(n)) / timed.nanoseconds, .evidence = .measured, .sample = timed.sample };
}

/// The sparse factor: on a grid under nested dissection the width at which
/// eight lanes replay fastest, the price of one pair from a one-lane replay
/// on one thread at that width, and the gain of that replay on every core;
/// on a clique the price of a pair in a wide front.
fn factor(gpa: Allocator, arena: Allocator, io: std.Io, one: *exec.Pool, all: *exec.Pool, sizes: Sizes) !machine.HostFactor {
    var square = try problems.grid(gpa, sizes.factor_side);
    defer square.deinit(gpa);
    var symbolic = try sparse_lu.Symbolic.init(gpa, square.pattern, .nested_dissection);
    defer symbolic.deinit(gpa);
    const pairs: f64 = @floatFromInt(symbolic.counts.pairs);
    assert(pairs > 0);
    assert(symbolic.counts.wide_pairs == 0);
    var result: machine.HostFactor = .{};
    var fastest = std.math.inf(f64);
    for (std.enums.values(exec.Width)) |width| {
        const timed = try replayTime(gpa, io, &symbolic, square.pattern, width_lanes, one, width, sizes.repeats);
        if (timed.nanoseconds >= fastest) continue;
        fastest = timed.nanoseconds;
        result.width = .{ .value = width, .evidence = .measured, .sample = timed.sample };
    }
    for ([_]u32{ 8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256, 384, 512 }) |order| {
        var front = try problems.clique(gpa, order);
        defer front.deinit(gpa);
        var shape = try sparse_lu.Symbolic.init(gpa, front.pattern, .minimum_degree);
        defer shape.deinit(gpa);
        const timed = try replayTime(gpa, io, &shape, front.pattern, 1, one, .w4, 25);
        std.debug.print("CLIQUE {d}: pairs {d} us {d:.3} ns a pair {d:.4}\n", .{ order, shape.counts.pairs, timed.nanoseconds * 1e-3, timed.nanoseconds / @as(f64, @floatFromInt(shape.counts.pairs)) });
    }
    for ([_]u32{ 16, 32, 64, 128 }) |side| {
        var mesh = try problems.grid(gpa, side);
        defer mesh.deinit(gpa);
        var shape = try sparse_lu.Symbolic.init(gpa, mesh.pattern, .nested_dissection);
        defer shape.deinit(gpa);
        const timed = try replayTime(gpa, io, &shape, mesh.pattern, 1, one, .w4, 25);
        std.debug.print("GRID {d}: pairs {d} us {d:.3} ns a pair {d:.4}\n", .{ side, shape.counts.pairs, timed.nanoseconds * 1e-3, timed.nanoseconds / @as(f64, @floatFromInt(shape.counts.pairs)) });
    }
    const width = result.width.?.value;
    const single = try replayTime(gpa, io, &symbolic, square.pattern, 1, one, width, sizes.repeats);
    const thin = single.nanoseconds / pairs;
    result.nanoseconds_per_pair = .{ .value = thin, .evidence = .measured, .sample = single.sample };
    result.nanoseconds_per_wide_pair = try widePair(gpa, io, one, width, thin, sizes);
    if (all.workerCount() > 1) {
        const shared = try replayTime(gpa, io, &symbolic, square.pattern, 1, all, width, sizes.repeats);
        result.scaling = try arena.dupe(machine.ScalingRow, &.{.{ .threads = all.workerCount(), .gain = single.nanoseconds / shared.nanoseconds, .evidence = .measured, .sample = shared.sample }});
    }
    return result;
}

/// The price of a pair in a wide front: one lane's replay of a clique at
/// `width`, less its thin fronts' pairs at `thin` nanoseconds each. Null
/// where those are the whole time, as on a disturbed host.
fn widePair(gpa: Allocator, io: std.Io, one: *exec.Pool, width: exec.Width, thin: f64, sizes: Sizes) !?Known(f64) {
    var front = try problems.clique(gpa, sizes.factor_front);
    defer front.deinit(gpa);
    var symbolic = try sparse_lu.Symbolic.init(gpa, front.pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    assert(symbolic.counts.wide_pairs > 0);
    const timed = try replayTime(gpa, io, &symbolic, front.pattern, 1, one, width, sizes.repeats);
    const wide: f64 = @floatFromInt(symbolic.counts.wide_pairs);
    const rest: f64 = @floatFromInt(symbolic.counts.pairs - symbolic.counts.wide_pairs);
    const price = (timed.nanoseconds - rest * thin) / wide;
    return if (price > 0) .{ .value = price, .evidence = .measured, .sample = timed.sample } else null;
}

/// A replay of `lane_count` lanes of `symbolic` on `pool` at `width`: the
/// first factor pivots and is not timed, every timed one replays.
fn replayTime(gpa: Allocator, io: std.Io, symbolic: *const sparse_lu.Symbolic, pattern: core.pattern.Pattern, lane_count: u32, pool: *exec.Pool, width: exec.Width, repeats: u32) !timing.Timed {
    const values = try problems.values(gpa, pattern, lane_count, 0xfac7);
    defer gpa.free(values);
    var numeric: sparse_lu.Numeric = try .init(gpa, lane_count);
    defer numeric.deinit(gpa);
    const Replay = struct {
        gpa: Allocator,
        symbolic: *const sparse_lu.Symbolic,
        numeric: *sparse_lu.Numeric,
        values: []const f64,
        pool: *exec.Pool,
        width: exec.Width,
        fn run(replay: *const @This()) Allocator.Error!void {
            _ = try sparse_lu.factor(replay.symbolic, replay.numeric, replay.values, pivoting, replay.gpa, replay.pool, replay.width);
        }
    };
    const replay: Replay = .{ .gpa = gpa, .symbolic = symbolic, .numeric = &numeric, .values = values, .pool = pool, .width = width };
    try Replay.run(&replay);
    if (std.debug.runtime_safety) for (numeric.singular) |failed| assert(!failed);
    return timing.time(io, repeats, &replay, Replay.run);
}

/// Every model's and every kernel's rows: each width's pass on one thread
/// at the largest count up to `width_instances`, for one evaluated in
/// lanes, and the fastest;
/// one pass per instance count on one thread at that width, and the gain
/// of the largest pass on every core.
fn models(gpa: Allocator, arena: Allocator, io: std.Io, one: *exec.Pool, all: *exec.Pool, sizes: Sizes) ![]const machine.HostModel {
    const kinds = std.enums.values(device.Kind);
    const rows = try arena.alloc(machine.HostModel, kinds.len);
    const largest = sizes.instances[sizes.instances.len - 1];
    // In cache, where a circuit's batch sits: past it memory picks the width, and the noise.
    var typical = sizes.instances[0];
    for (sizes.instances) |count| {
        if (count <= width_instances) typical = count;
    }
    for (kinds, rows) |kind, *row| {
        row.* = .{ .kernel = @tagName(kind) };
        var width: exec.Width = .w1;
        if (device.inLanes(kind)) {
            var fastest = std.math.inf(f64);
            const candidates = std.enums.values(exec.Width);
            const widths = try arena.alloc(machine.WidthRow, candidates.len);
            row.widths = widths;
            for (candidates, widths) |candidate, *width_row| {
                const timed = try passTime(gpa, io, kind, typical, one, candidate, repeatsAt(sizes, typical));
                width_row.* = .{ .width = candidate, .size = typical, .microseconds = timed.nanoseconds * 1e-3, .evidence = .measured, .sample = timed.sample };
                if (timed.nanoseconds >= fastest) continue;
                fastest = timed.nanoseconds;
                width = candidate;
                row.width = .{ .value = candidate, .evidence = .measured, .sample = timed.sample };
            }
        }
        const evaluate = try arena.alloc(machine.TimeRow, sizes.instances.len);
        for (sizes.instances, evaluate) |count, *time_row| {
            const timed = try passTime(gpa, io, kind, count, one, width, repeatsAt(sizes, count));
            time_row.* = .{ .size = count, .microseconds = timed.nanoseconds * 1e-3, .evidence = .measured, .sample = timed.sample };
        }
        row.evaluate = evaluate;
        if (all.workerCount() > 1) {
            const wide = try passTime(gpa, io, kind, largest, all, width, sizes.repeats);
            const gain = evaluate[evaluate.len - 1].microseconds * 1e3 / wide.nanoseconds;
            row.scaling = try arena.dupe(machine.ScalingRow, &.{.{ .threads = all.workerCount(), .gain = gain, .evidence = .measured, .sample = wide.sample }});
        }
    }
    return rows;
}

/// The timed runs of a pass of `count` instances: `sizes.repeats` of a long
/// one, more of a short one, `sizes.short_repeats` at most.
fn repeatsAt(sizes: Sizes, count: u32) u32 {
    return @max(sizes.repeats, @min(sizes.short_repeats, sizes.repeats * @max(1, long_instances / count)));
}

// ---- tests ----

const testing = std.testing;

test "sockets counts the physical ids of /proc/cpuinfo" {
    // Oracle: a hand-written cpuinfo of two sockets.
    const text = "processor\t: 0\nmodel name\t: Test CPU @ 1.00GHz\nphysical id\t: 0\n\nprocessor\t: 1\nmodel name\t: Test CPU @ 1.00GHz\nphysical id\t: 1\n";
    try testing.expectEqual(@as(u32, 2), sockets(text).?.value);
    try testing.expectEqual(@as(?Known(u32), null), sockets("processor\t: 0\n"));
}

test "a pass of a hand-written model and of a production model times something" {
    // Oracle: a time must be positive and its sample hold every run.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const kinds = std.enums.values(device.Kind);
    for ([_]device.Kind{ .sql, kinds[kinds.len - 1] }) |kind| {
        const timed = try passTime(gpa, testing.io, kind, 5, &pool, .w2, 3);
        try testing.expect(timed.nanoseconds > 0);
        try testing.expectEqual(@as(u32, 3), timed.sample.repeats);
    }
}
