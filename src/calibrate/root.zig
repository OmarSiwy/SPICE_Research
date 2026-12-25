//! The `calibrate` module: this machine and the first CUDA card it opens
//! in; a machine file of every row the schema has that the core's own code
//! can measure here out, each row with its evidence (`measured`, or
//! `published` for the driver's own figures), its sample (runs and spread)
//! and the file's calibration record (date, tool). A row it cannot measure
//! is left out, never guessed: the planner then refuses to price the path
//! that needs it. Imports `core`, `probe`, `exec`, `device`, `kernel`,
//! `solver`, `assembly` and `plan`.
//! Cites: build brief 4.9 ("Machine file: written once per machine by an
//! external calibration tool"); docs/REQUESTS.md requests 11 and 18;
//! docs/ARCHITECTURE.md section 14.
//!
//! Contents:
//! - `pub const hardware`: what this machine says it is.
//! - `pub const host`, `pub const card`, `pub const timing`, `pub const problems`: the parts.
//! - `pub const Options = struct`: what one calibration times and records.
//! - `pub const full: Options`, `pub const quick: Options`: the two size sets.
//! - `pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, options: Options) !Machine`
//! - `pub fn date(io: std.Io, buffer: *[10]u8) []const u8`: today in UTC, `YYYY-MM-DD`.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const plan = @import("plan");
const Machine = plan.machine.Machine;

/// What this machine says it is, to match a saved calibration by.
pub const hardware = @import("hardware.zig");
/// The host's rows.
pub const host = @import("host.zig");
/// A card's rows.
pub const card = @import("card.zig");
/// Medians, spreads and crossovers.
pub const timing = @import("timing.zig");
/// The generated matrices and model circuits every machine is timed on.
pub const problems = @import("problems.zig");

/// What one calibration times and records.
pub const Options = struct {
    host: host.Sizes,
    card: card.Sizes,
    record: card.Record,
    /// The program and the commit it was built from, as the file records it.
    tool: []const u8,
};

/// The sizes a machine file is measured at: model rows from one instance
/// to 100,000 on the host, past which a pass goes by its memory and grows in
/// proportion, as the planner prices it, and to a million on a card
/// (instances times lanes), whose crossovers lie at some hundreds.
pub const full: Options = .{
    .host = .{
        // One transistor, then decades: a circuit's batches of 100, 1,000 and 10,000 are rows.
        .instances = &.{ 1, 100, 1000, 10000, 100000 },
        .factor_side = 64,
        .factor_front = 512,
        .between_elements = 1 << 18,
        .stream_elements = 1 << 24,
        .repeats = 7,
        .short_repeats = 100,
    },
    .card = .{
        .repeats = 7,
        .launch_repeats = 2000,
        .bus_elements = 1 << 25,
        .stream_elements = 1 << 25,
        .cache_elements = 1 << 18,
        .cache_launches = 200,
        .solver = .{
            .chain = .{ 1000, 16000 },
            .pair_side = 8,
            .pair_lanes = .{ 16384, 131072 },
            .factor_sides = &.{ 16, 48 },
            .factor_paths = &.{ 1000, 16000 },
        },
        .instances = &.{ 1, 64, 1024, 16384, 262144, 1048576 },
    },
    .record = .{ .driver = null, .oracle_passed = false },
    .tool = "zig build calibrate",
};

/// A small set that runs in seconds: for this module's tests and a quick look.
pub const quick: Options = .{
    .host = .{ .instances = &.{ 1, 16, 256 }, .factor_side = 16, .factor_front = 96, .between_elements = 1 << 10, .stream_elements = 1 << 16, .repeats = 3, .short_repeats = 3 },
    .card = .{
        .repeats = 3,
        .launch_repeats = 50,
        .bus_elements = 1 << 16,
        .stream_elements = 1 << 16,
        .cache_elements = 1 << 12,
        .cache_launches = 10,
        .solver = .{ .chain = .{ 100, 400 }, .pair_side = 6, .pair_lanes = .{ 256, 1024 }, .factor_sides = &.{ 6, 10 }, .factor_paths = &.{ 100, 400 } },
        .instances = &.{ 1, 64, 1024 },
    },
    .record = .{ .driver = null, .oracle_passed = false },
    .tool = "zig build calibrate",
};

/// Measures this machine: the first CUDA card first, so that its start is
/// the process's first driver call, then the host, then the card's rows
/// against the host's. A machine with no CUDA card gets a file of its host
/// alone. Every slice of the result lives in `arena`; `gpa` holds nothing
/// on return.
/// Errors: allocation, a pool that does not start, the driver's once a card opened.
pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, options: Options) !Machine {
    assert(options.tool.len > 0);
    const opened = try card.open(io, 0);
    const measured_host = try host.measure(gpa, arena, io, options.host);
    var buffer: [10]u8 = undefined;
    var machine: Machine = .{
        .host = measured_host,
        .calibration = .{ .date = try arena.dupe(u8, date(io, &buffer)), .tool = try arena.dupe(u8, options.tool) },
    };
    if (opened) |found| {
        const cards = try arena.alloc(plan.machine.Card, 1);
        cards[0] = try card.measure(gpa, arena, io, &machine.host, found, options.record, options.card);
        machine.cards = cards;
    }
    assert(plan.machine.flaw(&machine) == null);
    return machine;
}

/// Today in UTC as `YYYY-MM-DD`, written into `buffer`.
pub fn date(io: std.Io, buffer: *[10]u8) []const u8 {
    const now = std.Io.Timestamp.now(io, .real).toNanoseconds();
    assert(now > 0);
    const seconds: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@divFloor(now, std.time.ns_per_s)) };
    const year_day = seconds.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    return std.fmt.bufPrint(buffer, "{d:0>4}-{d:0>2}-{d:0>2}", .{ year_day.year, month_day.month.numeric(), month_day.day_index + 1 }) catch unreachable;
}

// ---- tests ----

const testing = std.testing;

test "a quick calibration writes a file the planner accepts and leaves unmeasured rows out" {
    // Oracle: the schema's own check (`flaw`) and the rules of the header: every
    // measured number carries a sample, no lane row is invented, and without a CUDA
    // card the file holds the host alone.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const measured = try measure(gpa, arena.allocator(), testing.io, quick);
    try testing.expectEqual(@as(?plan.machine.Flaw, null), plan.machine.flaw(&measured));
    // A fit on so few runs of an unoptimised build may give one term of a factor's price nothing, never both.
    const factor = &measured.host.factor;
    try testing.expect(factor.nanoseconds_per_pair != null or factor.nanoseconds_per_entry != null);
    for ([_]?plan.machine.Known(f64){ factor.nanoseconds_per_pair, factor.nanoseconds_per_entry, factor.nanoseconds_per_solve_entry }) |price| if (price) |known| try testing.expect(known.sample != null);
    try testing.expectEqual(@as(?plan.machine.Known(u32), null), measured.host.memory_channels);
    for (measured.host.models) |model| try testing.expectEqual(quick.host.instances.len, model.evaluate.len);
    for (measured.cards) |found| {
        try testing.expectEqual(@as(usize, 0), found.lanes.len);
        try testing.expect(!found.oracle_passed);
    }
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try plan.machine.write(measured, &text.writer);
    try testing.expect(std.mem.find(u8, text.written(), ".calibration") != null);
}

test date {
    // Oracle: the format alone; the day itself is the clock's.
    var buffer: [10]u8 = undefined;
    const today = date(testing.io, &buffer);
    try testing.expectEqual(@as(usize, 10), today.len);
    try testing.expectEqual(@as(u8, '-'), today[4]);
    try testing.expectEqual(@as(u8, '-'), today[7]);
}

test {
    _ = hardware;
    _ = host;
    _ = timing;
    _ = problems;
    _ = @import("fit.zig");
}
