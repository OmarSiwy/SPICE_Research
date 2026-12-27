//! Suite: the placement cases ESpice's table lacks, written by hand: a tiny
//! deck, a thick post-layout deck, an LU-bound deck, lane sweeps on each
//! side of a crossover, a host-bound lane family, a card that has not
//! passed its oracle, and the pin rules. A machine and one
//! `Features` in; the plan's choices and reasons out, each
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
    .jacobian_nonzeros = 6_000,
    .factor_nonzeros = 10_000,
    .factor_pairs = 100_000,
};

/// A thick post-layout deck: 2,000 pairs per unknown, 100 pairs per factor nonzero.
const thick: Features = .{
    .family = .transient,
    .unknowns = 73_000,
    .jacobian_nonzeros = 600_000,
    .factor_nonzeros = 1_460_000,
    .linear_parasitic_share = 0.8,
    .factor_pairs = 146_000_000,
    .models = &.{.{ .kernel = "bsim4", .instances = 10_000 }},
    .krylov_iterations = 30,
};

/// The same deck with its factor counted under nested dissection too: half
/// minimum degree's pairs (the brief's 0.38 to 0.55 on real designs).
const thick_dissected: Features = blk: {
    var dissected = thick;
    dissected.dissected = .{ .nonzeros = 1_300_000, .pairs = 73_000_000 };
    break :blk dissected;
};

// ---- private ----

fn lanesOf(family: plan.Family, lanes: u32) Features {
    var features = small;
    features.family = family;
    features.lanes = lanes;
    return features;
}

fn expectRefused(field: plan.Field, cause: plan.Error, machine: *const Machine, features: *const Features, overrides: plan.Overrides) !void {
    try testing.expectError(cause, plan.place(machine, features, overrides));
    try testing.expectEqual(@as(?plan.Refusal, .{ .field = field, .cause = cause }), plan.refusal(machine, features, overrides));
}

test "a thick post-layout deck: nested dissection and the torn solver are chosen by their counts" {
    // Oracle: the brief's rules by hand. 146M pairs over 73,000 unknowns is 2,000 per
    // unknown, a thick block. With g = 30 the iterative bar is 2g + 4 = 64 pairs per
    // factor nonzero and the deck has 100; with g = 60 the bar is 124 and it does not pay.
    // Nested dissection is admitted by its counts: a block whose symbolic step did not
    // count it (`dissected` null) keeps minimum degree.
    const proven = try plan.place(&machines.laptop, &thick_dissected, .{});
    try testing.expectEqual(plan.Ordering.nested_dissection, proven.where.ordering);
    try testing.expectEqual(plan.Class.exact, proven.classOf(.ordering));
    try testing.expectEqual(plan.Reason.registered, proven.reasonOf(.ordering));
    try testing.expectEqual(plan.Linear.torn_krylov, proven.what.linear);
    try testing.expectEqual(plan.Class.tolerance, proven.classOf(.linear));

    var slow_krylov = thick_dissected;
    slow_krylov.krylov_iterations = 60;
    const direct = try plan.place(&machines.laptop, &slow_krylov, .{});
    try testing.expectEqual(plan.Linear.sparse_lu, direct.what.linear);
    try testing.expectEqual(plan.Reason.features_do_not_admit, direct.reasonOf(.linear));

    var thin = thick_dissected;
    thin.factor_pairs = 73_000 * 499;
    thin.krylov_iterations = null;
    thin.dissected = null;
    const kept = try plan.place(&machines.laptop, &thin, .{});
    try testing.expectEqual(plan.Ordering.minimum_degree, kept.where.ordering);
    try testing.expectEqual(plan.Reason.features_do_not_admit, kept.reasonOf(.ordering));
}

test "replay on a budget is chosen for enough BSIM4 transistors, and steps back by name from what it was not judged with" {
    // Oracle: DECISIONS RB3 and RB5 as a table written by hand: what a batch asks or holds, the choice and its reason; a pin of both refused.
    const Row = struct { bar: plan.ReplayBar = .none, pins: plan.Overrides = .{}, transistors: u32 = 500, bypass: plan.Bypass = .none, reason: plan.Reason };
    for ([_]Row{
        .{ .bypass = .budget, .reason = .registered },
        .{ .transistors = 499, .reason = .features_do_not_admit },
        .{ .bar = .ngspice_point, .reason = .ngspice_point_asked },
        .{ .bar = .grid_or_method, .reason = .replay_not_judged },
        .{ .bar = .crossings, .reason = .replay_not_judged },
        .{ .pins = .{ .window = 4 }, .reason = .replay_not_judged },
        .{ .pins = .{ .window = 1 }, .bypass = .budget, .reason = .registered },
        .{ .pins = .{ .bypass = .none }, .reason = .pinned },
        .{ .bar = .ngspice_point, .transistors = 499, .reason = .features_do_not_admit },
    }) |row| {
        var features = small;
        features.models = &.{.{ .kernel = "bsim4va", .instances = row.transistors, .replays = true }};
        features.replay_bar = row.bar;
        const placed = try plan.place(&machines.laptop, &features, row.pins);
        try testing.expectEqual(row.bypass, placed.what.bypass);
        try testing.expectEqual(row.reason, placed.reasonOf(.bypass));
    }
    var features = small;
    features.models = &.{.{ .kernel = "bsim4va", .instances = 500, .replays = true }};
    try expectRefused(.bypass, error.PinNotApplicable, &machines.laptop, &features, .{ .bypass = .budget, .window = 4 });
}

test "the unknowns of the factor are what the symbolic step built, and a pin it could not meet is refused" {
    // Oracle: the rule of `unknownsOf` by hand, one row per state of `FixedNodes`: the
    // value, its class and the reason; then a pin of the reduced matrix, taken where it
    // was built and refused elsewhere.
    const Row = struct { plan.FixedNodes, plan.Unknowns, plan.Class, plan.Reason, ?plan.Error };
    for ([_]Row{
        .{ .taken_out, .reduced, .rounding, .sources_fix_nodes, null },
        .{ .none, .whole, .exact, .no_source_fixes_a_node, error.PinNotApplicable },
        .{ .read_whole, .whole, .exact, .matrix_read_whole, error.PinNotApplicable },
        .{ .mesh_may_tear, .whole, .exact, .mesh_may_tear, error.PinNotApplicable },
        .{ .other_solver, .whole, .exact, .not_applicable, error.PinNotApplicable },
    }) |row| {
        const state, const unknowns, const class, const reason, const refused = row;
        var features = small;
        features.fixed_nodes = state;
        const free = try plan.place(&machines.laptop, &features, .{});
        try testing.expectEqual(unknowns, free.where.unknowns);
        try testing.expectEqual(class, free.classOf(.unknowns));
        try testing.expectEqual(reason, free.reasonOf(.unknowns));
        const pin: plan.Overrides = .{ .unknowns = .reduced };
        if (refused) |cause| {
            try expectRefused(.unknowns, cause, &machines.laptop, &features, pin);
        } else try testing.expectEqual(plan.Reason.pinned, (try plan.place(&machines.laptop, &features, pin)).reasonOf(.unknowns));
    }
    const kept = try plan.place(&machines.laptop, &small, .{ .unknowns = .whole });
    try testing.expectEqual(plan.Unknowns.whole, kept.where.unknowns);
    try testing.expectEqual(plan.Reason.pinned, kept.reasonOf(.unknowns));
}

test "the ordering follows its counts" {
    // Oracle: the rule of `orderingByCounts` by hand. Without its counts it is not taken; with half
    // the pairs it is. With as many pairs as minimum degree it is not.
    const laptop = &machines.laptop;
    const unknown = try plan.place(laptop, &thick, .{});
    try testing.expectEqual(plan.Ordering.minimum_degree, unknown.where.ordering);
    try testing.expectEqual(plan.Reason.features_do_not_admit, unknown.reasonOf(.ordering));

    const halved = try plan.place(laptop, &thick_dissected, .{});
    try testing.expectEqual(plan.Ordering.nested_dissection, halved.where.ordering);
    try testing.expectEqual(plan.Reason.registered, halved.reasonOf(.ordering));
    try testing.expectEqual(plan.Class.exact, halved.classOf(.ordering));

    var level = thick_dissected;
    level.dissected.?.pairs = thick.factor_pairs;
    const kept = try plan.place(laptop, &level, .{});
    try testing.expectEqual(plan.Ordering.minimum_degree, kept.where.ordering);
    try testing.expectEqual(plan.Reason.incumbent_counts_lower, kept.reasonOf(.ordering));
}

test "rows laid out in lanes order a thin circuit's factor by its analysis, never by the lane count" {
    // Oracle: docs/DECISIONS.md SO5 by hand. The symbolic step has admitted the lanes on
    // counts; the planner takes them for transients and warm sweeps whatever the lane count
    // (SO7), never for an operating point or a frequency analysis, and a pin
    // for any Newton analysis.
    var features = lanesOf(.transient, 1);
    try testing.expectEqual(plan.Ordering.minimum_degree, (try plan.place(&machines.laptop, &features, .{})).where.ordering);
    features.rows_in_lanes = true;
    const placed = try plan.place(&machines.laptop, &features, .{});
    try testing.expectEqual(plan.Ordering.independent_sets, placed.where.ordering);
    try testing.expectEqual(plan.Reason.rows_alike, placed.reasonOf(.ordering));
    try testing.expectEqual(plan.Class.rounding, placed.classOf(.ordering));

    const pin: plan.Overrides = .{ .ordering = .independent_sets };

    var batch = features;
    batch.lanes = 64;
    try testing.expectEqual(plan.Ordering.independent_sets, (try plan.place(&machines.laptop, &batch, .{})).where.ordering);
    for ([_]Features{ lanesOf(.operating_point, 1), lanesOf(.operating_point, 64), lanesOf(.frequency, 1) }) |case| {
        var other = case;
        other.rows_in_lanes = true;
        try testing.expectEqual(plan.Ordering.minimum_degree, (try plan.place(&machines.laptop, &other, .{})).where.ordering);
    }
    var point = lanesOf(.operating_point, 64);
    point.rows_in_lanes = true;
    try testing.expectEqual(plan.Ordering.independent_sets, (try plan.place(&machines.laptop, &point, pin)).where.ordering);
    point.rows_in_lanes = false;
    try expectRefused(.ordering, error.PinNotApplicable, &machines.laptop, &point, pin);
}

test "a thick deck on the laptop: the factor is priced from the host's pair row and the threads from BSIM4's gain" {
    // Oracle: hand arithmetic on the brief's laptop numbers. A refactor of 146M pairs
    // at 0.4 ns is 58.4 ms; a solve of 1.46M pairs 584 us. No row times BSIM4,
    // so a default prices it, 20 outputs at 2 ns over its measured gain of 3.3 at 8 threads:
    // 10,000 x 40 / 3.3 ns, 121.2 us, said to be a default. The gain picks the threads.
    const placed = try plan.place(&machines.laptop, &thick, .{});
    const host = &machines.laptop.host;
    try testing.expectApproxEqRel(@as(f64, 58.4e3), plan.cost.hostFactor(host, &thick, placed.where.threads).?, 1e-12);
    try testing.expectApproxEqRel(@as(f64, 584), plan.cost.hostSolve(host, &thick).?, 1e-12);
    try testing.expectApproxEqRel(@as(f64, 400.0 / 3.3), plan.cost.hostEvaluate(host, &thick, placed.where.threads), 1e-12);
    try testing.expectEqual(plan.Basis.class_default, plan.cost.evaluateBasis(host, &thick));
    try testing.expectEqual(plan.Reason.model_has_no_row, placed.reasonOf(.model_width));
    try testing.expectEqual(@as(u32, 8), placed.where.threads);
    // Of a transient they say no more than that one thread is not the cheapest: how many is the engine's own rule (KR7).
    try testing.expectEqual(plan.Reason.unmeasured_default, placed.reasonOf(.threads));
    try testing.expectEqual(exec.width_suggested, placed.where.lane_width);
    try testing.expectEqual(plan.Reason.unmeasured_default, placed.reasonOf(.lane_width));
    // Of a point at rest the rows say how many; a row that makes eight dearer than one is heard of a transient too.
    var resting = thick;
    resting.family = .operating_point;
    try testing.expectEqual(plan.Reason.measured_row, (try plan.place(&machines.laptop, &resting, .{})).reasonOf(.threads));
    var slow = machines.laptop;
    slow.host.factor.scaling = &.{};
    const losing = [_]plan.machine.HostModel{.{ .kernel = "bsim4", .scaling = &.{.{ .threads = 8, .gain = 0.5, .evidence = .measured }} }};
    slow.host.models = &losing;
    const alone = try plan.place(&slow, &thick, .{});
    try testing.expectEqual(plan.Reason.measured_row, alone.reasonOf(.threads));
    try testing.expectEqual(1, alone.workers(16, 4, &.{}));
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
        const placed = try plan.place(&host, &features, .{});
        try testing.expectEqual(exec.Width.w4, placed.where.lane_width);
        try testing.expectEqual(exec.Width.w8, placed.where.model_width);
        try testing.expectEqual(plan.Reason.measured_row, placed.reasonOf(.model_width));
        try testing.expectEqual(plan.Basis.measured, plan.cost.evaluateBasis(&host.host, &features));
        var widths: [2]exec.Width = undefined;
        plan.modelWidths(&placed, &host, &models, &widths);
        try testing.expectEqualSlices(exec.Width, &.{ .w8, .w1 }, &widths);
    }
    host.host.models = host.host.models[0..1];
    const unmeasured = try plan.place(&host, &features, .{});
    try testing.expectEqual(plan.Reason.model_has_no_row, unmeasured.reasonOf(.model_width));
    try testing.expectEqual(exec.width_suggested, unmeasured.where.model_width);
    try testing.expectEqual(plan.Basis.model_row, plan.cost.evaluateBasis(&host.host, &features));
    try testing.expect(plan.cost.hostEvaluate(&host.host, &features, 1) > 0);
    const models_pinned = try plan.place(&host, &features, .{ .model_width = .w2 });
    try testing.expectEqual(exec.Width.w4, models_pinned.where.lane_width);
    try testing.expectEqual(exec.Width.w2, models_pinned.where.model_width);
    const both_pinned = try plan.place(&host, &features, .{ .lane_width = .w1 });
    try testing.expectEqual(exec.Width.w1, both_pinned.where.model_width);
}

test "only a pin leaves the host, a card takes a window of steps behind a held factor, and is tolerance class" {
    // Oracle: the rules by hand (docs/DECISIONS.md TW12).
    const held: plan.Overrides = .{ .linear = .held_factor };
    var known = small;
    known.held_entries = 100;
    const strange = try plan.place(&machines.laptop, &known, held);
    try testing.expectEqual(plan.Reason.card_does_not_know, strange.reasonOf(.evaluate));
    try expectRefused(.evaluate, error.PinNotApplicable, &machines.laptop, &known, .{ .linear = .held_factor, .evaluate = .cuda });
    known.on_card = true;
    const placed = try plan.place(&machines.laptop, &known, held);
    try testing.expectEqual(exec.Backend.cpu, placed.where.evaluate);
    try testing.expectEqual(plan.Reason.card_by_pin, placed.reasonOf(.evaluate));
    try testing.expectEqual(1, placed.where.window);
    const pinned = try plan.place(&machines.laptop, &known, .{ .linear = .held_factor, .evaluate = .cuda });
    try testing.expectEqual(exec.Backend.cuda, pinned.where.evaluate);
    try testing.expectEqual(12, pinned.where.window);
    try testing.expectEqual(plan.Bypass.none, pinned.what.bypass);
    try testing.expectEqual(6, (try plan.place(&machines.laptop, &known, .{ .linear = .held_factor, .evaluate = .cuda, .window = 6 })).where.window);
    try expectRefused(.window, error.PinUnavailable, &machines.laptop, &known, .{ .linear = .held_factor, .evaluate = .cuda, .window = 17 });
    try expectRefused(.evaluate, error.PinNotApplicable, &machines.laptop, &known, .{ .linear = .sparse_lu, .evaluate = .cuda });
    try testing.expectEqual(plan.Class.tolerance, pinned.classOf(.evaluate));
    try testing.expectEqual(plan.Reason.pinned, pinned.reasonOf(.evaluate));
}

test "every proven item is taken where the features admit it, and the unproven one says so" {
    // Oracle: decision 6.1 of the brief, enumerated by hand for a deck whose
    // features admit every registered item the planner chooses among.
    var features = thick_dissected;
    features.samples = 64;

    const standard = try plan.place(&machines.laptop, &features, .{});
    try testing.expectEqual(plan.Combination{
        .technique = .charge_flux_mna,
        .nonlinear = .newton_limiting,
        .linear = .torn_krylov,
        .integrator = .trapezoid_gear2,
        .steady = .none,
        .initialiser = .none,
        .bypass = .none,
        .estimator = .independent,
        .sweep = .none,
    }, standard.what);
    try testing.expectEqual(plan.Reason.oracle_pending, standard.reasonOf(.estimator));
    try testing.expectEqual(plan.Class.mode, (try plan.place(&machines.laptop, &features, .{ .estimator = .multilevel })).classOf(.estimator));

    var cold = features;
    cold.family = .operating_point;
    cold.models = &.{.{ .kernel = "bsim4va", .instances = 100, .outputs = 142, .gated = true }};
    try testing.expectEqual(plan.Initialiser.wave_order, (try plan.place(&machines.laptop, &cold, .{})).what.initialiser);
    // A lane that reads a solved point starts from nothing, whatever its circuit admits.
    cold.chooses_start = false;
    try testing.expectEqual(plan.Initialiser.none, (try plan.place(&machines.laptop, &cold, .{})).what.initialiser);
    try expectRefused(.initialiser, error.PinNotApplicable, &machines.laptop, &cold, .{ .initialiser = .wave_order });
}

test "a pin the plan cannot honour is an error that names its field, never a fallback" {
    // Oracle: the brief's rule, case by case. Each refused pin must return its error from
    // `place` and its field from `refusal`; each allowed pin must appear in the plan.
    const laptop = &machines.laptop;
    try expectRefused(.estimator, error.PinNotApplicable, laptop, &small, .{ .estimator = .multilevel });
    try expectRefused(.initialiser, error.PinNotApplicable, laptop, &small, .{ .initialiser = .wave_order });
    try expectRefused(.steady, error.PinNotApplicable, laptop, &small, .{ .steady = .harmonic_balance });
    try expectRefused(.integrator, error.PinNotApplicable, laptop, &small, .{ .integrator = .none });
    try expectRefused(.preconditioner, error.PinNotApplicable, laptop, &small, .{ .preconditioner = .single });
    // Dense LU's positions are u32, so 65,536 unknowns are past it.
    var past_dense = thick;
    past_dense.unknowns = 65_536;
    try expectRefused(.linear, error.PinNotApplicable, laptop, &past_dense, .{ .linear = .dense_lu });
    try expectRefused(.threads, error.PinUnavailable, laptop, &small, .{ .threads = 0 });
    try expectRefused(.threads, error.PinUnavailable, laptop, &small, .{ .threads = 9 });

    const pinned = try plan.place(laptop, &thick, .{ .linear = .torn_krylov, .threads = 4, .lane_width = .w2, .ordering = .nested_dissection, .solve_form = .inverse_products });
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
    // keeps replay by the measured rows; a host with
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
        const placed = try plan.place(&machine, &features, .{});
        try testing.expectEqual(row.form, placed.where.solve_form);
        try testing.expectEqual(row.reason, placed.reasonOf(.solve_form));
        try testing.expectEqual(if (row.form == .replay) plan.Class.exact else plan.Class.rounding, placed.classOf(.solve_form));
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
    var features = thick;
    features.scaled_condition = 1.8e6;
    const single = try plan.place(&machines.laptop, &features, .{});
    try testing.expectEqual(plan.Linear.torn_krylov, single.what.linear);
    try testing.expectEqual(.single, single.where.preconditioner);
    try testing.expectEqual(plan.Reason.condition_guard, single.reasonOf(.preconditioner));

    features.scaled_condition = 1.2e9;
    const double = try plan.place(&machines.laptop, &features, .{});
    try testing.expectEqual(.double, double.where.preconditioner);
    try testing.expectEqual(plan.Reason.condition_guard, double.reasonOf(.preconditioner));

    features.scaled_condition = null;
    const unknown = try plan.place(&machines.laptop, &features, .{});
    try testing.expectEqual(.double, unknown.where.preconditioner);
    try testing.expectEqual(plan.Reason.features_do_not_admit, unknown.reasonOf(.preconditioner));

    // Under the direct solver no preconditioner applies.
    const direct = try plan.place(&machines.laptop, &features, .{ .linear = .sparse_lu });
    try testing.expectEqual(plan.Reason.not_applicable, direct.reasonOf(.preconditioner));
}

test "periodic steady state is solved by shooting, or as pinned" {
    // Oracle: decision 6.4 of the brief (the two are solvers the planner chooses, and
    // `hb` is a pinned shorthand), enumerated by hand.
    var features = small;
    features.family = .periodic;
    const shooting = try plan.place(&machines.laptop, &features, .{});
    try testing.expectEqual(plan.Steady.shooting, shooting.what.steady);
    try testing.expectEqual(plan.Integrator.trapezoid_gear2, shooting.what.integrator);

    const pinned = try plan.place(&machines.laptop, &features, .{ .steady = .harmonic_balance });
    try testing.expectEqual(plan.Steady.harmonic_balance, pinned.what.steady);
    try testing.expectEqual(plan.Reason.pinned, pinned.reasonOf(.steady));
    try testing.expectEqual(plan.Integrator.none, pinned.what.integrator);
}
