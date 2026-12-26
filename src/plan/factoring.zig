//! The choices that shape the factor's matrix: which unknowns are in it and
//! in what order they are eliminated. The features' counts
//! and the pins in; one choice each out, with its class and its reason.
//! What the symbolic step already did for the whole session (`run`'s
//! admission) is a feature here: the plan says it and refuses a pin it
//! does not meet. Pure, as `place.zig`, which calls it.
//! Cites: build brief 2.5 item 1; docs/DECISIONS.md OR3, SO6, SO7 and AS1.
//!
//! Contents:
//! - `pub fn Choice(comptime T: type) type`: one choice as it is decided.
//! - `pub fn unknownsOf(features: *const Features, overrides: Overrides) Error!Choice(planning.Unknowns)`
//! - `pub fn orderingOf(what: planning.Combination, features: *const Features, overrides: Overrides) Error!Choice(planning.Ordering)`
//! - `pub fn pricedUnder(features: *const Features, ordering: planning.Ordering) Features`

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const planning = @import("plan.zig");
const registered = @import("registered.zig");
const Features = @import("features.zig").Features;
const Error = @import("place.zig").Error;
const Class = registered.Class;
const Reason = planning.Reason;
const Overrides = planning.Overrides;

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
    if (overrides.unknowns == .reduced) return error.PinNotApplicable;
    if (overrides.unknowns == .whole) return .{ .value = .whole, .reason = .pinned };
    return .{ .value = .whole, .reason = switch (features.fixed_nodes) {
        .taken_out => unreachable,
        .none => .no_source_fixes_a_node,
        .read_whole => .matrix_read_whole,
        .mesh_may_tear => .mesh_may_tear,
        .other_solver => .not_applicable,
    } };
}

/// The order of the factor: minimum degree's, or the lane factor's where the
/// symbolic step laid the thin factor out in lanes and the
/// analysis refactors enough to repay it whatever its rows ask for, a
/// transient or a warm sweep, on the host, replayed. It never reads the
/// lane count: a lane of a batch has the order, and so the bits, of its run
/// alone (DECISIONS SO7). A pin takes any Newton analysis.
pub fn orderingOf(what: planning.Combination, features: *const Features, overrides: Overrides) Error!Choice(planning.Ordering) {
    if (overrides.ordering == .minimum_degree) return .{ .value = .minimum_degree, .reason = .pinned };
    const pinned = overrides.ordering != null;
    const steps = features.family == .operating_point or features.family == .transient;
    const repeats = features.family == .transient or what.sweep == .warm;
    const replayed = (overrides.solve_form orelse .replay) == .replay;
    if (features.rows_in_lanes and (repeats or pinned and steps) and replayed and (what.linear == .sparse_lu or what.linear == .held_factor))
        return .{ .value = .independent_sets, .class = .rounding, .reason = if (pinned) .pinned else .rows_alike };
    // A session's pin says nothing to its analyses that never step a real factor.
    if (pinned and steps) return error.PinNotApplicable;
    return .{ .value = .minimum_degree, .reason = if (pinned) .not_applicable else .features_do_not_admit };
}

/// The problem as the prices of a plan under `ordering` read it: the lane
/// plan's counts under independent sets, else minimum degree's.
pub fn pricedUnder(features: *const Features, ordering: planning.Ordering) Features {
    var priced = features.*;
    priced.factor_in_lanes = ordering == .independent_sets and features.lane_operations > 0;
    return priced;
}
