//! A Schmitt trigger of two bipolars on 5 V, at an input of 0.98 V where it
//! has one operating point (ngspice 47 sweeps up and down through the same
//! values there), and Newton started on it anywhere. A start with volts
//! across a junction carries 1e20 A: the nodes' common level is lost in the
//! matrix's last digits, all run off together, and ngspice's row test passes
//! a step of 100 V at 100 kV (docs/DECISIONS.md C12).
//!
//! Contents:
//! - `pub const nodes`, `pub const lanes`
//! - `pub fn build(gpa: Allocator) !Circuit`
//! - `pub fn startAnywhere(gpa: Allocator, random: std.Random) ![]f64`
//! - `pub fn solveFrom(gpa: Allocator, context: op.Context(technique), starts: []const f64) !op.Batch(technique)`
//! - `pub fn expectPoint(cold: []const f64, accuracy: core.Accuracy, x: anytype, lane: usize, lane_count: usize) !void`
//! - `pub fn refusedFrom(gpa: Allocator, batches: u32) !u32`

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const probe = @import("probe");
const assembly = @import("assembly");
const solver = @import("solver");
const op = @import("analyses").Module(.op);
const technique = @import("techniques").Module(.charge_flux_mna);
const Topology = @import("topology.zig").Topology;
const laneIndex = core.lanes.laneIndex;
const newton = solver.nonlinear.newton;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;

/// Its nodes, the supply and the input first.
pub const nodes = 7;
/// The starts of one batch.
pub const lanes = 4;

/// The trigger with EM1 transistors.
pub fn build(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = nodes, .name_bytes = 32, .resistors = 6, .voltage_sources = 2, .batches = 1 });
    errdefer b.deinit();
    const vdd = b.node("vdd");
    const s = b.node("s");
    const c1 = b.node("c1");
    const c2 = b.node("c2");
    const b2 = b.node("b2");
    const e = b.node("e");
    const b1 = b.node("b1");
    b.voltageSource(vdd, ground, 5);
    b.voltageSource(s, ground, 0.98);
    for ([_]struct { NodeId, NodeId, f64 }{ .{ vdd, c1, 2200 }, .{ vdd, c2, 1000 }, .{ c1, b2, 1000 }, .{ b2, ground, 10_000 }, .{ e, ground, 330 }, .{ s, b1, 1000 } }) |r| b.resistor(r[0], r[1], r[2]);
    const pair = try device.card(&b, .em1, .{ .bf = 80, .br = 1 }, 2);
    pair.instance(&b, .{ c1, b1, e }, .{ .is = 1e-15 });
    pair.instance(&b, .{ c2, b2, e }, .{ .is = 1e-15 });
    return b.finish();
}

/// `lanes` starts, node by node: the sources at their values, any other node anywhere from 0 to 5 V.
pub fn startAnywhere(gpa: Allocator, random: std.Random) ![]f64 {
    const starts = try gpa.alloc(f64, lanes * nodes);
    for (starts, 0..) |*volts, k| volts.* = switch (k % nodes) {
        0 => 5,
        1 => 0.98,
        else => 5 * random.float(f64),
    };
    return starts;
}

/// Newton from `starts`, `nodes` voltages a lane, each taken for the point its devices were last at.
pub fn solveFrom(gpa: Allocator, context: op.Context(technique), starts: []const f64) !op.Batch(technique) {
    const count: u32 = @intCast(starts.len / nodes);
    var batch: op.Batch(technique) = try .init(gpa, context, count);
    errdefer batch.deinit(gpa);
    const points: [lanes]op.Params = @splat(.{});
    try batch.prepare(gpa, context, points[0..count]);
    batch.stampStepSize(context);
    for (starts, 0..) |volts, k| batch.x[laneIndex(k % nodes, k / nodes, count)] = volts;
    assembly.seedLimits(context.circuit, context.layout, &batch.stage, batch.x, context.pool);
    while (batch.state.running()) try batch.iterate(gpa, context);
    return batch;
}

/// Fails unless lane `lane` of `x` stands at `cold`, within the acceptance test of two Newton solves.
pub fn expectPoint(cold: []const f64, accuracy: core.Accuracy, x: []const f64, lane: usize, lane_count: usize) !void {
    for (cold[0..nodes], 0..) |volts, node| {
        try testing.expectApproxEqAbs(volts, x[laneIndex(node, lane, @as(u32, @intCast(lane_count)))], 2 * (accuracy.reltol * @abs(volts) + accuracy.vntol));
    }
}

/// Starts Newton from `batches` times `lanes` random points and holds every
/// answer to the one Newton reaches from zero; returns the lanes that were
/// refused a point on their way.
pub fn refusedFrom(gpa: Allocator, batches: u32) !u32 {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var circuit = try build(gpa);
    defer circuit.deinit();
    var topology: Topology = try .init(gpa, &circuit);
    defer topology.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const context = topology.context(&circuit, &pool, &ledger);
    var cold: op.Batch(technique) = try .init(gpa, context, 1);
    defer cold.deinit(gpa);
    try cold.prepare(gpa, context, &.{.{}});
    cold.stampStepSize(context);
    try cold.solve(gpa, context);
    var prng: std.Random.DefaultPrng = .init(0xba1a);
    var refused: u32 = 0;
    for (0..batches) |_| {
        const starts = try startAnywhere(gpa, prng.random());
        defer gpa.free(starts);
        var together = try solveFrom(gpa, context, starts);
        defer together.deinit(gpa);
        for (0..lanes) |lane| {
            try testing.expectEqual(newton.Verdict.converged, together.state.verdicts[lane]);
            refused += @intFromBool(together.ladder.records[lane].unbalanced != null);
            try expectPoint(cold.x, context.accuracy, together.x, lane, lanes);
        }
    }
    return refused;
}
