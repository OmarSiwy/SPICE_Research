//! The matrices of one operating point: a circuit description and what
//! `vs-driver` answered for its operating point in; `G` and `C` there, by
//! column, and every node's name out. research/balanced reads them.
//!
//! Usage: `point-matrices <description> <answers> <out>`. The file: a line
//! `n <unknowns> nodes <nodes> g <entries> c <entries>`, a line of names, then
//! little-endian: G's column starts and rows (u32), C's, G's values, C's (f64), the point.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const assembly = @import("assembly");
const techniques = @import("techniques");
const small_signal = @import("small_signal");
const deck = @import("deck.zig");
const technique = techniques.Module(.charge_flux_mna);

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len != 4) return error.Usage;
    const read = try deck.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30)));
    var circuit = try deck.build(gpa, read);
    defer circuit.deinit();
    const point = try answered(arena, try std.Io.Dir.cwd().readFileAlloc(io, arguments[2], arena, .limited(1 << 30)));
    if (point.len != circuit.unknown_count) return error.AnotherCircuit;

    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, &circuit, layout);
    defer system.deinit();
    var linearized: small_signal.Linearized(technique) = try .init(gpa, &circuit, layout, &system, 1);
    defer linearized.deinit(gpa);
    linearized.set(0, point);
    linearized.evaluate(&circuit, layout, &system, &pool, .w4, .{ .io = io, .ledger = &ledger, .worker = 0, .query = .from(0) });

    var buffer: [1 << 16]u8 = undefined;
    var file = try std.Io.Dir.cwd().createFile(io, arguments[3], .{});
    defer file.close(io);
    var out = file.writer(io, &buffer);
    const writer = &out.interface;
    const g = system.conductance.pattern;
    const c = system.capacitance.pattern;
    try writer.print("n {d} nodes {d} g {d} c {d}\n", .{ circuit.unknown_count, circuit.nodeCount(), g.slotCount(), c.slotCount() });
    for (0..circuit.nodeCount()) |node| try writer.print("{s} ", .{circuit.nodeName(.from(@intCast(node)))});
    try writer.writeAll("\n");
    for ([_]core.pattern.Pattern{ g, c }) |pattern| {
        try writer.writeAll(std.mem.sliceAsBytes(pattern.column_starts));
        try writer.writeAll(std.mem.sliceAsBytes(pattern.row_of));
    }
    for ([_][]const f64{ linearized.conductance()[0..g.slotCount()], linearized.capacitance()[0..c.slotCount()], point }) |values| try writer.writeAll(std.mem.sliceAsBytes(values));
    try writer.flush();
}

/// The one row of an operating point's answers.
fn answered(arena: std.mem.Allocator, text: []const u8) ![]const f64 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const row = std.mem.cutPrefix(u8, line, "row ") orelse continue;
        var values: std.ArrayList(f64) = .empty;
        var words = std.mem.tokenizeScalar(u8, row, ' ');
        while (words.next()) |word| try values.append(arena, try std.fmt.parseFloat(f64, word));
        return values.items;
    }
    return error.NoPoint;
}
