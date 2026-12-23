//! The stage rows of a machine: what one round of every stage takes, timed
//! whole inside runs of a reference circuit, never as a kernel alone. A
//! chain of CMOS inverters at several sizes runs each analysis a forecast
//! covers, on one thread and on every core; the ledger's time in each stage
//! over the rounds the run took is that stage's row, and the evaluation's
//! over the machine file's bare pass is what a run makes of one. The same
//! chain with wires between its stages then says what a wire's node adds.
//! Cites: docs/DECISIONS.md FC3 and FC4; docs/ARCHITECTURE.md section 3.
//!
//! Contents:
//! - `pub const Sizes = struct`: the chains that are run, and how often.
//! - `pub const full: Sizes`, `pub const quick: Sizes`: the two size sets.
//! - `pub const Error`: why no row was measured.
//! - `pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, machine: *const Machine, sizes: Sizes) Error!forecast.Stages`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const bench_cards = @import("bench_cards");
const circuits = @import("circuits");
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const forecast = @import("forecast");
const plan = @import("plan");
const probe = @import("probe");
const registry = @import("registry");
const run = @import("run");
const extents = @import("extent.zig");
const taken_file = @import("taken.zig");
const Circuit = core.circuit.Circuit;
const Kind = forecast.Kind;
const Machine = plan.machine.Machine;

/// The chains that are run, and how often each is timed.
pub const Sizes = struct {
    /// Inverters in the chain, ascending; two transistors each.
    stages: []const u32,
    /// The chain that is run again with `wire_segments` in every wire.
    wired_stages: u32,
    /// Timed runs of each, after one that is not.
    repeats: u32,
};

/// Up to 10,000 transistors.
pub const full: Sizes = .{ .stages = &.{ 5, 50, 500, 5000 }, .wired_stages = 500, .repeats = 3 };
/// For tests and a quick look.
pub const quick: Sizes = .{ .stages = &.{ 2, 10 }, .wired_stages = 10, .repeats = 1 };

/// Why no row was measured.
pub const Error = run.Error || std.Thread.SpawnError || error{
    /// The core was built without its probe, whose ledger the rows are read from.
    ProbeNotCompiled,
    /// The machine file has no row that covers the reference circuit's model at its size.
    ModelNotMeasured,
    /// A reference run did not converge or was refused.
    ReferenceFailed,
};

/// The stages of a run, the evaluation among them.
const regions = &forecast.run_regions;
/// RC segments of a wire of the wired chain: most of its nodes hold no device.
const wire_segments = 10;
/// The most timed runs of one size.
const repeats_max = 16;
/// Every analysis a forecast covers.
const kinds = std.enums.values(Kind);
/// The reference query of each analysis: long enough that a round's share of
/// the one-off work is a user's, short enough for a calibration.
const reference_rows: run.Parameters = .{
    .op = &.{.{}},
    .dc = &.{.{ .swept = .{ .source = .from(1) }, .start = 0, .stop = 1.2, .step = 1.2 / 63.0 }},
    .tran = &.{.{ .end = 0.5e-9, .print_step = 10e-12 }},
    .ac = &.{.{ .source = .from(1), .sweep = .{ .points = 50, .start = 1e6, .stop = 1e11 } }},
};

/// One size, one analysis and one thread count: the median nanoseconds of a
/// round of each stage; for the evaluation, its ratio to the bare pass.
const Measured = struct { size: [regions.len]u64, wires: [regions.len]u64, value: [regions.len]f64, sample: plan.machine.Sample };

/// Measures the stage rows on this machine against `machine`, its own
/// machine file. Every slice of the result lives in `arena`; `gpa` holds
/// nothing on return.
/// Asserts ascending sizes and at most 16 repeats.
pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, machine: *const Machine, sizes: Sizes) Error!forecast.Stages {
    if (!probe.enabled) return error.ProbeNotCompiled;
    assert(sizes.stages.len >= 1);
    assert(sizes.repeats >= 1 and sizes.repeats <= repeats_max);
    const cores = if (machine.host.cores) |known| known.value else 1;
    const thread_counts: []const u32 = if (cores > 1) &.{ 1, cores } else &.{1};

    const table = try gpa.alloc(Measured, kinds.len * thread_counts.len * sizes.stages.len);
    defer gpa.free(table);
    for (sizes.stages, 0..) |stages, size_index| {
        var circuit = try chain(gpa, stages, 0);
        defer circuit.deinit();
        for (kinds, 0..) |kind, kind_index| for (thread_counts, 0..) |threads, thread_index| {
            table[(kind_index * thread_counts.len + thread_index) * sizes.stages.len + size_index] = try timed(gpa, io, &circuit, kind, threads, machine, sizes.repeats);
        };
    }

    var rows: std.ArrayList(forecast.Row) = .empty;
    var evaluations: std.ArrayList(forecast.Evaluation) = .empty;
    for (kinds, 0..) |kind, kind_index| for (thread_counts, 0..) |threads, thread_index| {
        const measured = table[(kind_index * thread_counts.len + thread_index) * sizes.stages.len ..][0..sizes.stages.len];
        for (regions, 0..) |region, at| {
            if (region == .evaluate) {
                const ratios = try arena.alloc(forecast.RatioRow, measured.len);
                for (measured, ratios) |one, *ratio| ratio.* = .{ .size = one.size[at], .ratio = one.value[at], .sample = one.sample };
                try evaluations.append(arena, .{ .kind = kind, .threads = threads, .rows = ratios });
                continue;
            }
            const times = try arena.alloc(plan.machine.TimeRow, measured.len);
            for (measured, times) |one, *time| time.* = .{ .size = one.size[at], .microseconds = one.value[at] * 1e-3, .evidence = .measured, .sample = one.sample };
            try rows.append(arena, .{ .kind = kind, .region = region, .threads = threads, .rows = times });
        }
    };
    var result: forecast.Stages = .{ .rows = rows.items, .evaluations = evaluations.items };
    var wires: std.ArrayList(forecast.Wire) = .empty;
    var circuit = try chain(gpa, sizes.wired_stages, wire_segments);
    defer circuit.deinit();
    for (kinds) |kind| for (thread_counts) |threads| {
        const measured = try timed(gpa, io, &circuit, kind, threads, machine, sizes.repeats);
        for (regions, measured.value, measured.size, measured.wires) |region, taken, size, count| {
            if (count == 0) continue;
            const without = result.price(kind, region, threads, size).?.nanoseconds;
            try wires.append(arena, .{ .kind = kind, .region = region, .threads = threads, .nanoseconds = @max(0, taken - without) / @as(f64, @floatFromInt(count)) });
        }
    };
    result.wires = wires.items;
    assert(!result.flawed());
    return result;
}

// ---- private ----

/// The reference circuit: `stages` inverters in a row, their input a
/// pulse, `segments` of RC wire into each but the first.
fn chain(gpa: Allocator, stages: u32, segments: u32) Allocator.Error!Circuit {
    const kind = std.meta.stringToEnum(device.Kind, "bsim4va") orelse return circuits.chain(gpa, .{ .stages = stages });
    return circuits.cmosChain(gpa, kind, .{ .stages = stages, .segments = segments, .pulse = true, .n = bench_cards.bsim4_nch.parameters, .p = bench_cards.bsim4_pch.parameters });
}

fn sessionOf(arena: Allocator, circuit: *const Circuit, kind: Kind, machine: *const Machine) Allocator.Error!run.Session {
    const tag = switch (kind) {
        inline else => |known| run.tagOf(@tagName(known)),
    };
    return .{ .circuit = circuit, .queries = try arena.dupe(core.Query, &.{.{ .analysis = tag, .params = 0 }}), .parameters = reference_rows, .machine = machine };
}

/// Runs one reference query `repeats` times on `threads` threads, after a
/// run that is not timed.
fn timed(gpa: Allocator, io: std.Io, circuit: *const Circuit, kind: Kind, threads: u32, machine: *const Machine, repeats: u32) Error!Measured {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var session = try sessionOf(arena, circuit, kind, machine);
    // The row is for this many threads, whatever count the machine's rows would choose.
    session.overrides.threads = threads;
    const extent = (try extents.extentOf(gpa, arena, session, session.queries[0])).?;
    const planned = try run.preview(gpa, arena, io, session);
    if (planned.refusal != null) return error.ReferenceFailed;
    const features = &planned.rows[0].features;
    if (plan.cost.evaluateBasis(&machine.host, features) != .measured) return error.ModelNotMeasured;
    const bare = 1e3 * plan.cost.hostEvaluate(&machine.host, features, 1);

    var pool: exec.Pool = try .init(gpa, io, threads);
    defer pool.deinit(gpa);
    // The query and the operating point it may need.
    const rows = 1 + registry.analysis.Prerequisites.max;
    var samples: [regions.len][repeats_max]f64 = undefined;
    var walls: [repeats_max]f64 = undefined;
    for (0..repeats + 1) |repeat| {
        var ledger: probe.Ledger = try .init(gpa, threads, rows);
        defer ledger.deinit(gpa);
        const started: std.Io.Timestamp = .now(io, .awake);
        const report = try run.run(gpa, arena, io, &pool, &ledger, session);
        const wall: f64 = @floatFromInt(started.durationTo(.now(io, .awake)).nanoseconds);
        if (report.statuses[0] != .complete) return error.ReferenceFailed;
        if (repeat == 0) continue;
        walls[repeat - 1] = wall;
        // Workers that run side by side charge the ledger more than the wall: each stage takes its share of the wall.
        var charged: f64 = 0;
        for (0..rows) |row| for (std.enums.values(probe.Region)) |region| {
            charged += @floatFromInt(ledger.totals(.from(row), region).nanoseconds);
        };
        const share = @min(1, wall / charged);
        const took = taken_file.roundsOf(extent, circuit, &ledger, .from(0), report.steps[0], report.iterations[0]);
        for (regions, &samples) |region, *runs| {
            const spent: f64 = @floatFromInt(ledger.totals(.from(0), region).nanoseconds);
            const often: f64 = @floatFromInt(switch (forecast.countOf(kind, region)) {
                .once => 1,
                .step => took.steps,
                .iteration => took.iterations,
                .pass => took.steps + took.iterations,
            });
            runs[repeat - 1] = spent * share / often / @as(f64, if (region == .evaluate) bare else 1);
        }
    }
    var measured: Measured = .{ .size = undefined, .wires = undefined, .value = undefined, .sample = spreadOf(walls[0..repeats]) };
    for (regions, &samples, &measured.value, &measured.size, &measured.wires) |region, *runs, *median, *size, *wires| {
        std.mem.sort(f64, runs[0..repeats], {}, std.sort.asc(f64));
        median.* = runs[repeats / 2];
        size.* = forecast.sizeOf(region, features);
        wires.* = forecast.wiresOf(region, features);
    }
    return measured;
}

/// The sample of runs that took `walls`, which it sorts.
fn spreadOf(walls: []f64) plan.machine.Sample {
    std.mem.sort(f64, walls, {}, std.sort.asc(f64));
    return .{ .repeats = @intCast(walls.len), .spread = (walls[walls.len - 1] - walls[0]) / walls[walls.len / 2] };
}
