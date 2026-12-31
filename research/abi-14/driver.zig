//! What each production model of a build declares, and what one evaluation of it costs: a line a model, and a kernel, out.
//! Two builds, with and without `-Dcore-models=<folder>`, compare the same model from two compilers.
//!
//! Usage: `model-clock layouts [<model>]...`: counts and every output, stamp and generator of the record.
//!        `model-clock clock [rounds=<n>] [<model>]...`: ns an element of `linearize`, of `linearize_static` and of `accept`, the best of nine, at the
//!        widest vector, over 256 points of its default card (a kernel's own), its merged unknowns at one value.
//!        `model-clock run <entries' calls> <model>`: that many calls of `linearize` over the 256 points and nothing else, for `perf stat`.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const device = @import("device");
const abi = device.abi;

/// Elements of a call: whole vectors, small enough for the second cache with 250 outputs.
const elements = 256;
const columns_max = 2048;

var in: [columns_max][elements]f64 align(64) = undefined;
var out: [columns_max][elements]f64 align(64) = undefined;

pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.smp_allocator;
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    if (arguments.len < 2) return error.Usage;
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const writer = &stdout.interface;
    defer writer.flush() catch {};
    const is_run = std.mem.eql(u8, arguments[1], "run");
    const named = arguments[if (is_run) 3 else 2..];
    for (std.enums.values(device.Kind)[std.enums.values(device.HandWritten).len..]) |kind| {
        const wanted = named.len == 0 or for (named) |name| {
            if (std.mem.eql(u8, name, @tagName(kind))) break true;
        } else false;
        if (!wanted) continue;
        const record = device.layoutOf(kind);
        if (std.mem.eql(u8, arguments[1], "layouts")) {
            try describe(writer, record);
            continue;
        }
        const card = device.example(gpa, kind) catch |err| {
            try writer.print("{t} refuses its own card: {t}\n", .{ kind, err });
            continue;
        };
        defer gpa.free(card);
        try fill(kind, card);
        const chunk = chunkOf(card);
        const entries = device.entriesOf(kind);
        if (is_run) {
            for (0..try std.fmt.parseInt(usize, arguments[2], 10)) |_| _ = entries.linearize(&chunk);
            continue;
        }
        var finite: usize = 0;
        _ = entries.linearize(&chunk);
        for (out[0..record.linearize_count]) |*column| for (column) |value| {
            finite += @intFromBool(std.math.isFinite(value));
        };
        try writer.print("{t} unknowns {d} outputs {d} finite {d:.3} linearize {d:.1} static {d:.1} accept {d:.1}\n", .{
            kind,                                                                                record.unknown_count,
            record.linearize_count,                                                              @as(f64, @floatFromInt(finite)) / @as(f64, @floatFromInt(elements * record.linearize_count)),
            best(init.io, entries.linearize, &chunk),                                            best(init.io, entries.linearize_static, &chunk),
            if (record.state_count == 0) @as(f64, 0) else best(init.io, entries.accept, &chunk),
        });
        try writer.flush();
    }
}

// ---- private ----

var in_pointers: [columns_max][*]const f64 = undefined;
var out_pointers: [columns_max][*]f64 = undefined;

fn chunkOf(card: []const f64) abi.Chunk {
    for (&in_pointers, &in) |*pointer, *column| pointer.* = column;
    for (&out_pointers, &out) |*pointer, *column| pointer.* = column;
    return .{ .inputs = &in_pointers, .outputs = &out_pointers, .card = card.ptr, .first = 0, .end = elements, .width = 4 };
}

/// Points up to 1.2 V apart, a merged unknown at its root's, one at ground at zero; fields and state at their defaults.
fn fill(kind: device.Kind, card: []const f64) !void {
    const record = device.layoutOf(kind);
    var roots: [64]u8 = undefined;
    const merges = device.mergesOf(kind, card, roots[0..record.unknown_count]);
    var generator: std.Random.DefaultPrng = .init(14);
    const random = generator.random();
    for (0..record.unknown_count) |unknown| for (&in[unknown], 0..) |*value, element| {
        value.* = if (merges.grounded >> @intCast(unknown) & 1 != 0) 0 else if (roots[unknown] != unknown) in[roots[unknown]][element] else if (record.flows >> @intCast(unknown) & 1 != 0) 0 else 1.2 * random.float(f64);
    };
    for (record.field_defaults[0..record.field_count], record.unknown_count..) |value, column| @memset(&in[column], value);
    for (record.state_defaults[0..record.state_count], @as(usize, record.unknown_count) + record.field_count..) |value, column| @memset(&in[column], value);
}

/// Nanoseconds an element: the best of nine runs of some 3 ms.
fn best(io: std.Io, entry: *const fn (*const abi.Chunk) callconv(.c) abi.Flags, chunk: *const abi.Chunk) f64 {
    var least = std.math.inf(f64);
    var calls: usize = 1;
    var round: usize = 0;
    while (round < 9) {
        const from = std.Io.Clock.awake.now(io);
        for (0..calls) |_| _ = entry(chunk);
        const took: f64 = @floatFromInt(from.durationTo(std.Io.Clock.awake.now(io)).nanoseconds);
        if (took < 3e6) {
            calls *= 2;
            continue;
        }
        least = @min(least, took / @as(f64, @floatFromInt(calls * elements)));
        round += 1;
    }
    return least;
}

fn describe(writer: *std.Io.Writer, record: *const abi.Layout) !void {
    try writer.print("{s} unknowns {d} terminals {d} rows {d} sites {d} fields {d} generators {d} omitted {d} limits {} constant {} reference {d} flows {x} seeds {x} words {d} state {d} outputs {d}\n ", .{
        record.name,     record.unknown_count, record.terminal_count, record.row_count, record.site_count, record.field_count, record.generator_count, record.omitted_count, record.limits,
        record.constant, record.reference,     record.flows,          record.seeds,     record.word_count, record.state_count, record.linearize_count,
    });
    for (record.outputs[0..record.linearize_count]) |output| try writer.print(" {t}{d},{d}", .{ output.plane, output.row, output.column });
    try writer.writeAll("\n ");
    for (record.q_stamps[0..record.q_stamp_count]) |stamp| try writer.print(" {s}{d}>{d}", .{ if (stamp.minus) "-" else "", stamp.site, stamp.row });
    try writer.writeAll("\n ");
    for (record.generators[0..record.generator_count]) |one| try writer.print(" {s}:{d},{d}{s}/{d}", .{ one.name, one.row, one.return_row, if (one.kind == .flicker) "f" else "", one.first });
    try writer.writeAll("\n");
}
