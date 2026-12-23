//! The choices that shape the factor's matrix: which unknowns are in it and
//! in what order they are eliminated. The features' counts, the contract
//! and the pins in; one choice each out, with its class and its reason.
//! What the symbolic step already did for the whole session (`run`'s
//! admission) is a feature here: the plan says it and refuses a pin it
//! does not meet. Pure, as `place.zig`, which calls it.
//! Cites: build brief 2.5 item 1; docs/DECISIONS.md OR3, SO6, SO7, SO9 and AS1.
//!
//! Contents:
//! - `pub fn Choice(comptime T: type) type`: one choice as it is decided.
//! - `pub fn unknownsOf(features: *const Features, overrides: Overrides) Error!Choice(planning.Unknowns)`
//! - `pub fn orderingByCounts(choice: Choice(planning.Ordering), features: *const Features, factor_pin: ?exec.Backend) Choice(planning.Ordering)`
//! - `pub fn orderingInLanes(filling: Choice(planning.Ordering), what: planning.Combination, features: *const Features, contract: Contract, overrides: Overrides) Error!Choice(planning.Ordering)`
//! - `pub fn thinFactorOf(ordering: planning.Ordering, linear: planning.Linear, window: u32, features: *const Features, pin: ?planning.ThinFactor) Error!Choice(planning.ThinFactor)`
//! - `pub fn sharingPays(operations: u64, longest: u64) bool`
//! - `pub fn pricedUnder(features: *const Features, ordering: planning.Ordering) Features`

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const planning = @import("plan.zig");
const registered = @import("registered.zig");
const Features = @import("features.zig").Features;
const Error = @import("place.zig").Error;
const Class = registered.Class;
const Contract = registered.Contract;
const Reason = planning.Reason;
const Overrides = planning.Overrides;

/// What sharing the thin factor out costs an iteration beside the longest
/// way, in the unit of `lanes.Counts.operations`: two runs of the pool and
/// the waits at the rows above the parts.
const crew_operations = 4_000;

/// One choice as it is decided: its value, its class and the reason.
pub fn Choice(comptime T: type) type {
    return struct { value: T, class: Class = .exact, reason: Reason };
}

/// Whether the nodes that ideal sources fix are unknowns of the factored
/// matrix: what the symbolic step built, one matrix for every analysis of
/// a session. Rounding class, since the factor then
/// eliminates in another order. A pin the step could not meet is refused.
pub fn unknownsOf(features: *const Features, overrides: Overrides) Error!Choice(planning.Unknowns) {
    if (features.fixed_nodes == .taken_out) return .{ .value = .reduced, .class = .rounding, .reason = if (overrides.unknowns == null) .sources_fix_nodes else .pinned };
    if (overrides.unknowns == .reduced) return if (features.fixed_nodes == .contract_forbids) error.PinForbidden else error.PinNotApplicable;
    if (overrides.unknowns == .whole) return .{ .value = .whole, .reason = .pinned };
    return .{ .value = .whole, .reason = switch (features.fixed_nodes) {
        .taken_out => unreachable,
        .none => .no_source_fixes_a_node,
        .read_whole => .matrix_read_whole,
        .mesh_may_tear => .mesh_may_tear,
        .contract_forbids => .contract_forbids,
        .other_solver => .not_applicable,
    } };
}

/// The registered choice of ordering, kept only where its counts beat the
/// incumbent's on the objective that binds: depth when the factor is
/// pinned to a card (a dependent chain's latency binds there, brief 2.5,
/// "The rule for H2"), else the pairs a host refactor streams. A pin is
/// kept whatever its counts; an admitted alternative with no counts loses.
pub fn orderingByCounts(choice: Choice(planning.Ordering), features: *const Features, factor_pin: ?exec.Backend) Choice(planning.Ordering) {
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
pub fn orderingInLanes(filling: Choice(planning.Ordering), what: planning.Combination, features: *const Features, contract: Contract, overrides: Overrides) Error!Choice(planning.Ordering) {
    const pinned = overrides.ordering == .independent_sets;
    if (!pinned and filling.value != .minimum_degree) return filling;
    if (overrides.ordering != null and !pinned) return filling;
    const steps = features.family == .operating_point or features.family == .transient;
    const repeats = features.family == .transient or what.sweep == .warm;
    const replayed = (overrides.solve_form orelse .replay) == .replay and (overrides.factor orelse .cpu) == .cpu;
    const admitted = features.rows_in_lanes and (repeats or pinned and steps) and replayed and (what.linear == .sparse_lu or what.linear == .held_factor);
    // A session's pin says nothing to its analyses that never step a real factor.
    if (pinned and !steps) return .{ .value = .minimum_degree, .reason = .not_applicable };
    if (pinned and !admitted) return error.PinNotApplicable;
    if (!admitted) return filling;
    if (!contract.allows(.rounding)) return if (pinned) error.PinForbidden else .{ .value = filling.value, .class = filling.class, .reason = .contract_forbids };
    return .{ .value = .independent_sets, .class = .rounding, .reason = if (pinned) .pinned else .rows_alike };
}

/// Whether the workers of the run share the thin factor: one lane alone,
/// one step at a time, whose longest way through the rows shared out,
/// meetings included, is under all of them on one. It changes no bit, so it
/// may follow the workers at hand. A pin of `shared` holds wherever there
/// is a thin factor of a transient's one lane; on one worker it is one worker's.
pub fn thinFactorOf(ordering: planning.Ordering, linear: planning.Linear, window: u32, features: *const Features, pin: ?planning.ThinFactor) Error!Choice(planning.ThinFactor) {
    const applies = ordering == .independent_sets and linear == .sparse_lu and window == 1 and features.lanes == 1 and features.family == .transient;
    if (pin) |wanted| return if (wanted == .shared and !applies) error.PinNotApplicable else .{ .value = wanted, .reason = .pinned };
    if (!applies or features.lane_longest == 0) return .{ .value = .alone, .reason = .not_applicable };
    if (!sharingPays(features.lane_operations, features.lane_longest)) return .{ .value = .alone, .reason = .features_do_not_admit };
    return .{ .value = .shared, .reason = .shares_shorter };
}

/// Whether a thin factor of `operations` is the sooner made by workers the
/// longest of whose ways takes `longest` of them.
pub fn sharingPays(operations: u64, longest: u64) bool {
    return longest + crew_operations < operations;
}

/// The problem as the prices of a plan under `ordering` read it: the
/// dissected factor's counts under nested dissection when they are known,
/// the lane plan's under independent sets.
pub fn pricedUnder(features: *const Features, ordering: planning.Ordering) Features {
    return switch (ordering) {
        .minimum_degree => features.*,
        .independent_sets => in_lanes: {
            var priced = features.*;
            priced.factor_in_lanes = features.lane_operations > 0;
            break :in_lanes priced;
        },
        .nested_dissection => if (features.dissected) |factor| features.withFactor(factor) else features.*,
    };
}
