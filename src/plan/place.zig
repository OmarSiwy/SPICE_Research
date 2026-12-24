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
//! Nothing prices work on a card: only a pin places it there.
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
//! - `pub fn windowWidth(cores: u32) u32`: the time steps a window would iterate together.
//! - `pub fn modelWidths(plan: *const Plan, machine: *const Machine, models: []const ModelCount, widths: []exec.Width) void`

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
const estimating = @import("estimate.zig");
const factoring = @import("factoring.zig");
const Choice = factoring.Choice;
const Machine = machine_file.Machine;
const Host = machine_file.Host;
const SolveFormRow = machine_file.SolveFormRow;
const Features = describing.Features;
const ModelCount = describing.ModelCount;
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

/// Writes into `widths` the SIMD width each of `models` runs at under
/// `plan`: its own, from its row, or the build's default; the pinned one
/// for all where the caller pinned it. A width changes no result.
/// Asserts one width per model.
pub fn modelWidths(plan: *const Plan, machine: *const Machine, models: []const ModelCount, widths: []exec.Width) void {
    assert(widths.len == models.len);
    for (models, widths) |*model, *width| {
        width.* = if (plan.reasonOf(.model_width) == .pinned) plan.where.model_width else cost.modelWidth(&machine.host, model) orelse exec.width_suggested;
    }
}

/// The steps a window would iterate together on `cores` cores where the
/// planner's rule admits one: the width it plans once `window_proven`, and
/// what an option waiting for that proof (`Reason.oracle_pending`) is shown at.
pub fn windowWidth(cores: u32) u32 {
    return @max(1, @min(cores, window_planned_max));
}

// ---- private ----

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
    for ([_]f64{ features.linear_parasitic_share, features.duplicate_state_fraction }) |share| {
        assert(share >= 0);
        assert(share <= 1);
    }
    const what = try combine(at, features, contract, overrides);
    const where = try locate(at, what.values, machine, features, contract, overrides);
    const priced = factoring.pricedUnder(features, where.values.ordering);
    plan.what = what.values;
    plan.where = where.values;
    inline for (comptime std.enums.values(Field)) |field| {
        const from = if (comptime @hasField(planning.Combination, @tagName(field))) &what else &where;
        const index = comptime positionIn(@TypeOf(from.values), field);
        plan.classes[@backingInt(field)] = from.classes[index];
        plan.reasons[@backingInt(field)] = from.reasons[index];
    }
    plan.estimate_nanoseconds = estimating.nanoseconds(plan.what.linear, plan.where, machine, &priced);
    plan.evaluate_basis = cost.evaluateBasis(&machine.host, &priced);

    const on_a_card = plan.where.evaluate != .cpu or plan.where.factor != .cpu;
    if (on_a_card) assert(plan.where.card != null);
    if (!on_a_card) assert(plan.where.card == null);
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
    // The held factor is a transient's, on the host, on a matrix the trial found one for.
    const holds = overrides.linear == .held_factor or overrides.linear == null and contract.chooses(.held_factor, features) and (overrides.factor orelse .cpu) == .cpu;
    if (overrides.linear == .held_factor) {
        if (!contract.allows(Item.held_factor.class())) return error.PinForbidden;
        if (family != .transient or features.held_entries == null) return error.PinNotApplicable;
    }
    set(&combined, .linear, if (overrides.linear == .dense_lu)
        Choice(planning.Linear){ .value = .dense_lu, .class = .rounding, .reason = .pinned }
    else if (holds)
        try registeredOr(planning.Linear, overrides.linear, .sparse_lu, .held_factor, .held_factor, features, contract)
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
        pinnedOr(planning.Integrator, overrides.integrator, .trapezoid_gear2));

    at.* = .initialiser;
    set(&combined, .initialiser, if (family != .operating_point or !features.chooses_start)
        try unused(planning.Initialiser, overrides.initialiser)
    else if (overrides.initialiser == .none)
        return error.PinNotApplicable
    else
        try registeredOr(planning.Initialiser, overrides.initialiser, .continuation, .wave_order, .wave_order_start, features, contract));

    at.* = .bypass;
    set(&combined, .bypass, try bypassOf(features, contract, overrides));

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

    // The factor's matrix first: every price after it reads its counts.
    at.* = .unknowns;
    set(&located, .unknowns, try factoring.unknownsOf(problem, overrides));
    at.* = .ordering;
    const registered_ordering = try registeredOr(planning.Ordering, overrides.ordering, .minimum_degree, .nested_dissection, .nested_dissection, problem, contract);
    const filling = factoring.orderingByCounts(registered_ordering, problem, overrides.factor);
    set(&located, .ordering, try factoring.orderingInLanes(filling, what, problem, contract, overrides));
    const priced = factoring.pricedUnder(problem, located.values.ordering);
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

    at.* = .window;
    set(&located, .window, try window(host, features, contract, overrides.window));

    at.* = .lane_width;
    const width_choice: Choice(exec.Width) = if (overrides.lane_width) |pin|
        .{ .value = pin, .reason = .pinned }
    else if (host.factor.width) |known|
        .{ .value = known.value, .reason = .measured_row }
    else
        .{ .value = exec.width_suggested, .reason = .unmeasured_default };
    set(&located, .lane_width, width_choice);

    // The models' cells are columns of their own: no plane is laid out by either width.
    at.* = .model_width;
    const model_choice: Choice(exec.Width) = if (overrides.model_width orelse overrides.lane_width) |pin|
        .{ .value = pin, .reason = .pinned }
    else if (cost.bindingModel(host, features)) |binding|
        .{ .value = cost.modelWidth(host, binding) orelse exec.width_suggested, .reason = if (cost.modelWidth(host, binding) != null) .measured_row else .model_has_no_row }
    else
        .{ .value = width_choice.value, .reason = .not_applicable };
    set(&located, .model_width, model_choice);

    const unpriced: Choice(exec.Backend) = .{ .value = .cpu, .reason = if (machine.cards.len == 0) .no_card else .rows_absent };
    at.* = .evaluate;
    if (overrides.evaluate) |pin| {
        located.values.card = try pinnedCard(machine, contract, pin);
        set(&located, .evaluate, Choice(exec.Backend){ .value = pin, .class = backendClass(machine, located.values.card), .reason = .pinned });
    } else {
        set(&located, .evaluate, unpriced);
    }
    const evaluate_card = located.values.card;

    at.* = .factor;
    if (what.linear == .held_factor) {
        if ((overrides.factor orelse .cpu) != .cpu) return error.PinNotApplicable;
        set(&located, .factor, Choice(exec.Backend){ .value = .cpu, .reason = if (overrides.factor == null) .not_applicable else .pinned });
    } else if (features.lanes > 1) {
        if (overrides.factor) |pin| if (pin != located.values.evaluate) return error.PinNotApplicable;
        set(&located, .factor, Choice(exec.Backend){ .value = located.values.evaluate, .class = located.classes[comptime positionIn(planning.Placement, .evaluate)], .reason = .whole_batch });
    } else if (overrides.factor) |pin| {
        const card = try pinnedCard(machine, contract, pin);
        if (card != null and evaluate_card != null and card != evaluate_card) return error.PinUnavailable;
        if (card != null) located.values.card = card;
        set(&located, .factor, Choice(exec.Backend){ .value = pin, .class = backendClass(machine, card), .reason = .pinned });
    } else {
        set(&located, .factor, unpriced);
    }

    at.* = .solve_form;
    const form_choice: Choice(planning.SolveForm) = if (overrides.solve_form) |pin| blk: {
        const class: Class = if (pin == .replay) .exact else .rounding;
        if (!contract.allows(class)) return error.PinForbidden;
        if (pin != .replay and what.linear == .held_factor) return error.PinNotApplicable;
        break :blk .{ .value = pin, .class = class, .reason = .pinned };
    } else if (located.values.factor != .cpu) .{ .value = .replay, .reason = .rows_absent } else solveForm(host, features, contract);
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

/// Which transistors an iteration evaluates: the pin where it applies and the
/// contract allows its class; else replay on a budget, else bit-equal
/// bypass, each where it is admitted and proven. A window of steps runs
/// without replay: beside one a pin of it is
/// refused and the planner does not choose it. Where it steps back so, and nothing takes its place, the reason says it.
fn bypassOf(features: *const Features, contract: Contract, overrides: Overrides) Error!Choice(planning.Bypass) {
    const pin = overrides.bypass;
    const applies = features.family == .transient and (overrides.window orelse 1) == 1;
    if (pin == .budget and !applies) return error.PinNotApplicable;
    const replay = try registeredOr(planning.Bypass, pin, .none, .budget, .replay_budget, features, contract);
    if (pin == .budget or (pin == null and applies and replay.value == .budget)) return replay;
    var chosen = try registeredOr(planning.Bypass, pin, .none, .bit_equal, .bit_equal_bypass, features, contract);
    var unbarred = features.*;
    unbarred.replay_bar = .none;
    if (pin == null and chosen.value == .none and contract.chooses(.replay_budget, &unbarred)) {
        chosen.reason = if (features.replay_bar == .ngspice_point) .ngspice_point_asked else .replay_not_judged;
    }
    return chosen;
}

/// How many time steps are iterated together: the pin where the contract
/// allows its class, else one until the window has passed its kill line on
/// real cores inside this core (`window_proven`), and from then on one a
/// core for a single transient of enough transistors.
fn window(host: *const Host, features: *const Features, contract: Contract, pin: ?u32) Error!Choice(u32) {
    const applies = features.family == .transient and features.lanes == 1;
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
    return .{ .value = windowWidth(cores), .class = .tolerance, .reason = .registered };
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

/// The solve form when no pin names one. On the host, the measured row of
/// the factor's thickness with the largest gain whose count the right-hand
/// sides sharing one lane's factor reach, else replay. A rounding-class
/// form needs the contract's leave.
fn solveForm(host: *const Host, features: *const Features, contract: Contract) Choice(planning.SolveForm) {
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
        .model_width = exec.width_suggested,
        .threads = 1,
        .window = 1,
        .card = null,
    }, plan.where);
    try std.testing.expectEqual(Reason.no_card, plan.reasonOf(.evaluate));
    try std.testing.expectEqual(Reason.unmeasured_default, plan.reasonOf(.threads));
    for (plan.classes) |class| try std.testing.expectEqual(Class.exact, class);
    // Nothing but the diodes has a price, and the plan says that it is a default.
    for (std.enums.values(probe.Region), plan.estimate_nanoseconds) |region, priced| try std.testing.expectEqual(region == .evaluate, priced != null);
    try std.testing.expectEqual(planning.Basis.class_default, plan.evaluate_basis);
    try std.testing.expectEqual(Reason.model_has_no_row, plan.reasonOf(.model_width));
    try std.testing.expectEqual(@as(?Refusal, null), refusal(&bare, &features, .{}, .{}));
}
