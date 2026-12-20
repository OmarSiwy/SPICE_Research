//! Known-gap checks around the operating point: P4 (registered item 7).
//! The check is the test that will hold once its body lands, against the
//! collection's operating point; while the body is missing the check fails
//! with the error its row of the gap table names. P1 with P2's (item 6)
//! passed and its tests sit in `tests/bypass.zig`.
//! Cites: build brief 2.5 items 6 and 7, 4.10; circuit-sim-by-hand
//! `00-shared-example.md` sections 1 and 4 (through `fixtures/operating_points.zon`).
//!
//! Contents:
//! - `pub fn waveOrderStart(gpa: Allocator) anyerror!void`

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const solver = @import("solver");
const assembly = @import("assembly");
const op = @import("analyses").Module(.op);
const technique = @import("techniques").Module(.charge_flux_mna);
const shared_example = @import("../shared_example.zig");

/// The collection's operating points, from `fixtures/generate.py`.
const fixture: Fixture = @import("../fixtures/operating_points.zon");

const Fixture = struct {
    source: []const u8,
    models_sha256: []const u8,
    variants: []const struct {
        variant: shared_example.Variant,
        nodes: []const struct { name: []const u8, volts: f64 },
        inductor_current: ?f64,
    },
};

/// Oracle: P4's start, followed by ordinary Newton under the unchanged
/// acceptance test, must converge to the collection's operating point.
pub fn waveOrderStart(gpa: Allocator) anyerror!void {
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, &circuit, layout);
    defer system.deinit();
    var symbolic: solver.linear.sparse_lu.Symbolic = try .init(gpa, system.conductance.pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    const accuracy: core.Accuracy = .{};
    const context: op.Context(technique) = .{
        .circuit = &circuit,
        .layout = layout,
        .system = &system,
        .linear = .{ .sparse_lu = .{ .symbolic = &symbolic } },
        .accuracy = accuracy,
        .pool = &pool,
        .width = .w1,
        .site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) },
    };
    var batch: op.Batch(technique) = try .init(gpa, context, 1);
    defer batch.deinit(gpa);
    try batch.prepare(gpa, context, &.{.{}});
    batch.stampStepSize(context);
    // One lane: the plane is the unknowns, then ground.
    try solver.nonlinear.wave_order.start(gpa, &circuit, batch.x[0..circuit.unknown_count]);
    while (batch.state.running()) try batch.iterate(gpa, context);
    if (batch.state.verdicts[0] != .converged) return error.LaneFailed;
    const expected = fixture.variants[0];
    if (expected.variant != .reference) return error.FixtureOrder;
    for (expected.nodes, 0..) |node, unknown| {
        if (@abs(batch.x[unknown] - node.volts) > accuracy.reltol * @abs(node.volts) + accuracy.vntol) return error.PointMoved;
    }
}
