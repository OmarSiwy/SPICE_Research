//! Suite: ESpice's recorded placement verdicts, replayed. `placement.tsv`
//! (13 decks with their evaluation counts, batch sizes and the wall time
//! measured on each side) and ESpice's hand-built fixture of the laptop in;
//! one plan per deck out, checked against the side that was measured faster.
//! Cites: ESpice `development` (a5364cd): `src/analysis/gpu/placement.tsv`
//! (copied; its header says how each column was measured),
//! `src/analysis/price_tests.zig` (the table of each deck's models and the
//! shape of the check) and `docs/perf_research/08-placement.md` section 1,
//! "The placement oracle" (docs/PROVENANCE.md).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const exec = @import("exec");
const plan = @import("plan");
const machines = @import("machines.zig");

/// A win inside this factor is a tie: the walls wander by that much from
/// run to run, so either side is a right answer.
const tie = 1.3;

/// The largest error ESpice recorded between a priced and a measured wall
/// ratio on these decks (3.25 times, on `scaling_inverter_chain_4k`).
const size_error_bound = 3.3;

/// The model of each device batch of a deck, in the order of its `rows`
/// column. The inverter decks hold two batches of one model, n-channel and
/// p-channel. A history line (ltra, cpl, txl) has no row in any machine file.
/// Read off the decks' cards by ESpice (`price_tests.zig`, `deck_models`).
const deck_models = [_]struct { deck: []const u8, models: []const []const u8 }{
    .{ .deck = "tran/ltra_tran_long_run_past_8192", .models = &.{ "resistor", "vsource", "ltra" } },
    .{ .deck = "tran/cpl_tran_history_past_2048", .models = &.{ "resistor", "vsource", "cpl" } },
    .{ .deck = "tran/bench_tline_cpl3_4_line", .models = &.{ "resistor", "vsource", "cpl" } },
    .{ .deck = "tran/cpl_tran_even_mode", .models = &.{ "resistor", "vsource", "cpl" } },
    .{ .deck = "tran/bench_tline_txl1_1_line", .models = &.{ "mos1", "vsource", "txl" } },
    .{ .deck = "tran/device_lossy_tline", .models = &.{ "resistor", "vsource", "ltra" } },
    .{ .deck = "four/sine", .models = &.{ "resistor", "vsource" } },
    .{ .deck = "dc/device_hisim2", .models = &.{ "hisim2", "vsource" } },
    .{ .deck = "stress/scaling_parallel_inverters_100", .models = &.{ "mos1", "mos1", "vsource" } },
    .{ .deck = "stress/scaling_parallel_inverters_2000", .models = &.{ "mos1", "mos1", "vsource" } },
    .{ .deck = "stress/scaling_inverter_chain_256", .models = &.{ "mos1", "mos1", "vsource" } },
    .{ .deck = "stress/scaling_inverter_chain_4k", .models = &.{ "mos1", "mos1", "vsource" } },
    .{ .deck = "tran/txl_wide_batch_1000", .models = &.{ "txl", "resistor", "vsource" } },
};

/// Decks the planner puts on the side that was measured slower, each with
/// the reason. Each must miss, so a change that lands one fails until its
/// line goes.
const known_misses = [_][]const u8{
    // CPU 6.60 s, card 3.44 s. The TXL line has no model row, so only the
    // resistors and the source are priced and they stay on the host. ESpice
    // re-measured this deck later at 2.42 s against 3.45 s (commit d36ae56c),
    // which the table does not carry.
    "tran/txl_wide_batch_1000",
};

/// One line of `placement.tsv`.
const Deck = struct {
    name: []const u8,
    evaluations: u32,
    fixed_microseconds: f64,
    models: [4]plan.ModelCount,
    model_count: usize,
    /// Every batch has a model row on both sides.
    fully_priced: bool,
    cpu_seconds: f64,
    card_seconds: f64,
};

// ---- private ----

fn parseDeck(line: []const u8) !Deck {
    var columns = std.mem.splitScalar(u8, line, '\t');
    const name = columns.next().?;
    const models = for (deck_models) |row| {
        if (std.mem.eql(u8, row.deck, name)) break row.models;
    } else return error.DeckWithoutModels;
    var deck: Deck = .{
        .name = name,
        .evaluations = try std.fmt.parseInt(u32, columns.next().?, 10),
        .fixed_microseconds = undefined,
        .models = undefined,
        .model_count = 0,
        .fully_priced = true,
        .cpu_seconds = undefined,
        .card_seconds = undefined,
    };
    _ = columns.next().?; // init_us: the fixture's driver start prices it.
    deck.fixed_microseconds = try std.fmt.parseFloat(f64, columns.next().?);
    var batches = std.mem.splitScalar(u8, columns.next().?, ',');
    while (batches.next()) |batch| : (deck.model_count += 1) {
        const kernel = models[deck.model_count];
        const count = try std.fmt.parseInt(u32, batch[0..std.mem.findScalar(u8, batch, ':').?], 10);
        deck.models[deck.model_count] = .{ .kernel = kernel, .instances = count };
        const history_line = std.mem.eql(u8, kernel, "ltra") or std.mem.eql(u8, kernel, "cpl") or std.mem.eql(u8, kernel, "txl");
        if (history_line) deck.fully_priced = false;
    }
    try testing.expectEqual(models.len, deck.model_count);
    deck.cpu_seconds = try std.fmt.parseFloat(f64, columns.next().?);
    deck.card_seconds = try std.fmt.parseFloat(f64, columns.next().?);
    return deck;
}

/// The deck as the planner sees it: its batches, its evaluation count, and
/// the bytes per pass that give the table's recorded fixed cost on the
/// fixture's bus. Nothing about the factor is recorded, so it is empty.
fn featuresOf(deck: *const Deck, bus_gigabytes_per_second: f64, fixed_microseconds: f64) plan.Features {
    var devices: u32 = 0;
    for (deck.models[0..deck.model_count]) |model| devices += model.instances;
    const transfer = (deck.fixed_microseconds - fixed_microseconds) * bus_gigabytes_per_second * 1e3;
    return .{
        .family = .transient,
        .unknowns = 1,
        .devices = devices,
        .jacobian_nonzeros = 0,
        .factor_nonzeros = 0,
        .newton_iterations = deck.evaluations,
        .factor_pairs = 0,
        .critical_path_depth = 0,
        .widest_front = 0,
        .models = deck.models[0..deck.model_count],
        .transfer_bytes = @intFromFloat(@round(transfer)),
    };
}

fn isKnownMiss(name: []const u8) bool {
    for (known_misses) |known| if (std.mem.eql(u8, known, name)) return true;
    return false;
}

/// The whole wall the plan estimates, in seconds: every priced region.
fn estimatedSeconds(placed: plan.Plan) f64 {
    var total: f64 = 0;
    for (placed.estimate_nanoseconds) |priced| total += priced orelse 0;
    return total * 1e-9;
}

test "each recorded deck lands on its measured winner, and a tie passes either way" {
    // Oracle: the walls ESpice measured on each side, by deck name. A verdict is right
    // when the chosen side's wall is within 1.3 times the other's. A known miss must miss.
    const machine = machines.espice_fixture;
    const card = machine.cards[0];
    var lines = std.mem.tokenizeScalar(u8, @embedFile("placement.tsv"), '\n');
    var deck_total: usize = 0;
    var missed: usize = 0;
    var header_seen = false;
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        if (!header_seen) {
            header_seen = true;
            continue;
        }
        const deck = try parseDeck(line);
        const features = featuresOf(&deck, card.bus_gigabytes_per_second.?.value, card.evaluate_fixed_microseconds.?.value);
        const placed = try plan.place(&machine, &features, .{}, .{});
        const on_card = placed.where.evaluate != .cpu;
        const right = if (on_card) tie * deck.cpu_seconds >= deck.card_seconds else tie * deck.card_seconds >= deck.cpu_seconds;
        errdefer std.debug.print("{s}: placed on {t} ({t}); measured cpu {d} s, card {d} s\n", .{
            deck.name, placed.where.evaluate, placed.reasonOf(.evaluate), deck.cpu_seconds, deck.card_seconds,
        });
        try testing.expect(right != isKnownMiss(deck.name));
        try testing.expectEqual(exec.Backend.cpu, placed.where.factor);
        deck_total += 1;
        missed += @intFromBool(!right);
    }
    try testing.expectEqual(deck_models.len, deck_total);
    try testing.expectEqual(known_misses.len, missed);
}

test "the deck ESpice's margin of 3.3 kept on the host goes to the card" {
    // Oracle: the measured walls of `scaling_inverter_chain_4k`, 21.3 s on the host and
    // 3.80 s on the card. ESpice's price missed it; a margin of 1.3 must not.
    const machine = machines.espice_fixture;
    const models = [_]plan.ModelCount{
        .{ .kernel = "mos1", .instances = 4000 },
        .{ .kernel = "mos1", .instances = 4000 },
        .{ .kernel = "vsource", .instances = 2 },
    };
    const deck: Deck = .{
        .name = "stress/scaling_inverter_chain_4k",
        .evaluations = 6955,
        .fixed_microseconds = 146,
        .models = models ++ [_]plan.ModelCount{undefined},
        .model_count = 3,
        .fully_priced = true,
        .cpu_seconds = 21.3,
        .card_seconds = 3.80,
    };
    const features = featuresOf(&deck, 11, 40);
    const placed = try plan.place(&machine, &features, .{}, .{});
    try testing.expectEqual(exec.Backend.cuda, placed.where.evaluate);
    try testing.expectEqual(plan.Reason.card_cheaper, placed.reasonOf(.evaluate));
    try testing.expectEqual(@as(?u8, 0), placed.where.card);
}

test "the estimate of each fully priced deck is within ESpice's recorded error of its measured walls" {
    // Oracle: the measured wall ratio, card over host, by deck name. The plan pinned to
    // each side gives the priced ratio; ESpice recorded that its price is off by up to
    // 3.25 times on these decks, and the estimate here must not be further off than 3.3.
    const machine = machines.espice_fixture;
    const card = machine.cards[0];
    var lines = std.mem.tokenizeScalar(u8, @embedFile("placement.tsv"), '\n');
    var compared: usize = 0;
    var worst: f64 = 1;
    var header_seen = false;
    while (lines.next()) |line| {
        if (line[0] == '#') continue;
        if (!header_seen) {
            header_seen = true;
            continue;
        }
        const deck = try parseDeck(line);
        if (!deck.fully_priced) continue;
        const features = featuresOf(&deck, card.bus_gigabytes_per_second.?.value, card.evaluate_fixed_microseconds.?.value);
        const on_host = try plan.place(&machine, &features, .{}, .{ .evaluate = .cpu });
        const on_card = try plan.place(&machine, &features, .{}, .{ .evaluate = .cuda });
        try testing.expect(on_host.estimate(.evaluate) != null);
        try testing.expect(on_card.estimate(.launch_sync) != null);
        const priced = estimatedSeconds(on_card) / estimatedSeconds(on_host);
        const measured = deck.card_seconds / deck.cpu_seconds;
        const off = @max(priced / measured, measured / priced);
        errdefer std.debug.print("{s}: priced ratio {d:.3}, measured {d:.3}\n", .{ deck.name, priced, measured });
        try testing.expect(off <= size_error_bound);
        worst = @max(worst, off);
        compared += 1;
    }
    // Six decks have no history line; the worst of them is the inverter chain.
    try testing.expectEqual(@as(usize, 6), compared);
    try testing.expect(worst > 2);
}
