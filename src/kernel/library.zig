//! A production model's batch through its library: one batch's calls (an
//! optional `limit` and an evaluation) and their column pointers in; the
//! calls run chunk by chunk across the pool, one library call per step and
//! chunk, out. A straight-line kernel computes `width` elements at a time
//! with the bits of one; a model's own entries compute one. Every element
//! is computed alone, so the bytes do not depend on the worker count, on
//! the width or on where a chunk starts.
//! Cites: docs/DECISIONS.md L3 (limiting in the device stage) and ML1;
//! `vera_abi` (`Chunk`, the entries' column orders).
//!
//! Contents:
//! - `pub const Entry`: a chunk entry of the library.
//! - `pub const Call = struct`: one library entry and its columns.
//! - `pub const Run = struct`: what one batch runs per chunk.
//! - `pub fn run(pool: *exec.Pool, batch: Run, outputs: u32) void`
//! - `pub fn elementsPerChunk(outputs: u32) usize`: a library chunk's elements.

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const abi = @import("device").abi;

/// A chunk entry of the library.
pub const Entry = *const fn (*const abi.Chunk) callconv(.c) void;

/// One library entry and the columns of its chunk.
pub const Call = struct { call: Entry, inputs: [*]const [*]const f64, outputs: [*]const [*]f64 };

/// What one production batch runs per chunk: `limit`, then the evaluation.
pub const Run = struct {
    limit: ?Call = null,
    evaluate: Call,
    /// The iterate a limited evaluation carries its currents back to, and
    /// the columns outputs of merged unknowns share (`abi.Chunk`).
    iterate: ?[*]const [*]const f64 = null,
    places: ?[*]const u16 = null,
    card: [*]const f64,
    /// Elements of every column: instances times lanes.
    count: usize,
    /// Elements a kernel computes at a time.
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
            const width: u32 = shared.width.lanes();
            if (shared.limit) |limit| limit.call(&.{ .inputs = limit.inputs, .outputs = limit.outputs, .card = shared.card, .first = first, .end = end, .width = width });
            const evaluate = shared.evaluate;
            evaluate.call(&.{ .inputs = evaluate.inputs, .outputs = evaluate.outputs, .card = shared.card, .first = first, .end = end, .width = width, .iterate = shared.iterate, .places = shared.places });
        }
    }.chunk);
}

/// Elements of one library chunk for a model writing `outputs` staged
/// values per element: about 8,192 outputs a chunk. A BSIM4 chunk without a
/// kernel (45 to 142 outputs, about 0.9 us an element) is 176 to 56
/// elements, 50 us of work and up; with the bench kernel (19 outputs, about
/// 0.09 us) 424 elements, some 38 us, against the 20 us a sleeping worker
/// takes to wake on this host (research/bottlenecks/logs/pool_bench_idle.tsv).
/// `exec.chunk_len` at most, and whole vectors of the widest width where it
/// holds one, so only a batch's last chunk has elements left over.
pub fn elementsPerChunk(outputs: u32) usize`: a library chunk's elements.

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const abi = @import("device").abi;

/// A chunk entry of the library.
pub const Entry = *const fn (*const abi.Chunk) callconv(.c) void;

/// One library entry and the columns of its chunk.
pub const Call = struct { call: Entry, inputs: [*]const [*]const f64, outputs: [*]const [*]f64 };

/// What one production batch runs per chunk: `limit`, then the evaluation.
pub const Run = struct {
    limit: ?Call = null,
    evaluate: Call,
    /// The iterate a limited evaluation carries its currents back to, and
    /// the columns outputs of merged unknowns share (`abi.Chunk`).
    iterate: ?[*]const [*]const f64 = null,
    places: ?[*]const u16 = null,
    card: [*]const f64,
    /// Elements of every column: instances times lanes.
    count: usize,
    /// Elements a kernel computes at a time.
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
            const width: u32 = shared.width.lanes();
            if (shared.limit) |limit| limit.call(&.{ .inputs = limit.inputs, .outputs = limit.outputs, .card = shared.card, .first = first, .end = end, .width = width });
            const evaluate = shared.evaluate;
            evaluate.call(&.{ .inputs = evaluate.inputs, .outputs = evaluate.outputs, .card = shared.card, .first = first, .end = end, .width = width, .iterate = shared.iterate, .places = shared.places });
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
