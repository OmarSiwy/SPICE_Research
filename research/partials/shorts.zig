//! Counts the unknowns that a card spends on branches it holds at 0 V: decks in; per card of a model the unknowns inside it, those the
//! model merges or grounds already, and the 0 V branches it does not, out. Such a branch is an unknown current whose own row is a voltage
//! between two nodes, or of one, and nothing else, at every one of 16 random points of -3 to 3 V.
//!
//! Usage: `card-shorts <deck>...`
//! `card <model> <inside> <merged> <short> <left>`, then `short <model> <current> <node> <node or ->`: unknowns by number.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const frontend = @import("frontend");
const advise = @import("advise");
const abi = device.abi;

const columns_max = 8192;
const unknowns_max = 64;

pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.smp_allocator;
    const io = init.io;
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const out = &stdout.interface;
    defer out.flush() catch {};
    // The default card of every model first, whichever has one.
    if (arguments.len == 1) {
        for (std.enums.values(device.Kind)[std.enums.values(device.HandWritten).len..]) |kind| {
            if (device.inLanes(kind)) continue; // a kernel serves cards of its model
            const card = device.prepare(gpa, kind, &.{}, &.{}) catch continue;
            defer gpa.free(card);
            try survey(out, kind, card, null);
        }
    }
    for (arguments[1..]) |path| {
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        var deck = frontend.read(gpa, io, &pool, &notes, path) catch continue;
        defer deck.deinit();
        var job = deck.build(gpa, &pool, &notes, &advise.borrowed.machine, .{}) catch continue;
        defer job.deinit();
        for (job.built.circuit.batches) |batch| {
            if (batch.kind < std.enums.values(device.HandWritten).len) continue;
            try survey(out, @fromBackingInt(batch.kind), batch.card, batch);
        }
    }
}

// ---- private ----

fn survey(out: *std.Io.Writer, kind: device.Kind, card: []const f64, batch: ?core.circuit.Batch) !void {
    const record = device.layoutOf(kind);
    const n: usize = record.unknown_count;
    var roots: [unknowns_max]u8 = undefined;
    const held = device.mergesOf(kind, card, roots[0..n]).grounded;
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    // Per current: whether its row has been a voltage and nothing else so far, and of which nodes.
    var ends: [unknowns_max]?[2]u8 = @splat(.{ 0xff, 0xff });
    for (0..16) |point| {
        var in: [columns_max]f64 = undefined;
        for (in[0..n]) |*value| value.* = 6 * prng.random().float(f64) - 3;
        for (0..n) |unknown| in[unknown] = if (held >> @intCast(unknown) & 1 == 1) 0 else in[roots[unknown]];
        for (0..record.field_count) |field| in[n + field] = if (batch) |from| from.values[field * from.instance_count] else record.field_defaults[field];
        @memcpy(in[n + record.field_count ..][0..record.state_count], record.state_defaults[0..record.state_count]);
        var staged: [columns_max]f64 = undefined;
        call(device.entriesOf(kind).linearize, card, &in, &staged, record.linearize_count);
        for (0..n) |current| {
            if ((record.flows & ~held) >> @intCast(current) & 1 == 0 or roots[current] != current or ends[current] == null) continue;
            var found: [2]u8 = .{ 0xff, 0xff };
            var count: usize = 0;
            var is_voltage = true;
            var value: f64 = 0;
            for (record.outputs[0..record.linearize_count], staged[0..record.linearize_count]) |output, partial| {
                if (output.plane == .f and output.row == current) value = partial;
                if (output.plane != .g or output.row != current or partial == 0) continue;
                if (count == 2 or @abs(partial) != 1 or record.flows >> @intCast(output.column) & 1 != 0) is_voltage = false else {
                    found[count] = roots[output.column];
                    count += 1;
                }
            }
            for (record.q_stamps[0..record.q_stamp_count]) |stamp| if (stamp.row == current) {
                for (record.outputs[0..record.linearize_count], staged[0..record.linearize_count]) |output, partial| if (output.plane == .c and output.row == stamp.site and partial != 0) {
                    is_voltage = false;
                };
            };
            const across = in[if (count > 0) found[0] else 0] - (if (count == 2) in[found[1]] else 0);
            if (count == 0 or !is_voltage or @abs(@abs(value) - @abs(across)) > 1e-12) ends[current] = null else if (point == 0) ends[current] = found else if (!std.mem.eql(u8, &ends[current].?, &found)) ends[current] = null;
        }
    }
    var merged: usize = 0;
    for (roots[record.terminal_count..n], record.terminal_count..) |root, unknown| merged += @intFromBool(root != unknown or held >> @intCast(unknown) & 1 == 1);
    // Each such current goes, and with it a node, unless both ends are outside the device.
    var gone = roots;
    var saved: usize = 0;
    var shorts: usize = 0;
    var grounded: [unknowns_max]bool = @splat(false);
    for (0..n) |current| {
        const pair = ends[current] orelse continue;
        if ((record.flows & ~held) >> @intCast(current) & 1 == 0 or roots[current] != current) continue;
        shorts += 1;
        var a = pair[0];
        while (gone[a] != a) a = gone[a];
        if (pair[1] == 0xff) {
            saved += 1 + @as(usize, @intFromBool(!grounded[a]));
            grounded[a] = true;
        } else {
            var b = pair[1];
            while (gone[b] != b) b = gone[b];
            const low, const high = .{ @min(a, b), @max(a, b) };
            if (low == high) saved += 1 else if (high >= record.terminal_count) {
                gone[high] = low;
                saved += 2;
            }
        }
        try out.print("short {t} {d} {d} {d}\n", .{ kind, current, pair[0], @as(i16, if (pair[1] == 0xff) -1 else pair[1]) });
    }
    const inside = n - record.terminal_count - merged;
    try out.print("card {t} {d} {d} {d} {d} terminals {d}\n", .{ kind, inside, merged, shorts, inside - @min(inside, saved), record.terminal_count });
}

/// Runs `entry` on one element: input `c` is `in[c]`, output `k` is written to `out[k]`.
fn call(entry: *const fn (*const abi.Chunk) callconv(.c) abi.Flags, card: []const f64, in: *const [columns_max]f64, out: *[columns_max]f64, output_count: usize) void {
    var inputs: [columns_max][*]const f64 = undefined;
    var outputs: [columns_max][*]f64 = undefined;
    for (&inputs, in) |*pointer, *value| pointer.* = @ptrCast(value);
    for (outputs[0..output_count], out[0..output_count]) |*pointer, *value| pointer.* = @ptrCast(value);
    _ = entry(&.{ .inputs = &inputs, .outputs = &outputs, .card = card.ptr, .first = 0, .end = 1 });
}
