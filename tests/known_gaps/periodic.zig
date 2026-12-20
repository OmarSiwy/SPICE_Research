//! Known-gap checks of the periodic analyses: a digital primitive's bits in
//! a periodic steady state. The check is the test that will hold once the
//! body lands; while the periodic analyses hold device state constant and
//! refuse a circuit whose bits move, it fails with the lane's failure.
//! Cites: this phase's task brief, item 5 (ESpice `development` `TODO.md`
//! Part B 5.2: an output edge on the period boundary); docs/DECISIONS.md P9.
//!
//! Contents:
//! - `pub fn periodicDigitalState(gpa: Allocator) anyerror!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const plan = @import("plan");
const run = @import("run");
const ground = core.circuit.ground;

/// Oracle: a toggle flip-flop on a clock of period P divides it by two, so
/// its periodic steady state has period 2P and its output crosses its
/// threshold exactly twice in that period, once each way: by the
/// primitive's definition. The shooting run of 2P from the operating point
/// must complete with that orbit.
pub fn periodicDigitalState(gpa: Allocator) anyerror!void {
    const period: f64 = 20e-9;
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 7, .batches = 1 });
        errdefer b.deinit();
        const clock = b.node("clk");
        const out = b.node("q");
        b.voltageWaveform(clock, ground, .{ .pulse = .{ .low = 0, .high = 1, .delay = 1e-9, .rise = 0.5e-9, .fall = 0.5e-9, .width = period / 2 - 0.5e-9, .period = period } });
        const toggles = try device.card(&b, .toggle, .{}, 1);
        toggles.instance(&b, .{ clock, out }, .{});
        break :built try b.finish();
    };
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, std.testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };
    const queries = [_]core.Query{.{ .analysis = run.tagOf("pss"), .params = 0 }};
    const report = try run.run(gpa, arena.allocator(), std.testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &queries,
        .parameters = .{ .op = &.{.{}}, .pss = &.{.{ .period = 2 * period, .steps = 400 }} },
        .machine = &machine,
    });
    if (report.statuses[0] != .complete) return error.LaneFailed;
    const result = report.results[0];
    var crossings: u32 = 0;
    for (1..result.npoints) |point| {
        const before = result.data[(point - 1) * result.varnames.len + 2] - 0.5;
        const after = result.data[point * result.varnames.len + 2] - 0.5;
        if ((before < 0) != (after < 0)) crossings += 1;
    }
    if (crossings != 2) return error.OrbitWrong;
}
