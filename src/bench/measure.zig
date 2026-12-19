//! The runner: one bench case in, its measurement out. Builds the case's
//! circuit and its queries, runs the session through the spine once on a
//! pool of one worker (the counts every other run must reproduce), warms
//! up, then repeats on the full pool, recording per region the calls, the
//! items and the nanoseconds of each repeat and the wall time around the
//! spine. Calls and items must be identical in every run, whatever the
//! worker count; a count that moves stops the bench. Time is recorded,
//! never asserted.
//! Cites: build brief 4.11 ("Counts are deterministic and are tests",
//! "Warm up, repeat"); the bench builder's brief, item 4;
//! docs/ARCHITECTURE.md sections 3 and 15.
//!
//! Contents:
//! - `pub const Refusal = enum(u8)`: why this build must not run the bench.
//!     - `pub fn text(refusal: Refusal) []const u8`
//! - `pub fn refusal(probe_enabled: bool, mode: std.lang.Optimize) ?Refusal`
//! - `pub const repeats`, `pub const warm_ups`: how many timed and untimed runs a case gets.
//! - `pub const Counts = struct`: calls and items per region, summed over queries and workers.
//! - `pub const Outcome = struct`: what the case's lanes did.
//! - `pub const Measurement = struct`: one case, measured.
//! - `pub const Pools = struct`: the two pools a case runs on.
//! - `pub const Error`: why a case was not measured.
//! - `pub const pins: plan.Overrides`: the pins every case runs under.
//! - `pub fn measure(comptime Case: type, gpa: Allocator, io: std.Io, pools: Pools, machine: *const plan.machine.Machine) Error!Measurement`
//! - `pub fn session(comptime Case: type, arena: Allocator, circuit: *const Circuit, machine: *const plan.machine.Machine) Allocator.Error!run.Session`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const device = @import("device");
const plan = @import("plan");
const run = @import("run");
const analyses = @import("analyses");
const Circuit = core.circuit.Circuit;

/// Why this build must not run the bench.
pub const Refusal = enum(u8) {
    /// Built without `-Dprobe`: the ledger holds no bytes and records nothing.
    probe_off,
    /// A Debug build: its times measure the safety checks, not the code.
    debug_build,

    /// The refusal as a sentence a person can act on.
    pub fn text(why: Refusal) []const u8 {
        return switch (why) {
            .probe_off => "the probe is compiled out, so no region is recorded: run `zig build bench -Dprobe -Doptimize=ReleaseFast`",
            .debug_build => "a Debug build times its safety checks: run `zig build bench -Dprobe -Doptimize=ReleaseFast`",
        };
    }
};

/// Timed runs per case. The report gives their median and their spread.
pub const repeats = 5;
/// Untimed runs before the timed ones: page faults, caches, the pool's first wake.
pub const warm_ups = 1;

/// Calls and items per region, summed over every query and worker.
pub const Counts = struct {
    calls: [probe.region_count]u64 = @splat(0),
    items: [probe.region_count]u64 = @splat(0),
};

/// What the case's lanes did in its runs, which are bitwise the same.
pub const Outcome = struct {
    queries: u32,
    /// Lanes that did not complete.
    failed: u32,
    /// The most Newton iterations any lane ran.
    iterations_max: u16,
};

/// One case, measured.
pub const Measurement = struct {
    counts: Counts,
    /// Per repeat, per region: nanoseconds summed over queries and workers.
    nanoseconds: [repeats][probe.region_count]u64,
    /// Per repeat: the wall time around the spine.
    wall_nanoseconds: [repeats]u64,
    /// The machine file's time for one item of each region, in
    /// nanoseconds; null where the file has no rate in that region's unit.
    rates: [probe.region_count]?f64,
    /// The plan of the case's first query. Every query of a case is one
    /// lane family, and its plan prices the family's whole population.
    plan: plan.Plan,
    outcome: Outcome,
    unknowns: u32,
    /// Workers of the timed runs.
    workers: u32,
};

/// The two pools a case runs on: one worker, for the counts every run
/// must reproduce; every worker, for the timed runs.
pub const Pools = struct { single: *exec.Pool, all: *exec.Pool };

/// Why a case was not measured. `CountsMoved`: a region's calls or items
/// differed between two runs of the same case, which is a bug in the spine
/// (brief 4.11: counts are deterministic). The rest are the spine's own.
pub const Error = error{CountsMoved} || run.Error;

/// The pins every case runs under: the dense LU, the only linear solver
/// built (docs/DECISIONS.md L1). The planner's default, sparse LU with
/// replay, is a known gap that the spine refuses.
pub const pins: plan.Overrides = .{ .linear = .dense_lu };

/// One run of a session: its counts, its time per region and its wall time.
const Run = struct {
    counts: Counts,
    nanoseconds: [probe.region_count]u64,
    wall_nanoseconds: u64,
    plan: plan.Plan,
    outcome: Outcome,
};

/// Why a build with the probe `probe_enabled` and the optimize mode `mode`
/// must not run the bench, or null when it may.
pub fn refusal(probe_enabled: bool, mode: std.lang.Optimize) ?Refusal {
    if (!probe_enabled) return .probe_off;
    if (mode == .debug) return .debug_build;
    return null;
}

/// Runs `Case` (a `bench/` file's namespace) once on `pools.single`,
/// `warm_ups` times and then `repeats` times on `pools.all`, and returns
/// the counts, the times and the outcome. Scratch comes from `gpa`, which
/// must be safe to call from the pools' workers, and is freed before
/// return. Errors: `CountsMoved`, and the spine's (memory, a dependency
/// cycle). Asserts that the probe is compiled in (`refusal` says so first)
/// and that `pools.single` has one worker.
pub fn measure(comptime Case: type, gpa: Allocator, io: std.Io, pools: Pools, machine: *const plan.machine.Machine) Error!Measurement {
    assert(probe.enabled);
    assert(pools.single.workerCount() == 1);
    var circuit = try Case.build(gpa, Case.size);
    defer circuit.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const asked = try session(Case, arena_state.allocator(), &circuit, machine);

    const reference = try runOnce(gpa, io, pools.single, asked);
    for (0..warm_ups) |_| _ = try runOnce(gpa, io, pools.all, asked);
    var measurement: Measurement = .{
        .counts = reference.counts,
        .nanoseconds = undefined,
        .wall_nanoseconds = undefined,
        .rates = ratesOf(&machine.host, &circuit),
        .plan = reference.plan,
        .outcome = reference.outcome,
        .unknowns = circuit.unknown_count,
        .workers = pools.all.workerCount(),
    };
    for (0..repeats) |repeat| {
        const timed = try runOnce(gpa, io, pools.all, asked);
        if (!std.meta.eql(timed.counts, reference.counts)) return error.CountsMoved;
        measurement.nanoseconds[repeat] = timed.nanoseconds;
        measurement.wall_nanoseconds[repeat] = timed.wall_nanoseconds;
    }
    assert(measurement.outcome.queries == asked.queries.len);
    return measurement;
}

/// The session of `Case` on `circuit`: one query of `Case.analysis` per
/// row `Case.points` returns, under `pins`, priced on `machine`, writing no
/// output. The queries and rows live in `arena`; the session borrows
/// `circuit` and `machine`.
pub fn session(comptime Case: type, arena: Allocator, circuit: *const Circuit, machine: *const plan.machine.Machine) Allocator.Error!run.Session {
    comptime checkPoints(Case);
    const points = try Case.points(arena, Case.size);
    assert(points.len >= 1);
    const queries = try arena.alloc(core.Query, points.len);
    for (queries, 0..) |*query, row| query.* = .{ .analysis = run.tagOf(@tagName(Case.analysis)), .params = @intCast(row) };
    var parameters: run.Parameters = undefined;
    inline for (@typeInfo(run.Parameters).@"struct".field_names) |field| @field(parameters, field) = &.{};
    @field(parameters, @tagName(Case.analysis)) = points;
    assert(queries.len == points.len);
    return .{ .circuit = circuit, .queries = queries, .parameters = parameters, .machine = machine, .overrides = pins };
}

// ---- private ----

/// Runs `asked` once on `pool` with a fresh ledger and sums the ledger
/// over every query, worker by worker in ascending order.
fn runOnce(gpa: Allocator, io: std.Io, pool: *exec.Pool, asked: run.Session) run.Error!Run {
    const query_count: u32 = @intCast(asked.queries.len);
    assert(query_count >= 1);
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), query_count);
    defer ledger.deinit(gpa);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();

    const started: std.Io.Timestamp = .now(io, .awake);
    const report = try run.run(gpa, arena_state.allocator(), io, pool, &ledger, asked);
    const wall = started.durationTo(.now(io, .awake)).nanoseconds;
    assert(wall >= 0);

    var once: Run = .{
        .counts = .{},
        .nanoseconds = @splat(0),
        .wall_nanoseconds = @intCast(wall),
        .plan = report.plans[0],
        .outcome = .{ .queries = query_count, .failed = 0, .iterations_max = 0 },
    };
    for (0..query_count) |query| for (std.enums.values(probe.Region)) |region| {
        const totals = ledger.totals(.from(query), region);
        once.counts.calls[@backingInt(region)] += totals.calls;
        once.counts.items[@backingInt(region)] += totals.items;
        once.nanoseconds[@backingInt(region)] += totals.nanoseconds;
    };
    for (report.statuses, report.iterations) |status, iterations| {
        once.outcome.failed += @intFromBool(status != .complete);
        once.outcome.iterations_max = @max(once.outcome.iterations_max, iterations);
    }
    assert(once.outcome.failed <= query_count);
    return once;
}

/// The machine file's time for one item of each region on the host, in
/// nanoseconds; null where the file has no rate in the region's own unit.
fn ratesOf(host: *const plan.machine.Host, circuit: *const Circuit) [probe.region_count]?f64 {
    var rates: [probe.region_count]?f64 = @splat(null);
    for (std.enums.values(probe.Region), &rates) |region, *rate| rate.* = switch (region) {
        // One multiply-add pair of a refactor on one thread: the factor's own item.
        .factor => if (host.factor.nanoseconds_per_pair) |price| price.value else null,
        // One instance evaluated in one lane.
        .evaluate => evaluateRate(host, circuit),
        // The file prices a solve through nnz(L+U), a feature of the circuit,
        // and has no row for the other regions.
        .plan, .schedule, .symbolic, .stamp_linear, .transfer, .launch_sync, .assemble, .solve, .converge, .step_control, .events, .commit_snapshot, .output => null,
    };
    for (rates) |rate| if (rate) |value| assert(value >= 0);
    return rates;
}

/// Each model's host row at its batch's instance count, summed and spread
/// over every instance: nanoseconds per instance evaluated. Null when a
/// model of the circuit has no row covering its count, as `plan.cost`
/// refuses to price it. The rows time one pass of every instance, while the
/// spine evaluates constant batches once per lane batch and the others every
/// iteration, so the rate is a mean over models, exact when they share it.
fn evaluateRate(host: *const plan.machine.Host, circuit: *const Circuit) ?f64 {
    var microseconds: f64 = 0;
    var instances: u64 = 0;
    for (circuit.batches) |batch| {
        const kernel = switch (device.kindOf(batch)) {
            inline else => |kind| device.Device(kind).name,
        };
        const model = for (host.models) |model| {
            if (std.mem.eql(u8, model.kernel, kernel)) break model;
        } else return null;
        microseconds += plan.cost.interpolate(model.evaluate, batch.instance_count) orelse return null;
        instances += batch.instance_count;
    }
    if (instances == 0) return null;
    assert(microseconds >= 0);
    return microseconds * 1e3 / @as(f64, @floatFromInt(instances));
}

/// Fails the build unless the rows `Case.points` returns are the parameter
/// rows of `Case.analysis`: the half of the case contract the registry
/// cannot check, because the analyses import it.
fn checkPoints(comptime Case: type) void {
    const Expected = analyses.Module(Case.analysis).Params;
    const returned = @typeInfo(@TypeOf(Case.points)).@"fn".return_type.?;
    const Declared = @typeInfo(@typeInfo(returned).error_union.payload).pointer.child;
    if (Declared != Expected) @compileError("bench/" ++ Case.name ++ ".zig: `points` returns rows of `" ++
        @typeName(Declared) ++ "`, expected `" ++ @typeName(Expected) ++ "`, the parameter row of `" ++
        @tagName(Case.analysis) ++ "`");
}

// ---- tests ----

const testing = std.testing;

test refusal {
    // Oracle: the table written by hand: the bench runs only with the probe in and an
    // optimized build.
    try testing.expectEqual(@as(?Refusal, .probe_off), refusal(false, .debug));
    try testing.expectEqual(@as(?Refusal, .probe_off), refusal(false, .fast));
    try testing.expectEqual(@as(?Refusal, .debug_build), refusal(true, .debug));
    try testing.expectEqual(@as(?Refusal, null), refusal(true, .fast));
    try testing.expectEqual(@as(?Refusal, null), refusal(true, .safe));
    try testing.expectEqual(@as(?Refusal, null), refusal(true, .small));
}

test "the machine rates: the factor's pair price, and each model's row spread over its instances" {
    // Oracle: arithmetic by hand. RT rows 1 us at 1 instance and 10 us at 10, so 2
    // instances cost 2 us; SQL rows 2 us and 20 us, so 4 instances cost 8 us. Together
    // 10 us over 6 instances: 10,000 / 6 ns per instance. Without the SQL rows the
    // circuit's pass is unpriced, as `plan.cost` refuses it.
    const gpa = testing.allocator;
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .batches = 2 });
    errdefer builder.deinit();
    const a = builder.node("a");
    const b = builder.node("b");
    const loads = try device.card(&builder, .rt, .{}, 2);
    const transistors = try device.card(&builder, .sql, .{}, 4);
    for (0..2) |_| loads.instance(&builder, .{ a, b }, .{});
    for (0..4) |_| transistors.instance(&builder, .{ a, b, core.circuit.ground }, .{});
    var circuit = try builder.finish();
    defer circuit.deinit();

    const rt_rows = [_]plan.machine.TimeRow{ .{ .size = 1, .microseconds = 1, .evidence = .measured }, .{ .size = 10, .microseconds = 10, .evidence = .measured } };
    const sql_rows = [_]plan.machine.TimeRow{ .{ .size = 1, .microseconds = 2, .evidence = .measured }, .{ .size = 10, .microseconds = 20, .evidence = .measured } };
    const both = [_]plan.machine.HostModel{ .{ .kernel = "rt", .evaluate = &rt_rows }, .{ .kernel = "sql", .evaluate = &sql_rows } };
    const host: plan.machine.Host = .{ .name = "test", .factor = .{ .nanoseconds_per_pair = .{ .value = 0.5, .evidence = .measured } }, .models = &both };
    const rates = ratesOf(&host, &circuit);
    try testing.expectApproxEqRel(10_000.0 / 6.0, rates[@backingInt(probe.Region.evaluate)].?, 1e-12);
    try testing.expectEqual(@as(?f64, 0.5), rates[@backingInt(probe.Region.factor)]);
    try testing.expectEqual(@as(?f64, null), rates[@backingInt(probe.Region.solve)]);

    const half: plan.machine.Host = .{ .name = "test", .models = both[0..1] };
    try testing.expectEqual(@as(?f64, null), ratesOf(&half, &circuit)[@backingInt(probe.Region.evaluate)]);
    try testing.expectEqual(@as(?f64, null), ratesOf(&half, &circuit)[@backingInt(probe.Region.factor)]);
}
