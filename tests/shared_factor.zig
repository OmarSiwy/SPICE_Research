//! Suite: B4 on a shared factor (registered item 4, request 19). A chain
//! of inverters whose input voltage is the random parameter in; out, the
//! operating point of every lane iterated on the nominal point's one
//! factor (`operating_point.Batch.chord`), against each lane's own Newton,
//! within the acceptance test; and the lanes that leave the shared factor.
//! Cites: build brief 2.5 item 4; docs/DECISIONS.md RM8.
//!
//! Contents: tests only.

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
const circuits = @import("circuits");
const Circuit = core.circuit.Circuit;
const newton = solver.nonlinear.newton;

/// The input source of `circuits.chain` and the node read: the last stage's output.
const input_source = 1;
const stages = 2;
const output_unknown = 2 + stages - 1;

/// The input's nominal value and spread, in volts: where the first stage
/// leaves cutoff, so its output moves with the input nonlinearly.
const input_volts = 0.35 * circuits.supply_volts;
const input_spread = 0.02 * circuits.supply_volts;

/// What one lane batch of the chain runs on, and owns.
const Run = struct {
    circuit: Circuit,
    pool: exec.Pool,
    ledger: probe.Ledger,
    layout: assembly.Layout,
    system: technique.System,
    symbolic: solver.linear.sparse_lu.Symbolic,

    fn init(gpa: Allocator) !Run {
        var circuit = try circuits.chain(gpa, .{ .stages = stages, .input_volts = input_volts });
        errdefer circuit.deinit();
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        errdefer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        errdefer ledger.deinit(gpa);
        var layout: assembly.Layout = try .init(gpa, &circuit);
        errdefer layout.deinit(gpa);
        var system = try technique.unknowns(gpa, &circuit, layout);
        errdefer system.deinit();
        const symbolic: solver.linear.sparse_lu.Symbolic = try .init(gpa, system.conductance.pattern, .minimum_degree);
        return .{ .circuit = circuit, .pool = pool, .ledger = ledger, .layout = layout, .system = system, .symbolic = symbolic };
    }

    fn deinit(run: *Run, gpa: Allocator) void {
        run.symbolic.deinit(gpa);
        run.system.deinit();
        run.layout.deinit(gpa);
        run.ledger.deinit(gpa);
        run.pool.deinit(gpa);
        run.circuit.deinit();
    }

    fn context(run: *Run, estimator: op.Estimator) op.Context(technique) {
        return .{
            .circuit = &run.circuit,
            .layout = run.layout,
            .system = &run.system,
            .linear = .{ .member = .{ .sparse_lu = .{ .symbolic = &run.symbolic } } },
            .accuracy = .{},
            .pool = &run.pool,
            .width = .w4,
            .site = .{ .io = testing.io, .ledger = &run.ledger, .worker = 0, .query = .from(0) },
            .estimator = estimator,
        };
    }

    /// The output of every lane at the inputs `inputs`: each lane's own
    /// Newton (`.independent`), or the batch on one nominal factor (`.multilevel`).
    /// Returns the lanes that left the shared factor.
    fn solve(run: *Run, gpa: Allocator, estimator: op.Estimator, inputs: []const f64, outputs: []f64) !u32 {
        const lanes: u32 = @intCast(inputs.len);
        const points = try gpa.alloc(op.Params, lanes);
        defer gpa.free(points);
        for (points, inputs) |*point, volts| point.* = .{ .source = .from(input_source), .volts = volts };
        const context_of = run.context(estimator);
        var batch: op.Batch(technique) = try .init(gpa, context_of, lanes);
        defer batch.deinit(gpa);
        try batch.prepare(gpa, context_of, points);
        batch.stampStepSize(context_of);
        try batch.solve(gpa, context_of);
        for (batch.state.verdicts) |verdict| try testing.expectEqual(newton.Verdict.converged, verdict);
        for (outputs, 0..) |*output, lane| output.* = batch.x[core.lanes.laneIndex(output_unknown, lane, lanes)];
        return batch.left_shared;
    }
};

test "lanes iterated on the nominal factor settle within the acceptance test of their own Newton, and none leaves" {
    // Oracle: each lane's own Newton from zero (the incumbent), within the acceptance
    // test's bound (both are Newton's points within it): B4's shared factor changes the
    // path, never what is accepted; inputs within the spread settle on the one factor.
    const gpa = testing.allocator;
    var run: Run = try .init(gpa);
    defer run.deinit(gpa);
    var stream: std.Random.DefaultPrng = .init(3);
    var inputs: [64]f64 = undefined;
    for (&inputs) |*volts| volts.* = input_volts + input_spread * stream.random().floatNorm(f64);
    var own: [64]f64 = undefined;
    var shared: [64]f64 = undefined;
    try testing.expectEqual(@as(u32, 0), try run.solve(gpa, .independent, &inputs, &own));
    try testing.expectEqual(@as(u32, 0), try run.solve(gpa, .multilevel, &inputs, &shared));
    const accuracy: core.Accuracy = .{};
    for (own, shared) |a, b| try testing.expect(@abs(a - b) <= 2 * (accuracy.reltol * @max(@abs(a), @abs(b)) + accuracy.vntol));
}

test "a lane the nominal factor cannot settle leaves it and takes the incumbent's path" {
    // Oracle: the incumbent's own result for that lane, bitwise (it restarts from zero on
    // its own factors exactly as an independent lane does); the count of lanes left, one.
    const gpa = testing.allocator;
    var run: Run = try .init(gpa);
    defer run.deinit(gpa);
    const inputs = [_]f64{ input_volts, circuits.supply_volts, input_volts + 0.5 * input_spread };
    var own: [inputs.len]f64 = undefined;
    var shared: [inputs.len]f64 = undefined;
    _ = try run.solve(gpa, .independent, &inputs, &own);
    try testing.expectEqual(@as(u32, 1), try run.solve(gpa, .multilevel, &inputs, &shared));
    try testing.expectEqual(@as(u64, @bitCast(own[1])), @as(u64, @bitCast(shared[1])));
}
