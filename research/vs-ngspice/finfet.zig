//! Scratch: a chain of ten inverters of BSIM-IMG and one of BSIM-CMG, for their counts under two VerA pins.
const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const bottleneck = @import("bottleneck");
const device = @import("device");
const ground = core.circuit.ground;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    var buffer: [1 << 16]u8 = undefined;
    var file = std.Io.File.stdout().writer(io, &buffer);
    const writer = &file.interface;
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    inline for (.{ .{ "bsimimg", "TYPE" }, .{ "bsimcmg", "type" } }) |model| {
        const kind = @field(device.Kind, model[0]);
        const stages = 10;
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = stages + 2, .name_bytes = 64, .voltage_sources = 2, .waveform_values = 7, .capacitors = stages, .batches = 2 });
        const vdd = b.node("vdd");
        const in = b.node("in");
        var nodes: [stages + 1]core.circuit.NodeId = undefined;
        nodes[0] = in;
        for (nodes[1..], 0..) |*node, k| node.* = b.node(try arena.print("o{d}", .{k}));
        b.voltageSource(vdd, ground, 0.9);
        b.voltageWaveform(in, ground, .{ .pulse = .{ .low = 0, .high = 0.9, .delay = 100e-12, .rise = 20e-12, .fall = 20e-12, .width = 400e-12, .period = 1e-9 } });
        const n = try device.productionCard(&b, kind, try device.prepare(arena, kind, &.{.{ .name = model[1], .value = 1 }}, &.{}), stages);
        const p = try device.productionCard(&b, kind, try device.prepare(arena, kind, &.{.{ .name = model[1], .value = -1 }}, &.{}), stages);
        for (nodes[0..stages], nodes[1..]) |gate, out| {
            try n.instance(&b, &.{ out, gate, ground, ground, ground }, &.{});
            try p.instance(&b, &.{ out, gate, vdd, vdd, ground }, &.{});
            b.capacitor(out, ground, 1e-15);
        }
        var circuit = try b.finish();
        defer circuit.deinit();
        for ([_]bool{ false, true }) |gear| {
            var ledger: probe.Ledger = try .init(gpa, 1, 2);
            defer ledger.deinit(gpa);
            const report = try run.run(gpa, arena, io, &pool, &ledger, .{
                .circuit = &circuit,
                .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
                .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 1e-9, .print_step = 10e-12, .method = if (gear) .gear2 else .trapezoid }} },
                .machine = &bottleneck.machine,
            });
            const steps = report.steps[0];
            try writer.print("case {s} {s} state {d} status {t} accepted {d} rejected {d} iterations {d}\n", .{ model[0], if (gear) "gear2" else "trapezoid", device.layoutOf(kind).state_count, report.statuses[0], steps.accepted, steps.rejected, steps.iterations });
            const result = report.results[0];
            for (0..result.npoints) |point| {
                try writer.print("row", .{});
                for (result.data[point * result.varnames.len ..][0 .. stages + 3]) |value| try writer.print(" {e}", .{value});
                try writer.print("\n", .{});
            }
        }
    }
    try writer.flush();
}
