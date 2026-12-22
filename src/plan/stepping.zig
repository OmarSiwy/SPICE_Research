//! How a transient steps: its features, its integrator, the host's cores,
//! the accuracy contract and the caller's pins in; how many steps are
//! iterated together, and which point of a converged step is published,
//! out. One is not chosen without the other: a window over 1 publishes the
//! updated point alone.
//! Cites: docs/DECISIONS.md TW7, TW9 and TW10; round 5 `window`, sections 2 and 4.
//!
//! Contents:
//! - `pub fn window(host: *const Host, features: *const Features, integrator: planning.Integrator, contract: Contract, overrides: planning.Overrides) Error!Choice(u32)`
//! - `pub fn publishedPoint(features: *const Features, integrator: planning.Integrator, lanes: u32, contract: Contract, pin: ?planning.PublishedPoint) Error!Choice(planning.PublishedPoint)`

const std = @import("std");
const assert = std.debug.assert;
const planning = @import("plan.zig");
const Features = @import("features.zig").Features;
const Host = @import("machine.zig").Host;
const Contract = @import("registered.zig").Contract;
const Error = @import("place.zig").Error;
const Choice = planning.Choice;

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

/// How many time steps are iterated together: the pin where the contract
/// allows its class, else one until the window has passed its kill line on
/// real cores inside this core (`window_proven`), and from then on one a
/// core for a single transient of enough transistors.
pub fn window(host: *const Host, features: *const Features, integrator: planning.Integrator, contract: Contract, overrides: planning.Overrides) Error!Choice(u32) {
    const applies = features.family == .transient and features.lanes == 1 and integrator == .trapezoid_gear2;
    if (overrides.window) |lanes| {
        if (lanes == 0 or lanes > window_max) return error.PinUnavailable;
        if (lanes == 1) return .{ .value = 1, .reason = .pinned };
        if (!applies) return error.PinNotApplicable;
        if (!contract.allows(.tolerance)) return error.PinForbidden;
        return .{ .value = lanes, .class = .tolerance, .reason = .pinned };
    }
    if (!applies) return .{ .value = 1, .reason = .not_applicable };
    if (overrides.published == .ngspice) return .{ .value = 1, .reason = .window_updates };
    var instances: u64 = 0;
    for (features.models) |model| instances += model.instances;
    const cores = if (host.cores) |known| known.value else 1;
    if (cores < window_cores_min or instances < window_instances_min) return .{ .value = 1, .reason = .features_do_not_admit };
    if (!contract.allows(.tolerance)) return .{ .value = 1, .reason = .contract_forbids };
    if (!window_proven) return .{ .value = 1, .reason = .oracle_pending };
    return .{ .value = @min(cores, window_planned_max), .class = .tolerance, .reason = .registered };
}

/// Which point a transient publishes: the updated one wherever `lanes`
/// steps are iterated together, where a pin on ngspice's is refused, since
/// the window's error is over the accuracy limit without it (DECISIONS
/// TW10); else ngspice's, unless the other is pinned. The step machine has
/// stages of its own and publishes their point alone.
pub fn publishedPoint(features: *const Features, integrator: planning.Integrator, lanes: u32, contract: Contract, pin: ?planning.PublishedPoint) Error!Choice(planning.PublishedPoint) {
    const applies = features.family == .transient and integrator == .trapezoid_gear2;
    if (lanes > 1) {
        assert(applies);
        if (pin == .ngspice) return error.PinNotApplicable;
        return .{ .value = .updated, .class = .tolerance, .reason = if (pin == null) .window_updates else .pinned };
    }
    const point = pin orelse return .{ .value = .ngspice, .reason = if (applies) .incumbent else .not_applicable };
    if (point == .ngspice) return .{ .value = .ngspice, .reason = .pinned };
    if (!applies) return error.PinNotApplicable;
    if (!contract.allows(.tolerance)) return error.PinForbidden;
    return .{ .value = .updated, .class = .tolerance, .reason = .pinned };
}
