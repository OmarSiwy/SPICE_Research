//! Production models' batches through their library: each batch's calls (an
//! optional `limit` and an evaluation) and their column pointers in; the
//! calls run across the pool as one run, one library call per step and
//! chunk, out. A straight-line kernel computes `width` elements at a time
//! with the bits of one; a model's own entries compute one. Every element
//! is computed alone, so the bytes do not depend on the worker count, on
//! the width or on where a chunk starts. Elements of several cards of one
//! kernel go four at a time, each lane with its own card's constants (`mixture.zig`).
//! Cites: docs/DECISIONS.md L3 (limiting in the device stage), ML1 and UC2;
//! `model_abi` (`Chunk`, the entries' column orders).
//!
//! Contents:
//! - `pub const Entry`: a chunk entry of the library.
//! - `pub const Call = struct`: one library entry and its columns.
//! - `pub const Mixed = struct`: which card each element of a run has, where they have several.
//! - `pub const Run = struct`: what one batch runs per chunk, and what an element of it costs.
//! - `pub fn run(pool: *exec.Pool, batches: []const Run) void`
//! - `pub inline fn chunk(batch: *const Run, first: usize, end: usize) void`: a range of one batch on the caller's thread.
//! - `pub fn elementsPerChunk(outputs: u32) usize`: a library chunk's elements.

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const abi = @import("device").abi;
const moved = @import("moved.zig");
const mixture_file = @import("mixture.zig");
const Mixture = mixture_file.Mixture;

/// A chunk entry of the library.
pub const Entry = *const fn (*const abi.Chunk) callconv(.c) abi.Flags;

/// One library entry and the columns of its chunk.
pub const Call = struct { call: Entry, inputs: [*]const [*]const f64, outputs: [*]const [*]f64 };

/// Elements of a batch of several cards: what the cards differ in, and of which each element is.
pub const Mixed = struct {
    /// Null where every element has the run's card: `first` and `lanes` are then not read.
    mixture: ?*const Mixture = null,
    /// Element `k` of the run's columns is element `elements[k]` of the batch where they were taken together, else `first + k`.
    first: usize = undefined,
    elements: ?[*]const u32 = null,
    lanes: u32 = undefined,

    fn partOf(mixed: *const Mixed, at: usize) u32 {
        const element = if (mixed.elements) |taken| taken[at] else mixed.first + at;
        return mixed.mixture.?.part_of[if (mixed.lanes == 1) element else element / mixed.lanes];
    }

    /// The table kept for the vector that starts at `at`, if there is one.
    fn kept(mixed: *const Mixed, at: usize) ?[*]const @Vector(mixture_file.width, f64) {
        return if (mixed.elements == null and mixed.lanes == 1) mixed.mixture.?.kept(mixed.first + at) else null;
    }
};

/// What one production batch runs per chunk: `limit`, then the evaluation.
pub const Run = struct {
    limit: ?Call = null,
    evaluate: Call,
    /// The iterate a limited evaluation carries its currents back to, and
    /// the columns outputs of merged unknowns share (`abi.Chunk`).
    iterate: ?[*]const [*]const f64 = null,
    places: ?[*]const u16 = null,
    /// Where to say which lanes the evaluated points left their iterate in; needs `iterate`.
    moved: ?moved.Flags = null,
    /// The card of every element, or of the first where `mixed` says which each has.
    card: [*]const f64,
    mixed: Mixed = .{},
    /// Elements of every column: instances times lanes.
    count: usize,
    /// Elements a kernel computes at a time.
    width: exec.Width,
    /// The staged values its model writes an element, which stand for its cost.
    outputs: u32,

    /// The vectors that hold its elements, the last perhaps in part.
    fn vectors(batch: Run) u64 {
        return @divCeil(batch.count, widest);
    }
};

/// The elements of the widest vector.
const widest = 8;

/// The least cost of a piece, in outputs of a whole vector: BSIM4's kernel
/// has 19, so three of its vectors are the least that two workers share. Of
/// 48, 24 and 12, the 24 is best without a loss: over 14 circuits of 2 to 48
/// transistors on four workers 0.93, 0.84 and 0.83 of the time of one, the
/// last with two circuits 6 and 9% slower (docs/DECISIONS.md KR9).
const worth_a_meeting = 24;

/// One run's batches, their cost together, and the pieces it is cut into.
const Cut = struct {
    batches: []const Run,
    total: u64,
    pieces: u32,

    /// The vectors whose cost begins in piece `index`, batch by batch, in the library's own chunks.
    fn piece(cut: *const Cut, index: u32, _: u32) void {
        assert(index < cut.pieces);
        const from = cut.total * index / cut.pieces;
        const until = cut.total * (index + 1) / cut.pieces;
        var before: u64 = 0;
        for (cut.batches) |*batch| {
            const past = before + batch.vectors() * batch.outputs;
            // A batch that lies whole in the piece, as every one does on one worker, is cut without a division.
            const end = if (until >= past) batch.count else @min(batch.count, @divCeil(until -| before, batch.outputs) * widest);
            var at = if (from <= before) 0 else @divCeil(from - before, batch.outputs) * widest;
            before = past;
            const per_chunk = elementsPerChunk(batch.outputs);
            while (at < end) : (at += per_chunk) chunk(batch, at, @min(end, at + per_chunk));
        }
    }
};

/// Runs `batches` across `pool` as one run and returns when every output is
/// written: their vectors, one batch behind the other, are cut into as many
/// pieces of like cost as there are workers, or into fewer where a piece
/// would not be worth a meeting. Every element is computed alone, at any
/// width, so no byte depends on where it is cut
/// (docs/DECISIONS.md KR9). One worker calls the library as if nothing were
/// shared. Allocates nothing.
pub fn run(pool: *exec.Pool, batches: []const Run) void {
    var total: u64 = 0;
    for (batches) |batch| total += batch.vectors() * batch.outputs;
    if (total == 0) return;
    const pieces: u32 = @intCast(std.math.clamp(total / worth_a_meeting, 1, pool.workerCount()));
    // One piece, as on one worker, is run here: its bounds are then known, and nothing is divided.
    if (pieces == 1) return Cut.piece(&.{ .batches = batches, .total = total, .pieces = 1 }, 0, 0);
    pool.run(pieces, &Cut{ .batches = batches, .total = total, .pieces = pieces }, Cut.piece);
}

/// Elements `first .. end` of `batch`: its limit, what the limit moved, its evaluation. Allocates nothing.
/// Inline, as `moved.mark` is: a circuit of a few transistors makes a call for each. Asserts that there is one.
pub inline fn chunk(batch: *const Run, first: usize, end: usize) void {
    assert(first < end);
    if (batch.mixed.mixture != null) return chunkMixed(batch, first, end);
    const width: u32 = batch.width.lanes();
    if (batch.limit) |limit| _ = limit.call(&.{ .inputs = limit.inputs, .outputs = limit.outputs, .card = batch.card, .first = first, .end = end, .width = width });
    const evaluate = batch.evaluate;
    // An evaluation's first inputs are the point's unknowns.
    if (batch.moved) |flags| _ = moved.mark(flags, batch.iterate.?, evaluate.inputs, first, end);
    _ = evaluate.call(&.{ .inputs = evaluate.inputs, .outputs = evaluate.outputs, .card = batch.card, .first = first, .end = end, .width = width, .iterate = batch.iterate, .places = batch.places });
}

/// Elements of one library call for a model writing `outputs` staged values
/// an element: about 8,192 outputs, 424 transistors with BSIM4's kernel (19
/// outputs), so that a piece of many is limited and evaluated range by range,
/// each while its columns are near. `exec.chunk_len` at most, and whole
/// vectors of the widest width where it holds one, so only a batch's last
/// call has elements left over.
pub fn elementsPerChunk(outputs: u32) usize {
    assert(outputs >= 1);
    const wanted = @max(1, 8192 / outputs);
    const per_chunk = if (wanted < widest) wanted else wanted / widest * widest;
    assert(per_chunk <= exec.chunk_len);
    return per_chunk;
}

// ---- private ----

/// `chunk` of elements of several cards: a vector at a time over a table by lane, or, where no constant of the kernel
/// differs, as if all had the first card. Apart, for few batches have several cards.
noinline fn chunkMixed(batch: *const Run, first: usize, end: usize) void {
    const mixed = &batch.mixed;
    const mixture = mixed.mixture.?;
    if (mixture.limits_by_card) limitByCard(batch, first, end);
    if (mixture.which.len == 0) {
        var alike = batch.*;
        alike.mixed = .{};
        if (mixture.limits_by_card) alike.limit = null;
        return chunk(&alike, first, end);
    }
    if (mixed.kept(first) != null) vectors(batch, first, end, null) else filled(batch, first, end);
    if (batch.moved) |flags| _ = moved.mark(flags, batch.iterate.?, batch.evaluate.inputs, first, end);
}

/// The vectors of a batch that keeps no table. Apart, for the 32 KB of one on the stack would push whatever a small circuit calls into pages it had not touched.
noinline fn filled(batch: *const Run, first: usize, end: usize) void {
    var table: mixture_file.Table = undefined;
    batch.mixed.mixture.?.spread(&table);
    vectors(batch, first, end, &table);
}

/// Elements `first .. end`, four at a time, over the tables kept or over `table`, which is filled for each four.
inline fn vectors(batch: *const Run, first: usize, end: usize, table: ?*mixture_file.Table) void {
    const mixed = &batch.mixed;
    const mixture = mixed.mixture.?;
    const evaluate = batch.evaluate;
    var at = first;
    while (at < end) : (at += mixture_file.width) {
        const until = @min(end, at + mixture_file.width);
        // One left over goes with its own card, where it is whole: the kernel then takes it alone, at width 1.
        const is_alone = until - at == 1 and mixture.parts[mixed.partOf(at)].moved.which.len == 0;
        const constants: ?[*]const @Vector(mixture_file.width, f64) = if (is_alone) null else if (table) |own| made: {
            var parts: [mixture_file.width]u32 = undefined;
            for (&parts, at..) |*part, element| part.* = mixed.partOf(@min(element, until - 1));
            mixture.fill(own, parts);
            break :made own;
        } else mixed.kept(at);
        const card = if (is_alone) mixture.parts[mixed.partOf(at)].card.ptr else batch.card;
        const chunk_of: abi.Chunk = .{ .inputs = evaluate.inputs, .outputs = evaluate.outputs, .card = card, .first = at, .end = until, .width = mixture_file.width, .iterate = batch.iterate, .places = batch.places, .mixed = constants };
        if (batch.limit) |limit| if (!mixture.limits_by_card) {
            var point = chunk_of;
            point.inputs = limit.inputs;
            point.outputs = limit.outputs;
            point.iterate = null;
            _ = limit.call(&point);
        };
        _ = evaluate.call(&chunk_of);
    }
}

/// The limit of elements `first .. end` by a model that reads its card: an element at a time, as the model takes them anyway.
fn limitByCard(batch: *const Run, first: usize, end: usize) void {
    const limit = batch.limit orelse return;
    const mixed = &batch.mixed;
    for (first..end) |element| {
        _ = limit.call(&.{ .inputs = limit.inputs, .outputs = limit.outputs, .card = mixed.mixture.?.parts[mixed.partOf(element)].card.ptr, .first = element, .end = element + 1 });
    }
}

// ---- tests ----

const testing = std.testing;

test "run computes every element of every batch once, at whole vectors, for any worker count" {
    // Oracle: counting. Each call adds one to its elements of a plane of its
    // batch, so a gap leaves a zero, an overlap a two; and a call that starts
    // inside a vector would leave elements over in the middle of a batch.
    const Count = struct {
        fn call(chunk_of: *const abi.Chunk) callconv(.c) abi.Flags {
            assert(chunk_of.first % widest == 0);
            for (chunk_of.outputs[0][chunk_of.first..chunk_of.end]) |*seen| seen.* += 1;
            return .{};
        }
    };
    const none = [0][*]const f64{};
    // Cards smaller than a vector, of one element, of whole vectors, past a
    // library chunk (424 at 19 outputs), and models of unlike cost.
    const sizes = [_]usize{ 25, 1, 24, 8, 1000, 3, 14 };
    const costs = [_]u32{ 19, 142, 19, 2, 19, 1000, 45 };
    for ([_]u32{ 1, 2, 3, 4, 7, 16 }) |workers| {
        var pool: exec.Pool = try .init(testing.allocator, testing.io, workers);
        defer pool.deinit(testing.allocator);
        for (1..sizes.len + 1) |used| {
            var seen: [sizes.len][1000]f64 = @splat(@splat(0));
            var outputs: [sizes.len][1][*]f64 = undefined;
            var batches: [sizes.len]Run = undefined;
            for (&batches, &outputs, &seen, sizes, costs) |*batch, *output, *plane, size, cost| {
                output.* = .{plane};
                batch.* = .{ .evaluate = .{ .call = Count.call, .inputs = &none, .outputs = output }, .card = &.{}, .count = size, .width = .w8, .outputs = cost };
            }
            run(&pool, batches[0..used]);
            for (seen, sizes, 0..) |plane, size, index| {
                for (plane, 0..) |times, element| try testing.expectEqual(@as(f64, if (index < used and element < size) 1 else 0), times);
            }
        }
    }
}
