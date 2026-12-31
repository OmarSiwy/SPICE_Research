//! The passes of a step over every entry of a lane batch, in vectors
//! whatever the batch holds: with several lanes a vector is the lanes of one
//! entry (`solver/linear/matrix/groups.zig`), with one lane it is adjacent entries of that
//! lane, whose per-lane values are then the same in every element. The body
//! is written once against `Group`, and an element's result does not depend
//! on its neighbours, so both axes and every width give the same bytes.
//! Cites: build brief 4.2 (one body, any width); the loop audit's F5 ("a
//! second axis, entries, when `lane_count == 1`").
//!
//! Contents:
//! - `pub fn Group(comptime W: usize, comptime axis: Axis) type`: how a body reads its planes and its per-lane columns.
//!     - `pub inline fn perLane(column: []const f64, lane: usize) F.V`
//!     - `pub inline fn at(entry: usize, lane: usize, lanes: usize) usize`
//!     - `pub fn where(column: anytype, lane: usize, wanted: std.meta.Child(@TypeOf(column))) F.Mask`
//! - `pub const Axis = enum`: what the elements of a vector are.
//! - `pub fn run(pool: *exec.Pool, width: exec.Width, lane_count: u32, entry_count: usize, context: anytype, comptime pass: anytype) void`
//! - `pub fn runIn(comptime chunk_len: u32, pool: *exec.Pool, width: exec.Width, lane_count: u32, entry_count: usize, context: anytype, comptime pass: anytype) void`: `run` in longer chunks.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const groups = @import("matrix").groups;
const Lanes = core.lanes.Lanes;

/// What the elements of one vector are.
pub const Axis = enum { lanes, entries };

/// How a pass reads: `F` its vectors, `step` the entries one covers.
pub fn Group(comptime W: usize, comptime axis: Axis) type {
    return struct {
        pub const F = Lanes(f64, W);
        /// Entries from one vector of a plane to the next.
        pub const step = if (axis == .entries) W else 1;

        /// The value of `column`, one per lane, for the vector whose first
        /// lane is `lane`: that lane's alone when the vector runs over entries.
        pub inline fn perLane(column: []const f64, lane: usize) F.V {
            return if (axis == .entries) F.splat(column[lane]) else F.load(column, lane);
        }

        /// Where entry `entry` of lane `lane` of `lanes` lies in a plane.
        pub inline fn at(entry: usize, lane: usize, lanes: usize) usize {
            return if (axis == .entries) entry else core.lanes.laneIndex(entry, lane, lanes);
        }

        /// The elements of the vector whose first lane is `lane` where `column`, one value per lane, holds `wanted`: all where it runs over entries.
        pub fn where(column: anytype, lane: usize, wanted: std.meta.Child(@TypeOf(column))) F.Mask {
            var mask = F.none;
            for (0..if (step == W) 1 else W) |k| {
                const bit: F.Mask = if (step == W) F.every else @as(F.Mask, 1) << @intCast(k);
                if (column[lane + k] == wanted) mask = F.either(mask, bit);
            }
            return mask;
        }
    };
}

/// Calls `pass(G, context, lane, first, end)` until every entry of every
/// lane is covered: `G` is a `Group`, `lane` the first lane of its vectors,
/// and the pass walks entries `first .. end` by `G.step`. It may write only
/// those, and is given a copy of `context`. Allocates nothing. Asserts at least one lane.
pub fn run(pool: *exec.Pool, width: exec.Width, lane_count: u32, entry_count: usize, context: anytype, comptime pass: anytype) void {
    runIn(exec.chunk_len, pool, width, lane_count, entry_count, context, pass);
}

/// `run` with `chunk_len` entries of a lone lane in a chunk, for a pass so
/// short that the usual chunk is over before another worker has begun.
/// Asserts whole vectors a chunk at every width.
pub fn runIn(comptime chunk_len: u32, pool: *exec.Pool, width: exec.Width, lane_count: u32, entry_count: usize, context: anytype, comptime pass: anytype) void {
    comptime assert(chunk_len % exec.chunk_len == 0);
    assert(lane_count >= 1);
    if (entry_count == 0) return;
    const Shared = struct { context: @TypeOf(context), entry_count: usize };
    const shared: Shared = .{ .context = context, .entry_count = entry_count };
    if (lane_count > 1) return groups.run(pool, width, lane_count, &shared, struct {
        fn group(comptime F: type, of: *const Shared, lane: usize) void {
            const own = of.context.*;
            pass(Group(F.width, .lanes), &own, lane, 0, of.entry_count);
        }
    }.group);
    switch (width.built()) {
        inline else => |w| pool.run(@intCast(@divCeil(entry_count, chunk_len)), &shared, struct {
            fn chunk(of: *const Shared, index: u32, _: u32) void {
                const W = comptime w.lanes();
                const first = @as(usize, index) * chunk_len;
                const end = @min(of.entry_count, first + chunk_len);
                const wide_end = first + (end - first) / W * W;
                // A copy nothing else names: read through the pointer, each slice would be loaded again after every value written.
                const own = of.context.*;
                pass(Group(W, .entries), &own, 0, first, wide_end);
                pass(Group(1, .entries), &own, 0, wide_end, end);
            }
        }.chunk),
    }
}

// ---- tests ----

test run {
    // Oracle: a visit count per element of the plane. Every entry of every lane is covered
    // exactly once, whichever axis the vectors take, at any worker count.
    const gpa = std.testing.allocator;
    var pool: exec.Pool = try .init(gpa, std.testing.io, 3);
    defer pool.deinit(gpa);
    const Plane = struct { visits: []f64, lanes: usize };
    for ([_]u32{ 1, 3, 8 }) |lanes| for ([_]usize{ 0, 1, 7, 5000 }) |entries| {
        const visits = try gpa.alloc(f64, entries * lanes);
        defer gpa.free(visits);
        @memset(visits, 0);
        const plane: Plane = .{ .visits = visits, .lanes = lanes };
        run(&pool, .w4, lanes, entries, &plane, struct {
            fn pass(comptime G: type, of: *const Plane, lane: usize, first: usize, end: usize) void {
                var entry = first;
                while (entry < end) : (entry += G.step) {
                    const at = core.lanes.laneIndex(entry, lane, of.lanes);
                    G.F.store(of.visits, at, G.F.load(of.visits, at) + G.F.splat(1));
                }
            }
        }.pass);
        for (visits) |count| try std.testing.expectEqual(@as(f64, 1), count);
    };
}
