//! A production model's batch through its library: one batch's calls (an
//! optional `limit`, an evaluation, an optional shift) and their column
//! pointers in; the calls run chunk by chunk across the pool, one library
//! call per step and chunk, out. An evaluation at width 4 or 8 is the
//! library's wide entry, which groups each chunk's points by the region
//! signature they left last (`regions`) and runs VerA's batch family on
//! them, 4 or 8 points per call; widths 1 and 2 are its one-point entry,
//! the bitwise oracle of the others. The shift is the core's own
//! arithmetic, `kernel.limit.Shift`'s written over the layout record's
//! outputs, so a limited production batch is linearised as a hand-written
//! one is. Every element is computed as if alone, so the bytes depend
//! neither on the worker count, nor on where a chunk starts, nor on the width.
//! Cites: docs/DECISIONS.md L3 (limiting in the device stage), ML1 and
//! VW1 to VW3; `vera_abi` (`Chunk`, the entries' column orders).
//!
//! Contents:
//! - `pub const Call = struct`: one library entry and its columns.
//! - `pub const Shift = struct`: the carry of a limited batch's `f` back to the iterate.
//! - `pub const Run = struct`: what one batch runs per chunk.
//! - `pub fn run(pool: *exec.Pool, batch: Run, outputs: u32) void`
//! - `pub fn evaluation(entries: *const abi.Entries, mode: Mode, width: exec.Width) Entry`: the entry of one mode at one width.
//! - `pub fn groups(width: exec.Width) bool`: whether that entry groups points by region.
//! - `pub fn elementsPerChunk(outputs: u32) usize`: a library chunk's elements.

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const abi = @import("device").abi;

/// A chunk entry of the library.
pub const Entry = *const fn (*const abi.Chunk) callconv(.c) void;

/// Which outputs an evaluation writes: `linearize` or `residual`.
pub const Mode = enum { linearize, residual };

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
    /// Per element, its region signature, which a wide evaluation reads
    /// and rewrites; null for an entry that groups nothing.
    regions: ?[*]u16 = null,
};

/// Runs `batch` across `pool`, one library call per step and chunk of
/// `elementsPerChunk(outputs)` elements, and returns when every output is
/// written. Every element is computed alone, so the chunk length moves no
/// byte. Allocates nothing.
pub fn run(pool: *exec.Pool, batch: Run, outputs: u32) void {
    const per_chunk = elementsPerChunk(outputs) * @as(usize, if (batch.regions != null) wide_chunks else 1);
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
            if (shared.limit) |limit| limit.call(&.{ .inputs = limit.inputs, .outputs = limit.outputs, .card = shared.card, .first = first, .end = end });
            const evaluate = shared.evaluate;
            evaluate.call(&.{ .inputs = evaluate.inputs, .outputs = evaluate.outputs, .card = shared.card, .first = first, .end = end, .regions = shared.regions });
            if (shared.shift) |carry| shift(carry, first, end);
        }
    }.chunk);
}

/// Whether the library's entries at `width` group points by region: they
/// read and write a batch's region column (`Run.regions`).
pub fn groups(width: exec.Width) bool {
    return width == .w4 or width == .w8;
}

/// The library's entry of `mode` at `width`: the wide entry at 4 and 8
/// points per call, the one-point entry at 1 and 2 (no 2-point entry is
/// compiled; the bits are the same at every width).
pub fn evaluation(entries: *const abi.Entries, mode: Mode, width: exec.Width) Entry {
    const entry = switch (mode) {
        .linearize => switch (width) {
            .w1, .w2 => entries.linearize,
            .w4 => entries.linearize_w4,
            .w8 => entries.linearize_w8,
        },
        .residual => switch (width) {
            .w1, .w2 => entries.residual,
            .w4 => entries.residual_w4,
            .w8 => entries.residual_w8,
        },
    };
    assert(@intFromPtr(entry) != 0);
    return entry;
}

/// How many of `elementsPerChunk`'s chunks one chunk of a grouping
/// evaluation holds: a wide entry groups the points of one chunk, so a
/// larger one finds more points that share a region, at about the work of
/// one chunk (a point costs a half to a third of one alone).
const wide_chunks = 2;

/// Elements of one library chunk for a model writing `outputs` staged
/// values per element: about 8,192 outputs a chunk, so that a BSIM4 chunk
/// (142 outputs, about 0.9 us an element) is 57 elements, some 50 us of
/// work against the 20 us a sleeping worker takes to wake on this host
/// (research/bottlenecks/logs/pool_bench_idle.tsv); `exec.chunk_len` at most.
pub fn elementsPerChunk(outputs: u32) usize {
    assert(outputs >= 1);
    const per_chunk = @max(1, 8192 / outputs);
    assert(per_chunk <= exec.chunk_len);
    return per_chunk;
}

// ---- private ----

/// `f + g * (x - point)` for elements `first .. end`, each row's terms in
/// ascending column order after its own `f`: `kernel.limit.Shift`'s
/// arithmetic, written over the record's outputs.
fn shift(carry: Shift, first: usize, end: usize) void {
    const record = carry.record;
    const rows = record.row_count;
    for (record.outputs[rows..record.linearize_count], rows..) |output, index| {
        if (output.plane != .g) break;
        const at = for (record.outputs[0..rows], 0..) |row, position| {
            if (row.row == output.row) break position;
        } else unreachable;
        const f = carry.cells[at];
        const g = carry.cells[index];
        const x = carry.iterate[output.column];
        const p = carry.point[output.column];
        for (first..end) |element| f[element] = f[element] + g[element] * (x[element] - p[element]);
    }
}
