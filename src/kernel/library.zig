//! A production model's batch through its library: one batch's calls (an
//! optional `limit`, an evaluation, an optional shift) and their column
//! pointers in; the calls run chunk by chunk across the pool, one library
//! call per step and chunk, out. A straight-line kernel computes `width`
//! elements at a time with the bits of one; a model's own entries compute
//! one. The shift is the core's own arithmetic,
//! `kernel.limit.Shift`'s written over the layout record's outputs, so a
//! limited production batch is linearised as a hand-written one is. Every
//! element is computed alone, so the bytes do not depend on the worker
//! count, on the width or on where a chunk starts.
//! Cites: docs/DECISIONS.md L3 (limiting in the device stage) and ML1;
//! `vera_abi` (`Chunk`, the entries' column orders).
//!
//! Contents:
//! - `pub const Entry`: a chunk entry of the library.
//! - `pub const Call = struct`: one library entry and its columns.
//! - `pub const Shift = struct`: the carry of a limited batch's `f` back to the iterate.
//! - `pub const Run = struct`: what one batch runs per chunk.
//! - `pub fn run(pool: *exec.Pool, batch: Run, outputs: u32) void`
//! - `pub fn elementsPerChunk(outputs: u32) usize`: a library chunk's elements.

const std = @import("std");
const assert = std.debug.assert;
const Lanes = @import("core").lanes.Lanes;
const exec = @import("exec");
const abi = @import("device").abi;

/// A chunk entry of the library.
pub const Entry = *const fn (*const abi.Chunk) callconv(.c) void;

/// One library entry and the columns of its chunk.
pub const Call = struct { call: Entry, inputs: [*]const [*]const f64, outputs: [*]const [*]f64 };

/// The carry of a limited batch's `f` back to the iterate: `cells` are its
/// staging columns in `record`'s output order, `iterate` and `point` one
/// column per unknown.
pub const Shift = struct { record: *const abi.Layout, iterate: [*]const [*]const f64, point: [*]const [*]const f64, cells: [*]const [*]f64 };

/// What one production batch runs per chunk, in order: `limit`, the
/// evaluation, `shift`.
pub const Run = struct {
    limit: ?Call = null,
    evaluate: Call,
    shift: ?Shift = null,
    card: [*]const f64,
    /// Elements of every column: instances times lanes.
    count: usize,
    /// Elements a kernel and the shift compute at a time.
    width: exec.Width,
};

/// Runs `batch` across `pool`, one library call per step and chunk of
/// `elementsPerChunk(outputs)` elements, and returns when every output is
/// written. Every element is computed alone, so the chunk length moves no
/// byte. Allocates nothing.
pub fn run(pool: *exec.Pool, batch: Run, outputs: u32) void {
    const per_chunk = elementsPerChunk(outputs);
    const chunk_count = @divCeil(batch.count, per_chunk);
    assert(chunk_count <= std.math.maxInt(u32));
    const Context = struct { batch: *const Run, per_chunk: usize };
    const context: Context = .{ .batch = &batch, .per_chunk = per_chunk };
    pool.run(@intCast(chunk_count), &context, struct {
        fn chunk(chunked: *const Context, index: u32, _: u32) void {
            const shared = chunked.batch;
            const first = @as(usize, index) * chunked.per_chunk;
            const end = @min(shared.count, first + chunked.per_chunk);
            assert(first < end);
            for ([2]?Call{ shared.limit, shared.evaluate }) |step| if (step) |entry| {
                entry.call(&.{ .inputs = entry.inputs, .outputs = entry.outputs, .card = shared.card, .first = first, .end = end, .width = shared.width.lanes() });
            };
            if (shared.shift) |carry| switch (shared.width) {
                inline else => |width| shift(width.lanes(), carry, first, end),
            };
        }
    }.chunk);
}

/// Elements of one library chunk for a model writing `outputs` staged
/// values per element: about 8,192 outputs a chunk, so that a BSIM4 chunk
/// (142 outputs, about 0.9 us an element) is 57 elements, some 50 us of
/// work against the 20 us a sleeping worker takes to wake on this host
/// (research/bottlenecks/logs/pool_bench_idle.tsv); `exec.chunk_len` at
/// most, and whole vectors of the widest width where it holds one, so only
/// a batch's last chunk has elements left over.
pub fn elementsPerChunk(outputs: u32) usize {
    assert(outputs >= 1);
    const widest = 8;
    const wanted = @max(1, 8192 / outputs);
    const per_chunk = if (wanted < widest) wanted else wanted / widest * widest;
    assert(per_chunk <= exec.chunk_len);
    return per_chunk;
}

// ---- private ----

/// `f + g * (x - point)` for elements `first .. end`, `W` at a time and one
/// at a time past the last full group, each row's terms in ascending
/// column order after its own `f`: `kernel.limit.Shift`'s arithmetic,
/// written over the record's outputs. A floating column's step is taken
/// against the reference's, whose partials no output holds.
fn shift(comptime W: usize, carry: Shift, first: usize, end: usize) void {
    const record = carry.record;
    const rows = record.row_count;
    const wide_end = first + (end - first) / W * W;
    for (record.outputs[rows..record.linearize_count], rows..) |output, index| {
        if (output.plane != .g) break;
        const at = for (record.outputs[0..rows], 0..) |row, position| {
            if (row.row == output.row) break position;
        } else unreachable; // every row with a partial stages its current
        const floats = record.floating >> @intCast(output.column) & 1 != 0;
        const term: Term = .{
            .f = carry.cells[at],
            .g = carry.cells[index],
            .iterate = carry.iterate[output.column],
            .point = carry.point[output.column],
            .reference = if (floats) .{ carry.iterate[record.reference], carry.point[record.reference] } else null,
        };
        term.add(W, first, wide_end);
        term.add(1, wide_end, end);
    }
}

/// One partial's share of a row's carry.
const Term = struct {
    f: [*]f64,
    g: [*]const f64,
    iterate: [*]const f64,
    point: [*]const f64,
    /// The reference's iterate and point, for a column that floats with it.
    reference: ?[2][*]const f64,

    fn add(term: Term, comptime W: usize, first: usize, end: usize) void {
        const F = Lanes(f64, W);
        assert((end - first) % W == 0);
        var element = first;
        while (element < end) : (element += W) {
            var step = F.load(term.iterate, element) - F.load(term.point, element);
            if (term.reference) |reference| step -= F.load(reference[0], element) - F.load(reference[1], element);
            F.store(term.f, element, F.load(term.f, element) + F.load(term.g, element) * step);
        }
    }
};
