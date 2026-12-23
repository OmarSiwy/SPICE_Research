//! Suite: the pattern without the capacitors a session of operating points
//! alone is solved on. A circuit in; its operating point on that pattern
//! against the one on the whole pattern (a session that also asks for an AC
//! point), and against the closed form where a node hangs on a capacitor.
//! Cites: round 5 `runtime/REPORT.md` R4 and `check/REPORT.md` section 3
//! (the capacitors are zero in DC and 5 times the mesh's factor work).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const plan = @import("plan");
const run = @import("run");
const assembly = @import("assembly");
const technique = @import("techniques").Module(.charge_flux_mna);
const circuits = @import("circuits");
const cards = @import("bench_cards");
const Circuit = core.circuit.Circuit;
const ground = core.circuit.ground;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

// ---- private ----

/// The operating point of `circuit`, from the ladder's start, in a session
/// of that query alone or beside one AC sweep of source 0.
fn operatingPoint(gpa: Allocator, arena: Allocator, circuit: *const Circuit, beside_ac: bool) !run.Report {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 4);
    defer ledger.deinit(gpa);
    const queries = [_]core.Query{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("ac"), .params = 0 } };
    return run.run(gpa, arena, testing.io, &pool, &ledger, .{
        .circuit = circuit,
        .queries = queries[0..if (beside_ac) 2 else 1],
        .parameters = .{ .op = &.{.{}}, .ac = &.{.{ .source = .from(0), .sweep = .{ .scale = .decade, .points = 1, .start = 1e6, .stop = 1e6 } }} },
        .accuracy = .{},
        .machine = &machine,
        .overrides = (plan.Overrides{}).onAll(pool.workerCount()),
    });
}

test "an operating point without the capacitors' pattern is the one with it, on fewer slots" {
    // Oracle: the same operating point solved on the whole pattern, in a session whose AC
    // sweep needs it, within ngspice's acceptance bound twice over (both are Newton's
    // points within it). The grid's wires couple row to row through capacitors alone, so
    // the static pattern holds fewer slots, and no charge.
    const gpa = testing.allocator;
    var circuit = try circuits.cmosGrid(gpa, .bsim4va, .{ .rows = 4, .stages = 4, .segments = 2, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const alone = try operatingPoint(gpa, arena.allocator(), &circuit, false);
    const beside = try operatingPoint(gpa, arena.allocator(), &circuit, true);
    try testing.expectEqual(.complete, alone.statuses[0]);
    try testing.expectEqual(.complete, beside.statuses[0]);
    const accuracy: core.Accuracy = .{};
    for (alone.results[0].data, beside.results[0].data, 0..) |a, b, unknown| {
        const floor = if (unknown < circuit.nodeCount()) accuracy.vntol else accuracy.abstol;
        try testing.expect(@abs(a - b) <= 2 * (accuracy.reltol * @max(@abs(a), @abs(b)) + floor));
    }
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var whole = try technique.unknowns(gpa, &circuit, layout);
    defer whole.deinit();
    var static = try technique.staticUnknowns(gpa, &circuit, layout);
    defer static.deinit();
    try testing.expect(static.conductance.pattern.slotCount() < whole.conductance.pattern.slotCount());
    try testing.expectEqual(@as(u32, 0), static.capacitance.pattern.slotCount());
    try testing.expectEqual(@as(usize, 0), static.charges.iteration.terms.len);
}

test "a node that hangs on a capacitor alone does not refuse the session" {
    // Oracle: the session beside an AC sweep, which has always been solved on the whole
    // pattern: the same status and refusal for the operating point, whatever they are.
    const gpa = testing.allocator;
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .voltage_sources = 1, .capacitors = 1 });
    const driven = builder.node("a");
    const hanging = builder.node("b");
    builder.voltageSource(driven, ground, 1);
    builder.capacitor(driven, hanging, 1e-12);
    var circuit = builder.finish() catch |failure| {
        builder.deinit();
        return failure;
    };
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const alone = try operatingPoint(gpa, arena.allocator(), &circuit, false);
    const beside = try operatingPoint(gpa, arena.allocator(), &circuit, true);
    try testing.expectEqual(beside.statuses[0], alone.statuses[0]);
    try testing.expectEqual(beside.refusals[0] == null, alone.refusals[0] == null);
}
