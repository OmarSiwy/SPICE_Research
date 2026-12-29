//! A pack of 64 transistors through one kernel, again and again: today's body, or its pieces (`cut.py`), over blocks of the pack.
//!     phases <variant> <turns>       variant: today4, today8, or p<pieces>w<width><s|v>b<block>: s, constants spread at use; v, whole vectors ready in memory
//!     phases check                   every variant against today's body at width 1, bit for bit, on points all over the range
//! Counted from outside (`perf stat`): cycles over 64 x turns.
const std = @import("std");
const today = @import("kernel.zig");
const cut = @import("pieces.zig");
const lanes = @import("lanes.zig");
const table = @import("table.zig").table;
const pack = cut.pack;
const outputs = today.currents.len + today.conductances.len + today.charges.len + today.capacitances.len;
const inputs = 5;

var in: [inputs][pack]f64 align(64) = undefined;
var out: [outputs][pack]f64 align(64) = undefined;
var held: [256][pack]f64 align(64) = undefined;
var in_at: [inputs][*]const f64 = undefined;
var out_at: [outputs][*]f64 = undefined;
var wide4: [cut.constant_count][4]f64 align(64) = undefined;
var wide8: [cut.constant_count][8]f64 align(64) = undefined;

const pieces_built = .{ 1, 2, 3, 4, 6, 8 };
const blocks_built = .{ 16, 32, 64 };

fn once(comptime W: usize) void {
    var i: usize = 0;
    while (i < pack) : (i += W) today.Kernel(W).transient(&table, &in_at, &out_at, i);
}

fn inPieces(comptime P: type, comptime W: usize, comptime wide: bool, block: usize) void {
    const k: lanes.Constants(W, wide) = if (wide) (if (W == 4) &wide4 else &wide8) else &table;
    var from: usize = 0;
    while (from < pack) : (from += block) {
        inline for (0..P.pieces) |p| @field(P, std.fmt.comptimePrint("piece{d}", .{p}))(W, wide, k, &in_at, &out_at, &held, from, from + block);
    }
}

fn draw(seed: u64) void {
    var prng: std.Random.DefaultPrng = .init(seed);
    const random = prng.random();
    for (in[0..4]) |*column| for (column) |*value| {
        value.* = 1.2 * random.float(f64);
    };
    @memset(&in[4], 1);
}

pub fn main(init: std.process.Init) !void {
    @setEvalBranchQuota(1_000_000);
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    for (&in_at, &in) |*at, *column| at.* = column;
    for (&out_at, &out) |*at, *column| at.* = column;
    for (table, &wide4, &wide8) |value, *four, *eight| {
        four.* = @splat(value);
        eight.* = @splat(value);
    }
    lanes.ready();
    draw(1);
    const check = std.mem.eql(u8, arguments[1], "check");
    const turns: usize = if (check) 1 else try std.fmt.parseInt(usize, arguments[2], 10);
    inline for (.{ 4, 8 }) |W| if (std.mem.eql(u8, arguments[1], std.fmt.comptimePrint("today{d}", .{W}))) {
        for (0..turns) |_| {
            once(W);
            std.mem.doNotOptimizeAway(&out);
        }
        return;
    };
    var ran: usize = 0;
    inline for (pieces_built) |pieces| inline for (.{ 4, 8 }) |W| inline for (.{ false, true }) |wide| inline for (blocks_built) |block| {
        const name = std.fmt.comptimePrint("p{d}w{d}{s}b{d}", .{ pieces, W, if (wide) "v" else "s", block });
        const P = @field(cut, std.fmt.comptimePrint("p{d}", .{pieces}));
        if (check) {
            for (0..200) |seed| {
                draw(seed);
                once(1);
                const want = out;
                @memset(std.mem.asBytes(&out), 0xff);
                inPieces(P, W, wide, block);
                if (!std.mem.eql(u8, std.mem.asBytes(&want), std.mem.asBytes(&out))) {
                    std.debug.print("{s}: other bits at seed {d}\n", .{ name, seed });
                    return error.OtherBits;
                }
            }
            ran += 1;
        } else if (std.mem.eql(u8, arguments[1], name)) {
            for (0..turns) |_| {
                inPieces(P, W, wide, block);
                std.mem.doNotOptimizeAway(&out);
            }
            return;
        }
    };
    if (!check) return error.NoSuchVariant;
    std.debug.print("{d} variants, 200 packs each: the same bits\n", .{ran});
}
