//! The added error of a window of time steps, in the core: a circuit
//! description and widths in; per width the run's steps and the distance of
//! its published voltages from the same grid solved to convergence, out
//! (`tests/fixtures/time_window.zig`, `certify`: the core's own device,
//! companion and factor, every step from its own converged past). Width 1 is
//! ngspice's loop at ngspice's point, and so ngspice's own distance; `1u` is
//! that loop publishing the updated point, as every window does.
//!
//! Usage: `window-added <description> [points=<folder>] [tight=<k>] <run>...`.
//! A run is a width, `1u`, or `1nu`: `1u` factored in nested dissection's
//! order, which moves nothing but rounding; an `r` after the width replays
//! linear models on a budget. Runs after `tight` have Newton's
//! tolerances `k` times tighter and the same truncation rule. One line a run,
//! and its points into `<folder>/<run>`: a point's time and voltages as
//! doubles, after their two counts.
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
    var folder: ?[]const u8 = null;
    var accuracy: core.Accuracy = .{};
    for (arguments[2..]) |argument| {
        if (std.mem.startsWith(u8, argument, "points=")) {
            folder = argument["points=".len..];
            continue;
        }
        if (std.mem.startsWith(u8, argument, "tight=")) {
            // A bound is `trtol tol / max(abstol, difference)` with `tol` in proportion to `reltol` and `abstol`.
            const factor = try std.fmt.parseFloat(f64, argument["tight=".len..]);
            accuracy = .{};
            for ([_]*f64{ &accuracy.reltol, &accuracy.abstol, &accuracy.vntol }) |tolerance| tolerance.* /= factor;
            accuracy.trtol *= factor;
            continue;
        }
        const replays = std.mem.endsWith(u8, argument, "r");
        const updated = std.mem.endsWith(u8, argument, "u");
        const dissected = std.mem.endsWith(u8, argument, "nu");
        const width = try std.fmt.parseInt(u32, argument[0 .. argument.len - @intFromBool(updated) - @intFromBool(dissected) - @intFromBool(replays)], 10);
        var asked_row = row;
        if (updated) asked_row.published = .updated;
        var results: std.heap.ArenaAllocator = .init(gpa);
        defer results.deinit();
        var pool: exec.Pool = try .init(gpa, io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, results.allocator(), io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
            .parameters = .{ .op = &.{.{ .nodesets = parsed.nodesets }}, .tran = &.{asked_row} },
            .machine = &bottleneck.machine,
            .accuracy = accuracy,
            .overrides = .{ .window = width, .ordering = if (dissected) .nested_dissection else null, .bypass = if (replays) .budget else null },
        });
        if (report.statuses[0] != .complete) return error.RunFailed;
        const steps = report.steps[0];
        const found = try fixture.certify(gpa, io, &circuit, row, report.results[0].data, .distance_only);
        try out.interface.print("run {s} accepted {d} rejected {d} iterations {d} rounds {d} evaluations {d} published {t} worst {e} rms {e} at {s} time {e}\n", .{
            argument, steps.accepted, steps.rejected, steps.iterations, steps.rounds, steps.evaluations, report.published[0].?, found.added, found.rms, report.results[0].varnames[1 + found.unknown], found.time,
        });
        try out.interface.flush();
        if (folder) |path| try writePoints(io, try std.fs.path.join(results.allocator(), &.{ path, argument }), report.results[0].data, circuit.unknown_count, circuit.nodeCount());
    }
}

// ---- private ----

/// Writes the times and the voltages of `data`, its rows a time and `unknowns` values.
fn writePoints(io: std.Io, path: []const u8, data: []const f64, unknowns: usize, nodes: usize) !void {
    var file = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buffer: [1 << 16]u8 = undefined;
    var writer = file.writer(io, &buffer);
    const rows = data.len / (unknowns + 1);
    try writer.interface.writeAll(std.mem.asBytes(&[2]u64{ rows, nodes }));
    for (0..rows) |index| try writer.interface.writeAll(std.mem.sliceAsBytes(data[index * (unknowns + 1) ..][0 .. nodes + 1]));
    try writer.interface.flush();
}
