//! Placement: a machine file, problem features, the accuracy contract and
//! the caller's pins in; one plan out. A pure function: it takes no clock,
//! no allocator and no `std.Io`, reads no global, and keeps no record of an
//! earlier call, so the same inputs give the same plan on every run and
//! every thread, and it can be evaluated at compile time.
//!
//! Two decisions, kept apart by their signatures. `combine` chooses what is
//! computed and is not given the machine file; `locate` chooses where and
//! how it runs, is given the combination by value and returns only the
//! placement. A wrong price therefore costs time and never changes which
//! combination runs.
//!
//! The gates of a card, in order: the card passed the bitwise oracle; a
//! batch dimension exists; the batch fits the card's memory; the rows that
//! price the path exist; the work left on the host does not cap the gain
//! below the margin; the card repays its launches, transfers and driver
//! start by the margin.
//! Cites: build brief 4.9 and decisions 6.1, 6.3 and 6.12; ESpice
//! `docs/perf_research/08-placement.md` (Rule 1, the cost model, rent or
//! buy), `src/analysis/price.zig` and `lu_price.zig` on `development`;
//! round-3 `hardware/REPORT.md` section 5 (H1, the host-ceiling gate).
//!
//! Contents:
//! - `pub const Error`: why a pin was refused.
//! - `pub const Refusal = struct`: the pin that was refused.
//! - `pub fn place(machine: *const Machine, features: *const Features, contract: Contract, overrides: Overrides) Error!Plan`
//! - `pub fn refusal(machine: *const Machine, features: *const Features, contract: Contract, overrides: Overrides) ?Refusal`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const machine_file = @import("machine.zig");
const describing = @import("features.zig");
const registered = @import("registered.zig");
const planning = @import("plan.zig");
const cost = @import("cost.zig");
const Machine = machine_file.Machine;
const Host = machine_file.Host;
const Card = machine_file.Card;
const SolveFormRow = machine_file.SolveFormRow;
const Features = describing.Features;
const Class = registered.Class;
const Item = registered.Item;
const Contract = registered.Contract;
const Plan = planning.Plan;
const Field = planning.Field;
const Reason = planning.Reason;
const Overrides = planning.Overrides;
const Precision = core.precision.Precision;

/// Why a pin was refused. No plan is returned; nothing is replaced silently.
pub const Error = error{
    /// The accuracy contract does not allow the class of the pinned value.
    PinForbidden,
    /// The pinned field does not apply to this query (dense LU on a system
    /// past its size), or the pin contradicts another choice of the same
    /// plan (a lane batch goes whole to one side).
    PinNotApplicable,
    /// The machine file cannot serve the pin: no card of that backend, no
    /// threads, or more threads than the host has cores.
    PinUnavailable,
};

/// The pin `place` refused.
pub const Refusal = struct { field: Field, cause: Error };

/// The most unknowns dense LU takes: each of its n^2 positions is a `u32`
/// (`solver.linear.dense_lu.unknowns_max`, which the planner cannot import).
const dense_unknowns_max = 65535;

/// The widest window (`window.lanes_max`, which the planner cannot import),
/// and the widest it plans: past 16 lanes the far steps start from too long
/// a guess and evaluations double again (round 5 `window`, section 2).
const window_max = 64;
const window_planned_max = 16;
/// Cores and device instances from which a window can win: under 8 cores
/// its extra evaluations eat its gain, and under about 100 transistors a
/// round is shorter than the hand-offs in it (round 5 `window`, section 4).
const window_cores_min = 8;
const window_instances_min = 100;
/// Whether the window has met its kill line inside this core: 1.5 times the
/// loop on the same team at 16 real cores on four of eight busy cases. Not
/// yet run (docs/DECISIONS.md TW9); the pin runs it whatever this says.
const window_proven = false;

/// Whether a card takes a part of the query, and how much host time that
/// saves beyond the margin, in microseconds.
const Verdict = struct { wins: bool, reason: Reason, saving: f64 = 0 };

/// Plans one query, or one lane batch as a whole.
/// Returns an error for a pin the plan cannot honour; `refusal` names it.
/// Asserts that `machine_file.flaw(machine)` is null, that `features.lanes`,
/// `time_steps`, `samples` and `unknowns` are at least 1, and that the
/// three shares lie in 0 to 1.
pub fn place(machine: *const Machine, features: *const Features, contract: Contract, overrides: Overrides) Error!Plan {
    var plan: Plan = undefined;
    var at: Field = .technique;
    try build(&plan, &at, machine, features, contract, overrides);
    return plan;
}

/// The pin `place` would refuse for these inputs, or null when it returns a plan.
pub fn refusal(machine: *const Machine, features: *const Features, contract: Contract, overrides: Overrides) ?Refusal {
    var plan: Plan = undefined;
    var at: Field = .technique;
    build(&plan, &at, machine, features, contract, overrides) catch |cause| return .{ .field = at, .cause = cause };
    return null;
}

// ---- private ----

/// One choice as it is decided: its value, its class and the reason.
fn Choice(comptime T: type) type {
    return struct { value: T, class: Class = .exact, reason: Reason };
}

/// What one of the two decisions returns: the values of `Values`
/// (`Combination` or `Placement`) and the class and reason of each of its
/// choices, in `Field` order.
fn Decided(comptime Values: type) type {
    const count = comptime fieldsOf(Values);
    return struct { values: Values, classes: [count]Class, reasons: [count]Reason };
}

/// The spine: the combination, then the placement, then the estimate.
/// `at` names the field being decided when an error returns.
fn build(plan: *Plan, at: *Field, machine: *const Machine, features: *const Features, contract: Contract, overrides: Overrides) Error!void {
    assert(machine_file.flaw(machine) == null);
    assert(machine.cards.len <= std.math.maxInt(u8));
    assert(features.lanes >= 1);
    assert(features.time_steps >= 1);
    assert(features.samples >= 1);
    assert(features.unknowns >= 1);
    for ([_]f64{ features.linear_parasitic_share, features.digital_share, features.duplicate_state_fraction }) |share| {
        assert(share >= 0);
        assert(share <= 1);
    }
    const what = try combine(at, features, contract, overrides);
    const where = try locate(at, what.values, machine, features, contract, overrides);
    const priced = pricedUnder(features, where.values.ordering);
    plan.what = what.values;
    plan.where = where.values;
    inline for (comptime std.enums.values(Field)) |field| {
        const from = if (comptime @hasField(planning.Combination, @tagName(field))) &what else &where;
        const index = comptime positionIn(@TypeOf(from.values), field);
        plan.classes[@backingInt(field)] = from.classes[index];
        plan.reasons[@backingInt(field)] = from.reasons[index];
    }
    plan.estimate_nanoseconds = estimate(plan.where, machine, &priced);

    const on_a_card = plan.where.evaluate != .cpu or plan.where.factor != .cpu;
    if (on_a_card) assert(plan.where.card != null);
    if (!on_a_card) assert(plan.where.card == null);
    if (plan.where.factor == .cpu) assert(plan.where.factor_buy_after == 0);
    if (plan.what.linear != .torn_krylov) assert(plan.where.preconditioner == .double);
}

/// What is computed. The machine file is not a parameter.
fn combine(at: *Field, features: *const Features, contract: Contract, overrides: Overrides) Error!Decided(planning.Combination) {
    const family = features.family;
    var combined: Decided(planning.Combination) = undefined;

    at.* = .technique;
    set(&combined, .technique, pinnedOr(planning.Technique, overrides.technique, .charge_flux_mna));
    at.* = .nonlinear;
    set(&combined, .nonlinear, pinnedOr(planning.Nonlinear, overrides.nonlinear, .newton_limiting));
    at.* = .linear;
    // Dense LU, the stand-in for tiny systems, is chosen only by a pin and
    // reorders the elimination against replay.
    if (overrides.linear == .dense_lu and !contract.allows(.rounding)) return error.PinForbidden;
    if (overrides.linear == .dense_lu and features.unknowns > dense_unknowns_max) return error.PinNotApplicable;
    set(&combined, .linear, if (overrides.linear == .dense_lu)
        Choice(planning.Linear){ .value = .dense_lu, .class = .rounding, .reason = .pinned }
    else
        try registeredOr(planning.Linear, overrides.linear, .sparse_lu, .torn_krylov, .torn_krylov, features, contract));

    at.* = .steady;
    const steady: Choice(planning.Steady) = if (family != .periodic)
        try unused(planning.Steady, overrides.steady)
    else if (overrides.steady) |pin|
        (if (pin == .none) return error.PinNotApplicable else .{ .value = pin, .reason = .pinned })
    else if (features.hints.linear)
        .{ .value = .harmonic_balance, .reason = .hint_linear }
    else
        .{ .value = .shooting, .reason = .incumbent };
    set(&combined, .steady, steady);

    at.* = .integrator;
    const steps_in_time = family == .transient or steady.value == .shooting;
    set(&combined, .integrator, if (!steps_in_time)
        try unused(planning.Integrator, overrides.integrator)
    else if (overrides.integrator == .none)
        return error.PinNotApplicable
    else
        try registeredOr(planning.Integrator, overrides.integrator, .trapezoid_gear2, .step_machine, .step_machine, features, contract));

    at.* = .initialiser;
    set(&combined, .initialiser, if (family != .operating_point or !features.chooses_start)
        try unused(planning.Initialiser, overrides.initialiser)
    else if (overrides.initialiser == .none)
        return error.PinNotApplicable
    else
        try registeredOr(planning.Initialiser, overrides.initialiser, .continuation, .wave_order, .wave_order_start, features, contract));

    at.* = .bypass;
    set(&combined, .bypass, try registeredOr(planning.Bypass, overrides.bypass, .none, .bit_equal, .bit_equal_bypass, features, contract));

    at.* = .estimator;
    set(&combined, .estimator, if (features.samples == 1)
        try unused(planning.Estimator, overrides.estimator)
    else if (overrides.estimator == .none)
        return error.PinNotApplicable
    else
        try registeredOr(planning.Estimator, overrides.estimator, .independent, .multilevel, .multilevel_monte_carlo, features, contract));

    // A sweep's points start from their neighbours wherever the contract
    // allows a tolerance-class choice; `reference` keeps them cold.
    at.* = .sweep;
    const warm: Choice(planning.Sweep) = .{ .value = .warm, .class = .tolerance, .reason = .previous_point };
    set(&combined, .sweep, if (!features.sweep)
        try unused(planning.Sweep, overrides.sweep)
    else if (overrides.sweep) |pin| switch (pin) {
        .none => return error.PinNotApplicable,
        .cold => Choice(planning.Sweep){ .value = .cold, .reason = .pinned },
        .warm => if (contract.allows(.tolerance)) Choice(planning.Sweep){ .value = .warm, .class = .tolerance, .reason = .pinned } else return error.PinForbidden,
    } else if (contract.allows(.tolerance)) warm else Choice(planning.Sweep){ .value = .cold, .reason = .contract_forbids });
    return combined;
}

/// Where and how `what` runs. It returns only the placement, so no price
/// can reach the combination.
fn locate(at: *Field, what: planning.Combination, machine: *const Machine, problem: *const Features, contract: Contract, overrides: Overrides) Error!Decided(planning.Placement) {
    const host = &machine.host;
    var located: Decided(planning.Placement) = undefined;
    located.values.card = null;
    located.values.factor_buy_after = 0;

    // The ordering first: every price after it reads its factor's counts.
    at.* = .ordering;
    const registered_ordering = try registeredOr(planning.Ordering, overrides.ordering, .minimum_degree, .nested_dissection, .nested_dissection, problem, contract);
    const filling = orderingByCounts(registered_ordering, problem, overrides.factor);
    set(&located, .ordering, try orderingInLanes(filling, what, problem, contract, overrides));
    const priced = pricedUnder(problem, located.values.ordering);
    const features = &priced;

    at.* = .threads;
    const measured = cost.bestThreads(host, features);
    if (overrides.threads) |pin| {
        if (pin == 0) return error.PinUnavailable;
        if (host.cores) |cores| if (pin > cores.value) return error.PinUnavailable;
    }
    const thread_choice: Choice(u32) = if (overrides.threads) |pin|
        .{ .value = pin, .reason = .pinned }
    else
        .{ .value = measured.count, .reason = if (measured.measured) .measured_row else .unmeasured_default };
    set(&located, .threads, thread_choice);
    const threads = located.values.threads;

    at.* = .window;
    set(&located, .window, try window(host, features, what.integrator, contract, overrides.window));

    at.* = .lane_width;
    const width_choice: Choice(exec.Width) = if (overrides.lane_width) |pin|
        .{ .value = pin, .reason = .pinned }
    else if (cost.bindingWidth(host, features)) |width|
        .{ .value = width, .reason = .measured_row }
    else
        .{ .value = exec.width_suggested, .reason = .unmeasured_default };
    set(&located, .lane_width, width_choice);

    at.* = .evaluate;
    if (overrides.evaluate) |pin| {
        located.values.card = try pinnedCard(machine, contract, pin);
        set(&located, .evaluate, Choice(exec.Backend){ .value = pin, .class = backendClass(machine, located.values.card), .reason = .pinned });
    } else {
        var chosen: ?u8 = null;
        var verdict: Verdict = .{ .wins = false, .reason = .no_card };
        for (machine.cards, 0..) |*card, index| {
            const moves_factor = features.lanes == 1 and overrides.factor != .cpu and factorVerdict(host, card, features, threads, true).wins;
            const candidate = if (features.lanes > 1) laneVerdict(host, card, features) else evaluateVerdict(host, card, features, threads, moves_factor);
            if (index != 0 and !(candidate.wins and (!verdict.wins or candidate.saving > verdict.saving))) continue;
            verdict = candidate;
            chosen = if (candidate.wins) @intCast(index) else null;
        }
        located.values.card = chosen;
        const backend: exec.Backend = if (chosen) |index| machine.cards[index].backend else .cpu;
        set(&located, .evaluate, Choice(exec.Backend){ .value = backend, .reason = verdict.reason });
    }
    const evaluate_card = located.values.card;

    at.* = .factor;
    if (features.lanes > 1) {
        if (overrides.factor) |pin| if (pin != located.values.evaluate) return error.PinNotApplicable;
        set(&located, .factor, Choice(exec.Backend){ .value = located.values.evaluate, .class = located.classes[comptime positionIn(planning.Placement, .evaluate)], .reason = .whole_batch });
    } else if (overrides.factor) |pin| {
        const card = try pinnedCard(machine, contract, pin);
        if (card != null and evaluate_card != null and card != evaluate_card) return error.PinUnavailable;
        if (card != null) located.values.card = card;
        set(&located, .factor, Choice(exec.Backend){ .value = pin, .class = backendClass(machine, card), .reason = .pinned });
    } else {
        var chosen: ?u8 = null;
        var verdict: Verdict = .{ .wins = false, .reason = .no_card };
        var considered = false;
        for (machine.cards, 0..) |*card, index| {
            if (evaluate_card) |fixed| if (fixed != index) continue;
            const candidate = factorVerdict(host, card, features, threads, evaluate_card != null);
            if (considered and !candidate.wins) continue;
            considered = true;
            verdict = candidate;
            if (!candidate.wins) continue;
            chosen = @intCast(index);
            located.values.factor_buy_after = buyAfter(host, card, features, threads, evaluate_card != null);
            break;
        }
        if (chosen != null) located.values.card = chosen;
        const backend: exec.Backend = if (chosen) |index| machine.cards[index].backend else .cpu;
        set(&located, .factor, Choice(exec.Backend){ .value = backend, .reason = verdict.reason });
    }

    at.* = .solve_form;
    const on_card: ?*const Card = if (located.values.factor != .cpu) &machine.cards[located.values.card.?] else null;
    const form_choice: Choice(planning.SolveForm) = if (overrides.solve_form) |pin| blk: {
        const class: Class = if (pin == .replay) .exact else .rounding;
        if (!contract.allows(class)) return error.PinForbidden;
        break :blk .{ .value = pin, .class = class, .reason = .pinned };
    } else solveForm(&machine.host, on_card, features, contract);
    set(&located, .solve_form, form_choice);
    // Lanes of rows run on the host and replay; a card or a form takes the order made for its fill.
    if (located.values.ordering == .independent_sets and (located.values.factor != .cpu or located.values.solve_form != .replay)) {
        at.* = .ordering;
        if (overrides.ordering != null) return error.PinNotApplicable;
        set(&located, .ordering, filling);
    }

    // A single-precision factor used only as a preconditioner errs by about
    // the scaled condition number times the single-precision epsilon; past 1
    // it stops being a preconditioner. The bound is the float format's, not
    // an accuracy number of this core.
    at.* = .preconditioner;
    if (what.linear != .torn_krylov and overrides.preconditioner == .single) return error.PinNotApplicable;
    const precision_choice: Choice(Precision) = if (what.linear != .torn_krylov)
        .{ .value = .double, .reason = .not_applicable }
    else if (overrides.preconditioner) |pin|
        .{ .value = pin, .class = if (pin == .single) .tolerance else .exact, .reason = .pinned }
    else if (features.scaled_condition) |condition|
        (if (condition * std.math.floatEps(f32) < 1)
            .{ .value = .single, .class = .tolerance, .reason = .condition_guard }
        else
            .{ .value = .double, .reason = .condition_guard })
    else
        .{ .value = .double, .reason = .features_do_not_admit };
    assert(core.precision.allowed(.preconditioner, precision_choice.value));
    set(&located, .preconditioner, precision_choice);
    return located;
}

/// How many time steps are iterated together: the pin where the contract
/// allows its class, else one until the window has passed its kill line on
/// real cores inside this core (`window_proven`), and from then on one a
/// core for a single transient of enough transistors.
fn window(host: *const Host, features: *const Features, integrator: planning.Integrator, contract: Contract, pin: ?u32) Error!Choice(u32) {
    const applies = features.family == .transient and features.lanes == 1 and integrator == .trapezoid_gear2;
    if (pin) |lanes| {
        if (lanes == 0 or lanes > window_max) return error.PinUnavailable;
        if (lanes == 1) return .{ .value = 1, .reason = .pinned };
        if (!applies) return error.PinNotApplicable;
        if (!contract.allows(.tolerance)) return error.PinForbidden;
        return .{ .value = lanes, .class = .tolerance, .reason = .pinned };
    }
    if (!applies) return .{ .value = 1, .reason = .not_applicable };
    var instances: u64 = 0;
    for (features.models) |model| instances += model.instances;
    const cores = if (host.cores) |known| known.value else 1;
    if (cores < window_cores_min or instances < window_instances_min) return .{ .value = 1, .reason = .features_do_not_admit };
    if (!contract.allows(.tolerance)) return .{ .value = 1, .reason = .contract_forbids };
    if (!window_proven) return .{ .value = 1, .reason = .oracle_pending };
    return .{ .value = @min(cores, window_planned_max), .class = .tolerance, .reason = .registered };
}

/// The nanoseconds of every region a row of the machine file prices, for
/// the placement `where`; null for every other region. A lane batch priced
/// by measured lane rows gets none: those rows time the batch whole.
fn estimate(where: planning.Placement, machine: *const Machine, features: *const Features) [probe.region_count]?f64 {
    const host = &machine.host;
    const lanes: f64 = @floatFromInt(features.lanes);
    const passes: f64 = @floatFromInt(features.passes());
    const refactors: f64 = @floatFromInt(features.refactors());
    const host_evaluate = cost.hostEvaluate(host, features, where.threads);
    const host_factor = cost.hostFactor(host, features, where.threads);
    const host_solve = cost.hostSolve(host, features);
    var microseconds: [probe.region_count]?f64 = @splat(null);

    if (where.evaluate == .cpu) {
        if (host_evaluate) |one| microseconds[@backingInt(probe.Region.evaluate)] = passes * lanes * one;
    } else if (features.lanes == 1 or cost.lanePrice(&machine.cards[where.card.?], features.family, features.lanes) == null) {
        const card = &machine.cards[where.card.?];
        if (cost.evaluateBothSides(host, card, features, where.threads, features.lanes)) |sides| {
            const stays = if (features.lanes == 1) (host_evaluate orelse sides.host) - sides.host else 0;
            microseconds[@backingInt(probe.Region.evaluate)] = passes * (sides.card_kernels + @max(0, stays));
            const fixed = card.evaluate_fixed_microseconds.?.value;
            if (card.driver_start_milliseconds) |start| microseconds[@backingInt(probe.Region.launch_sync)] = start.value * 1e3 + passes * fixed;
            if (card.bus_gigabytes_per_second) |bus| {
                microseconds[@backingInt(probe.Region.transfer)] = passes * busMicroseconds(features.transfer_bytes, bus.value);
            }
        }
        if (features.lanes > 1) if (cost.cardFactor(card, features, features.lanes)) |batch| {
            microseconds[@backingInt(probe.Region.factor)] = passes * batch;
        };
    }

    if (where.factor == .cpu) {
        if (host_factor) |one| microseconds[@backingInt(probe.Region.factor)] = refactors * lanes * one;
        if (host_solve) |one| microseconds[@backingInt(probe.Region.solve)] = refactors * lanes * one;
    } else if (features.lanes == 1) {
        // The epoch rents on the host for `factor_buy_after` refactors, then
        // pays the build once and the card call after that. A card call
        // includes both solves.
        if (cost.factorCosts(&machine.cards[where.card.?], features)) |costs| {
            const rented = @min(refactors, @as(f64, @floatFromInt(where.factor_buy_after)));
            const bought = refactors - rented;
            const on_host = costs.host / cost.threadGain(host.factor.scaling, where.threads);
            microseconds[@backingInt(probe.Region.factor)] = rented * on_host + (if (bought > 0) costs.build + bought * costs.card else 0);
        }
    }

    var nanoseconds: [probe.region_count]?f64 = undefined;
    for (&nanoseconds, microseconds) |*slot, priced| slot.* = if (priced) |value| value * 1e3 else null;
    if (std.debug.runtime_safety) for (nanoseconds) |slot| if (slot) |value| {
        assert(std.math.isFinite(value));
        assert(value >= 0);
    };
    return nanoseconds;
}

/// The registered choice of ordering, kept only where its counts beat the
/// incumbent's on the objective that binds: depth when the factor is
/// pinned to a card (a dependent chain's latency binds there, brief 2.5,
/// "The rule for H2"), else the pairs a host refactor streams. A pin is
/// kept whatever its counts; an admitted alternative with no counts loses.
fn orderingByCounts(choice: Choice(planning.Ordering), features: *const Features, factor_pin: ?exec.Backend) Choice(planning.Ordering) {
    if (choice.reason != .registered) return choice;
    assert(choice.value == .nested_dissection);
    const incumbent: Choice(planning.Ordering) = .{ .value = .minimum_degree, .reason = .features_do_not_admit };
    const dissected = features.dissected orelse return incumbent;
    const on_card = if (factor_pin) |pin| pin != .cpu else false;
    const better = if (on_card) dissected.depth < features.critical_path_depth else dissected.pairs < features.factor_pairs;
    if (!better) return .{ .value = .minimum_degree, .reason = .incumbent_counts_lower };
    return choice;
}

/// The lane factor's order in place of `filling`, the choice made for its
/// fill: where the symbolic step laid the thin factor out in lanes and the
/// analysis refactors enough to repay it whatever its rows ask for, a
/// transient or a warm sweep, on the host, replayed. It never reads the
/// lane count: a lane of a batch has the order, and so the bits, of its run
/// alone (DECISIONS SO7). A pin takes any Newton analysis.
fn orderingInLanes(filling: Choice(planning.Ordering), what: planning.Combination, features: *const Features, contract: Contract, overrides: Overrides) Error!Choice(planning.Ordering) {
    const pinned = overrides.ordering == .independent_sets;
    if (!pinned and filling.value != .minimum_degree) return filling;
    if (overrides.ordering != null and !pinned) return filling;
    const steps = features.family == .operating_point or features.family == .transient;
    const repeats = features.family == .transient or what.sweep == .warm;
    const replayed = (overrides.solve_form orelse .replay) == .replay and (overrides.factor orelse .cpu) == .cpu;
    const admitted = features.rows_in_lanes and (repeats or pinned and steps) and replayed and what.linear == .sparse_lu;
    // A session's pin says nothing to its analyses that never step a real factor.
    if (pinned and !steps) return .{ .value = .minimum_degree, .reason = .not_applicable };
    if (pinned and !admitted) return error.PinNotApplicable;
    if (!admitted) return filling;
    if (!contract.allows(.rounding)) return if (pinned) error.PinForbidden else .{ .value = filling.value, .class = filling.class, .reason = .contract_forbids };
    return .{ .value = .independent_sets, .class = .rounding, .reason = if (pinned) .pinned else .rows_alike };
}

/// The problem as the prices of a plan under `ordering` read it: the
/// dissected factor's counts under nested dissection when they are known.
fn pricedUnder(features: *const Features, ordering: planning.Ordering) Features {
    return switch (ordering) {
        .minimum_degree, .independent_sets => features.*,
        .nested_dissection => if (features.dissected) |factor| features.withFactor(factor) else features.*,
    };
}

/// Writes one choice into the half of the plan it belongs to: its value,
/// its class and its reason. A field of the other half does not compile.
fn set(decided: anytype, comptime field: Field, choice: anytype) void {
    const index = comptime positionIn(@TypeOf(decided.values), field);
    @field(decided.values, @tagName(field)) = choice.value;
    decided.classes[index] = choice.class;
    decided.reasons[index] = choice.reason;
}

/// How many choices of a plan name a field of `Values`.
fn fieldsOf(comptime Values: type) usize {
    var count: usize = 0;
    for (std.enums.values(Field)) |field| count += @intFromBool(@hasField(Values, @tagName(field)));
    return count;
}

/// The position of `field` among the choices that name a field of `Values`.
fn positionIn(comptime Values: type, comptime field: Field) usize {
    if (!@hasField(Values, @tagName(field))) @compileError(@tagName(field) ++ " is no choice of " ++ @typeName(Values));
    var position: usize = 0;
    for (std.enums.values(Field)) |other| {
        if (other == field) return position;
        position += @intFromBool(@hasField(Values, @tagName(other)));
    }
    unreachable;
}

/// A field with one registered name: the pin, or the incumbent.
fn pinnedOr(comptime T: type, pin: ?T, incumbent: T) Choice(T) {
    if (pin) |value| return .{ .value = value, .reason = .pinned };
    return .{ .value = incumbent, .reason = .incumbent };
}

/// A field that does not apply to this query: `.none`, and any other pin is an error.
fn unused(comptime T: type, pin: ?T) Error!Choice(T) {
    if (pin) |value| if (value != .none) return error.PinNotApplicable;
    return .{ .value = .none, .reason = .not_applicable };
}

/// A field with a registered alternative: the pin when the contract allows
/// its class, else the alternative when the planner may choose it, else the
/// incumbent with the reason the alternative lost.
fn registeredOr(comptime T: type, pin: ?T, incumbent: T, alternative: T, item: Item, features: *const Features, contract: Contract) Error!Choice(T) {
    const class = item.class();
    if (pin) |value| {
        if (value != alternative) return .{ .value = value, .reason = .pinned };
        if (!contract.allows(class)) return error.PinForbidden;
        return .{ .value = value, .class = class, .reason = .pinned };
    }
    if (!item.admits(features)) return .{ .value = incumbent, .reason = .features_do_not_admit };
    if (!contract.allows(class)) return .{ .value = incumbent, .reason = .contract_forbids };
    if (!contract.proven.contains(item)) return .{ .value = incumbent, .reason = .oracle_pending };
    assert(contract.chooses(item, features));
    return .{ .value = alternative, .class = class, .reason = .registered };
}

/// The card a pinned backend names: null for the CPU, else the first card
/// of that backend. A card that has not passed the oracle is tolerance
/// class at best, and the contract must allow that.
fn pinnedCard(machine: *const Machine, contract: Contract, backend: exec.Backend) Error!?u8 {
    if (backend == .cpu) return null;
    const index: u8 = for (machine.cards, 0..) |card, at| {
        if (card.backend == backend) break @intCast(at);
    } else return error.PinUnavailable;
    if (!contract.allows(backendClass(machine, index))) return error.PinForbidden;
    return index;
}

/// The class of running on `card`: exact once its kernels matched the host
/// bit for bit, tolerance until then. The host is the reference.
fn backendClass(machine: *const Machine, card: ?u8) Class {
    const index = card orelse return .exact;
    return if (machine.cards[index].oracle_passed) .exact else .tolerance;
}

/// The gates every card path passes before any price: the oracle and memory.
fn refusedOutright(card: *const Card, features: *const Features) ?Reason {
    if (!card.oracle_passed) return .oracle_not_passed;
    const memory = card.memory_bytes orelse return .rows_absent;
    const needed = std.math.mul(u64, features.device_bytes_per_lane, features.lanes) catch return .exceeds_device_memory;
    if (needed > memory.value) return .exceeds_device_memory;
    return null;
}

/// Device evaluation of one circuit on `card`. `moves_factor` says the
/// factor can follow, which leaves less work on the host.
fn evaluateVerdict(host: *const Host, card: *const Card, features: *const Features, threads: u32, moves_factor: bool) Verdict {
    assert(features.lanes == 1);
    if (!card.oracle_passed) return .{ .wins = false, .reason = .oracle_not_passed };
    if (card.evaluate_instances_min) |least| {
        var widest: u32 = 0;
        for (features.models) |model| widest = @max(widest, model.instances);
        if (@as(f64, @floatFromInt(widest)) < least.value) return .{ .wins = false, .reason = .no_batch_dimension };
    }
    if (refusedOutright(card, features)) |reason| return .{ .wins = false, .reason = reason };

    const sides = cost.evaluateBothSides(host, card, features, threads, 1) orelse return .{ .wins = false, .reason = .rows_absent };
    const start = card.driver_start_milliseconds orelse return .{ .wins = false, .reason = .rows_absent };
    const bus = card.bus_gigabytes_per_second;
    if (features.transfer_bytes > 0 and bus == null) return .{ .wins = false, .reason = .rows_absent };

    // The host-ceiling gate: with the movable work free, the query speeds
    // up by total over what stays. Below the margin no card can win.
    if (cost.hostEvaluate(host, features, threads)) |all_models| if (cost.hostFactor(host, features, threads)) |factor| if (cost.hostSolve(host, features)) |solve| {
        const total = all_models + factor + solve;
        const stays = (all_models - sides.host) + (if (moves_factor) 0 else factor + solve);
        if (total < cost.margin * stays) return .{ .wins = false, .reason = .host_ceiling };
    };

    const transfer = if (bus) |rate| busMicroseconds(features.transfer_bytes, rate.value) else 0;
    const on_card = card.evaluate_fixed_microseconds.?.value + sides.card_kernels + transfer;
    const passes: f64 = @floatFromInt(features.passes());
    const saving = passes * (sides.host - cost.margin * on_card) - start.value * 1e3;
    return .{ .wins = saving > 0, .reason = if (saving > 0) .card_cheaper else .host_cheaper, .saving = saving };
}

/// A lane batch on `card`, whole. Measured lane rows of the family decide
/// when the card has them; otherwise the composed price does: evaluation
/// from the model rows, the batched refactor from the larger of its
/// single-call time and the bytes its lanes move, against the host at its
/// best, every core busy with one lane.
fn laneVerdict(host: *const Host, card: *const Card, features: *const Features) Verdict {
    assert(features.lanes > 1);
    if (refusedOutright(card, features)) |reason| return .{ .wins = false, .reason = reason };

    const has_rows = for (card.lanes) |row| {
        if (row.family == features.family) break true;
    } else false;
    if (has_rows) {
        const price = cost.lanePrice(card, features.family, features.lanes) orelse return .{ .wins = false, .reason = .rows_absent };
        if (price.host_part_seconds) |stays| if (price.host_seconds < cost.margin * stays) return .{ .wins = false, .reason = .host_ceiling };
        const saving = (price.host_seconds - cost.margin * price.card_seconds) * 1e6;
        return .{ .wins = saving > 0, .reason = if (saving > 0) .card_cheaper else .host_cheaper, .saving = saving };
    }

    const absent: Verdict = .{ .wins = false, .reason = .rows_absent };
    const sides = cost.evaluateBothSides(host, card, features, 1, features.lanes) orelse return absent;
    if (sides.priced != features.models.len) return absent;
    const batch_factor = cost.cardFactor(card, features, features.lanes) orelse return absent;
    const host_factor = cost.hostFactor(host, features, 1) orelse return absent;
    const host_solve = cost.hostSolve(host, features) orelse return absent;
    const cores = host.cores orelse return absent;
    const start = card.driver_start_milliseconds orelse return absent;

    const lanes: f64 = @floatFromInt(features.lanes);
    const on_host = lanes * (sides.host + host_factor + host_solve) / @as(f64, @floatFromInt(cores.value));
    const on_card = card.evaluate_fixed_microseconds.?.value + sides.card_kernels + batch_factor;
    const passes: f64 = @floatFromInt(features.passes());
    const saving = passes * (on_host - cost.margin * on_card) - start.value * 1e3;
    return .{ .wins = saving > 0, .reason = if (saving > 0) .card_cheaper else .host_cheaper, .saving = saving };
}

/// The sparse factor of one circuit on `card`, by rent or buy: it wins when
/// a card call is cheaper than a host refactor, and then moves only after
/// `buyAfter` refactors of one pivot epoch.
fn factorVerdict(host: *const Host, card: *const Card, features: *const Features, threads: u32, driver_up: bool) Verdict {
    assert(features.lanes == 1);
    if (refusedOutright(card, features)) |reason| return .{ .wins = false, .reason = reason };
    const costs = cost.factorCosts(card, features) orelse return .{ .wins = false, .reason = .rows_absent };
    if (!driver_up and card.driver_start_milliseconds == null) return .{ .wins = false, .reason = .rows_absent };
    const on_host = costs.host / cost.threadGain(host.factor.scaling, threads);
    if (on_host <= costs.card) return .{ .wins = false, .reason = .host_cheaper };
    return .{ .wins = true, .reason = .rent_or_buy, .saving = on_host - costs.card };
}

/// Refactors of one pivot epoch that stay on the host before it moves: the
/// first count at which the rent paid, `count x (host - card)`, reaches the
/// margin times the price of moving (the table build, and the driver start
/// while the driver is down). At most 1 + margin times the best choice in
/// hindsight, with no guess of how long the pivot sequence lives.
/// Asserts that `factorVerdict` let the factor win.
fn buyAfter(host: *const Host, card: *const Card, features: *const Features, threads: u32, driver_up: bool) u32 {
    const costs = cost.factorCosts(card, features).?;
    const rent = costs.host / cost.threadGain(host.factor.scaling, threads) - costs.card;
    assert(rent > 0);
    const start = if (driver_up) 0 else card.driver_start_milliseconds.?.value * 1e3;
    const count = @ceil(cost.margin * (costs.build + start) / rent);
    assert(count >= 0);
    return if (count >= std.math.maxInt(u32)) std.math.maxInt(u32) else @max(1, @as(u32, @intFromFloat(count)));
}

/// The solve form when no pin names one. On the host, the measured row of
/// the factor's thickness with the largest gain whose count the right-hand
/// sides sharing one lane's factor reach, else replay; on a card, a level
/// schedule over inverted supernode blocks once enough right-hand sides
/// share the factor. A rounding-class form needs the contract's leave.
fn solveForm(host: *const Host, card: ?*const Card, features: *const Features, contract: Contract) Choice(planning.SolveForm) {
    const on_card = card orelse {
        const rows = host.factor.solve_forms;
        if (rows.len == 0) return .{ .value = .replay, .reason = .incumbent };
        var best: ?SolveFormRow = null;
        for (rows) |row| {
            if (row.thick != features.thick() or features.sharedRightHandSides() < row.right_hand_sides_min) continue;
            if (best == null or row.gain > best.?.gain) best = row;
        }
        const chosen = best orelse return .{ .value = .replay, .reason = .measured_row };
        if (!contract.allows(.rounding)) return .{ .value = .replay, .reason = .contract_forbids };
        return .{ .value = chosen.form, .class = .rounding, .reason = .measured_row };
    };
    const least = on_card.inverted_blocks_right_hand_sides_min orelse return .{ .value = .replay, .reason = .rows_absent };
    if (features.rightHandSides() < least.value) return .{ .value = .replay, .reason = .features_do_not_admit };
    if (!contract.allows(.rounding)) return .{ .value = .replay, .reason = .contract_forbids };
    return .{ .value = .inverted_blocks, .class = .rounding, .reason = .right_hand_sides };
}

/// Microseconds to move `bytes` over a pinned bus of `gigabytes_per_second`.
fn busMicroseconds(bytes: u64, gigabytes_per_second: f64) f64 {
    assert(gigabytes_per_second > 0);
    return @as(f64, @floatFromInt(bytes)) / (gigabytes_per_second * 1e3);
}

// ---- tests ----

test "place with nothing known keeps the incumbent on one host thread" {
    // Oracle: the rule that an absent row is never guessed. A machine with no rows and no
    // card must give the reference combination on the host, one thread, nothing priced.
    const bare: Machine = .{ .host = .{ .name = "bare" } };
    const features: Features = .{
        .family = .transient,
        .unknowns = 100,
        .devices = 40,
        .jacobian_nonzeros = 500,
        .factor_nonzeros = 900,
        .newton_iterations = 3,
        .time_steps = 50,
        .factor_pairs = 2_000,
        .critical_path_depth = 12,
        .widest_front = 6,
        .models = &.{.{ .kernel = "diode", .instances = 40 }},
    };
    const plan = try place(&bare, &features, .{}, .{});
    try std.testing.expectEqual(planning.Combination{
        .technique = .charge_flux_mna,
        .nonlinear = .newton_limiting,
        .linear = .sparse_lu,
        .integrator = .trapezoid_gear2,
        .steady = .none,
        .initialiser = .none,
        .bypass = .none,
        .estimator = .none,
        .sweep = .none,
    }, plan.what);
    try std.testing.expectEqual(planning.Placement{
        .ordering = .minimum_degree,
        .evaluate = .cpu,
        .factor = .cpu,
        .solve_form = .replay,
        .preconditioner = .double,
        .lane_width = exec.width_suggested,
        .threads = 1,
        .window = 1,
        .card = null,
        .factor_buy_after = 0,
    }, plan.where);
    try std.testing.expectEqual(Reason.no_card, plan.reasonOf(.evaluate));
    try std.testing.expectEqual(Reason.unmeasured_default, plan.reasonOf(.threads));
    for (plan.classes) |class| try std.testing.expectEqual(Class.exact, class);
    for (plan.estimate_nanoseconds) |priced| try std.testing.expectEqual(@as(?f64, null), priced);
    try std.testing.expectEqual(@as(?Refusal, null), refusal(&bare, &features, .{}, .{}));
}
