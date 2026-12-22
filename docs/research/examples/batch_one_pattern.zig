//! Shows: 64 matrices of one pattern factored at once. The planes store the lanes of one
//! entry side by side; the walk may take the lanes in strided groups of 8 (one pass over
//! the whole structure a group, one line in eight of the plane a pass) or innermost (one
//! pass, every line read whole). Same body, same bits; the second streams memory once.
//! Topic: ../06-linear-solver.md
//! Source: ../sources/r5/audit-linear/REPORT.md section 3, item 2 (2 to 6x past L2)
//! Run: python3 -m ziglang run -OReleaseFast -mcpu=native batch_one_pattern.zig
const std = @import("std");
const lanes = 64;
const steps = 60_000; // a banded pattern of 5 entries a row: 5 planes of 64 lanes, 154 MB
const band = 2; // row i reads i-2 and i-1; the factor adds no fill

const Planes = struct {
    /// `entry * lanes + lane`: diagonal, two below, two above.
    diagonal: []f64,
    below: [band][]f64,
    above: [band][]f64,

    fn init(gpa: std.mem.Allocator) !Planes {
        var planes: Planes = undefined;
        planes.diagonal = try gpa.alignedAlloc(f64, .@"64", steps * lanes);
        for (&planes.below) |*plane| plane.* = try gpa.alignedAlloc(f64, .@"64", steps * lanes);
        for (&planes.above) |*plane| plane.* = try gpa.alignedAlloc(f64, .@"64", steps * lanes);
        return planes;
    }
    fn fill(planes: Planes) void {
        for (planes.diagonal, 0..) |*value, at| value.* = 4.0 + 1e-3 * @as(f64, @floatFromInt(at % 977));
        for (planes.below, planes.above, 1..) |below, above, distance| {
            for (below, above, 0..) |*low, *high, at| {
                low.* = -1.0 / @as(f64, @floatFromInt(distance)) - 1e-4 * @as(f64, @floatFromInt(at % 31));
                high.* = -0.5 / @as(f64, @floatFromInt(distance));
            }
        }
    }
};

/// Right-looking banded LU of the lanes `first .. first + W`, no pivoting. Its pivot test is
/// folded into `least`, so no lane's value steers another's path.
fn factor(comptime W: usize, planes: Planes, first: usize) f64 {
    const V = @Vector(W, f64);
    const at = struct {
        inline fn get(plane: []f64, step: usize, lane: usize) *align(8) V {
            return @ptrCast(plane[step * lanes + lane ..][0..W]);
        }
    }.get;
    var least: V = @splat(std.math.inf(f64));
    for (0..steps) |k| {
        const pivot = at(planes.diagonal, k, first).*;
        least = @min(least, @abs(pivot));
        // below[d][i] is entry (i, i-1-d), above[d][i] is entry (i, i+1+d)
        inline for (0..band) |d| {
            const row = k + 1 + d;
            if (row >= steps) break;
            const multiplier = at(planes.below[d], row, first).* / pivot;
            at(planes.below[d], row, first).* = multiplier;
            inline for (0..band) |e| {
                if (k + 1 + e < steps) {
                    const product = multiplier * at(planes.above[e], k, first).*;
                    const target = if (d == e) at(planes.diagonal, row, first) else if (e > d) at(planes.above[e - d - 1], row, first) else at(planes.below[d - e - 1], row, first);
                    target.* -= product;
                }
            }
        }
    }
    return @reduce(.Min, least);
}

fn now() f64 {
    var time: std.os.linux.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &time);
    return @as(f64, @floatFromInt(time.sec)) + 1e-9 * @as(f64, @floatFromInt(time.nsec));
}

pub fn main() !void {
    const gpa = std.heap.page_allocator;
    const grouped = try Planes.init(gpa);
    const innermost = try Planes.init(gpa);
    var best: [2]f64 = @splat(1e9);
    for (0..5) |_| {
        grouped.fill();
        var start = now();
        var group: usize = 0;
        while (group < lanes) : (group += 8) std.mem.doNotOptimizeAway(factor(8, grouped, group));
        best[0] = @min(best[0], now() - start);
        innermost.fill();
        start = now();
        std.mem.doNotOptimizeAway(factor(lanes, innermost, 0));
        best[1] = @min(best[1], now() - start);
    }
    if (!std.mem.eql(u8, std.mem.sliceAsBytes(grouped.diagonal), std.mem.sliceAsBytes(innermost.diagonal))) return error.BitsDiffer;
    std.debug.print("64 factors of {d} steps: groups of 8 {d:.1} ms, 64 lanes innermost {d:.1} ms ({d:.2}x), bits equal\n", .{ steps, best[0] * 1e3, best[1] * 1e3, best[0] / best[1] });
}
