//! Suite: the registered items against the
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

/// The file of each registered item, in the brief's order. The host-ceiling
/// gate has none: it is a rule of `plan.place`; nor has `multilevel_monte_carlo`,
/// whose pin runs `operating_point.Batch.chord`.
const files = .{
    solver.linear.torn_krylov,
    solver.nonlinear.bypass,
    solver.nonlinear.wave_order,
    solver.linear.held,
    solver.nonlinear.budget,
};

test "each registered item's file declares the planner's tag and class, and every item but the shared factor has one" {
    // Oracle: the planner's table (`plan.Item`, `Item.row`), which the planner's own
    // tests check against the brief item by item. The names of the items with a file,
    // must be the enum's names in order.
    var seen: std.ArrayList([]const u8) = .empty;
    defer seen.deinit(testing.allocator);
    const problem: plan.Features = .{ .family = .transient, .unknowns = 1, .jacobian_nonzeros = 1, .factor_nonzeros = 1, .factor_pairs = 1 };
    inline for (files) |file| {
        const item = @field(plan.Item, @tagName(file.item));
        try testing.expectEqual(item.row(&problem).class, @field(plan.Class, @tagName(file.class)));
        try testing.expect(@TypeOf(file.requires) == core.requirements.Set);
        try seen.append(testing.allocator, @tagName(item));
    }
    // Nested dissection's file went on 26 December 2026; the planner's name goes behind it.
    try seen.insert(testing.allocator, @intFromEnum(plan.Item.multilevel_monte_carlo) - 1, "multilevel_monte_carlo");
    const names = std.meta.fieldNames(plan.Item);
    try testing.expectEqualStrings("nested_dissection", names[0]);
    try testing.expectEqual(names.len - 1, seen.items.len);
    for (names[1..], seen.items) |expected, actual| try testing.expectEqualStrings(expected, actual);
}

test "the codes a registered item needs from the formulation are ones charge/flux MNA or a device answers for" {
    // Oracle: L6 and the collection's section 6: a formulation answers for R1, R2, R4,
    // R10 and R11; devices for R3 and R7; solvers for R5, R6, R8 and R9, which no item asks for.
    const formulation: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one, .partitioning, .ports });
    const device_scope: core.requirements.Set = .initMany(&.{ .smoothness, .noise_definitions });
    inline for (files) |file| try testing.expect(file.requires.subsetOf(formulation.unionWith(device_scope)));
}
