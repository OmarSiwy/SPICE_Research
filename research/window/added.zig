//! The added error of a window of time steps, in the core: a circuit
//! description and widths in; per width the run's steps and the distance of
//! its published voltages from the same grid solved to convergence, out
//! (`tests/fixtures/time_window.zig`, `certify`: the core's own device,
//! companion and factor, every step from its own converged past). Width 1 is
//! ngspice's loop at ngspice's point, and so ngspice's own distance.
//!
//! Usage: `window-added <description> <width>...`; one line a width.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const run = @import("run");
const bottleneck = @import("bottleneck");
const description = @import("description");
const fixture = @import("fixture");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 3) return error.Usage;
    const text = try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30));
    const parsed = try description.parse(arena, text);
    if (parsed.analysis != .tran) return error.NotATransient;
    var circuit = try description.build(gpa, parsed);
    defer circuit.deinit();
    const asked = parsed.analysis.tran;
    const row: @typeInfo(@FieldType(run.Parameters, "tran")).pointer.child = .{ .end = asked.end, .print_step = asked.print_step, .step_max = asked.step_max };
    var buffer: [1 << 12]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    for (arguments[2..]) |argument| {
        const width = try std.fmt.parseInt(u32, argument, 10);
        var results: std.heap.ArenaAllocator = .init(gpa);
        defer results.deinit();
        var pool: exec.Pool = try .init(gpa, io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, results.allocator(), io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
            .parameters = .{ .op = &.{.{ .nodesets = parsed.nodesets }}, .tran = &.{row} },
            .machine = &bottleneck.machine,
            .overrides = .{ .window = width },
        });
        if (report.statuses[0] != .complete) return error.RunFailed;
        const steps = report.steps[0];
        const found = try fixture.certify(gpa, io, &circuit, row, report.results[0].data, .distance_only);
        try out.interface.print("width {d} accepted {d} rejected {d} iterations {d} rounds {d} published {t} worst {e} rms {e} at {s} time {e}\n", .{
            width, steps.accepted, steps.rejected, steps.iterations, steps.rounds, report.published[0].?, found.added, found.rms, report.results[0].varnames[1 + found.unknown], found.time,
        });
        try out.interface.flush();
    }
}
