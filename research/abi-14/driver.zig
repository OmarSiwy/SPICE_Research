//! What each production model of a build declares, and what one evaluation of it costs: a line a model, and a kernel, out.
//! Two builds, with and without `-Dcore-models=<folder>`, compare the same model from two compilers.
//!
//! Usage: `model-clock layouts [<model>]...`: counts and every output, stamp and generator of the record.
//!        `model-clock clock [<model>]...`: ns an element of `linearize`, `linearize_static`, `limit` and `accept`, the best of nine, at widths of
//!        4 and 8, over 256 points of its default card (a kernel's own), its merged unknowns at one value.
//!        `model-clock states [<model>]...`: what `accept` leaves at the first of those points, and the charges there.
//!        `stride=<n>` lays the columns so many doubles apart.
//!        `model-clock run <calls> <model>...`: that many calls of `linearize` over the 256 points at a width of 8, for `perf stat`; `limit` for `run` calls that.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const device = @import("device");
const abi = device.abi;

/// Elements of a call: whole vectors, small enough for the second cache with 250 outputs.
const elements = 256;
const columns_max = 2048;

/// Doubles from one column to the next, `stride=<n>`. A load waits for a store to the same place of another page, so where the columns lie decides up to
/// half of a kernel's time (at 256 `mos1_oxide`, at 280 `psp103_p`), otherwise for each compiler's order of reads, and no circuit shows it: take the least over a few.
var stride: usize = 280;
const stride_max = 512;

var in_values: [columns_max * stride_max]f64 align(64) = undefined;
var out_values: [columns_max * stride_max]f64 align(64) = undefined;

/// Input column `column`.
fn in(column: usize) *[elements]f64 {
    return in_values[column * stride ..][0..elements];
}

/// Output column `column`.
fn out(column: usize) *[elements]f64 {
    return out_values[column * stride ..][0..elements];
}

pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.smp_allocator;
    const given = try init.minimal.args.toSlice(init.arena.allocator());
    var listed: std.ArrayList([:0]const u8) = .empty;
    for (given) |argument| if (std.mem.cutPrefix(u8, argument, "stride=")) |text| {
        stride = try std.fmt.parseInt(usize, text, 10);
        if (stride < elements or stride > stride_max) return error.Usage;
    } else try listed.append(init.arena.allocator(), argument);
    const arguments = listed.items;
    if (arguments.len < 2) return error.Usage;
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const writer = &stdout.interface;
    defer writer.flush() catch {};
    const is_limit = std.mem.eql(u8, arguments[1], "limit");
    const is_run = is_limit or std.mem.eql(u8, arguments[1], "run");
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
        var chunk = chunkOf(card);
        const entries = device.entriesOf(kind);
        if (is_run) {
            chunk.width = 8;
            const calls = try std.fmt.parseInt(usize, arguments[2], 10);
            if (is_limit and record.limits) {
                limitColumns(record);
                for (0..calls) |_| _ = entries.limit(&chunk);
            } else if (!is_limit) for (0..calls) |_| {
                _ = entries.linearize(&chunk);
            };
            continue;
        }
        if (std.mem.eql(u8, arguments[1], "states")) {
            _ = entries.accept(&chunk);
            try writer.print("{t} states", .{kind});
            for (0..record.state_count) |column| try writer.print(" {e:.12}", .{out(column)[0]});
            _ = entries.linearize(&chunk);
            try writer.writeAll("\n  charges");
            for (record.outputs[0..record.linearize_count], 0..) |output, at| if (output.plane == .q) try writer.print(" {e:.12}", .{out(at)[0]});
            try writer.writeAll("\n");
            continue;
        }
        var finite: usize = 0;
        _ = entries.linearize(&chunk);
        for (0..record.linearize_count) |column| for (out(column)) |value| {
            finite += @intFromBool(std.math.isFinite(value));
        };
        try writer.print("{t} unknowns {d} outputs {d} finite {d:.3}", .{ kind, record.unknown_count, record.linearize_count, @as(f64, @floatFromInt(finite)) / @as(f64, @floatFromInt(elements * record.linearize_count)) });
        for ([_]u32{ 4, 8 }) |width| {
            chunk.width = width;
            try writer.print(" linearize{d} {d:.1} static{d} {d:.1}", .{ width, best(init.io, entries.linearize, &chunk), width, best(init.io, entries.linearize_static, &chunk) });
            if (record.limits) {
                limitColumns(record);
                try writer.print(" limit{d} {d:.1}", .{ width, best(init.io, entries.limit, &chunk) });
                for (&in_pointers, 0..) |*pointer, column| pointer.* = in(column);
            }
        }
        if (record.state_count > 0) try writer.print(" accept {d:.1}", .{best(init.io, entries.accept, &chunk)});
        try writer.writeAll("\n");
        try writer.flush();
    }
}

// ---- private ----

var in_pointers: [columns_max][*]const f64 = undefined;
var out_pointers: [columns_max][*]f64 = undefined;

fn chunkOf(card: []const f64) abi.Chunk {
    for (&in_pointers, 0..) |*pointer, column| pointer.* = in(column);
    for (&out_pointers, 0..) |*pointer, column| pointer.* = out(column);
    return .{ .inputs = &in_pointers, .outputs = &out_pointers, .card = card.ptr, .first = 0, .end = elements, .width = 4 };
}

/// The columns of `limit`: the iterate, the point before and the fields, into the same ones as the other outputs.
fn limitColumns(record: *const abi.Layout) void {
    for (in_pointers[0..record.unknown_count], in_pointers[record.unknown_count..][0..record.unknown_count]) |own, *before| before.* = own;
    for (0..record.field_count) |field| in_pointers[2 * @as(usize, record.unknown_count) + field] = in(record.unknown_count + field);
}

/// Points up to 1.2 V apart, a merged unknown at its root's, one at ground at zero; fields and state at their defaults.
fn fill(kind: device.Kind, card: []const f64) !void {
    const record = device.layoutOf(kind);
    var roots: [64]u8 = undefined;
    const merges = device.mergesOf(kind, card, roots[0..record.unknown_count]);
    var generator: std.Random.DefaultPrng = .init(14);
    const random = generator.random();
    for (0..record.unknown_count) |unknown| for (in(unknown), 0..) |*value, element| {
        value.* = if (merges.grounded >> @intCast(unknown) & 1 != 0) 0 else if (roots[unknown] != unknown) in(roots[unknown])[element] else if (record.flows >> @intCast(unknown) & 1 != 0) 0 else 1.2 * random.float(f64);
    };
    for (record.field_defaults[0..record.field_count], record.unknown_count..) |value, column| @memset(in(column), value);
    for (record.state_defaults[0..record.state_count], @as(usize, record.unknown_count) + record.field_count..) |value, column| @memset(in(column), value);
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
    try writer.print("{s} unknowns {d} terminals {d} rows {d} sites {d} fields {d} generators {d} omitted {d} limits {} constant {} reference {d} flows {x} seeds {x} words {d} state {d} outputs {d} floating {x} conductive {x},{x} capacitive {x},{x} bounding {any}\n ", .{
        record.name,            record.unknown_count,      record.terminal_count,  record.row_count,       record.site_count, record.field_count, record.generator_count, record.omitted_count, record.limits,
        record.constant,        record.reference,          record.flows,           record.seeds,           record.word_count, record.state_count, record.linearize_count, record.floating,      record.conductive.columns,
        record.conductive.rows, record.capacitive.columns, record.capacitive.rows, record.bounding_states,
    });
    for (record.outputs[0..record.linearize_count]) |output| try writer.print(" {t}{d},{d}", .{ output.plane, output.row, output.column });
    try writer.writeAll("\n ");
    for (record.q_stamps[0..record.q_stamp_count]) |stamp| try writer.print(" {s}{d}>{d}", .{ if (stamp.minus) "-" else "", stamp.site, stamp.row });
    try writer.writeAll("\n ");
    for (record.generators[0..record.generator_count]) |one| try writer.print(" {s}:{d},{d}{s}/{d}", .{ one.name, one.row, one.return_row, if (one.kind == .flicker) "f" else "", one.first });
    try writer.writeAll("\n");
}
