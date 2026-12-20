//! One card's rows of a machine file: a CUDA device that opens in; the
//! driver's description of it and every rate the planner prices with out,
//! each measured with the core's own kernels and launches (`exec`), never
//! a stand-in: launch and wait, the bus, the stream and in-cache rates of
//! the sum kernel, then the solver rows (`card_solver.zig`) and the model
//! rows (`card_models.zig`). A row this file cannot measure is left out.
//! Cites: build brief 4.9 ("Machine file": per card) and 2.6 (round 4's
//! card constants, which these rows replace for this core's kernels);
//! docs/REQUESTS.md requests 11 and 18.
//!
//! Contents:
//! - `pub const Sizes = struct`: what the card part times, and how often.
//! - `pub const Opened = struct`: a card the driver opened, and what opening it cost.
//! - `pub fn open(io: std.Io, ordinal: u32) !?Opened`
//! - `pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, host: *const Host, opened: Opened, record: Record, sizes: Sizes) !Card`
//! - `pub const Record = struct`: what the caller knows of the card and the tool does not.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const kernel = @import("kernel");
const plan = @import("plan");
const timing = @import("timing.zig");
const solver_rows = @import("card/solver.zig");
const model_rows = @import("card/models.zig");
const machine = plan.machine;
const Host = machine.Host;
const Card = machine.Card;
const Known = machine.Known;

/// What the card part times, and how often.
pub const Sizes = struct {
    /// Timed runs of each measurement.
    repeats: u32,
    /// Timed launches of one element, each waited for.
    launch_repeats: u32,
    /// Elements of the column copied across the bus each way.
    bus_elements: usize,
    /// Elements of each of the stream kernel's three columns, far past the cache.
    stream_elements: usize,
    /// Elements of each of the in-cache kernel's three columns, and the launches queued per timed run.
    cache_elements: usize,
    cache_launches: u32,
    /// The solver rows' sizes.
    solver: solver_rows.Sizes,
    /// Instances per evaluation pass, ascending.
    instances: []const u32,
};

/// What the caller knows of the card and the tool does not.
pub const Record = struct {
    /// The driver, as `nvidia-smi` prints it.
    driver: ?[]const u8,
    /// Whether this core's bitwise oracle passed on this card model in this run.
    oracle_passed: bool,
};

/// A card the driver opened, and what opening it cost.
pub const Opened = struct {
    ordinal: u32,
    description: exec.Description,
    /// From the process's first driver call to the first kernel loaded and
    /// run: the driver's start, the context, the image's load (and its
    /// compilation from PTX: the build embeds no machine code).
    start: timing.Timed,
};

/// The kernel every constant of the card is timed with: two columns in, their sum out.
const Sum = kernel.sum.Sum(2);
const SumLaunch = exec.Launch(Sum, .cuda);

/// Opens CUDA device `ordinal` and times what the first opening costs.
/// Call it before any other driver call of the process, or the start is
/// not the process's. Null when no CUDA driver lists the device.
/// Errors: the driver's, once it has listed the device.
pub fn open(io: std.Io, ordinal: u32) !?Opened {
    const started: std.Io.Timestamp = .now(io, .awake);
    if (exec.capability(.cuda).device_count <= ordinal) return null;
    const description = try exec.describe(.cuda, ordinal);
    var launch: SumLaunch = try .init(ordinal);
    defer launch.deinit();
    var a = try launch.alloc(1);
    defer a.free();
    try a.upload(&.{1});
    try launch.run(.{ .inputs = .{ &a, &a }, .outputs = .{&a}, .params = .{} });
    try launch.synchronize();
    var runs = [1]f64{@floatFromInt(started.durationTo(.now(io, .awake)).nanoseconds)};
    assert(runs[0] > 0);
    return .{ .ordinal = ordinal, .description = description, .start = timing.summarize(&runs) };
}

/// Measures the card `opened` names. Every slice of the result lives in
/// `arena`; `gpa` holds nothing on return.
/// Errors: the driver's, allocation.
/// Asserts that the host has its model rows, which the card's break-even is found against.
pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, host: *const Host, opened: Opened, record: Record, sizes: Sizes) !Card {
    assert(host.models.len > 0);
    assert(sizes.repeats >= 1);
    var launch: SumLaunch = try .init(opened.ordinal);
    defer launch.deinit();
    const models = try model_rows.measure(gpa, arena, io, opened.ordinal, sizes.instances, sizes.repeats);
    var card: Card = .{
        .name = try arena.dupe(u8, opened.description.name()),
        .backend = .cuda,
        .oracle_passed = record.oracle_passed,
        .driver = if (record.driver) |text| try arena.dupe(u8, text) else null,
        .fp32_per_fp64 = .{ .value = @floatFromInt(opened.description.fp32_per_fp64), .evidence = .published },
        .memory_bytes = .{ .value = opened.description.memory_bytes, .evidence = .published },
        .driver_start_milliseconds = .{ .value = opened.start.nanoseconds * 1e-6, .evidence = .measured, .sample = opened.start.sample },
        .launch_microseconds = try launchWait(io, &launch, sizes),
        .bus_gigabytes_per_second = try bus(gpa, io, &launch, sizes),
        .stream_terabytes_per_second = try sumRate(gpa, io, &launch, sizes.stream_elements, 1, sizes.repeats),
        .cache_terabytes_per_second = try sumRate(gpa, io, &launch, sizes.cache_elements, sizes.cache_launches, sizes.repeats),
        .chain_step_microseconds = try solver_rows.chainStep(gpa, io, opened.ordinal, sizes.solver, sizes.repeats),
        .pair_lanes = try arena.dupe(machine.PairRow, &.{try solver_rows.pairLane(gpa, io, opened.ordinal, sizes.solver, sizes.repeats)}),
        .factors = try solver_rows.factorRows(gpa, arena, io, opened.ordinal, sizes.solver, sizes.repeats),
        .models = models,
    };
    card.evaluate_fixed_microseconds = model_rows.fixed(models);
    card.evaluate_instances_min = model_rows.breakEven(host, models);
    assert(machine.flaw(&.{ .host = host.*, .cards = &.{card} }) == null);
    return card;
}

// ---- private ----

/// One launch of the sum kernel over one element and the wait for it.
fn launchWait(io: std.Io, launch: *SumLaunch, sizes: Sizes) !Known(f64) {
    var a = try launch.alloc(1);
    defer a.free();
    try a.upload(&.{1});
    const Wait = struct {
        launch: *SumLaunch,
        a: *SumLaunch.Column,
        fn run(work: *const @This()) exec.Error!void {
            try work.launch.run(.{ .inputs = .{ work.a, work.a }, .outputs = .{work.a}, .params = .{} });
            try work.launch.synchronize();
        }
    };
    const timed = try timing.time(io, sizes.launch_repeats, &Wait{ .launch = launch, .a = &a }, Wait.run);
    return .{ .value = timed.nanoseconds * 1e-3, .evidence = .measured, .sample = timed.sample };
}

/// A column's copy to the card and back, the slower direction: this core's
/// columns are copied from pageable host memory.
fn bus(gpa: Allocator, io: std.Io, launch: *SumLaunch, sizes: Sizes) !Known(f64) {
    const values = try gpa.alloc(f64, sizes.bus_elements);
    defer gpa.free(values);
    @memset(values, 0.5);
    var column = try launch.alloc(values.len);
    defer column.free();
    const Copy = struct {
        column: *SumLaunch.Column,
        values: []f64,
        fn up(work: *const @This()) exec.Error!void {
            try work.column.upload(work.values);
        }
        fn down(work: *const @This()) exec.Error!void {
            try work.column.download(work.values);
        }
    };
    const copy: Copy = .{ .column = &column, .values = values };
    const up = try timing.time(io, sizes.repeats, &copy, Copy.up);
    const down = try timing.time(io, sizes.repeats, &copy, Copy.down);
    const slower = if (up.nanoseconds > down.nanoseconds) up else down;
    return .{ .value = 8 * @as(f64, @floatFromInt(values.len)) / slower.nanoseconds, .evidence = .measured, .sample = slower.sample };
}

/// The sum kernel over three columns of `elements`, `launches` queued and
/// then waited for, counting two columns read and one written.
fn sumRate(gpa: Allocator, io: std.Io, launch: *SumLaunch, elements: usize, launches: u32, repeats: u32) !Known(f64) {
    assert(launches >= 1);
    const values = try gpa.alloc(f64, elements);
    defer gpa.free(values);
    for (values, 0..) |*value, index| value.* = @floatFromInt(index % 1024);
    var columns: [3]SumLaunch.Column = undefined;
    var made: usize = 0;
    defer for (columns[0..made]) |*column| column.free();
    for (&columns) |*column| {
        column.* = try launch.alloc(elements);
        made += 1;
        try column.upload(values);
    }
    const Stream = struct {
        launch: *SumLaunch,
        columns: *[3]SumLaunch.Column,
        launches: u32,
        fn run(work: *const @This()) exec.Error!void {
            for (0..work.launches) |_| try work.launch.run(.{ .inputs = .{ &work.columns[0], &work.columns[1] }, .outputs = .{&work.columns[2]}, .params = .{} });
            try work.launch.synchronize();
        }
    };
    const timed = try timing.time(io, repeats, &Stream{ .launch = launch, .columns = &columns, .launches = launches }, Stream.run);
    const bytes = 24 * @as(f64, @floatFromInt(elements)) * @as(f64, @floatFromInt(launches));
    return .{ .value = bytes / timed.nanoseconds * 1e-3, .evidence = .measured, .sample = timed.sample };
}
