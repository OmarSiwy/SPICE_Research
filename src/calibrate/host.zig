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
const machine = plan.machine;
const Host = machine.Host;
const Known = machine.Known;
const sparse_lu = solver.linear.sparse_lu;

/// What the host part times, and how often.
pub const Sizes = struct {
    /// Instances per evaluation pass, ascending: one row of each model per count.
    instances: []const u32,
    /// The side of the grid whose factor sets the pair price.
    factor_side: u32,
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
    const cpuinfo = readStreaming(gpa, io, "/proc/cpuinfo") catch null;
    defer if (cpuinfo) |text| gpa.free(text);
    const cores = coreCount(std.Thread.getCpuCount() catch null, if (cpuinfo) |text| processors(text) else 0);
    var all: exec.Pool = try .init(gpa, io, cores);
    defer all.deinit(gpa);
    var one: exec.Pool = try .init(gpa, io, 1);
    defer one.deinit(gpa);
    return .{
        .name = if (cpuinfo) |text| try cpuName(arena, text) else "unknown",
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

/// The whole of the file at `path`, read to its end: the kernel reports a
/// size of zero for the files of `/proc`. Caller owns the result.
fn readStreaming(gpa: Allocator, io: std.Io, path: []const u8) ![]u8 {
    var file = try std.Io.Dir.openFileAbsolute(io, path, .{});
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var reader = file.readerStreaming(io, &buffer);
    return reader.interface.allocRemaining(gpa, .limited(1 << 22));
}

/// The value of the first `key : value` line of `text`, trimmed.
fn field(text: []const u8, key: []const u8) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const colon = std.mem.findScalar(u8, line, ':') orelse continue;
        if (!std.mem.eql(u8, std.mem.trim(u8, line[0..colon], " \t"), key)) continue;
        return std.mem.trim(u8, line[colon + 1 ..], " \t");
    }
    return null;
}

/// The processor's name in `/proc/cpuinfo`: its `model name`, else, where
/// that is missing or says `unknown` (a gVisor sandbox's), its vendor,
/// family and model numbers; `unknown` when it has none of them.
fn cpuName(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    if (field(text, "model name")) |model_name| if (!std.mem.eql(u8, model_name, "unknown")) return arena.dupe(u8, model_name);
    const vendor = field(text, "vendor_id") orelse return "unknown";
    return std.fmt.allocPrint(arena, "{s} family {s} model {s}", .{ vendor, field(text, "cpu family") orelse "?", field(text, "model") orelse "?" });
}

/// The cores the process may use: the affinity mask's count when it is
/// between 1 and the processors `/proc/cpuinfo` lists (or that list is
/// empty), else that list's count, else 1. The standard library counts
/// the mask into a 10-bit sum over a buffer the kernel may fill only in
/// part, so a count outside that range is not trusted (DECISIONS G6).
fn coreCount(affinity: ?usize, listed: u32) u32 {
    if (affinity) |count| if (count >= 1 and (listed == 0 or count <= listed)) return @intCast(count);
    return @max(1, listed);
}

/// The `processor` lines of `/proc/cpuinfo`.
fn processors(text: []const u8) u32 {
    var count: u32 = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (field(line, "processor") != null) count += 1;
    }
    return count;
}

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

/// The sparse factor on a grid under nested dissection: the price of one
/// pair from a one-lane replay on one thread at width 1, the width at
/// which eight lanes replay fastest, and the gain of one lane's replay on
/// every core.
fn factor(gpa: Allocator, arena: Allocator, io: std.Io, one: *exec.Pool, all: *exec.Pool, sizes: Sizes) !machine.HostFactor {
    var square = try problems.grid(gpa, sizes.factor_side);
    defer square.deinit(gpa);
    var symbolic = try sparse_lu.Symbolic.init(gpa, square.pattern, .nested_dissection);
    defer symbolic.deinit(gpa);
    const pairs: f64 = @floatFromInt(symbolic.counts.pairs);
    assert(pairs > 0);
    const single = try replayTime(gpa, io, &symbolic, square.pattern, 1, one, .w1, sizes.repeats);
    var result: machine.HostFactor = .{
        .nanoseconds_per_pair = .{ .value = single.nanoseconds / pairs, .evidence = .measured, .sample = single.sample },
    };
    var fastest = std.math.inf(f64);
    for (std.enums.values(exec.Width)) |width| {
        const timed = try replayTime(gpa, io, &symbolic, square.pattern, width_lanes, one, width, sizes.repeats);
        if (timed.nanoseconds >= fastest) continue;
        fastest = timed.nanoseconds;
        result.width = .{ .value = width, .evidence = .measured, .sample = timed.sample };
    }
    if (all.workerCount() > 1) {
        const wide = try replayTime(gpa, io, &symbolic, square.pattern, 1, all, .w1, sizes.repeats);
        result.scaling = try arena.dupe(machine.ScalingRow, &.{.{ .threads = all.workerCount(), .gain = single.nanoseconds / wide.nanoseconds, .evidence = .measured, .sample = wide.sample }});
    }
    return result;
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

test "field and sockets read /proc/cpuinfo's lines" {
    // Oracle: a hand-written cpuinfo of two sockets.
    const text = "processor\t: 0\nmodel name\t: Test CPU @ 1.00GHz\nphysical id\t: 0\n\nprocessor\t: 1\nmodel name\t: Test CPU @ 1.00GHz\nphysical id\t: 1\n";
    try testing.expectEqualStrings("Test CPU @ 1.00GHz", field(text, "model name").?);
    try testing.expectEqual(@as(u32, 2), sockets(text).?.value);
    try testing.expectEqual(@as(?Known(u32), null), sockets("processor\t: 0\n"));
}

test "coreCount trusts the affinity mask only within the listed processors" {
    // Oracle: the rule of `coreCount`, case by case.
    try testing.expectEqual(@as(u32, 8), coreCount(8, 16));
    try testing.expectEqual(@as(u32, 8), coreCount(8, 0));
    try testing.expectEqual(@as(u32, 8), coreCount(0, 8));
    try testing.expectEqual(@as(u32, 8), coreCount(1000, 8));
    try testing.expectEqual(@as(u32, 8), coreCount(null, 8));
    try testing.expectEqual(@as(u32, 1), coreCount(null, 0));
    try testing.expectEqual(@as(u32, 2), processors("processor\t: 0\nmodel\t: 1\n\nprocessor\t: 1\n"));
}

test "cpuName falls back to the vendor, family and model where the model name is unknown" {
    // Oracle: hand-written cpuinfo texts, one as a gVisor sandbox writes it.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("Test CPU @ 1.00GHz", try cpuName(a, "model name\t: Test CPU @ 1.00GHz\n"));
    const sandbox = "processor\t: 0\nvendor_id\t: AuthenticAMD\ncpu family\t: 25\nmodel\t\t: 1\nmodel name\t: unknown\n";
    try testing.expectEqualStrings("AuthenticAMD family 25 model 1", try cpuName(a, sandbox));
    try testing.expectEqualStrings("unknown", try cpuName(a, "processor\t: 0\n"));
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
