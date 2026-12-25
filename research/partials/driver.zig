//! Holds every partial that a model stages to the slope of its value, on the cards of real netlists: decks in; one line a card,
//! and one a partial that is wrong somewhere, out.
//!
//! Usage: `card-slopes <deck>...`
//! `card <hash> <model> <instances>`, then `wrong <hash> <model> <plane> <row> <column> <points wrong> <points judged> <furthest,
//! over the row's largest partial> <staged there> <slope there> <moved|still>`:
//! `moved` a step away from the point the model remembers, `still` at that point, where a small signal is taken. A deck the reader refuses is named and passed over.
//! The slope is the central difference of the residual-only entry, which shares no derivative code with the partials (tests/models.zig).
//! Each is judged beside the largest of its own row and plane: beside all of them a capacitance of 1e-15 F may be anything where some
//! conductance is 1e-3 S. A partial that is not declared counts as zero, except in a kernel, which leaves some to its reference.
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

/// The most columns one entry takes here.
const columns_max = 2048;
/// Points a card and range of voltages.
const points = 48;
/// The differences' steps, in volts: two that must agree, and a wide one that shows what they lose in rounding.
const steps = [3]f64{ 1e-6, 0.25e-6, 1e-4 };

pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.smp_allocator;
    const io = init.io;
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    if (arguments.len < 2) return error.Usage;
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    const out = &stdout.interface;
    defer out.flush() catch {};
    for (arguments[1..]) |path| {
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        var deck = frontend.read(gpa, io, &pool, &notes, path) catch {
            try out.print("refused {s}\n", .{path});
            continue;
        };
        defer deck.deinit();
        var job = deck.build(gpa, &pool, &notes, &advise.borrowed.machine, .{}) catch {
            try out.print("refused {s}\n", .{path});
            continue;
        };
        defer job.deinit();
        for (job.built.circuit.batches) |batch| try survey(out, batch);
    }
}

// ---- private ----

/// What was found of one partial over the points of a card.
const Found = struct { judged: u32 = 0, wrong: u32 = 0, furthest: f64 = 0, staged: f64 = 0, slope: f64 = 0 };

/// At points a step away from the one remembered, and at that one.
var found: [2][columns_max][abi_unknowns]Found = undefined;
var shifted: [abi_unknowns][3][2][columns_max]f64 = undefined;
const abi_unknowns = 64;

/// Judges the partials of the first instance's card at random points of two ranges.
fn survey(out: *std.Io.Writer, batch: core.circuit.Batch) !void {
    if (batch.kind < std.enums.values(device.HandWritten).len) return;
    const kind: device.Kind = @fromBackingInt(batch.kind);
    const record = device.layoutOf(kind);
    const n: usize = record.unknown_count;
    var hash: std.hash.Wyhash = .init(batch.kind);
    hash.update(std.mem.sliceAsBytes(batch.card));
    for (0..batch.field_count) |field| hash.update(std.mem.asBytes(&batch.values[field * batch.instance_count]));
    const name = hash.final();
    try out.print("card {x:0>16} {t} {d}\n", .{ name, kind, batch.instance_count });

    var roots: [abi_unknowns]u8 = undefined;
    _ = device.mergesOf(kind, batch.card, roots[0..n]);
    const outputs = record.outputs[0..record.linearize_count];
    const values = record.residual_count;
    for (&found) |*all| for (all[0..values]) |*row| {
        row.* = @splat(.{});
    };
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    var in: [columns_max]f64 = undefined;
    for (0..batch.field_count) |field| in[n + field] = batch.values[field * batch.instance_count];
    const state = in[n + batch.field_count ..][0..record.state_count];
    @memcpy(state, record.state_defaults[0..record.state_count]);
    for ([2][2]f64{ .{ 0, 1.2 }, .{ -3, 6 } }) |range| for (0..points) |_| {
        for (in[0..n]) |*value| value.* = range[0] + range[1] * random.float(f64);
        for (0..n) |unknown| in[unknown] = in[roots[unknown]];
        // From what the point before left; then, as a small signal is taken, from what the point itself leaves.
        judge(kind, record, batch.card, &in, roots[0..n], outputs, &found[0]);
        if (record.state_count == 0) continue;
        var accepted: [columns_max]f64 = undefined;
        call(device.entriesOf(kind).accept, batch.card, &in, &accepted, record.state_count);
        @memcpy(state, accepted[0..record.state_count]);
        judge(kind, record, batch.card, &in, roots[0..n], outputs, &found[1]);
    };
    for (&found, [2][]const u8{ "moved", "still" }) |*all, where| try report(out, all, name, kind, where, outputs, n);
}

/// Writes the partials that are wrong at some point.
fn report(out: *std.Io.Writer, all: *const [columns_max][abi_unknowns]Found, name: u64, kind: device.Kind, where: []const u8, outputs: []const abi.Output, n: usize) !void {
    var value: usize = 0;
    for (outputs) |output| if (output.plane == .f or output.plane == .q) {
        for (all[value][0..n], 0..) |partial, column| if (partial.wrong != 0) {
            const plane: abi.Plane = if (output.plane == .f) .g else .c;
            try out.print("wrong {x:0>16} {t} {t} {d} {d} {d} {d} {e:.1} {e:.6} {e:.6} {s}\n", .{ name, kind, plane, output.row, column, partial.wrong, partial.judged, partial.furthest, partial.staged, partial.slope, where });
        };
        value += 1;
    };
}

/// Judges every partial of the values at `in`.
fn judge(kind: device.Kind, record: *const abi.Layout, card: []const f64, in: *[columns_max]f64, roots: []const u8, outputs: []const abi.Output, into_all: *[columns_max][abi_unknowns]Found) void {
    const values = record.residual_count;
    var staged: [columns_max]f64 = undefined;
    call(device.entriesOf(kind).linearize, card, in, &staged, record.linearize_count);
    for (roots, 0..) |root, column| if (root == column) {
        for (steps, 0..) |h, which| for ([2]f64{ h, -h }, 0..) |shift, side| {
            var moved = in.*;
            for (roots, moved[0..roots.len]) |other, *unknown| {
                if (other == column) unknown.* += shift;
            }
            call(device.entriesOf(kind).residual, card, &moved, &shifted[column][which][side], values);
        };
    };
    var value: usize = 0;
    for (outputs) |of| if (of.plane == .f or of.plane == .q) {
        defer value += 1;
        const plane: abi.Plane = if (of.plane == .f) .g else .c;
        var partials: [abi_unknowns]f64 = @splat(0);
        var declared: [abi_unknowns]bool = @splat(record.floating == 0);
        for (outputs, staged[0..outputs.len]) |output, partial| if (output.plane == plane and output.row == of.row) {
            partials[roots[output.column]] += partial;
            declared[roots[output.column]] = true;
        };
        var largest: f64 = 0;
        for (partials[0..roots.len]) |partial| largest = @max(largest, @abs(partial));
        for (roots, 0..) |root, column| {
            if (root != column or !declared[column]) continue;
            const sides = &shifted[column];
            const coarse = (sides[0][0][value] - sides[0][1][value]) / (2 * steps[0]);
            const fine = (sides[1][0][value] - sides[1][1][value]) / (2 * steps[1]);
            // What rounding of the value itself makes of a difference.
            const rounding = 1e-8 * (@abs(sides[1][0][value]) + @abs(sides[1][1][value]));
            const row = @max(largest, @abs(fine));
            if (!(@abs(coarse - fine) <= 1e-5 * row + rounding)) continue;
            const into = &into_all[value][column];
            into.judged += 1;
            if (@abs(fine - partials[column]) <= 1e-4 * row + rounding) continue;
            const wide = (sides[2][0][value] - sides[2][1][value]) / (2 * steps[2]);
            const off = @abs(wide - partials[column]);
            if (off <= 1e-3 * row + @as(f64, if (plane == .g) 1e-16 else 1e-24)) continue;
            into.wrong += 1;
            const far = if (std.math.isNan(off)) std.math.inf(f64) else off / row;
            if (far > into.furthest) into.* = .{ .judged = into.judged, .wrong = into.wrong, .furthest = far, .staged = partials[column], .slope = wide };
        }
    };
}

/// Runs `entry` on one element: input `c` is `in[c]`, output `k` is written to `out[k]`.
fn call(entry: *const fn (*const abi.Chunk) callconv(.c) void, card: []const f64, in: *const [columns_max]f64, out: *[columns_max]f64, output_count: usize) void {
    var inputs: [columns_max][*]const f64 = undefined;
    var outputs: [columns_max][*]f64 = undefined;
    for (&inputs, in) |*pointer, *value| pointer.* = @ptrCast(value);
    for (outputs[0..output_count], out[0..output_count]) |*pointer, *value| pointer.* = @ptrCast(value);
    entry(&.{ .inputs = &inputs, .outputs = &outputs, .card = card.ptr, .first = 0, .end = 1 });
}
