//! The CPU run of a kernel body: host columns and parameters in, the body
//! applied to every element out, at a SIMD width chosen per batch and across
//! the pool. The range is cut into chunks of `chunk_len` elements whatever
//! the worker count, the body runs at the chosen width inside a chunk and at
//! width 1 on the tail of the last chunk, so which elements take the scalar
//! path depends only on the element count.
//! Cites: build brief 3 (toolchain item 2: a concrete scalar loop does not
//! vectorize on Zig 0.17.1, a body generic over the lane family does) and
//! 4.3; docs/ARCHITECTURE.md section 6.1 (the kernel contract).
//!
//! Contents:
//! - `pub const chunk_len: u32`: elements per chunk.
//! - `pub const Width = enum(u8)`: the SIMD widths a body is instantiated at.
//!     - `pub fn lanes(width: Width) u8`, `pub fn built(width: Width) Built`
//! - `pub const width_suggested: Width`: the target's preferred width for `f64`.
//! - `pub fn HostArgs(comptime K: type) type`: the columns and parameters of one run.
//! - `pub inline fn mapRange(comptime K: type, comptime W: usize, inputs, outputs, params: K.Params, first: usize, end: usize) void`: one chunk of `map`.
//! - `pub fn map(comptime K: type, pool: *Pool, width: Width, args: HostArgs(K)) void`
//! - `pub fn copy(pool: *Pool, from: []const f64, into: []f64) void`: a plane copied in `map`'s chunks.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const Lanes = @import("core").lanes.Lanes;
const Pool = @import("pool.zig").Pool;

/// Elements per chunk. A multiple of every `Width`, so only the last chunk
/// of a run has a width-1 tail.
pub const chunk_len: u32 = 4096;

/// The SIMD widths a kernel body is instantiated at. The machine file picks
/// one per kernel; the choice is one switch per batch.
pub const Width = enum(u8) {
    w1 = 1,
    w2 = 2,
    w4 = 4,
    w8 = 8,

    /// The lane count of this width.
    pub fn lanes(width: Width) u8 {
        return @backingInt(width);
    }

    /// The width as one that this program holds, for the switch that instantiates a body: a narrower
    /// one becomes the narrowest there is, since a width changes no result.
    pub fn built(width: Width) Built {
        return @fromBackingInt(@max(@backingInt(width), @typeInfo(Built).@"enum".field_values[0]));
    }
};

/// The width the compile target prefers for `f64`, for callers with no
/// machine file yet. On an AVX-512 Xeon this is `w4`: LLVM prefers 256-bit
/// vectors there.
pub const width_suggested: Width = @fromBackingInt(@min(8, std.simd.suggestVectorLength(f64) orelse 1));

/// The widths a program holds: not those under the vector of a host that has a wider one, which were a fifth of its code and
/// nobody's choice. Tests hold every width to one lane's bits, so they have them all.
const Built = if (builtin.is_test or builtin.mode == .debug or @backingInt(width_suggested) < 4) Width else enum(u8) {
    w4 = 4,
    w8 = 8,

    pub fn lanes(width: @This()) u8 {
        return @backingInt(width);
    }
};

/// The columns and parameters of one run of kernel `K` over host memory.
/// Every column has the same length. An output column may be the very same
/// slice as an input column; any other overlap is a bug.
pub fn HostArgs(comptime K: type) type {
    return struct {
        inputs: [K.input_count][]const K.Scalar,
        outputs: [K.output_count][]K.Scalar,
        params: K.Params,
    };
}

/// Applies `K.body` to every element of `args` at `width`, across `pool`,
/// and returns when every output element is written. The result does not
/// depend on the pool's worker count; it does not depend on `width` either
/// when the body is exact per lane, which the kernel's width-1 test proves.
/// Allocates nothing.
/// Asserts that all columns have the same length.
pub fn map(comptime K: type, pool: *Pool, width: Width, args: HostArgs(K)) void {
    const count = elementCount(K, args);
    if (count == 0) return;
    switch (width.built()) {
        inline else => |w| mapAt(K, comptime w.lanes(), pool, args, count),
    }
}

/// Applies `K.body` at width `W` to elements `first .. end` of the columns:
/// the loop of one chunk of `map`, which the codegen probe pins.
/// Asserts that the range is a whole number of `W`-wide steps.
pub inline fn mapRange(
    comptime K: type,
    comptime W: usize,
    inputs: [K.input_count][]const K.Scalar,
    outputs: [K.output_count][]K.Scalar,
    params: K.Params,
    first: usize,
    end: usize,
) void {
    const F = Lanes(K.Scalar, W);
    // A production model's kernel has hundreds of columns, each a step of the loops below.
    @setEvalBranchQuota(100_000);
    assert(first <= end);
    assert((end - first) % W == 0);
    var element = first;
    while (element < end) : (element += W) {
        var in: [K.input_count]F.V = undefined;
        inline for (&in, inputs) |*value, column| value.* = F.load(column, element);
        const out = K.body(F, in, params);
        inline for (out, outputs) |value, column| F.store(column, element, value);
    }
}

comptime {
    for (std.enums.values(Width)) |width| assert(chunk_len % width.lanes() == 0);
    assert(@typeInfo(Width).@"enum".field_names.len == 4);
}

/// Copies `from` into `into` in the chunks of `map`, so that a worker writes the stretch it reads in the runs around this
/// one: a serial copy of a plane of half a megabyte costs four workers what it costs one. Allocates nothing. Asserts one length.
pub fn copy(pool: *Pool, from: []const f64, into: []f64) void {
    assert(from.len == into.len);
    const Context = struct { from: []const f64, into: []f64 };
    pool.run(@intCast(@divCeil(from.len, chunk_len)), &Context{ .from = from, .into = into }, struct {
        fn chunk(shared: *const Context, index: u32, _: u32) void {
            const first = @as(usize, index) * chunk_len;
            const count = @min(shared.from.len - first, chunk_len);
            @memcpy(shared.into[first..][0..count], shared.from[first..][0..count]);
        }
    }.chunk);
}

// ---- private ----

/// The common length of every column of `args`.
fn elementCount(comptime K: type, args: HostArgs(K)) usize {
    comptime assert(K.input_count + K.output_count >= 1);
    const count = if (K.output_count > 0) args.outputs[0].len else args.inputs[0].len;
    for (args.inputs) |column| assert(column.len == count);
    for (args.outputs) |column| assert(column.len == count);
    return count;
}

/// `map` at the comptime width `W`.
fn mapAt(comptime K: type, comptime W: usize, pool: *Pool, args: HostArgs(K), count: usize) void {
    const Context = struct { args: HostArgs(K), count: usize };
    const chunk_count = @divCeil(count, chunk_len);
    assert(chunk_count <= std.math.maxInt(u32));
    const context: Context = .{ .args = args, .count = count };
    pool.run(@intCast(chunk_count), &context, struct {
        fn chunk(shared: *const Context, index: u32, _: u32) void {
            const inputs = shared.args.inputs;
            const outputs = shared.args.outputs;
            const params = shared.args.params;
            const first = @as(usize, index) * chunk_len;
            const end = @min(shared.count, first + chunk_len);
            assert(first < end);
            const wide_end = first + (end - first) / W * W;
            mapRange(K, W, inputs, outputs, params, first, wide_end);
            mapRange(K, 1, inputs, outputs, params, wide_end, end);
        }
    }.chunk);
}

// ---- tests ----

test "copy writes every entry once, whatever the length and the workers" {
    // Oracle: the source; a guard behind it stays as it was.
    const testing = std.testing;
    const gpa = testing.allocator;
    for ([_]u32{ 1, 3 }) |workers| {
        var pool: Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        for ([_]usize{ 0, 1, chunk_len - 1, chunk_len, chunk_len + 1, 3 * chunk_len + 5 }) |count| {
            const from = try gpa.alloc(f64, count);
            defer gpa.free(from);
            const into = try gpa.alloc(f64, count + 1);
            defer gpa.free(into);
            for (from, 0..) |*value, k| value.* = @floatFromInt(k + 1);
            @memset(into, -7);
            copy(&pool, from, into[0..count]);
            try testing.expectEqualSlices(f64, from, into[0..count]);
            try testing.expectEqual(@as(f64, -7), into[count]);
        }
    }
}
