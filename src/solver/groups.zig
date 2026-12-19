//! Lane groups: a lane count, a SIMD width and a pool in; a function called
//! once per group of adjacent lanes out, `width` lanes at a time and one at
//! a time past the last full group, in chunks of a fixed number of lanes
//! across the pool. The solver kernels whose element is a whole lane (a
//! factor, a solve, a Newton update) run this way; a lane's bytes never
//! depend on its group, so they do not depend on the width or the workers.
//! Also the two accessors those kernels read and write planes through.
//! Cites: build brief 4.2 (the batched layout) and 4.3; docs/ARCHITECTURE.md
//! sections 5 and 6.1 ("Anything that is not a map runs on the pool directly").
//!
//! Contents:
//! - `pub const lanes_per_chunk`: lanes one host chunk holds, whatever the worker count.
//! - `pub fn run(pool: *exec.Pool, width: exec.Width, lane_count: u32, context: anytype, comptime group: anytype) void`
//! - `pub inline fn load(comptime F: type, plane: anytype, index: usize) F.V`
//! - `pub inline fn store(comptime F: type, plane: anytype, index: usize, value: F.V) void`

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const Lanes = @import("core").lanes.Lanes;

/// Lanes one host chunk holds, whatever the worker count. A multiple of
/// every width, so only a batch's last chunk has a width-1 tail.
pub const lanes_per_chunk = 64;

/// Calls `group(F, context, first)` for every group of lanes of a batch of
/// `lane_count`: `F` is `Lanes(f64, width)` for the full groups of each
/// chunk and `Lanes(f64, 1)` for the lanes past them. `group` may write only
/// lanes `first .. first + F.width` of any plane. Returns when every lane is done.
/// Asserts that `lane_count >= 1`.
pub fn run(pool: *exec.Pool, width: exec.Width, lane_count: u32, context: anytype, comptime group: anytype) void {
    assert(lane_count >= 1);
    switch (width) {
        inline else => |w| {
            const W = comptime w.lanes();
            const Chunks = struct {
                context: @TypeOf(context),
                lane_count: u32,

                fn chunk(shared: *const @This(), index: u32, _: u32) void {
                    const first = @as(usize, index) * lanes_per_chunk;
                    const end = @min(shared.lane_count, first + lanes_per_chunk);
                    assert(first < end);
                    const wide_end = first + (end - first) / W * W;
                    var lane = first;
                    while (lane < wide_end) : (lane += W) group(Lanes(f64, W), shared.context, lane);
                    while (lane < end) : (lane += 1) group(Lanes(f64, 1), shared.context, lane);
                }
            };
            const chunks: Chunks = .{ .context = context, .lane_count = lane_count };
            pool.run(@divCeil(lane_count, lanes_per_chunk), &chunks, Chunks.chunk);
        },
    }
}

/// `F.width` adjacent values of `plane` from `index` on: a slice or a
/// many-item pointer, host or device memory.
pub inline fn load(comptime F: type, plane: anytype, index: usize) F.V {
    if (F.width == 1) return plane[index];
    return plane[index..][0..F.width].*;
}

/// Writes the lanes of `value` to `plane` from `index` on.
pub inline fn store(comptime F: type, plane: anytype, index: usize, value: F.V) void {
    if (F.width == 1) {
        plane[index] = value;
    } else {
        plane[index..][0..F.width].* = value;
    }
}

comptime {
    for (std.enums.values(exec.Width)) |width| assert(lanes_per_chunk % width.lanes() == 0);
}

// ---- tests ----

test run {
    // Oracle: a visit count per lane. Every lane of every batch size is visited exactly
    // once, by a group that starts at a multiple of the width within its chunk or alone.
    const gpa = std.testing.allocator;
    var pool: exec.Pool = try .init(gpa, std.testing.io, 3);
    defer pool.deinit(gpa);
    for ([_]u32{ 1, 3, 64, 67, 200 }) |lane_count| {
        const visits = try gpa.alloc(u8, lane_count);
        defer gpa.free(visits);
        @memset(visits, 0);
        const Visit = struct {
            fn group(comptime F: type, seen: []u8, first: usize) void {
                for (seen[first..][0..F.width]) |*count| count.* += 1;
            }
        };
        run(&pool, .w4, lane_count, visits, Visit.group);
        for (visits) |count| try std.testing.expectEqual(@as(u8, 1), count);
    }
}
