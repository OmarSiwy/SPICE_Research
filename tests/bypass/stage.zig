//! Suite: bit-equal bypass in the device stage (P1 and P2, registered
//! item 6). One batch of every model of the build, hand-written and
//! production, with instances that share their terminals and so their
//! states; a sequence of Newton-like iterates that change every node, one
//! node or nothing, with state commits between them; out, the staged cells
//! and the limited points of a bypassed stage against a stage that
//! evaluates every instance, bitwise, and the evaluations bypass saved.
//! Cites: build brief 2.5 item 6 and 4.10 (P2's oracle: every instance
//! evaluated, bitwise); round 3 `prelayout/p1_dedup.py`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const assembly = @import("assembly");
const cards = @import("bench_cards");
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// Instances per batch: three groups of three on the same terminals.
const instance_count = 9;

/// The values an iterate draws its unknowns from: few, so states repeat,
/// with both zeros, whose bits differ.
const volts = [_]f64{ 0.0, -0.0, 0.35, 0.7, 1.2 };

// ---- private ----

/// One batch of `kind`: `instance_count` instances on nodes `n0` to `n2`,
/// instance `i` on the terminals of group `i % 3`, every field at its
/// default, on a card `kind` evaluates (BSIM4 on the bench's n-channel one). Caller owns the circuit.
fn build(gpa: Allocator, comptime kind: device.Kind) !Circuit {
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 6, .batches = 1 });
    errdefer builder.deinit();
    const nodes = [_]NodeId{ builder.node("n0"), builder.node("n1"), builder.node("n2"), ground };
    if (comptime device.handWrittenOf(kind)) |hand| {
        const D = device.Device(hand);
        const card = try device.card(&builder, hand, .{}, instance_count);
        for (0..instance_count) |instance| {
            var terminals: [D.terminal_count]NodeId = undefined;
            for (&terminals, 0..) |*terminal, index| terminal.* = nodes[(instance % 3 + index) % nodes.len];
            card.instance(&builder, terminals, .{});
        }
    } else {
        const words = switch (kind) {
            .bsim4va => try device.prepare(gpa, kind, cards.bsim4_nch.parameters, &.{ .{ .name = "w", .value = 1e-6 }, .{ .name = "l", .value = 1e-6 } }),
            else => try device.example(gpa, kind),
        };
        defer gpa.free(words);
        const card = try device.productionCard(&builder, kind, words, instance_count);
        const terminal_count = device.layoutOf(kind).terminal_count;
        for (0..instance_count) |instance| {
            var terminals: [device.contract.unknowns_max]NodeId = undefined;
            for (terminals[0..terminal_count], 0..) |*terminal, index| terminal.* = nodes[(instance % 3 + index) % nodes.len];
            try card.instance(&builder, terminals[0..terminal_count], &.{});
        }
    }
    return builder.finish();
}

/// Stages `circuit` with and without bypass through one iterate sequence
/// and fails on the first byte that differs.
fn compare(gpa: Allocator, circuit: *const Circuit, lane_count: u32, width: exec.Width, worker_count: u32) !void {
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    var every: assembly.Stage = try .init(gpa, circuit, layout, lane_count, .none);
    defer every.deinit(gpa);
    var bypassed: assembly.Stage = try .init(gpa, circuit, layout, lane_count, .bit_equal);
    defer bypassed.deinit(gpa);
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };
    const x = try gpa.alloc(f64, @as(usize, layout.entry_count) * lane_count);
    defer gpa.free(x);
    @memset(x, 0);
    const accepted = try gpa.alloc(bool, lane_count);
    defer gpa.free(accepted);
    @memset(accepted, true);
    var prng: std.Random.DefaultPrng = .init(0xb1a5);
    const random = prng.random();
    const unknowns = x.len - lane_count;
    assembly.seedLimits(circuit, layout, &every, x, &single);
    assembly.seedLimits(circuit, layout, &bypassed, x, &pool);
    for (0..12) |iteration| {
        switch (iteration % 3) {
            0 => for (x[0..unknowns]) |*value| {
                value.* = volts[random.uintLessThan(usize, volts.len)];
            },
            1 => x[random.uintLessThan(usize, unknowns)] = volts[random.uintLessThan(usize, volts.len)],
            else => {},
        }
        // A sweep's point moves one instance's first field in lane 0 of both stages.
        if (iteration == 4 and circuit.batches[0].field_count > 0) for ([_]*assembly.Stage{ &every, &bypassed }) |stage| {
            const value = stage.field(layout.offsets[0], 0)[lane_count];
            stage.setField(.from(0), layout.offsets[0], 0, lane_count, value + 0.25 * @abs(value) + 1e-3);
        };
        for ([_]core.circuit.ValuePlane{ .step_size, .iteration }) |plane| {
            assembly.linearize(plane, circuit, layout, &every, x, &single, .w1, site);
            assembly.linearize(plane, circuit, layout, &bypassed, x, &pool, width, site);
        }
        try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(every.cells), std.mem.sliceAsBytes(bypassed.cells));
        const offsets = layout.offsets[0];
        if (device.layoutOf(device.kindOf(circuit.batches[0])).limits) {
            const length = @as(usize, device.layoutOf(device.kindOf(circuit.batches[0])).unknown_count) * offsets.instance_count * lane_count;
            const first = @as(usize, offsets.first_unknown) * lane_count;
            try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(every.limited[first..][0..length]), std.mem.sliceAsBytes(bypassed.limited[first..][0..length]));
        }
        // A stateful model's state moves at an accepted point.
        if (iteration % 4 == 3) {
            assembly.acceptStep(circuit, layout, &every, x, accepted, &single, .w1, site);
            assembly.acceptStep(circuit, layout, &bypassed, x, accepted, &pool, width, site);
        }
    }
}

test "a bypassed stage stages the bits of evaluating every instance, on every model, lane count, width and worker count" {
    // Oracle: the same circuit staged by `linearize` without bypass on one worker at
    // width 1 (every instance evaluated: brief 4.10's oracle for P2), compared bitwise,
    // cells and limited points, after every iterate of a sequence that changes every
    // node, one node, or nothing, a lane's field moved and a state commit between.
    // Seen red: with the copy to members removed from `bypass.zig`, the cells of the
    // second and third instance of each group keep stale outputs.
    const gpa = testing.allocator;
    inline for (comptime std.enums.values(device.Kind)) |kind| {
        var circuit = try build(gpa, kind);
        defer circuit.deinit();
        for ([_]u32{ 1, 3 }) |lane_count| for ([_]exec.Width{ .w1, .w4 }) |width| for ([_]u32{ 1, 2 }) |worker_count| {
            compare(gpa, &circuit, lane_count, width, worker_count) catch |failure| {
                std.debug.print("model {s}, {d} lanes, width {s}, {d} workers\n", .{ @tagName(kind), lane_count, @tagName(width), worker_count });
                return failure;
            };
        };
    }
}

test "bypass evaluates each distinct state once, in ranges, and nothing on a repeated iterate" {
    // Oracle: by hand. Nine SQL instances in three groups of three on one terminal set
    // each (instance i in group i % 3): the first iterate evaluates the three distinct
    // states, instances 0 to 2, one range; the second the same three, since their
    // limited points moved; a repeated iterate at a limiting fixed point none; one that
    // moves node 0, a terminal of groups 0 and 2, their states at instances 0 and 2, in
    // one range that covers instance 1 (a gap narrower than a chunk's work).
    const gpa = testing.allocator;
    var circuit = try build(gpa, .sql);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var stage: assembly.Stage = try .init(gpa, &circuit, layout, 1, .bit_equal);
    defer stage.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };
    const x = try gpa.alloc(f64, layout.entry_count);
    defer gpa.free(x);
    @memset(x, 0);
    assembly.seedLimits(&circuit, layout, &stage, x, &pool);
    for (x[0 .. x.len - 1], 0..) |*value, node| value.* = 0.25 * @as(f64, @floatFromInt(node + 1));
    const expected = [_]u64{ 3, 3, 0, 3 };
    var before: u64 = 0;
    for (expected, 0..) |count, iteration| {
        if (iteration == 3) x[0] = 0.9;
        assembly.linearize(.iteration, &circuit, layout, &stage, x, &pool, .w1, site);
        const evaluated = ledger.totals(.from(0), .evaluate).items;
        try testing.expectEqual(count, evaluated - before);
        before = evaluated;
    }
}
