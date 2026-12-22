//! A circuit's own equations, for an integrator that shares nothing with a
//! simulator's loop (`collocation.py`): a description in; then per line of
//! standard input the sources' volts and the unknowns, and per line of
//! standard output `f(x, t)` and `q(x)` of `d q(x) / dt + f(x, t) = 0`, as
//! the core's transient assembles them, linear elements included. No step,
//! no limiting that moves a point, no solve.
//!
//! Usage: `vs-planes <description>`. The first line out is
//! `<sources> <unknowns> <unknown names>...`: nodes, then currents.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const assembly = @import("assembly");
const techniques = @import("techniques");
const description = @import("description.zig");
const T = techniques.Module(.charge_flux_mna);

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len != 2) return error.Usage;
    const text = try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30));
    var circuit = try description.build(gpa, try description.parse(arena, text));
    defer circuit.deinit();
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var stage: assembly.Stage = try .init(gpa, &circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var system = try T.unknowns(gpa, &circuit, layout);
    defer system.deinit();
    var planes: T.Planes = try .init(gpa, &system, 1);
    defer planes.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const site: assembly.Site = .{ .io = io, .ledger = &ledger, .worker = 0, .query = .from(0) };

    const n: usize = system.unknown_count;
    const x = try arena.alloc(f64, layout.entry_count);
    const volts = try arena.alloc(f64, circuit.voltage_sources.volts.len);
    const charge = try arena.alloc(f64, n);
    @memset(x, 0);
    @memset(volts, 0);
    // The planes of what does not move, linearised at zero with every source at zero.
    assembly.linearize(.step_size, &circuit, layout, &stage, x, &pool, .w1, site);
    T.stampLinear(&system, &circuit, stage, &planes, volts, &pool, .w1, site);
    const base = try arena.dupe(f64, planes.offset);

    var in: [1 << 16]u8 = undefined;
    var out: [1 << 16]u8 = undefined;
    var reader = std.Io.File.stdin().readerStreaming(io, &in);
    var file = std.Io.File.stdout().writerStreaming(io, &out);
    const writer = &file.interface;
    try writer.print("{d} {d}", .{ volts.len, n });
    for (0..n) |unknown| {
        if (unknown < circuit.nodeCount()) try writer.print(" {s}", .{circuit.nodeName(.from(unknown))}) else try writer.print(" i{d}", .{unknown});
    }
    try writer.writeByte('\n');
    try writer.flush();
    while (try reader.interface.takeDelimiter('\n')) |line| {
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        for (volts) |*value| value.* = try std.fmt.parseFloat(f64, fields.next() orelse return error.BadLine);
        for (x[0..n]) |*value| value.* = try std.fmt.parseFloat(f64, fields.next() orelse return error.BadLine);
        T.stampSources(&system, &planes, base, volts);
        // Last evaluated here: no limiter has a step to cut.
        assembly.seedLimits(&circuit, layout, &stage, x, &pool);
        assembly.linearize(.iteration, &circuit, layout, &stage, x, &pool, .w1, site);
        T.assemble(&system, stage, &planes, x[0..n], &pool, .w1, site);
        T.deviceCharges(&system, stage, &planes, &pool, .w1);
        T.charges(&system, &planes, x[0..n], charge, &pool, .w1);
        for (planes.residual, 0..) |value, row| try writer.print("{s}{e}", .{ if (row == 0) "" else " ", value });
        for (charge) |value| try writer.print(" {e}", .{value});
        try writer.writeByte('\n');
        try writer.flush();
    }
}
