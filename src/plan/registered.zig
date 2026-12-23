//! The registered items: the nine names of the build brief's section 2.5,
//! each with its class and the features that admit it, and the accuracy
//! contract that says which of them a plan may hold. Names only: no solver,
//! analysis or estimator is implemented here. Features and a contract in;
//! "may this item be chosen" out.
//! Cites: build brief 2.5 ("Register these"), 2.2 ("Lever classes"), 4.9
//! and decisions 6.1 and 6.3; ESpice `TODO.md` Part B on `development`
//! (the 2g + 4 rule; round-3 `sources/REPORT.md` item 24 places it there,
//! not in `07-prior-work.md`).
//!
//! Contents:
//! - `pub const Class = enum(u8)`: what kind of choice an item is.
//!     - `pub fn lever(class: Class) ?core.LeverClass`
//! - `pub const Item = enum(u8)`: the registered items, the brief's nine first.
//!     - `pub fn class(item: Item) Class`
//!     - `pub fn admits(item: Item, features: *const Features) bool`
//! - `pub const Set = std.EnumSet(Item)`: a set of items.
//! - `pub const Contract = struct`: which classes and items a plan may hold.
//! - `pub const replay_instances_min`: the transistors from which replay on a budget is considered.
//! - `pub const wave_order_outputs_min`: the outputs per instance that admit P4.
//!     - `pub const reference: Contract`
//!     - `pub fn allows(contract: Contract, class: Class) bool`
//!     - `pub fn chooses(contract: Contract, item: Item, features: *const Features) bool`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const Features = @import("features.zig").Features;
const holding = @import("holding.zig");

/// What kind of choice a plan entry is. The first four are the lever
/// classes of `core.LeverClass`, by distance from the reference path; the
/// last two are choices that are not levers on one run.
pub const Class = enum(u8) {
    exact,
    rounding,
    tolerance,
    mode,
    /// A different analysis: the user asked for it by name.
    analysis,
    /// A different estimator over many runs: equal in expectation, not run by run.
    estimator,

    /// The lever class of `class`, or null for the two that are not levers.
    pub fn lever(class: Class) ?core.LeverClass {
        return switch (class) {
            .exact => .exact,
            .rounding => .rounding,
            .tolerance => .tolerance,
            .mode => .mode,
            .analysis, .estimator => null,
        };
    }
};

/// One registered item. The doc of each tag gives its name in the research
/// reports, its class and the features that admit it.
pub const Item = enum(u8) {
    /// Nested-dissection ordering. Exact. Admitted when the symbolic step
    /// counted it (`Features.dissected`): it builds the ordering's factor
    /// structure only where its counts repay it (`plan.ordering.pays`).
    nested_dissection,
    /// B5, the step machine: TR-BDF2 chosen by cost, events located on the
    /// step's interpolant. Mode. Admitted by a transient with a digital
    /// share and no oscillator driving the loop.
    step_machine,
    /// A6, adjoint sampled noise. An analysis. Admitted by a transient.
    adjoint_sampled_noise,
    /// B4, multilevel Monte Carlo on a shared factor. An estimator. Admitted by more than one sample.
    multilevel_monte_carlo,
    /// N2, the torn-Krylov solver. Tolerance. Admitted when linear
    /// parasitics exist, the iteration count g is known and refactor pairs
    /// over nnz(L+U) exceed 2g + 4.
    torn_krylov,
    /// P1 and P2, bypass at bit-equal keys. Exact. Admitted by any duplicate device state.
    bit_equal_bypass,
    /// P4, the wave-order operating-point initialiser. Mode. Admitted by an
    /// operating point whose devices are dear to evaluate (`dearEvaluation`).
    wave_order_start,
    /// S4, the warped envelope. An analysis. Admitted by a transient of an autonomous oscillator.
    warped_envelope,
    /// The held factor: one factor that no device's state enters, thinned,
    /// kept for a length of step, and GCR on the exact matrix (the campaign's
    /// Y5c with mx-incomplete). Tolerance. Admitted by a transient whose
    /// exact factor costs more than the directions that replace it.
    held_factor,
    /// H1, the host-ceiling gate: a rule of the planner itself. Exact. Always admitted.
    host_ceiling_gate,
    /// `ce-budget`: a transistor keeps its linear model while its terminals
    /// stay inside a budget. Tolerance. Admitted by a transient of enough
    /// transistors that can replay and that asks for nothing replay was not judged with (`Features.replay_bar`).
    replay_budget,

    /// The class this item is registered under.
    pub fn class(item: Item) Class {
        return switch (item) {
            .nested_dissection, .bit_equal_bypass, .host_ceiling_gate => .exact,
            .torn_krylov, .held_factor, .replay_budget => .tolerance,
            .step_machine, .wave_order_start => .mode,
            .adjoint_sampled_noise, .warped_envelope => .analysis,
            .multilevel_monte_carlo => .estimator,
        };
    }

    /// Whether the problem has the features this item is registered for.
    /// It says nothing about the contract; `Contract.chooses` adds that.
    pub fn admits(item: Item, features: *const Features) bool {
        return switch (item) {
            .nested_dissection => features.dissected != null,
            .step_machine => features.family == .transient and features.digital_share > 0 and !features.hints.oscillatory,
            .adjoint_sampled_noise => features.family == .transient,
            .multilevel_monte_carlo => features.samples > 1,
            .torn_krylov => iterativePays(features),
            .held_factor => features.family == .transient and holding.pays(features),
            .bit_equal_bypass => features.duplicate_state_fraction > 0,
            .replay_budget => features.family == .transient and features.replay_bar == .none and judgedForReplay(features),
            .wave_order_start => features.family == .operating_point and dearEvaluation(features),
            .warped_envelope => features.family == .transient and features.hints.oscillatory,
            .host_ceiling_gate => true,
        };
    }
};

/// A set of registered items.
pub const Set = std.EnumSet(Item);

/// The part of the accuracy contract a planner reads: how far from the
/// reference path a plan may go, and which registered items have earned
/// being chosen without a pin. SPICE's own option set reaches the solvers
/// directly; no choice here derives a number from it (decision 6.1).
pub const Contract = struct {
    /// The widest lever class a plan may hold. `.mode` is the default of
    /// decision 6.3; `.exact` is its `reference` setting.
    ceiling: core.LeverClass = .mode,
    /// The items that have met the requested accuracy against their own
    /// oracle. Only these are chosen automatically; any other is chosen
    /// only by a pin. Nested dissection is proven (its tests in
    /// `sparse_lu/nested_dissection/root.zig` and `tests/orderings.zig`),
    /// and so is the torn-Krylov solver (`torn_krylov/tests.zig`,
    /// `tests/torn.zig`: the direct solve, the recomputed residual, the
    /// fallback, the lanes; docs/DECISIONS.md TK6), and so is the
    /// wave-order start (`tests/wave_order.zig`: the unchanged acceptance
    /// test; decision RM6), and so is the step machine (`tests/step_machine.zig`:
    /// its error against the closed forms and fewer steps than the incumbent
    /// at matched accuracy, T10, T11; `tests/digital.zig`: the counter's
    /// crossings; decision OR5), and so is the held factor (`tests/held.zig`,
    /// `held/tests.zig`: the exact factor's steps, answers and lanes; docs/BENCH.md
    /// section 33: the testbed's counts and added error), and so is replay on
    /// a budget (`tests/replay.zig`: the loop's steps, the added error, the
    /// lanes and workers; docs/BENCH.md section 35 and `research/replay`:
    /// the testbed's counts and added error); every other item is empty until its builder
    /// proves it.
    proven: Set = .initMany(&.{ .nested_dissection, .torn_krylov, .wave_order_start, .step_machine, .held_factor, .replay_budget }),

    /// The `reference` setting: the incumbent with exact levers, for regression runs.
    pub const reference: Contract = .{ .ceiling = .exact };

    /// Whether a plan under this contract may hold a choice of `class` at
    /// all, pinned or not. An analysis is the user's request and always
    /// allowed; an estimator changes results run by run, so it needs the
    /// widest ceiling.
    pub fn allows(contract: Contract, class: Class) bool {
        if (class.lever()) |lever| return lever.within(contract.ceiling);
        return switch (class) {
            .analysis => true,
            .estimator => contract.ceiling == .mode,
            .exact, .rounding, .tolerance, .mode => unreachable,
        };
    }

    /// Whether the planner picks `item` on its own: the features admit it,
    /// the contract allows its class, and it is proven.
    pub fn chooses(contract: Contract, item: Item, features: *const Features) bool {
        return item.admits(features) and contract.allows(item.class()) and contract.proven.contains(item);
    }
};

/// The outputs per instance, weighted by instances, from which P4's pass
/// repays its own host work per unknown: BSIM4 (142 outputs, about 1 us an
/// evaluation) gains 2.7 to 9.7 times in wall time on the bench's operating
/// points, the square-law model (8 outputs, about 5 ns) loses up to 11
/// times (docs/BENCH.md section 20).
pub const wave_order_outputs_min = 64;

/// Transistors from which replay is considered. At 100, 35 to 60% of them
/// wake at an iteration, and a woken one costs what 1.25 plain evaluations
/// do and a tested one a fifth of one, so nothing is left; at 1,000, 28 to 51%
/// and 1.14 to 1.40 times faster (research/replay).
pub const replay_instances_min = 500;

// ---- private ----

/// Whether the circuit's device instances stage, on average, at least
/// `wave_order_outputs_min` outputs each: an evaluation dear enough that
/// replacing Newton's passes by P4's per-unknown host work pays.
fn dearEvaluation(features: *const Features) bool {
    var instances: u64 = 0;
    var outputs: u64 = 0;
    for (features.models) |model| {
        instances += model.instances;
        outputs += @as(u64, model.instances) * model.outputs;
    }
    assert(outputs >= instances or instances > 0 or outputs == 0);
    return instances > 0 and outputs >= wave_order_outputs_min * instances;
}

/// Whether the transistors that would replay are enough of them (`replay_instances_min`).
fn judgedForReplay(features: *const Features) bool {
    var instances: u64 = 0;
    for (features.models) |model| {
        if (model.replays) instances += model.instances;
    }
    return instances >= replay_instances_min;
}

/// ESpice's rule for an iterative path: it pays when one refactor costs
/// more than the g iterations that replace it, each of which walks the
/// factors twice, plus the set-up: pairs over nnz(L+U) above 2g + 4.
fn iterativePays(features: *const Features) bool {
    const iterations = features.krylov_iterations orelse return false;
    if (features.linear_parasitic_share <= 0) return false;
    if (features.factor_nonzeros == 0) return false;
    const pairs: f64 = @floatFromInt(features.factor_pairs);
    const nonzeros: f64 = @floatFromInt(features.factor_nonzeros);
    const bar: f64 = @floatFromInt(2 * @as(u64, iterations) + 4);
    assert(bar >= 4);
    return pairs > bar * nonzeros;
}

comptime {
    assert(@typeInfo(Item).@"enum".field_names.len == 11);
}

// ---- tests ----

const base_features: Features = .{
    .family = .operating_point,
    .unknowns = 1_000,
    .devices = 500,
    .jacobian_nonzeros = 6_000,
    .factor_nonzeros = 10_000,
    .newton_iterations = 30,
    .factor_pairs = 100_000,
    .critical_path_depth = 50,
    .widest_front = 20,
};

test "Item.class is the class the brief registers each item under" {
    // Oracle: build brief 2.5, "Register these", read item by item and typed here.
    const expected = [_]struct { Item, Class }{
        .{ .nested_dissection, .exact },
        .{ .step_machine, .mode },
        .{ .adjoint_sampled_noise, .analysis },
        .{ .multilevel_monte_carlo, .estimator },
        .{ .torn_krylov, .tolerance },
        .{ .bit_equal_bypass, .exact },
        .{ .replay_budget, .tolerance },
        .{ .wave_order_start, .mode },
        .{ .warped_envelope, .analysis },
        .{ .held_factor, .tolerance },
        .{ .host_ceiling_gate, .exact },
    };
    for (expected) |pair| try std.testing.expectEqual(pair[1], pair[0].class());
    try std.testing.expectEqual(expected.len, @typeInfo(Item).@"enum".field_names.len);
}

test "Item.admits follows the features each item is registered for" {
    // Oracle: a table worked by hand from the brief's rules, one feature changed per row.
    // Nested dissection is admitted by its counts being known (the symbolic step built
    // them only where they repay it, `plan.ordering`), not by thickness.
    var counted = base_features;
    counted.dissected = .{ .nonzeros = 12_000, .pairs = 60_000, .depth = 20, .widest_front = 20, .wide_front_share = 0 };
    var thick = base_features;
    thick.factor_pairs = 500_000;
    var mixed = base_features;
    mixed.family = .transient;
    mixed.digital_share = 0.4;
    var oscillator = mixed;
    oscillator.hints.oscillatory = true;
    var ensemble = base_features;
    ensemble.samples = 64;
    var duplicates = base_features;
    duplicates.duplicate_state_fraction = 0.9;
    // P4's admission weighs the instances' outputs: 100 at 142 (BSIM4's) and 300 at 8 (the
    // square law's) average 41.5, under the floor of 64; 300 at 142 average 75, over it.
    var cheap = base_features;
    cheap.models = &.{ .{ .kernel = "bsim4va", .instances = 100, .outputs = 142 }, .{ .kernel = "sql", .instances = 300, .outputs = 8 } };
    var dear = cheap;
    dear.models = &.{ .{ .kernel = "bsim4va", .instances = 300, .outputs = 142 }, .{ .kernel = "sql", .instances = 300, .outputs = 8 } };

    // The held factor by `holding`'s own table: 500,000 pairs and 10,000 entries cost
    // 153,000 ns exactly, six directions on 6,000 entries, 1,000 unknowns and 2,000 of its own 112,800.
    var held = thick;
    held.family = .transient;
    held.held_entries = 2_000;
    var held_point = held;
    held_point.family = .operating_point;
    var stepped = dear;
    stepped.family = .transient;
    var large = stepped;
    large.models = &.{ .{ .kernel = "bsim4va_bench", .instances = 250, .outputs = 19, .replays = true }, .{ .kernel = "bsim4va", .instances = 250, .outputs = 45, .replays = true } };

    const cases = [_]struct { features: Features, item: Item, expected: bool }{
        .{ .features = held, .item = .held_factor, .expected = true },
        .{ .features = held_point, .item = .held_factor, .expected = false },
        .{ .features = thick, .item = .held_factor, .expected = false },
        .{ .features = base_features, .item = .nested_dissection, .expected = false },
        .{ .features = thick, .item = .nested_dissection, .expected = false },
        .{ .features = counted, .item = .nested_dissection, .expected = true },
        .{ .features = base_features, .item = .step_machine, .expected = false },
        .{ .features = mixed, .item = .step_machine, .expected = true },
        .{ .features = oscillator, .item = .step_machine, .expected = false },
        .{ .features = oscillator, .item = .warped_envelope, .expected = true },
        .{ .features = mixed, .item = .warped_envelope, .expected = false },
        .{ .features = mixed, .item = .adjoint_sampled_noise, .expected = true },
        .{ .features = base_features, .item = .adjoint_sampled_noise, .expected = false },
        .{ .features = base_features, .item = .multilevel_monte_carlo, .expected = false },
        .{ .features = ensemble, .item = .multilevel_monte_carlo, .expected = true },
        .{ .features = base_features, .item = .bit_equal_bypass, .expected = false },
        .{ .features = duplicates, .item = .bit_equal_bypass, .expected = true },
        .{ .features = mixed, .item = .replay_budget, .expected = false },
        .{ .features = dear, .item = .replay_budget, .expected = false },
        .{ .features = stepped, .item = .replay_budget, .expected = false },
        .{ .features = large, .item = .replay_budget, .expected = true },
        .{ .features = base_features, .item = .wave_order_start, .expected = false },
        .{ .features = cheap, .item = .wave_order_start, .expected = false },
        .{ .features = dear, .item = .wave_order_start, .expected = true },
        .{ .features = mixed, .item = .wave_order_start, .expected = false },
        .{ .features = mixed, .item = .host_ceiling_gate, .expected = true },
    };
    for (cases) |case| try std.testing.expectEqual(case.expected, case.item.admits(&case.features));
}

test "the torn-Krylov solver is admitted only past 2g + 4" {
    // Oracle: hand arithmetic on ESpice's rule. With g = 20 the bar is 44; on 10,000
    // factor nonzeros that is 440,000 pairs, and the rule is strict.
    var features = base_features;
    features.linear_parasitic_share = 0.8;
    features.krylov_iterations = 20;
    features.factor_pairs = 440_000;
    try std.testing.expect(!Item.torn_krylov.admits(&features));
    features.factor_pairs = 440_001;
    try std.testing.expect(Item.torn_krylov.admits(&features));
    features.krylov_iterations = null;
    try std.testing.expect(!Item.torn_krylov.admits(&features));
    features.krylov_iterations = 20;
    features.linear_parasitic_share = 0;
    try std.testing.expect(!Item.torn_krylov.admits(&features));
}

test "Contract: the reference setting holds exact choices only, and only proven items are chosen" {
    // Oracle: decisions 6.1 and 6.3 of the brief, enumerated by hand.
    const standard: Contract = .{};
    const reference: Contract = .reference;
    const allowed = [_]struct { Class, bool, bool }{
        .{ .exact, true, true },
        .{ .rounding, true, false },
        .{ .tolerance, true, false },
        .{ .mode, true, false },
        .{ .analysis, true, true },
        .{ .estimator, true, false },
    };
    for (allowed) |row| {
        try std.testing.expectEqual(row[1], standard.allows(row[0]));
        try std.testing.expectEqual(row[2], reference.allows(row[0]));
    }

    var counted = base_features;
    counted.dissected = .{ .nonzeros = 12_000, .pairs = 60_000, .depth = 20, .widest_front = 20, .wide_front_share = 0 };
    try std.testing.expect(standard.chooses(.nested_dissection, &counted));
    try std.testing.expect(!standard.chooses(.nested_dissection, &base_features));
    const unproven: Contract = .{ .proven = .empty };
    try std.testing.expect(!unproven.chooses(.nested_dissection, &counted));
    const proven_start: Contract = .{ .ceiling = .exact, .proven = .initOne(.wave_order_start) };
    try std.testing.expect(!proven_start.chooses(.wave_order_start, &base_features));
}

test "Contract.chooses N2 only where the contract and the 2g + 4 rule allow it, and never under reference" {
    // Oracle: a table worked by hand from decisions 6.1, 6.3 and 6.6 and ESpice's rule.
    // With 10,000 factor nonzeros and g = 20 the bar is 440,000 pairs; one condition
    // changed per row from a row that chooses.
    var pays = base_features;
    pays.linear_parasitic_share = 0.6;
    pays.krylov_iterations = 20;
    pays.factor_pairs = 500_000;
    var thin = pays;
    thin.factor_pairs = 400_000;
    var unknown_g = pays;
    unknown_g.krylov_iterations = null;
    var slow = pays;
    slow.krylov_iterations = 40;
    var no_parasitics = pays;
    no_parasitics.linear_parasitic_share = 0;
    const exact_only: Contract = .reference;
    const below_tolerance: Contract = .{ .ceiling = .rounding };
    const unproven: Contract = .{ .proven = .initOne(.nested_dissection) };
    const rows = [_]struct { features: Features, contract: Contract, chooses: bool }{
        .{ .features = pays, .contract = .{}, .chooses = true },
        .{ .features = pays, .contract = exact_only, .chooses = false },
        .{ .features = pays, .contract = below_tolerance, .chooses = false },
        .{ .features = pays, .contract = unproven, .chooses = false },
        .{ .features = thin, .contract = .{}, .chooses = false },
        .{ .features = unknown_g, .contract = .{}, .chooses = false },
        .{ .features = slow, .contract = .{}, .chooses = false },
        .{ .features = no_parasitics, .contract = .{}, .chooses = false },
        .{ .features = thin, .contract = exact_only, .chooses = false },
    };
    for (rows) |row| try std.testing.expectEqual(row.chooses, row.contract.chooses(.torn_krylov, &row.features));
    // Under `reference` no features make N2 a choice, and its class is not allowed even pinned.
    try std.testing.expect(!exact_only.allows(Item.torn_krylov.class()));
}
