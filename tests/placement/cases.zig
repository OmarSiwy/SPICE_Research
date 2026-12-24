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
const all_proven: plan.ItemSet = .initMany(&.{ .nested_dissection, .multilevel_monte_carlo, .torn_krylov, .bit_equal_bypass, .wave_order_start });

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
        if (row.pins.window == null) try testing.expectEqual(plan.Bypass.none, (try plan.place(&machines.laptop, &features, .reference, row.pins)).what.bypass);
    }
    var features = small;
    features.models = &.{.{ .kernel = "bsim4va", .instances = 500, .replays = true }};
    try expectRefused(.bypass, error.PinNotApplicable, &machines.laptop, &features, judged, .{ .bypass = .budget, .window = 4 });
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

    const on_card = try plan.place(&machines.laptop, &level, .{}, .{ .factor = .cuda });
    try testing.expectEqual(plan.Ordering.nested_dissection, on_card.where.ordering);
    var deep = thick_dissected;
    deep.dissected.?.depth = 2_000;
    const deep_on_card = try plan.place(&machines.laptop, &deep, .{}, .{ .factor = .cuda });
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

test "only a pin places work on a card, and one that has not passed its oracle is tolerance class" {
    // Oracle: the rule itself. Without a pin the host has the work; a pin to a card whose
    // kernels were never compared says tolerance, and a reference run refuses it.
    const sweep = lanesOf(.transient, 8_192);
    const placed = try plan.place(&machines.laptop_proven, &sweep, .{}, .{});
    try testing.expectEqual(exec.Backend.cpu, placed.where.evaluate);
    try testing.expectEqual(plan.Reason.rows_absent, placed.reasonOf(.evaluate));
    const pinned = try plan.place(&machines.laptop, &sweep, .{}, .{ .evaluate = .cuda });
    try testing.expectEqual(exec.Backend.cuda, pinned.where.evaluate);
    try testing.expectEqual(plan.Class.tolerance, pinned.classOf(.evaluate));
    try testing.expectEqual(plan.Reason.pinned, pinned.reasonOf(.evaluate));
    try expectRefused(.evaluate, error.PinForbidden, &machines.laptop, &sweep, .reference, .{ .evaluate = .cuda });
    const proven_pin = try plan.place(&machines.laptop_proven, &sweep, .reference, .{ .evaluate = .cuda });
    try testing.expectEqual(plan.Class.exact, proven_pin.classOf(.evaluate));
}

test "the reference setting keeps the incumbent with exact levers; the default takes every proven item" {
    // Oracle: decisions 6.1 and 6.3 of the brief, enumerated by hand for a deck whose
    // features admit every registered item the planner chooses among.
    var features = thick_dissected;
    features.duplicate_state_fraction = 0.5;
    features.samples = 64;

    const standard = try plan.place(&machines.laptop, &features, .{ .proven = all_proven }, .{});
    try testing.expectEqual(plan.Combination{
        .technique = .charge_flux_mna,
        .nonlinear = .newton_limiting,
        .linear = .torn_krylov,
        .integrator = .trapezoid_gear2,
        .steady = .none,
        .initialiser = .none,
        .bypass = .bit_equal,
        .estimator = .multilevel,
        .sweep = .none,
    }, standard.what);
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
    for ([_]plan.Field{ .linear, .estimator }) |field| try testing.expectEqual(plan.Reason.contract_forbids, reference.reasonOf(field));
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
    try expectRefused(.factor, error.PinUnavailable, laptop, &small, .{}, .{ .factor = .hip });
    try expectRefused(.threads, error.PinUnavailable, laptop, &small, .{}, .{ .threads = 0 });
    try expectRefused(.threads, error.PinUnavailable, laptop, &small, .{}, .{ .threads = 9 });
    const sweep = lanesOf(.transient, 8_192);
    try expectRefused(.factor, error.PinNotApplicable, &machines.laptop_proven, &sweep, .{}, .{ .evaluate = .cuda, .factor = .cpu });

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
