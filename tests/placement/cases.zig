//! Suite: the placement cases ESpice's table lacks, written by hand: a tiny
//! deck, a thick post-layout deck, an LU-bound deck, lane sweeps on each
//! side of a crossover, a host-bound lane family, a card that has not
//! passed its oracle, and the contract and pin rules. A machine and one
//! `Features` in; the plan's choices, reasons and estimates out, each
//! against a verdict the build brief records or arithmetic done by hand in
//! the test's comment.
//! Cites: build brief 2.2 (the measured laptop verdicts), 2.5 and 2.6 (the
//! lane rule and the card rows), 4.9 ("Rules to start from") and decisions
//! 6.1, 6.3 and 6.12; ESpice `lu_price.zig` (the rent-or-buy rows).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const exec = @import("exec");
const plan = @import("plan");
const machines = @import("machines.zig");
const Machine = plan.machine.Machine;
const Card = plan.machine.Card;
const Features = plan.Features;

/// A small transient on one circuit; each test changes what it is about.
const small: Features = .{
    .family = .transient,
    .unknowns = 1_000,
    .devices = 500,
    .jacobian_nonzeros = 6_000,
    .factor_nonzeros = 10_000,
    .newton_iterations = 3,
    .time_steps = 1_000,
    .factor_pairs = 100_000,
    .critical_path_depth = 50,
    .widest_front = 20,
};

/// A thick post-layout deck: 2,000 pairs per unknown, 100 pairs per factor nonzero.
const thick: Features = .{
    .family = .transient,
    .unknowns = 73_000,
    .devices = 10_000,
    .jacobian_nonzeros = 600_000,
    .factor_nonzeros = 1_460_000,
    .newton_iterations = 3,
    .time_steps = 1_000,
    .linear_parasitic_share = 0.8,
    .factor_pairs = 146_000_000,
    .critical_path_depth = 1_103,
    .widest_front = 615,
    .models = &.{.{ .kernel = "bsim4", .instances = 10_000 }},
    .krylov_iterations = 30,
};

/// The same deck with its factor counted under nested dissection too: half
/// minimum degree's pairs (the brief's 0.38 to 0.55 on real designs) and a
/// shallower chain.
const thick_dissected: Features = blk: {
    var dissected = thick;
    dissected.dissected = .{ .nonzeros = 1_300_000, .pairs = 73_000_000, .depth = 450, .widest_front = 640, .wide_front_share = 0.9 };
    break :blk dissected;
};

/// Every registered item the planner chooses among.
const all_proven: plan.ItemSet = .initMany(&.{ .nested_dissection, .step_machine, .multilevel_monte_carlo, .torn_krylov, .bit_equal_bypass, .wave_order_start });

/// One circuit whose evaluation a card does almost for nothing, on a host
/// where 10,000 instances cost 2,000 us a pass and a pair 0.5 ns.
const fast_card: Machine = blk: {
    var card = machines.a100.cards[0];
    card.oracle_passed = true;
    card.driver_start_milliseconds = .{ .value = 300, .evidence = .argued };
    card.evaluate_fixed_microseconds = .{ .value = 40, .evidence = .argued };
    card.models = &.{.{ .kernel = "bsim4", .evaluate = &.{.{ .size = 10_000, .microseconds = 50, .evidence = .argued }} }};
    break :blk machines.withCard(.{ .host = .{
        .name = "test host",
        .cores = .{ .value = 8, .evidence = .argued },
        .factor = .{ .nanoseconds_per_pair = .{ .value = 0.5, .evidence = .argued } },
        .models = &.{.{ .kernel = "bsim4", .evaluate = &.{.{ .size = 10_000, .microseconds = 2_000, .evidence = .argued }} }},
    } }, card);
};

// ---- private ----

fn lanesOf(family: plan.Family, lanes: u32) Features {
    var features = small;
    features.family = family;
    features.lanes = lanes;
    return features;
}

fn expectRefused(field: plan.Field, cause: plan.Error, machine: *const Machine, features: *const Features, contract: plan.Contract, overrides: plan.Overrides) !void {
    try testing.expectError(cause, plan.place(machine, features, contract, overrides));
    try testing.expectEqual(@as(?plan.Refusal, .{ .field = field, .cause = cause }), plan.refusal(machine, features, contract, overrides));
}

test "a tiny deck stays on the host" {
    // Oracle: build brief 2.2, "tiny decks CPU" (0.004 to 0.064 s on the host against
    // 0.26 to 0.46 s more on the card). On ESpice's fixture the price says so; on the
    // brief's own laptop file the five instances are under the 100 a launch needs.
    var features = small;
    features.models = &.{ .{ .kernel = "mos1", .instances = 5 }, .{ .kernel = "vsource", .instances = 1 } };
    const priced = try plan.place(&machines.espice_fixture, &features, .{}, .{});
    try testing.expectEqual(exec.Backend.cpu, priced.where.evaluate);
    try testing.expectEqual(plan.Reason.host_cheaper, priced.reasonOf(.evaluate));
    try testing.expectEqual(@as(?u8, null), priced.where.card);

    const gated = try plan.place(&machines.laptop_proven, &features, .{}, .{});
    try testing.expectEqual(exec.Backend.cpu, gated.where.evaluate);
    try testing.expectEqual(plan.Reason.no_batch_dimension, gated.reasonOf(.evaluate));
}

test "the driver start is repaid only by enough passes" {
    // Oracle: hand arithmetic on ESpice's fixture rows for the 4k inverter chain. A pass
    // costs 2 x 276.13 + 0.10 = 552.37 us on the host; on the card 40 us fixed, 2 x 40.66
    // + 3.5 us of kernels and 106 us of transfer, 230.83 us, which the margin makes 300.08.
    // Each pass saves 252.29 us, so the 350 ms driver start is repaid from 1,388 passes on.
    var features = small;
    features.models = &.{
        .{ .kernel = "mos1", .instances = 4_000 },
        .{ .kernel = "mos1", .instances = 4_000 },
        .{ .kernel = "vsource", .instances = 2 },
    };
    features.factor_pairs = 0;
    features.transfer_bytes = 106 * 11_000;
    features.time_steps = 1;
    for ([_]struct { passes: u32, backend: exec.Backend }{
        .{ .passes = 1_300, .backend = .cpu },
        .{ .passes = 1_387, .backend = .cpu },
        .{ .passes = 1_388, .backend = .cuda },
        .{ .passes = 1_500, .backend = .cuda },
    }) |case| {
        errdefer std.debug.print("passes {d}\n", .{case.passes});
        features.newton_iterations = case.passes;
        const placed = try plan.place(&machines.espice_fixture, &features, .{}, .{});
        try testing.expectEqual(case.backend, placed.where.evaluate);
    }
}

test "a thick post-layout deck: nested dissection and the torn solver are named, and chosen only once proven" {
    // Oracle: the brief's rules by hand. 146M pairs over 73,000 unknowns is 2,000 per
    // unknown, a thick block. With g = 30 the iterative bar is 2g + 4 = 64 pairs per
    // factor nonzero and the deck has 100; with g = 60 the bar is 124 and it does not pay.
    // Nested dissection is admitted by its counts: a block whose symbolic step did not
    // count it (`dissected` null) keeps minimum degree.
    const unproven = try plan.place(&machines.laptop, &thick_dissected, .{ .proven = .empty }, .{});
    try testing.expectEqual(plan.Ordering.minimum_degree, unproven.where.ordering);
    try testing.expectEqual(plan.Reason.oracle_pending, unproven.reasonOf(.ordering));
    try testing.expectEqual(plan.Linear.sparse_lu, unproven.what.linear);
    try testing.expectEqual(plan.Reason.oracle_pending, unproven.reasonOf(.linear));

    const proven = try plan.place(&machines.laptop, &thick_dissected, .{ .proven = all_proven }, .{});
    try testing.expectEqual(plan.Ordering.nested_dissection, proven.where.ordering);
    try testing.expectEqual(plan.Class.exact, proven.classOf(.ordering));
    try testing.expectEqual(plan.Reason.registered, proven.reasonOf(.ordering));
    try testing.expectEqual(plan.Linear.torn_krylov, proven.what.linear);
    try testing.expectEqual(plan.Class.tolerance, proven.classOf(.linear));

    var slow_krylov = thick_dissected;
    slow_krylov.krylov_iterations = 60;
    const direct = try plan.place(&machines.laptop, &slow_krylov, .{ .proven = all_proven }, .{});
    try testing.expectEqual(plan.Linear.sparse_lu, direct.what.linear);
    try testing.expectEqual(plan.Reason.features_do_not_admit, direct.reasonOf(.linear));

    var thin = thick_dissected;
    thin.factor_pairs = 73_000 * 499;
    thin.krylov_iterations = null;
    thin.dissected = null;
    const kept = try plan.place(&machines.laptop, &thin, .{ .proven = all_proven }, .{});
    try testing.expectEqual(plan.Ordering.minimum_degree, kept.where.ordering);
    try testing.expectEqual(plan.Reason.features_do_not_admit, kept.reasonOf(.ordering));
}

test "replay on a budget is chosen for enough BSIM4 transistors, and steps back by name from what it was not judged with" {
    // Oracle: DECISIONS RB3 and RB5 as a table written by hand: what a batch asks or holds, the choice and its reason; a pin of both refused.
    var judged = plan.Contract{};
    judged.proven.insert(.replay_budget);
    const Row = struct { bar: plan.ReplayBar = .none, pins: plan.Overrides = .{}, transistors: u32 = 500, bypass: plan.Bypass = .none, reason: plan.Reason };
    for ([_]Row{
        .{ .bypass = .budget, .reason = .registered },
        .{ .transistors = 499, .reason = .features_do_not_admit },
        .{ .bar = .ngspice_point, .reason = .ngspice_point_asked },
        .{ .bar = .grid_or_method, .reason = .replay_not_judged },
        .{ .bar = .crossings, .reason = .replay_not_judged },
        .{ .bar = .kept_state, .reason = .replay_not_judged },
        .{ .pins = .{ .integrator = .step_machine }, .reason = .replay_not_judged },
        .{ .pins = .{ .window = 4 }, .reason = .replay_not_judged },
        .{ .pins = .{ .window = 1 }, .bypass = .budget, .reason = .registered },
        .{ .pins = .{ .bypass = .none }, .reason = .pinned },
        .{ .bar = .ngspice_point, .transistors = 499, .reason = .features_do_not_admit },
    }) |row| {
        var features = small;
        features.models = &.{.{ .kernel = "bsim4va", .instances = row.transistors, .replays = true }};
        features.replay_bar = row.bar;
        const placed = try plan.place(&machines.laptop, &features, judged, row.pins);
        try testing.expectEqual(row.bypass, placed.what.bypass);
        try testing.expectEqual(row.reason, placed.reasonOf(.bypass));
        // Under the reference setting nothing of it is left, whatever is asked.
        if (row.pins.integrator == null and row.pins.window == null) try testing.expectEqual(plan.Bypass.none, (try plan.place(&machines.laptop, &features, .reference, row.pins)).what.bypass);
    }
    var features = small;
    features.models = &.{.{ .kernel = "bsim4va", .instances = 500, .replays = true }};
    try expectRefused(.bypass, error.PinNotApplicable, &machines.laptop, &features, judged, .{ .bypass = .budget, .window = 4 });
    try expectRefused(.bypass, error.PinNotApplicable, &machines.laptop, &features, judged, .{ .bypass = .budget, .integrator = .step_machine });
}

test "the unknowns of the factor are what the symbolic step built, and a pin it could not meet is refused" {
    // Oracle: the rule of `unknownsOf` by hand, one row per state of `FixedNodes`: the
    // value, its class and the reason; then a pin of the reduced matrix, taken where it
    // was built and refused elsewhere, by the contract's name where that forbids it.
    const Row = struct { plan.FixedNodes, plan.Unknowns, plan.Class, plan.Reason, ?plan.Error };
    for ([_]Row{
        .{ .taken_out, .reduced, .rounding, .sources_fix_nodes, null },
        .{ .none, .whole, .exact, .no_source_fixes_a_node, error.PinNotApplicable },
        .{ .read_whole, .whole, .exact, .matrix_read_whole, error.PinNotApplicable },
        .{ .mesh_may_tear, .whole, .exact, .mesh_may_tear, error.PinNotApplicable },
        .{ .contract_forbids, .whole, .exact, .contract_forbids, error.PinForbidden },
        .{ .other_solver, .whole, .exact, .not_applicable, error.PinNotApplicable },
    }) |row| {
        const state, const unknowns, const class, const reason, const refused = row;
        var features = small;
        features.fixed_nodes = state;
        const free = try plan.place(&machines.laptop, &features, .{}, .{});
        try testing.expectEqual(unknowns, free.where.unknowns);
        try testing.expectEqual(class, free.classOf(.unknowns));
        try testing.expectEqual(reason, free.reasonOf(.unknowns));
        const pin: plan.Overrides = .{ .unknowns = .reduced };
        if (refused) |cause| {
            try expectRefused(.unknowns, cause, &machines.laptop, &features, .{}, pin);
        } else try testing.expectEqual(plan.Reason.pinned, (try plan.place(&machines.laptop, &features, .{}, pin)).reasonOf(.unknowns));
    }
    const kept = try plan.place(&machines.laptop, &small, .{}, .{ .unknowns = .whole });
    try testing.expectEqual(plan.Unknowns.whole, kept.where.unknowns);
    try testing.expectEqual(plan.Reason.pinned, kept.reasonOf(.unknowns));
}

test "the ordering follows its counts on the objective that binds, and its counts price the factor" {
    // Oracle: the rule of `orderingByCounts` by hand, with nested dissection proven by
    // its builder (the default contract). Without its counts it is not taken; with half
    // the pairs it is, and the factor is priced from them: 3,000 refactors of 73M pairs at
    // 0.4 ns are 87.6 s. With as many pairs as minimum degree it is not. With the factor
    // pinned to a card the chain's depth binds: 450 levels against 1,103 win there, and
    // 2,000 lose, whatever the pairs.
    const laptop = &machines.laptop;
    const unknown = try plan.place(laptop, &thick, .{}, .{});
    try testing.expectEqual(plan.Ordering.minimum_degree, unknown.where.ordering);
    try testing.expectEqual(plan.Reason.features_do_not_admit, unknown.reasonOf(.ordering));

    const halved = try plan.place(laptop, &thick_dissected, .{}, .{});
    try testing.expectEqual(plan.Ordering.nested_dissection, halved.where.ordering);
    try testing.expectEqual(plan.Reason.registered, halved.reasonOf(.ordering));
    try testing.expectEqual(plan.Class.exact, halved.classOf(.ordering));
    try testing.expectApproxEqRel(@as(f64, 87.6e9), halved.estimate(.factor).?, 1e-12);

    var level = thick_dissected;
    level.dissected.?.pairs = thick.factor_pairs;
    const kept = try plan.place(laptop, &level, .{}, .{});
    try testing.expectEqual(plan.Ordering.minimum_degree, kept.where.ordering);
    try testing.expectEqual(plan.Reason.incumbent_counts_lower, kept.reasonOf(.ordering));

    const on_card = try plan.place(&machines.a100, &level, .{}, .{ .factor = .cuda });
    try testing.expectEqual(plan.Ordering.nested_dissection, on_card.where.ordering);
    var deep = thick_dissected;
    deep.dissected.?.depth = 2_000;
    const deep_on_card = try plan.place(&machines.a100, &deep, .{}, .{ .factor = .cuda });
    try testing.expectEqual(plan.Ordering.minimum_degree, deep_on_card.where.ordering);
    try testing.expectEqual(plan.Reason.incumbent_counts_lower, deep_on_card.reasonOf(.ordering));
}

test "rows laid out in lanes order a thin circuit's factor by its analysis, never by the lane count" {
    // Oracle: docs/DECISIONS.md SO5 by hand. The symbolic step has admitted the lanes on
    // counts; the planner takes them for transients and warm sweeps whatever the lane count
    // (SO7), never for an operating point, a frequency analysis or an exact contract, and a pin
    // for any Newton analysis.
    var features = lanesOf(.transient, 1);
    try testing.expectEqual(plan.Ordering.minimum_degree, (try plan.place(&machines.laptop, &features, .{}, .{})).where.ordering);
    features.rows_in_lanes = true;
    const placed = try plan.place(&machines.laptop, &features, .{}, .{});
    try testing.expectEqual(plan.Ordering.independent_sets, placed.where.ordering);
    try testing.expectEqual(plan.Reason.rows_alike, placed.reasonOf(.ordering));
    try testing.expectEqual(plan.Class.rounding, placed.classOf(.ordering));

    const exact = try plan.place(&machines.laptop, &features, .reference, .{});
    try testing.expectEqual(plan.Ordering.minimum_degree, exact.where.ordering);
    try testing.expectEqual(plan.Reason.contract_forbids, exact.reasonOf(.ordering));
    const pin: plan.Overrides = .{ .ordering = .independent_sets };
    try expectRefused(.ordering, error.PinForbidden, &machines.laptop, &features, .reference, pin);

    var batch = features;
    batch.lanes = 64;
    try testing.expectEqual(plan.Ordering.independent_sets, (try plan.place(&machines.laptop, &batch, .{}, .{})).where.ordering);
    for ([_]Features{ lanesOf(.operating_point, 1), lanesOf(.operating_point, 64), lanesOf(.frequency, 1) }) |case| {
        var other = case;
        other.rows_in_lanes = true;
        try testing.expectEqual(plan.Ordering.minimum_degree, (try plan.place(&machines.laptop, &other, .{}, .{})).where.ordering);
    }
    var point = lanesOf(.operating_point, 64);
    point.rows_in_lanes = true;
    try testing.expectEqual(plan.Ordering.independent_sets, (try plan.place(&machines.laptop, &point, .{}, pin)).where.ordering);
    point.rows_in_lanes = false;
    try expectRefused(.ordering, error.PinNotApplicable, &machines.laptop, &point, .{}, pin);
}

test "a thin factor is shared by its counts, where one lane steps alone, and a pin overrides them" {
    // Oracle: docs/DECISIONS.md SO9 by hand. 16,000 operations against 9,000 on the longest
    // way and 4,000 for the meetings: shared. 12,500 on it: not. Nothing cut, several
    // lanes, or a window: alone, whatever it costs.
    var features = lanesOf(.transient, 1);
    features.rows_in_lanes = true;
    features.lane_operations = 16_000;
    try testing.expectEqual(plan.Reason.not_applicable, (try plan.place(&machines.laptop, &features, .{}, .{})).reasonOf(.thin_factor));
    features.lane_longest = 9_000;
    const placed = try plan.place(&machines.laptop, &features, .{}, .{});
    try testing.expectEqual(plan.ThinFactor.shared, placed.where.thin_factor);
    try testing.expectEqual(plan.Class.exact, placed.classOf(.thin_factor));
    try testing.expectEqual(plan.ThinFactor.alone, (try plan.place(&machines.laptop, &features, .{}, .{ .thin_factor = .alone })).where.thin_factor);
    features.lane_longest = 12_500;
    try testing.expectEqual(plan.Reason.features_do_not_admit, (try plan.place(&machines.laptop, &features, .{}, .{})).reasonOf(.thin_factor));
    const pin: plan.Overrides = .{ .thin_factor = .shared };
    try testing.expectEqual(plan.ThinFactor.shared, (try plan.place(&machines.laptop, &features, .{}, pin)).where.thin_factor);
    features.lane_longest = 9_000;
    features.lanes = 8;
    try testing.expectEqual(plan.ThinFactor.alone, (try plan.place(&machines.laptop, &features, .{}, .{})).where.thin_factor);
    try expectRefused(.thin_factor, error.PinNotApplicable, &machines.laptop, &features, .{}, pin);
    features.lanes = 1;
    try testing.expectEqual(plan.ThinFactor.alone, (try plan.place(&machines.laptop, &features, .{}, .{ .window = 4 })).where.thin_factor);
}

test "a thick deck on the laptop: the factor is priced from the host's pair row and the threads from BSIM4's gain" {
    // Oracle: hand arithmetic on the brief's laptop numbers. 3,000 refactors of 146M pairs
    // at 0.4 ns are 175.2 s; 3,000 solves of 1.46M pairs are 1.752 s. No row times BSIM4,
    // so a default prices it, 20 outputs at 2 ns over its measured gain of 3.3 at 8 threads:
    // 3,000 passes of 10,000 x 40 / 3.3 ns, 0.3636 s, said to be a default. The gain picks the threads.
    const placed = try plan.place(&machines.laptop, &thick, .{}, .{});
    try testing.expectApproxEqRel(@as(f64, 175.2e9), placed.estimate(.factor).?, 1e-12);
    try testing.expectApproxEqRel(@as(f64, 1.752e9), placed.estimate(.solve).?, 1e-12);
    try testing.expectApproxEqRel(@as(f64, 1.2e9 / 3.3), placed.estimate(.evaluate).?, 1e-12);
    try testing.expectEqual(plan.Basis.class_default, placed.evaluate_basis);
    try testing.expectEqual(plan.Reason.model_has_no_row, placed.reasonOf(.model_width));
    try testing.expectEqual(@as(u32, 8), placed.where.threads);
    try testing.expectEqual(plan.Reason.measured_row, placed.reasonOf(.threads));
    try testing.expectEqual(exec.width_suggested, placed.where.lane_width);
    try testing.expectEqual(plan.Reason.unmeasured_default, placed.reasonOf(.lane_width));
}

test "the factor's width and each model's are chosen apart, and a kernel without a row says so" {
    // Oracle: the rules, by hand, on a host whose factor is fastest at width 4 and whose
    // kernel at 8. The factor being dearer or cheaper moves neither. A kernel without a row
    // is priced at its model's, takes the build's width and not that model's, and the plan
    // names both; a pin of the models' width leaves the factor's, one of the lanes' sets both.
    const rows = [_]plan.machine.TimeRow{ .{ .size = 100, .microseconds = 20, .evidence = .argued }, .{ .size = 10_000, .microseconds = 2_000, .evidence = .argued } };
    var host: Machine = .{ .host = .{
        .name = "two widths",
        .factor = .{ .nanoseconds_per_pair = .{ .value = 0.5, .evidence = .argued }, .width = .{ .value = .w4, .evidence = .argued } },
        .models = &.{
            .{ .kernel = "bsim4", .width = .{ .value = .w1, .evidence = .argued }, .evaluate = &rows },
            .{ .kernel = "bsim4_shape", .width = .{ .value = .w8, .evidence = .argued }, .evaluate = &rows },
        },
    } };
    var features = small;
    const models = [_]plan.ModelCount{ .{ .kernel = "bsim4_shape", .instances = 400, .model = "bsim4" }, .{ .kernel = "bsim4", .instances = 100, .in_lanes = false } };
    features.models = &models;
    for ([_]u64{ 1_000, 100_000_000 }) |pairs| {
        features.factor_pairs = pairs;
        const placed = try plan.place(&host, &features, .{}, .{});
        try testing.expectEqual(exec.Width.w4, placed.where.lane_width);
        try testing.expectEqual(exec.Width.w8, placed.where.model_width);
        try testing.expectEqual(plan.Reason.measured_row, placed.reasonOf(.model_width));
        try testing.expectEqual(plan.Basis.measured, placed.evaluate_basis);
        var widths: [2]exec.Width = undefined;
        plan.modelWidths(&placed, &host, &models, &widths);
        try testing.expectEqualSlices(exec.Width, &.{ .w8, .w1 }, &widths);
    }
    host.host.models = host.host.models[0..1];
    const unmeasured = try plan.place(&host, &features, .{}, .{});
    try testing.expectEqual(plan.Reason.model_has_no_row, unmeasured.reasonOf(.model_width));
    try testing.expectEqual(exec.width_suggested, unmeasured.where.model_width);
    try testing.expectEqual(plan.Basis.model_row, unmeasured.evaluate_basis);
    try testing.expect(unmeasured.estimate(.evaluate).? > 0);
    const models_pinned = try plan.place(&host, &features, .{}, .{ .model_width = .w2 });
    try testing.expectEqual(exec.Width.w4, models_pinned.where.lane_width);
    try testing.expectEqual(exec.Width.w2, models_pinned.where.model_width);
    const both_pinned = try plan.place(&host, &features, .{}, .{ .lane_width = .w1 });
    try testing.expectEqual(exec.Width.w1, both_pinned.where.model_width);
}

test "an LU-bound deck: the factor moves to the card by rent or buy" {
    // Oracle: ESpice's hand-built factor rows (`lu_price.zig`) with the arithmetic redone
    // by hand at a margin of 1.3. At 10,000 unknowns and 40M pairs the host refactor costs
    // 200,000 us on one thread and 29,000 on eight; a card call 15,100; a table build
    // 480,000; the driver start 350,000.
    // - Eight threads, driver down: rent 13,900; 1.3 x 830,000 = 1,079,000;
    //   77 x 13,900 = 1,070,300 still rents, 78 x 13,900 = 1,084,200 buys.
    // - Evaluation pinned to the card, so the driver is up: 1.3 x 480,000 = 624,000;
    //   44 x 13,900 = 611,600 rents, 45 x 13,900 = 625,500 buys.
    // - One thread: rent 184,900; 5 x 184,900 = 924,500 rents, 6 x 184,900 = 1,109,400 buys.
    var features = small;
    features.unknowns = 10_000;
    features.factor_pairs = 40_000_000;
    features.time_steps = 370;
    const machine = &machines.espice_fixture;

    const placed = try plan.place(machine, &features, .{}, .{});
    try testing.expectEqual(@as(u32, 8), placed.where.threads);
    try testing.expectEqual(exec.Backend.cuda, placed.where.factor);
    try testing.expectEqual(plan.Reason.rent_or_buy, placed.reasonOf(.factor));
    try testing.expectEqual(plan.Class.exact, placed.classOf(.factor));
    try testing.expectEqual(@as(u32, 78), placed.where.factor_buy_after);
    try testing.expectEqual(@as(?u8, 0), placed.where.card);
    try testing.expectEqual(exec.Backend.cpu, placed.where.evaluate);
    // 1,110 refactors: 78 on the host, then the build and 1,032 card calls.
    const microseconds = 78.0 * 29_000.0 + 480_000.0 + 1_032.0 * 15_100.0;
    try testing.expectApproxEqRel(microseconds * 1e3, placed.estimate(.factor).?, 1e-9);

    const driver_up = try plan.place(machine, &features, .{}, .{ .evaluate = .cuda });
    try testing.expectEqual(@as(u32, 45), driver_up.where.factor_buy_after);
    const one_thread = try plan.place(machine, &features, .{}, .{ .threads = 1 });
    try testing.expectEqual(@as(u32, 6), one_thread.where.factor_buy_after);
}

test "rent or buy never moves a factor the host refactors faster, nor one outside the rows" {
    // Oracle: ESpice's rule, "never if h <= d", on its thin rows: at 100 pairs per unknown
    // the host takes 5,000 / 6.9 = 725 us on eight threads against a card call of 1,500.
    // A factor of 100M pairs is past the larger thick row (80M), so nothing prices it.
    var thin = small;
    thin.unknowns = 10_000;
    thin.factor_pairs = 1_000_000;
    const kept = try plan.place(&machines.espice_fixture, &thin, .{}, .{});
    try testing.expectEqual(exec.Backend.cpu, kept.where.factor);
    try testing.expectEqual(plan.Reason.host_cheaper, kept.reasonOf(.factor));
    try testing.expectEqual(@as(u32, 0), kept.where.factor_buy_after);

    var beyond = small;
    beyond.unknowns = 25_000;
    beyond.factor_pairs = 100_000_000;
    const unpriced = try plan.place(&machines.espice_fixture, &beyond, .{}, .{});
    try testing.expectEqual(exec.Backend.cpu, unpriced.where.factor);
    try testing.expectEqual(plan.Reason.rows_absent, unpriced.reasonOf(.factor));
}

test "a transient lane sweep on the laptop: the host below the crossover, the card above it" {
    // Oracle: the verdicts measured on the laptop (build brief 2.2): transient lanes lose
    // at 1,024 points (0.51 times) and win at 8,192 (1.54 times). Between them the affine
    // fit crosses, with the margin of 1.3, at 1.3 x 2.54 / (0.00178 - 1.3 x 0.000844) =
    // 4,836 points, the "near 4,800" of ESpice's own arithmetic.
    const cases = [_]struct { lanes: u32, backend: exec.Backend, reason: plan.Reason }{
        .{ .lanes = 1_024, .backend = .cpu, .reason = .host_cheaper },
        .{ .lanes = 4_800, .backend = .cpu, .reason = .host_cheaper },
        .{ .lanes = 4_900, .backend = .cuda, .reason = .card_cheaper },
        .{ .lanes = 8_192, .backend = .cuda, .reason = .card_cheaper },
        // Outside the measured sizes nothing is extrapolated.
        .{ .lanes = 1_023, .backend = .cpu, .reason = .rows_absent },
        .{ .lanes = 8_193, .backend = .cpu, .reason = .rows_absent },
    };
    for (cases) |case| {
        errdefer std.debug.print("lanes {d}\n", .{case.lanes});
        const features = lanesOf(.transient, case.lanes);
        const placed = try plan.place(&machines.laptop_proven, &features, .{}, .{});
        try testing.expectEqual(case.backend, placed.where.evaluate);
        try testing.expectEqual(case.reason, placed.reasonOf(.evaluate));
        // A lane batch goes whole to one side.
        try testing.expectEqual(case.backend, placed.where.factor);
        try testing.expectEqual(plan.Reason.whole_batch, placed.reasonOf(.factor));
        try testing.expectEqual(@as(u32, 0), placed.where.factor_buy_after);
    }
}

test "a lane family without lane rows stays on the host" {
    // Oracle: the brief's rule that an absent row is never guessed. The laptop file has
    // rows for transient lanes only, so the other three families cannot be priced.
    for ([_]plan.Family{ .operating_point, .periodic, .frequency }) |family| {
        const features = lanesOf(family, 8_192);
        const placed = try plan.place(&machines.laptop_proven, &features, .{}, .{});
        try testing.expectEqual(exec.Backend.cpu, placed.where.evaluate);
        try testing.expectEqual(plan.Reason.rows_absent, placed.reasonOf(.evaluate));
    }
}

test "on a datacenter card a lane batch is priced by depth and bytes, on each side of its crossover" {
    // Oracle: the brief's lane rule by hand, time = max(single call, lanes x F x price).
    // One lane: 500 us of evaluation, 1M pairs at 0.5 ns = 500 us of factor and 100,000
    // solve pairs = 50 us, so 1,050 us on the host; eight cores run `lanes x 1,050 / 8`.
    // The card: 40 us fixed, 5 us of kernel per lane, and a refactor of
    // max(400 steps x 0.85 us = 340 us, lanes x 1M x 12.3 ps = 12.3 us per lane).
    // - 2 lanes: host 262.5 us a pass; card 40 + 10 + 340 = 390, times 1.3 = 507. Host.
    // - 8 lanes: host 1,050; card 40 + 40 + 340 = 420, times 1.3 = 546; 30,000 passes
    //   save 15.12 s against a 0.3 s driver start. Card.
    // - 100 lanes are past the 27 free lanes: the refactor costs 1,230 us a pass.
    var features = small;
    features.unknowns = 5_000;
    features.factor_pairs = 1_000_000;
    features.factor_nonzeros = 100_000;
    features.critical_path_depth = 400;
    features.time_steps = 10_000;
    features.models = &.{.{ .kernel = "bsim4", .instances = 1_000 }};
    features.device_bytes_per_lane = 2_000_000;

    features.lanes = 2;
    const few = try plan.place(&machines.datacenter, &features, .{}, .{});
    try testing.expectEqual(exec.Backend.cpu, few.where.evaluate);
    try testing.expectEqual(plan.Reason.host_cheaper, few.reasonOf(.evaluate));

    features.lanes = 8;
    const many = try plan.place(&machines.datacenter, &features, .{}, .{});
    try testing.expectEqual(exec.Backend.cuda, many.where.evaluate);
    try testing.expectEqual(plan.Reason.card_cheaper, many.reasonOf(.evaluate));
    try testing.expectApproxEqRel(@as(f64, 30_000 * 340e3), many.estimate(.factor).?, 1e-9);
    try testing.expectApproxEqRel(@as(f64, 30_000 * 40e3), many.estimate(.evaluate).?, 1e-9);
    try testing.expectApproxEqRel(@as(f64, 300e6 + 30_000 * 40e3), many.estimate(.launch_sync).?, 1e-9);

    features.lanes = 100;
    const past_knee = try plan.place(&machines.datacenter, &features, .{}, .{});
    try testing.expectEqual(exec.Backend.cuda, past_knee.where.evaluate);
    try testing.expectApproxEqRel(@as(f64, 30_000 * 1_230e3), past_knee.estimate(.factor).?, 1e-9);

    // 100,000 lanes of 2 MB each do not fit 80 GB.
    features.lanes = 100_000;
    const too_big = try plan.place(&machines.datacenter, &features, .{}, .{});
    try testing.expectEqual(exec.Backend.cpu, too_big.where.evaluate);
    try testing.expectEqual(plan.Reason.exceeds_device_memory, too_big.reasonOf(.evaluate));
}

test "a host-bound lane family loses on any card" {
    // Oracle: the host-ceiling gate by hand, and the brief's argument that host-bound
    // lanes lose on any card. The host path takes 2.0 s and 1.9 s of the card path stay
    // on the host, so no card can gain more than 2.0 / 1.9 = 1.05 times, under the margin.
    // The verdict must not move with the card or with its speed, down to a card that
    // costs nothing at all. With 0.5 s left on the host the same rows let a card win.
    const features = lanesOf(.frequency, 4_096);
    for ([_]Card{ machines.laptop.cards[0], machines.a100.cards[0], machines.h100.cards[0] }) |shipped| {
        for ([_]f64{ 1.9, 2.5, 6.0 }) |card_seconds| {
            var card = shipped;
            card.oracle_passed = true;
            card.memory_bytes = .{ .value = 80_000_000_000, .evidence = .argued };
            const rows = [_]plan.machine.LaneRow{.{
                .family = .frequency,
                .lanes = 4_096,
                .card_seconds = card_seconds,
                .host_seconds = 2.0,
                .host_part_seconds = 1.9,
                .evidence = .argued,
            }};
            card.lanes = &rows;
            const cards = [_]Card{card};
            const machine: Machine = .{ .host = machines.laptop.host, .cards = &cards };
            const placed = try plan.place(&machine, &features, .{}, .{});
            try testing.expectEqual(exec.Backend.cpu, placed.where.evaluate);
            try testing.expectEqual(plan.Reason.host_ceiling, placed.reasonOf(.evaluate));

            var free_rows = rows;
            free_rows[0].host_part_seconds = 0.5;
            free_rows[0].card_seconds = 1.0;
            card.lanes = &free_rows;
            const free_cards = [_]Card{card};
            const free_machine: Machine = .{ .host = machines.laptop.host, .cards = &free_cards };
            const unbound = try plan.place(&free_machine, &features, .{}, .{});
            try testing.expectEqual(card.backend, unbound.where.evaluate);
        }
    }
}

test "the host ceiling keeps one circuit's evaluation on the host when the factor cannot move" {
    // Oracle: the gate by hand, and the brief's nine decks it decided ("the two logic 10k
    // decks with the LU on the host, ceilings 1.07 to 1.25"). A pass costs 2,000 us of
    // evaluation; 14M pairs cost 7,000 us of factor and 2M solve pairs 1,000 us. With the
    // factor on the host the gain is capped at 10,000 / 8,000 = 1.25, under 1.3, though
    // the card evaluates for 50 us. With 6M pairs the cap is 6,000 / 4,000 = 1.5 and the
    // price decides. With factor rows that let the factor follow, nothing caps it.
    var features = small;
    features.unknowns = 10_000;
    features.factor_pairs = 14_000_000;
    features.factor_nonzeros = 2_000_000;
    features.models = &.{.{ .kernel = "bsim4", .instances = 10_000 }};

    const capped = try plan.place(&fast_card, &features, .{}, .{});
    try testing.expectEqual(exec.Backend.cpu, capped.where.evaluate);
    try testing.expectEqual(plan.Reason.host_ceiling, capped.reasonOf(.evaluate));

    var lighter = features;
    lighter.factor_pairs = 6_000_000;
    const priced = try plan.place(&fast_card, &lighter, .{}, .{});
    try testing.expectEqual(exec.Backend.cuda, priced.where.evaluate);
    try testing.expectEqual(plan.Reason.card_cheaper, priced.reasonOf(.evaluate));

    var card = fast_card.cards[0];
    card.factors = &.{
        .{ .unknowns = 10_000, .pairs = 10_000_000, .host_microseconds = 5_000, .card_microseconds = 1_000, .build_microseconds = 100_000, .evidence = .argued },
        .{ .unknowns = 20_000, .pairs = 20_000_000, .host_microseconds = 10_000, .card_microseconds = 2_000, .build_microseconds = 200_000, .evidence = .argued },
    };
    const cards = [_]Card{card};
    const with_factor: Machine = .{ .host = fast_card.host, .cards = &cards };
    const followed = try plan.place(&with_factor, &features, .{}, .{});
    try testing.expectEqual(exec.Backend.cuda, followed.where.evaluate);
    try testing.expectEqual(exec.Backend.cuda, followed.where.factor);
    try testing.expectEqual(plan.Reason.rent_or_buy, followed.reasonOf(.factor));
}

test "a card that has not passed its oracle is never chosen, and a pin to it is tolerance class" {
    // Oracle: the rule itself, checked as a metamorphic pair. The laptop's 8,192-point
    // sweep goes to the card once the flag is set (the case above); with the flag clear,
    // as every shipped file has it, the same inputs stay on the host for that reason.
    const sweep = lanesOf(.transient, 8_192);
    var unproven_card = machines.laptop_proven.cards[0];
    unproven_card.oracle_passed = false;
    const cards = [_]Card{unproven_card};
    const unproven: Machine = .{ .host = machines.laptop.host, .cards = &cards };
    const placed = try plan.place(&unproven, &sweep, .{}, .{});
    try testing.expectEqual(exec.Backend.cpu, placed.where.evaluate);
    try testing.expectEqual(plan.Reason.oracle_not_passed, placed.reasonOf(.evaluate));
    try testing.expectEqual(exec.Backend.cuda, (try plan.place(&machines.laptop_proven, &sweep, .{}, .{})).where.evaluate);

    var circuit = small;
    circuit.models = &.{.{ .kernel = "bsim4", .instances = 10_000 }};
    for ([_]Machine{ machines.laptop, machines.a100, machines.h100 }) |shipped| {
        const on_host = try plan.place(&shipped, &circuit, .{}, .{});
        try testing.expectEqual(exec.Backend.cpu, on_host.where.evaluate);
        try testing.expectEqual(plan.Reason.oracle_not_passed, on_host.reasonOf(.evaluate));
        try testing.expectEqual(exec.Backend.cpu, on_host.where.factor);
    }

    // The caller may still pin it, which is how the oracle itself gets run; the plan
    // then says what class that is. A reference run refuses.
    const pinned = try plan.place(&unproven, &sweep, .{}, .{ .evaluate = .cuda });
    try testing.expectEqual(exec.Backend.cuda, pinned.where.evaluate);
    try testing.expectEqual(plan.Class.tolerance, pinned.classOf(.evaluate));
    try testing.expectEqual(plan.Reason.pinned, pinned.reasonOf(.evaluate));
    try expectRefused(.evaluate, error.PinForbidden, &unproven, &sweep, .reference, .{ .evaluate = .cuda });
    const proven_pin = try plan.place(&machines.laptop_proven, &sweep, .reference, .{ .evaluate = .cuda });
    try testing.expectEqual(plan.Class.exact, proven_pin.classOf(.evaluate));
}

test "the reference setting keeps the incumbent with exact levers; the default takes every proven item" {
    // Oracle: decisions 6.1 and 6.3 of the brief, enumerated by hand for a deck whose
    // features admit every registered item the planner chooses among.
    var features = thick_dissected;
    features.digital_share = 0.3;
    features.duplicate_state_fraction = 0.5;
    features.samples = 64;

    const standard = try plan.place(&machines.laptop, &features, .{ .proven = all_proven }, .{});
    try testing.expectEqual(plan.Combination{
        .technique = .charge_flux_mna,
        .nonlinear = .newton_limiting,
        .linear = .torn_krylov,
        .integrator = .step_machine,
        .steady = .none,
        .initialiser = .none,
        .bypass = .bit_equal,
        .estimator = .multilevel,
        .sweep = .none,
    }, standard.what);
    try testing.expectEqual(plan.Class.mode, standard.classOf(.integrator));
    try testing.expectEqual(plan.Class.estimator, standard.classOf(.estimator));

    const reference = try plan.place(&machines.laptop, &features, .{ .ceiling = .exact, .proven = all_proven }, .{});
    try testing.expectEqual(plan.Combination{
        .technique = .charge_flux_mna,
        .nonlinear = .newton_limiting,
        .linear = .sparse_lu,
        .integrator = .trapezoid_gear2,
        .steady = .none,
        .initialiser = .none,
        .bypass = .bit_equal,
        .estimator = .independent,
        .sweep = .none,
    }, reference.what);
    try testing.expectEqual(plan.Ordering.nested_dissection, reference.where.ordering);
    for ([_]plan.Field{ .linear, .integrator, .estimator }) |field| try testing.expectEqual(plan.Reason.contract_forbids, reference.reasonOf(field));
    for (reference.classes) |class| try testing.expectEqual(plan.Class.exact, class);

    var cold = features;
    cold.family = .operating_point;
    cold.time_steps = 1;
    cold.models = &.{.{ .kernel = "bsim4va", .instances = 100, .outputs = 142 }};
    try testing.expectEqual(plan.Initialiser.wave_order, (try plan.place(&machines.laptop, &cold, .{ .proven = all_proven }, .{})).what.initialiser);
    try testing.expectEqual(plan.Initialiser.continuation, (try plan.place(&machines.laptop, &cold, .reference, .{})).what.initialiser);
    // A lane that reads a solved point starts from nothing, whatever its circuit admits.
    cold.chooses_start = false;
    try testing.expectEqual(plan.Initialiser.none, (try plan.place(&machines.laptop, &cold, .{ .proven = all_proven }, .{})).what.initialiser);
    try expectRefused(.initialiser, error.PinNotApplicable, &machines.laptop, &cold, .{}, .{ .initialiser = .wave_order });
}

test "a pin the plan cannot honour is an error that names its field, never a fallback" {
    // Oracle: the brief's rule, case by case. Each refused pin must return its error from
    // `place` and its field from `refusal`; each allowed pin must appear in the plan.
    const laptop = &machines.laptop;
    try expectRefused(.linear, error.PinForbidden, laptop, &thick, .reference, .{ .linear = .torn_krylov });
    try expectRefused(.solve_form, error.PinForbidden, laptop, &small, .reference, .{ .solve_form = .inverted_blocks });
    try expectRefused(.estimator, error.PinNotApplicable, laptop, &small, .{}, .{ .estimator = .multilevel });
    try expectRefused(.initialiser, error.PinNotApplicable, laptop, &small, .{}, .{ .initialiser = .wave_order });
    try expectRefused(.steady, error.PinNotApplicable, laptop, &small, .{}, .{ .steady = .harmonic_balance });
    try expectRefused(.integrator, error.PinNotApplicable, laptop, &small, .{}, .{ .integrator = .none });
    try expectRefused(.preconditioner, error.PinNotApplicable, laptop, &small, .{}, .{ .preconditioner = .single });
    // Dense LU's positions are u32, so 65,536 unknowns are past it.
    var past_dense = thick;
    past_dense.unknowns = 65_536;
    try expectRefused(.linear, error.PinNotApplicable, laptop, &past_dense, .{}, .{ .linear = .dense_lu });
    try expectRefused(.evaluate, error.PinUnavailable, laptop, &small, .{}, .{ .evaluate = .hip });
    try expectRefused(.factor, error.PinUnavailable, &machines.a100, &small, .{}, .{ .factor = .hip });
    try expectRefused(.threads, error.PinUnavailable, laptop, &small, .{}, .{ .threads = 0 });
    try expectRefused(.threads, error.PinUnavailable, laptop, &small, .{}, .{ .threads = 9 });
    const sweep = lanesOf(.transient, 8_192);
    try expectRefused(.factor, error.PinNotApplicable, &machines.laptop_proven, &sweep, .{}, .{ .factor = .cpu });

    const pinned = try plan.place(laptop, &thick, .{}, .{ .linear = .torn_krylov, .threads = 4, .lane_width = .w2, .ordering = .nested_dissection, .solve_form = .inverse_products });
    try testing.expectEqual(plan.Linear.torn_krylov, pinned.what.linear);
    try testing.expectEqual(plan.Class.tolerance, pinned.classOf(.linear));
    try testing.expectEqual(@as(u32, 4), pinned.where.threads);
    try testing.expectEqual(exec.Width.w2, pinned.where.lane_width);
    try testing.expectEqual(plan.Ordering.nested_dissection, pinned.where.ordering);
    try testing.expectEqual(plan.SolveForm.inverse_products, pinned.where.solve_form);
    try testing.expectEqual(plan.Class.rounding, pinned.classOf(.solve_form));
    for ([_]plan.Field{ .linear, .threads, .lane_width, .ordering, .solve_form }) |field| try testing.expectEqual(plan.Reason.pinned, pinned.reasonOf(field));
}

test "the solve form follows the right-hand-side count on a card and stays replay on the host" {
    // Oracle: brief 4.6 and decision 6.12. One right-hand side stays in replay; on a card
    // a batch large enough takes inverted supernode blocks, a rounding-class form that a
    // reference run may not hold. The count where the form changes is a per-kernel row;
    // 64 here is the top of the stand-in range the brief quotes.
    var card = machines.laptop_proven.cards[0];
    card.inverted_blocks_right_hand_sides_min = .{ .value = 64, .evidence = .argued };
    const cards = [_]Card{card};
    const machine: Machine = .{ .host = machines.laptop.host, .cards = &cards };
    const sweep = lanesOf(.transient, 8_192);

    const batched = try plan.place(&machine, &sweep, .{}, .{});
    try testing.expectEqual(exec.Backend.cuda, batched.where.factor);
    try testing.expectEqual(plan.SolveForm.inverted_blocks, batched.where.solve_form);
    try testing.expectEqual(plan.Class.rounding, batched.classOf(.solve_form));
    try testing.expectEqual(plan.Reason.right_hand_sides, batched.reasonOf(.solve_form));

    const reference = try plan.place(&machine, &sweep, .reference, .{});
    try testing.expectEqual(plan.SolveForm.replay, reference.where.solve_form);
    try testing.expectEqual(plan.Reason.contract_forbids, reference.reasonOf(.solve_form));

    const unmeasured = try plan.place(&machines.laptop_proven, &sweep, .{}, .{});
    try testing.expectEqual(plan.SolveForm.replay, unmeasured.where.solve_form);
    try testing.expectEqual(plan.Reason.rows_absent, unmeasured.reasonOf(.solve_form));

    const single = try plan.place(&machine, &small, .{}, .{});
    try testing.expectEqual(plan.SolveForm.replay, single.where.solve_form);
    try testing.expectEqual(plan.Reason.incumbent, single.reasonOf(.solve_form));
}

test "on the host the solve form follows the measured rows by thickness and by the right-hand sides one factor serves" {
    // Oracle: a table of counts against two rows, by hand: inverse products from 32
    // shared right-hand sides on a thin factor (gain 1.12) and, for the table's sake,
    // inverted blocks from 16 on a thin factor (gain 1.05) and from 8 on a thick one
    // (gain 1.3). The largest gain among the rows the count reaches wins; no row reached
    // keeps replay by the measured rows; a reference contract keeps replay; a host with
    // no rows keeps the incumbent.
    const rows = [_]plan.machine.SolveFormRow{
        .{ .form = .inverse_products, .thick = false, .right_hand_sides_min = 32, .gain = 1.12, .evidence = .measured },
        .{ .form = .inverted_blocks, .thick = false, .right_hand_sides_min = 16, .gain = 1.05, .evidence = .argued },
        .{ .form = .inverted_blocks, .thick = true, .right_hand_sides_min = 8, .gain = 1.3, .evidence = .argued },
    };
    var host = machines.laptop.host;
    host.factor.solve_forms = &rows;
    const machine: Machine = .{ .host = host };
    try testing.expectEqual(null, plan.machine.flaw(&machine));
    const Row = struct { thick: bool, parameters: u32, form: plan.SolveForm, reason: plan.Reason };
    const table = [_]Row{
        .{ .thick = false, .parameters = 0, .form = .replay, .reason = .measured_row },
        .{ .thick = false, .parameters = 14, .form = .replay, .reason = .measured_row },
        .{ .thick = false, .parameters = 15, .form = .inverted_blocks, .reason = .measured_row },
        .{ .thick = false, .parameters = 30, .form = .inverted_blocks, .reason = .measured_row },
        .{ .thick = false, .parameters = 31, .form = .inverse_products, .reason = .measured_row },
        .{ .thick = true, .parameters = 6, .form = .replay, .reason = .measured_row },
        .{ .thick = true, .parameters = 7, .form = .inverted_blocks, .reason = .measured_row },
        .{ .thick = true, .parameters = 100, .form = .inverted_blocks, .reason = .measured_row },
    };
    for (table) |row| {
        var features = if (row.thick) thick else small;
        try testing.expectEqual(row.thick, features.thick());
        features.parameters = row.parameters;
        const placed = try plan.place(&machine, &features, .{ .proven = all_proven }, .{});
        try testing.expectEqual(exec.Backend.cpu, placed.where.factor);
        try testing.expectEqual(row.form, placed.where.solve_form);
        try testing.expectEqual(row.reason, placed.reasonOf(.solve_form));
        try testing.expectEqual(if (row.form == .replay) plan.Class.exact else plan.Class.rounding, placed.classOf(.solve_form));
        const reference = try plan.place(&machine, &features, .reference, .{});
        try testing.expectEqual(plan.SolveForm.replay, reference.where.solve_form);
        try testing.expectEqual(if (row.form == .replay) plan.Reason.measured_row else plan.Reason.contract_forbids, reference.reasonOf(.solve_form));
    }
    var repeated = rows;
    repeated[1].form = .inverse_products;
    repeated[1].thick = false;
    host.factor.solve_forms = &repeated;
    try testing.expectEqual(plan.machine.Flaw.key_repeated, plan.machine.flaw(&.{ .host = host }).?);
}

test "a single-precision preconditioner is admitted by the scaled condition number alone" {
    // Oracle: the brief's power grid. Its condition number is 1.2e9 raw and 1.8e6 after
    // scaling; times the single-precision epsilon (1.19e-7) that is 143 and 0.21. The
    // brief's toy stops being free "near 1e7", which is 1 / epsilon = 8.4e6.
    const contract: plan.Contract = .{ .proven = all_proven };
    var features = thick;
    features.scaled_condition = 1.8e6;
    const single = try plan.place(&machines.laptop, &features, contract, .{});
    try testing.expectEqual(plan.Linear.torn_krylov, single.what.linear);
    try testing.expectEqual(.single, single.where.preconditioner);
    try testing.expectEqual(plan.Reason.condition_guard, single.reasonOf(.preconditioner));

    features.scaled_condition = 1.2e9;
    const double = try plan.place(&machines.laptop, &features, contract, .{});
    try testing.expectEqual(.double, double.where.preconditioner);
    try testing.expectEqual(plan.Reason.condition_guard, double.reasonOf(.preconditioner));

    features.scaled_condition = null;
    const unknown = try plan.place(&machines.laptop, &features, contract, .{});
    try testing.expectEqual(.double, unknown.where.preconditioner);
    try testing.expectEqual(plan.Reason.features_do_not_admit, unknown.reasonOf(.preconditioner));

    // With N2 unproven the direct solver runs, and no preconditioner applies.
    const direct = try plan.place(&machines.laptop, &features, .{ .proven = .initOne(.nested_dissection) }, .{});
    try testing.expectEqual(plan.Reason.not_applicable, direct.reasonOf(.preconditioner));
}

test "periodic steady state is solved by shooting, by harmonic balance on a linear hint, or as pinned" {
    // Oracle: decision 6.4 of the brief (the two are solvers the planner chooses, and
    // `hb` is a pinned shorthand), enumerated by hand.
    var features = small;
    features.family = .periodic;
    const shooting = try plan.place(&machines.laptop, &features, .{}, .{});
    try testing.expectEqual(plan.Steady.shooting, shooting.what.steady);
    try testing.expectEqual(plan.Integrator.trapezoid_gear2, shooting.what.integrator);

    features.hints.linear = true;
    const balanced = try plan.place(&machines.laptop, &features, .reference, .{});
    try testing.expectEqual(plan.Steady.harmonic_balance, balanced.what.steady);
    try testing.expectEqual(plan.Reason.hint_linear, balanced.reasonOf(.steady));
    try testing.expectEqual(plan.Integrator.none, balanced.what.integrator);

    features.hints.linear = false;
    const pinned = try plan.place(&machines.laptop, &features, .reference, .{ .steady = .harmonic_balance });
    try testing.expectEqual(plan.Steady.harmonic_balance, pinned.what.steady);
    try testing.expectEqual(plan.Reason.pinned, pinned.reasonOf(.steady));
}
