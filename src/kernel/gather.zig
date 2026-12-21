//! The gather: an unknown plane and one entry index per instance in, that
//! unknown's values as a column out, so an evaluation kernel reads its
//! terminals as plain columns. A terminal on ground names the plane's zero
//! entry, so no element tests for ground. Elements are independent: chunks
//! across the pool on the host, one thread per lane of an instance on a GPU.
//! Cites: build brief 4.3; the `spice-engine` skill, step 1 (the `gath`
//! tape and its trash row); docs/ARCHITECTURE.md section 6.1.
//!
//! Contents:
//! - `pub const name`: the GPU entry's exported name.
//! - `pub fn run(pool: *exec.Pool, plane: []const f64, lane_count: u32, entries: []const u32, column: []f64) void`
//! - `pub fn entry(...) callconv(exec.device.entry_callconv) void`: the width-1 GPU form.

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const laneIndex = @import("core").lanes.laneIndex;

/// The exported name of the GPU entry.
pub const name = "gather";

/// Copies entry `entries[i]` of `plane` to element `i` of `column`, all
/// `lane_count` lanes of it, for every instance `i`. Both hold the lanes of
/// one entry adjacent. The result does not depend on the worker count.
/// Allocates nothing.
/// Asserts that `column` holds one entry per instance and that `plane`
/// holds whole entries; an entry index past the plane is caught by the
/// slice bound in a safe build.
pub fn run(pool: *exec.Pool, plane: []const f64, lane_count: u32, entries: []const u32, column: []f64) void {
    assert(lane_count >= 1);
    assert(plane.len % lane_count == 0);
    assert(column.len == entries.len * lane_count);
    const Context = struct { plane: []const f64, lane_count: u32, entries: []const u32, column: []f64 };
    const context: Context = .{ .plane = plane, .lane_count = lane_count, .entries = entries, .column = column };
    const chunk_count = @divCeil(entries.len, exec.chunk_len);
    assert(chunk_count <= std.math.maxInt(u32));
    pool.run(@intCast(chunk_count), &context, struct {
        fn chunk(shared: *const Context, index: u32, _: u32) void {
            const lanes = shared.lane_count;
            const first = @as(usize, index) * exec.chunk_len;
            const end = @min(shared.entries.len, first + exec.chunk_len);
            assert(first < end);
            // One lane is a plain load and store; a `@memcpy` of a run-time
            // length is a call into `memcpy` per entry.
            if (lanes == 1) {
                for (shared.entries[first..end], shared.column[first..end]) |source, *value| value.* = shared.plane[laneIndex(source, 0, 1)];
                return;
            }
            for (shared.entries[first..end], first..) |source, instance| {
                @memcpy(
                    shared.column[laneIndex(instance, 0, lanes)..][0..lanes],
                    shared.plane[laneIndex(source, 0, lanes)..][0..lanes],
                );
            }
        }
    }.chunk);
}

/// The GPU entry: one thread per lane of an instance. `count` is instances
/// times `lane_count`.
pub fn entry(
    entries: exec.device.Global(u32),
    plane: exec.device.Global(f64),
    column: exec.device.Global(f64),
    count: u64,
    lane_count: u64,
) callconv(exec.device.entry_callconv) void {
    const element = exec.device.globalIndex();
    if (element >= count) return;
    column[element] = plane[laneIndex(entries[element / lane_count], element % lane_count, lane_count)];
}

// ---- tests ----

const testing = std.testing;

test "run copies every lane of the named entry, for one and for several workers" {
    // Oracle: a plain double loop over instances and lanes, with no pool and no chunks.
    const gpa = testing.allocator;
    const entry_count = 97;
    var prng: std.Random.DefaultPrng = .init(0x6a7e);
    const random = prng.random();
    for ([_]u32{ 1, 3 }) |lane_count| for ([_]usize{ 0, 1, exec.chunk_len + 5 }) |instance_count| {
        const plane = try gpa.alloc(f64, entry_count * lane_count);
        defer gpa.free(plane);
        for (plane, 0..) |*value, index| value.* = @floatFromInt(index);
        const entries = try gpa.alloc(u32, instance_count);
        defer gpa.free(entries);
        for (entries) |*source| source.* = random.uintLessThan(u32, entry_count);
        const expected = try gpa.alloc(f64, instance_count * lane_count);
        defer gpa.free(expected);
        for (entries, 0..) |source, instance| for (0..lane_count) |lane| {
            expected[laneIndex(instance, lane, lane_count)] = plane[laneIndex(source, lane, lane_count)];
        };
        for ([_]u32{ 1, 3 }) |worker_count| {
            var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
            defer pool.deinit(gpa);
            const column = try gpa.alloc(f64, instance_count * lane_count);
            defer gpa.free(column);
            @memset(column, -1);
            run(&pool, plane, lane_count, entries, column);
            try testing.expectEqualSlices(f64, expected, column);
        }
    };
}
