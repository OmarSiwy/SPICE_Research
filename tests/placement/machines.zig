//! Suite: the machine files shipped as test data. The four files of
//! `machines/` in, as typed values the compiler read and as text the
//! reader parses; out, the checks that both readings agree, that the writer
//! round-trips them, and that the numbers are the build brief's.
//! Cites: build brief 2.2 (the laptop), 2.6 (the A100 and H100 columns) and
//! 4.9 ("Machine file").
//!
//! Contents:
//! - `pub const laptop`, `a100`, `h100`: the three example files.
//! - `pub const espice_fixture`: ESpice's hand-built fixture of the laptop.
//! - `pub const laptop_proven`: the laptop as if its card had passed the oracle.
//! - `pub const datacenter`: the A100 with the rows a composed lane price needs.
//! - `pub fn withCard(comptime machine: Machine, comptime card: Card) Machine`

const std = @import("std");
const testing = std.testing;
const plan = @import("plan");
const Machine = plan.machine.Machine;
const Card = plan.machine.Card;
const Known = plan.machine.Known;

pub const laptop: Machine = @import("machines/laptop_rtx4060.zon");
pub const a100: Machine = @import("machines/a100.zon");
pub const h100: Machine = @import("machines/h100.zon");
pub const espice_fixture: Machine = @import("machines/espice_fixture.zon");

/// The laptop example with the two things a card path needs and the brief
/// does not give: the oracle flag set, and the 8 GB of card memory that
/// ESpice's fixture records. Tests that replay a measured verdict use it.
pub const laptop_proven: Machine = blk: {
    var card = laptop.cards[0];
    card.oracle_passed = true;
    card.memory_bytes = .{ .value = 8_000_000_000, .evidence = .espice_measured };
    break :blk withCard(laptop, card);
};

/// A datacenter card priced by the composed lane price: the A100 example
/// with the rows the brief lists as not run supplied by this test (a chain
/// step of 0.85 us is ESpice's model figure; the rest are round numbers),
/// against a host of 8 cores.
pub const datacenter: Machine = blk: {
    var card = a100.cards[0];
    card.oracle_passed = true;
    card.driver_start_milliseconds = .{ .value = 300, .evidence = .argued };
    card.evaluate_fixed_microseconds = .{ .value = 40, .evidence = .argued };
    card.chain_step_microseconds = .{ .value = 0.85, .evidence = .espice_model };
    card.models = &.{.{ .kernel = "bsim4", .evaluate = &.{
        .{ .size = 1_000, .microseconds = 45, .evidence = .argued },
        .{ .size = 1_000_000, .microseconds = 5_040, .evidence = .argued },
    } }};
    break :blk withCard(.{ .host = .{
        .name = "test host",
        .cores = .{ .value = 8, .evidence = .argued },
        .factor = .{ .nanoseconds_per_pair = .{ .value = 0.5, .evidence = .argued } },
        .models = &.{.{ .kernel = "bsim4", .evaluate = &.{.{ .size = 1_000, .microseconds = 500, .evidence = .argued }} }},
    } }, card);
};

/// One shipped file: the value the compiler read and the text on disk.
const File = struct { name: []const u8, machine: Machine, text: [:0]const u8 };

const files = [_]File{
    .{ .name = "laptop_rtx4060", .machine = laptop, .text = @embedFile("machines/laptop_rtx4060.zon") },
    .{ .name = "a100", .machine = a100, .text = @embedFile("machines/a100.zon") },
    .{ .name = "h100", .machine = h100, .text = @embedFile("machines/h100.zon") },
    .{ .name = "espice_fixture", .machine = espice_fixture, .text = @embedFile("machines/espice_fixture.zon") },
};

/// `machine` with `card` as its only card.
pub fn withCard(comptime machine: Machine, comptime card: Card) Machine {
    const cards = [_]Card{card};
    return .{ .host = machine.host, .cards = &cards };
}

test "the reader gives the machine the compiler read from the same file" {
    // Oracle: Zig's own ZON import of the same bytes, an independent reader of the format.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for (files) |file| {
        errdefer std.debug.print("file {s}\n", .{file.name});
        var diagnostics: std.zon.parse.Diagnostics = undefined;
        const read = try plan.machine.parse(gpa, arena.allocator(), file.text, &diagnostics);
        try testing.expectEqualDeep(file.machine, read);
        try testing.expectEqual(@as(?plan.machine.Flaw, null), plan.machine.flaw(&read));
    }
}

test "the writer round-trips every shipped machine" {
    // Oracle: the round trip. Written and read again, each machine equals itself.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for (files) |file| {
        errdefer std.debug.print("file {s}\n", .{file.name});
        var text: std.Io.Writer.Allocating = .init(gpa);
        defer text.deinit();
        try plan.machine.write(file.machine, &text.writer);
        const source = try arena.allocator().dupeSentinel(u8, text.written(), 0);
        var diagnostics: std.zon.parse.Diagnostics = undefined;
        try testing.expectEqualDeep(file.machine, try plan.machine.parse(gpa, arena.allocator(), source, &diagnostics));
    }
}

test "the example files hold the brief's numbers and leave the unknown ones absent" {
    // Oracle: build brief 2.2 and table 2.6, typed here from the brief, not from the files.
    const rtx = laptop.cards[0];
    try testing.expectEqual(@as(f64, 61), rtx.fp32_per_fp64.?.value);
    try testing.expectEqual(@as(f64, 311), rtx.driver_start_milliseconds.?.value);
    try testing.expectEqual(@as(f64, 40), rtx.evaluate_fixed_microseconds.?.value);
    try testing.expectEqual(@as(f64, 100), rtx.evaluate_instances_min.?.value);
    try testing.expectEqual(@as(u32, 8), laptop.host.cores.?.value);
    try testing.expectEqual(@as(?Known(u64), null), rtx.memory_bytes);
    try testing.expectEqual(@as(usize, 0), rtx.pair_lanes.len);
    // The lane rows are the brief's affine fit at its two measured sizes.
    for (rtx.lanes) |row| {
        const lanes: f64 = @floatFromInt(row.lanes);
        try testing.expectApproxEqRel(2.54 + 0.844e-3 * lanes, row.card_seconds, 1e-12);
        try testing.expectApproxEqRel(1.78e-3 * lanes, row.host_seconds, 1e-12);
    }

    const expected = [_]struct { card: Card, fp64: f64, bus: f64, stream: f64, cache: f64, pair: f64, least: f64 }{
        .{ .card = a100.cards[0], .fp64 = 1.99, .bus = 26, .stream = 1.66, .cache = 4.1, .pair = 12.3, .least = 44 },
        .{ .card = h100.cards[0], .fp64 = 1.83, .bus = 54, .stream = 2.96, .cache = 6.4, .pair = 6.7, .least = 31 },
    };
    for (expected) |want| {
        try testing.expectEqual(want.fp64, want.card.fp32_per_fp64.?.value);
        try testing.expectEqual(want.bus, want.card.bus_gigabytes_per_second.?.value);
        try testing.expectEqual(want.stream, want.card.stream_terabytes_per_second.?.value);
        try testing.expectEqual(want.cache, want.card.cache_terabytes_per_second.?.value);
        try testing.expectEqual(want.pair, want.card.pair_lanes[0].picoseconds);
        try testing.expectEqual(plan.machine.KernelForm.bytes_24, want.card.pair_lanes[0].form);
        try testing.expectEqual(want.least, want.card.evaluate_instances_min.?.value);
        // What the brief lists as not run stays absent.
        try testing.expectEqual(@as(?Known(f64), null), want.card.chain_step_microseconds);
        try testing.expectEqual(@as(?Known(f64), null), want.card.driver_start_milliseconds);
        try testing.expectEqual(@as(usize, 0), want.card.models.len);
        try testing.expectEqual(@as(usize, 0), want.card.factors.len);
        try testing.expectEqual(@as(usize, 0), want.card.lanes.len);
    }
}

test "no shipped example card has passed the oracle" {
    // Oracle: the fact that no kernel of this core has run on a card
    // (docs/ARCHITECTURE.md, known gaps). The flag must not be set by a file.
    for ([_]Machine{ laptop, a100, h100 }) |machine| {
        for (machine.cards) |card| try testing.expect(!card.oracle_passed);
    }
}
