//! Production-model evaluation per element at each width: one model's card
//! and two sets of operating points in; nanoseconds per element of the
//! library's `linearize` and `residual` entries at widths 1, 4 and 8 out,
//! one TSV row per entry, width, set and order on standard output. The
//! entries run as the core calls them: chunk by chunk of the core's chunk
//! length (`kernel.library.elementsPerChunk`), each wide chunk grouped by
//! the regions the previous call left (`sorted`), or every chunk in
//! element order with no regions (`unsorted`). The sets: `dc`, every
//! terminal uniform over the supply with the bulk on its rail, as an
//! operating point's iterates spread; `logic`, 85% of the points at rail
//! combinations with 20 mV of jitter and 15% uniform, as a transient of
//! logic sits (round 4's `logic` set).
//! Cites: research/bottlenecks/eval/eval_bench.zig (the harness it
//! follows); round 4 `models` REPORT.md section 4 (the bias sets).

const std = @import("std");
const abi = @import("vera_abi");
const V = @import("generated");
const options = @import("options");
const evaluation = @import("vera/evaluate.zig");
const cards = @import("vera/card.zig");
const tables = @import("vera/tables.zig");

const T = tables.Tables(V);
const E = evaluation.Evaluation(V);
const C = cards.Card(V);
const n = T.unknown_count;

/// Elements of each set: about a 4k-transistor batch.
const element_count = 4096;
/// Timed passes over the set; the best is reported.
const repeats = 9;
/// The core's chunk: about 8,192 staged outputs (`kernel.library.elementsPerChunk`),
/// twice that for an entry that groups points (`wide_chunks`).
const chunk_len: usize = @max(1, 8192 / T.outputs.len);
const wide_chunk_len: usize = 1 * chunk_len;

const Entry = *const fn (*const abi.Chunk) callconv(.c) void;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const card_words = try gpa.alignedAlloc(f64, .of(V.Model), T.word_count);
    C.initialize(card_words.ptr);
    for (options.card.parameters) |p| try ok(C.set(card_words.ptr, p.name.ptr, p.name.len, p.value));
    for (options.geometry) |p| try ok(C.set(card_words.ptr, p.name.ptr, p.name.len, p.value));
    try ok(C.finish(card_words.ptr));
    var roots: [n]u8 = undefined;
    C.collapse(card_words.ptr, &roots);

    const layout = tables.layout(V, "model");
    const inputs = try gpa.alloc([]f64, n + T.value_count);
    for (inputs) |*column| column.* = try gpa.alloc(f64, element_count);
    for (0..T.value_count) |k| @memset(inputs[n + k], if (k < T.instance_fields.len) layout.field_defaults[k] else layout.state_defaults[k - T.instance_fields.len]);
    const outputs = try gpa.alloc([]f64, T.outputs.len);
    for (outputs) |*column| column.* = try gpa.alloc(f64, element_count);
    const input_pointers = try gpa.alloc([*]const f64, inputs.len);
    for (input_pointers, inputs) |*p, column| p.* = column.ptr;
    const output_pointers = try gpa.alloc([*]f64, outputs.len);
    for (output_pointers, outputs) |*p, column| p.* = column.ptr;
    const regions = try gpa.alloc(u16, element_count);

    const stdout = std.Io.File.stdout();
    var buffer: [4096]u8 = undefined;
    var writer = stdout.writer(init.io, &buffer);
    const out = &writer.interface;
    try out.print("# model {s} unknowns {d} outputs {d} batched {} chunk {d}\nentry\twidth\tset\torder\tns_per_element\tshare_alone\n", .{ options.name, n, T.outputs.len, T.batched, chunk_len });

    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    for ([_][]const u8{ "dc", "logic", "same" }) |set| {
        for (0..element_count) |element| {
            var point: [n]f64 = undefined;
            const logic = std.mem.eql(u8, set, "logic") and random.float(f64) < 0.85;
            const same = std.mem.eql(u8, set, "same");
            for (&point, 0..) |*value, unknown| {
                const level = if (same) 0.3 + 0.2 * @as(f64, @floatFromInt(unknown)) + 1e-9 * random.float(f64) else if (logic) (if (random.boolean()) options.supply else 0) + 0.02 * (random.float(f64) - 0.5) else random.float(f64) * options.supply;
                value.* = if (unknown < T.terminal_count) options.sign * level else 0;
            }
            if (T.terminal_count >= 4) point[3] = if (options.sign > 0) 0 else -options.supply;
            for (&point, 0..) |*value, unknown| if (unknown >= T.terminal_count) {
                value.* = point[roots[unknown]];
            };
            for (point, 0..) |value, unknown| inputs[unknown][element] = value;
        }
        const Case = struct { name: []const u8, width: u8, entry: Entry, sorted: bool };
        for ([_]Case{
            .{ .name = "linearize", .width = 1, .entry = E.linearize, .sorted = false },
            .{ .name = "linearize", .width = 4, .entry = E.linearizeW4, .sorted = false },
            .{ .name = "linearize", .width = 4, .entry = E.linearizeW4, .sorted = true },
            .{ .name = "linearize", .width = 8, .entry = E.linearizeW8, .sorted = true },
            .{ .name = "residual", .width = 1, .entry = E.residual, .sorted = false },
            .{ .name = "residual", .width = 4, .entry = E.residualW4, .sorted = true },
            .{ .name = "residual", .width = 8, .entry = E.residualW8, .sorted = true },
        }) |case| {
            @memset(regions, 0);
            const r: ?[*]u16 = if (case.sorted) regions.ptr else null;
            pass(case.entry, input_pointers, output_pointers, card_words.ptr, r);
            var best: u64 = std.math.maxInt(u64);
            for (0..repeats) |_| {
                const start = std.Io.Timestamp.now(init.io, .awake);
                pass(case.entry, input_pointers, output_pointers, card_words.ptr, r);
                const stop = std.Io.Timestamp.now(init.io, .awake);
                best = @min(best, @as(u64, @intCast(start.durationTo(stop).toNanoseconds())));
            }
            std.mem.doNotOptimizeAway(outputs[0][element_count / 2]);
            const per: f64 = @as(f64, @floatFromInt(best)) / element_count;
            try out.print("{s}\t{d}\t{s}\t{s}\t{d:.1}\t{d:.2}\n", .{ case.name, case.width, set, if (case.sorted) "sorted" else "unsorted", per, signaturesPerGroup(regions, case.width, case.sorted) });
        }
    }
    try out.flush();
}

/// One pass of `entry` over every element, chunk by chunk as the core cuts them.
fn pass(entry: Entry, inputs: []const [*]const f64, outputs: []const [*]f64, card: [*]const f64, regions: ?[*]u16) void {
    const length: usize = if (regions != null) wide_chunk_len else chunk_len;
    var first: usize = 0;
    while (first < element_count) : (first += length) {
        entry(&.{ .inputs = inputs.ptr, .outputs = outputs.ptr, .card = card, .first = first, .end = @min(element_count, first + length), .regions = regions });
    }
}

/// The share of the points a sorted wide entry runs one at a time, as it
/// groups them: each chunk's points of a known region that fill no group.
fn signaturesPerGroup(regions: []const u16, width: u8, sorted: bool) f64 {
    if (width == 1 or !sorted) return 0;
    var alone: usize = 0;
    var first: usize = 0;
    while (first < element_count) : (first += wide_chunk_len) {
        const end = @min(element_count, first + wide_chunk_len);
        var keys: [wide_chunk_len]u16 = undefined;
        const chunk = keys[0 .. end - first];
        @memcpy(chunk, regions[first..end]);
        std.mem.sort(u16, chunk, {}, std.sort.asc(u16));
        var at: usize = 0;
        while (at < chunk.len) {
            var stop = at + 1;
            while (stop < chunk.len and chunk[stop] == chunk[at]) stop += 1;
            if (chunk[at] != 0) alone += (stop - at) % width;
            at = stop;
        }
    }
    return @as(f64, @floatFromInt(alone)) / element_count;
}

fn ok(status: abi.Status) !void {
    if (status != .ok) return error.CardRefused;
}
