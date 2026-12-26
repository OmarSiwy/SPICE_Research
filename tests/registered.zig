//! Suite: the registered items, the nine of build brief 2.5 and replay on a budget, against the
//! planner's table of them (`plan.Item`). Each item's file declares the
//! planner's tag (`item`), its class (`class`) and the requirement codes it
//! needs (`requires`); the planner owns the class and the features that
//! admit it. The two must agree, every item but the host-ceiling gate (a
//! rule of `plan.place` itself) and the shared nominal factor (a mode of the
//! operating point) must have exactly one file, and an item's
//! codes must be met by the technique's and the devices' codes together.
//! Cites: build brief 2.5 ("Register these"), 4.5 and 4.9.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const solver = @import("solver");
const plan = @import("plan");
const analyses = @import("analyses");

/// The file of each registered item, in the brief's order. The host-ceiling
/// gate has none: it is a rule of `plan.place`; nor has `multilevel_monte_carlo`,
/// whose pin runs `operating_point.Batch.chord`.
const files = .{
    solver.linear.nested_dissection,
    analyses.Module(.tnoise),
    solver.linear.torn_krylov,
    solver.nonlinear.bypass,
    solver.nonlinear.wave_order,
    solver.integrate.warped_envelope,
    solver.linear.held,
    solver.nonlinear.budget,
};

test "each registered item's file declares the planner's tag and class, and every item but the shared factor has one" {
    // Oracle: the planner's table (`plan.Item`, `Item.class`), which the planner's own
    // tests check against the brief item by item. The names of the items with a file,
    // must be the enum's names in order.
    var seen: std.ArrayList([]const u8) = .empty;
    defer seen.deinit(testing.allocator);
    inline for (files) |file| {
        const item = @field(plan.Item, @tagName(file.item));
        try testing.expectEqual(item.class(), @field(plan.Class, @tagName(file.class)));
        try testing.expect(@TypeOf(file.requires) == core.requirements.Set);
        try seen.append(testing.allocator, @tagName(item));
    }
    try seen.insert(testing.allocator, @intFromEnum(plan.Item.multilevel_monte_carlo), "multilevel_monte_carlo");
    const names = std.meta.fieldNames(plan.Item);
    try testing.expectEqual(names.len, seen.items.len);
    for (names, seen.items) |expected, actual| try testing.expectEqualStrings(expected, actual);
}

test "the codes a registered item needs from the formulation are ones charge/flux MNA or a device answers for" {
    // Oracle: L6 and the collection's section 6: a formulation answers for R1, R2, R4,
    // R10 and R11; devices for R3 and R7; solvers for R5, R6, R8 and R9. An item's
    // formulation and device codes must lie in those scopes; the solver codes it needs
    // (A6's R5) are listed here by hand.
    const formulation: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one, .partitioning, .ports });
    const device_scope: core.requirements.Set = .initMany(&.{ .smoothness, .noise_definitions });
    const solver_scope: core.requirements.Set = .initMany(&.{ .adjoint_solves, .complex_solves, .time_varying_linearisation, .matrix_free });
    inline for (files) |file| {
        const outside = file.requires.differenceWith(formulation.unionWith(device_scope));
        try testing.expect(outside.subsetOf(solver_scope));
        if (outside.count() != 0) try testing.expect(std.mem.eql(u8, @tagName(file.item), "adjoint_sampled_noise"));
    }
}
