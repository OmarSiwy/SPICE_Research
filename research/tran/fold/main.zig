//! Two kernels of one card, side by side: how far apart their outputs lie, and one of them again and again for `perf stat`.
//!     fold compare | fold <kernel><width> <turns of 64 transistors>
const std = @import("std");
const tables = @import("tables.zig");
const kernels = .{ .n_today = @import("n_today.zig"), .n_folded = @import("n_folded.zig"), .p_today = @import("p_today.zig"), .p_folded = @import("p_folded.zig") };
const outputs = 24;
var in: [5][64]f64 align(64) = undefined;
var out: [2][outputs][64]f64 align(64) = undefined;
var in_at: [5][*]const f64 = undefined;
var out_at: [2][outputs][*]f64 = undefined;

fn pass(comptime name: []const u8, comptime W: usize, into: usize) void {
    var i: usize = 0;
    while (i < 64) : (i += W) @field(kernels, name).Kernel(W).transient(&@field(tables, name), &in_at, &out_at[into], i);
}

fn draw(seed: u64, wide: bool) void {
    var prng: std.Random.DefaultPrng = .init(seed);
    for (in[0..4]) |*column| for (column) |*value| {
        value.* = if (wide) 1.0 * prng.random().float(f64) - 0.15 else 0.7 * prng.random().float(f64);
    };
    @memset(&in[4], 1);
}

pub fn main(init: std.process.Init) !void {
    @setEvalBranchQuota(1_000_000);
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    for (&in_at, &in) |*at, *column| at.* = column;
    for (&out_at, &out) |*ats, *columns| for (ats, columns) |*at, *column| {
        at.* = column;
    };
    if (std.mem.eql(u8, arguments[1], "compare")) {
        inline for (.{ "n", "p" }) |kind| {
            const K = @field(kernels, kind ++ "_today");
            const f, const g, const q = .{ K.currents.len, K.conductances.len, K.charges.len };
            var worst: [4]f64 = @splat(0);
            for (0..4000) |seed| {
                draw(seed, seed % 2 == 1);
                pass(kind ++ "_today", 1, 0);
                pass(kind ++ "_folded", 1, 1);
                for (0..64) |i| {
                    // A difference against the largest of its plane at this point: what a node of the matrix would feel.
                    inline for (.{ .{ 0, f }, .{ f, f + g }, .{ f + g, f + g + q }, .{ f + g + q, f + g + q + K.capacitances.len } }, 0..) |range, plane| {
                        var most: f64 = 0;
                        for (range[0]..range[1]) |o| most = @max(most, @abs(out[0][o][i]));
                        for (range[0]..range[1]) |o| {
                            const off = @abs(out[0][o][i] - out[1][o][i]) / most;
                            if (!(off <= worst[plane])) worst[plane] = off;
                        }
                    }
                }
            }
            std.debug.print("{s}: over 256,000 points, folded against today, largest difference: currents {e:.2}, conductances {e:.2}, charges {e:.2}, capacitances {e:.2}\n", .{ kind, worst[0], worst[1], worst[2], worst[3] });
        }
        return;
    }
    const turns = try std.fmt.parseInt(usize, arguments[2], 10);
    draw(1, false);
    inline for (@typeInfo(@TypeOf(kernels)).@"struct".field_names) |name| inline for (.{ 4, 8 }) |W| if (std.mem.eql(u8, arguments[1], std.fmt.comptimePrint("{s}{d}", .{ name, W }))) {
        for (0..turns) |_| {
            pass(name, W, 0);
            std.mem.doNotOptimizeAway(&out);
        }
        return;
    };
    return error.NoSuchKernel;
}
