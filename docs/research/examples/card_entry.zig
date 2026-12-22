//! One element function, three uses: the scalar oracle, SIMD lanes, and a card's entry.
//!
//! Shows   a branch-free body generic over its lane type gives the same bits at widths 1, 2, 4 and
//!         8, and the same source compiles to PTX with no card and no fused multiply-add.
//! Topic   ../09-toolchain-and-precision.md, ../verdicts/09a-precision-and-toolchain.md (R3-GEN, CORE-46)
//! Source  sources/r3/toolchain/REPORT.md section 2; the table-free `exp` follows R5-K5's rule
//! Run     python3 -m ziglang run -O ReleaseFast card_entry.zig
//!         python3 -m ziglang build-obj -O ReleaseFast -fstrip -target nvptx64-freestanding -mcpu sm_80 \
//!             -fno-emit-bin -femit-asm=/tmp/card_entry.ptx card_entry.zig
const std = @import("std");
const builtin = @import("builtin");
const is_card = builtin.cpu.arch == .nvptx64;

fn Lane(comptime W: usize) type {
    return struct {
        const V = if (W == 1) f64 else @Vector(W, f64);
        const I = if (W == 1) i64 else @Vector(W, i64);
        inline fn splat(x: f64) V {
            return if (W == 1) x else @splat(x);
        }
        inline fn int(x: i64) I {
            return if (W == 1) x else @splat(x);
        }
        inline fn select(m: anytype, a: V, b: V) V {
            return if (W == 1) (if (m) a else b) else @select(f64, m, a, b);
        }
        /// `exp` from IEEE operations only: no table, no branch, so every width and target agrees.
        inline fn exp(x0: V) V {
            const x = @max(splat(-700.0), @min(splat(700.0), x0));
            const shift = splat(6755399441055744.0); // 1.5 * 2^52: the integer lands in the low bits
            const kd = x * splat(1.4426950408889634) + shift;
            const k = kd - shift;
            const r = (x - k * splat(6.93147180369123816490e-01)) - k * splat(1.90821492927058770002e-10);
            var p = splat(1.0 / 6227020800.0);
            comptime var n = 12;
            inline while (n >= 0) : (n -= 1) p = p * r + splat(1.0 / factorial(n));
            const bits: I = @bitCast(kd);
            const scale: I = (bits +% int(1023)) *% int(1 << 52); // the exponent field
            return p * @as(V, @bitCast(scale));
        }
        /// A junction with a series knee: current and conductance, both arms computed, one selected.
        inline fn body(v: V, is: V) [2]V {
            const ut = splat(0.02585);
            const knee = splat(0.8);
            const e = exp(@min(v, knee) / ut);
            const over = v > knee;
            const g_in = is * e / ut;
            const i_in = is * (e - splat(1.0));
            return .{ select(over, i_in + g_in * (v - knee), i_in), g_in };
        }
    };
}

fn factorial(comptime n: comptime_int) f64 {
    var f: f64 = 1;
    for (1..n + 1) |i| f *= @floatFromInt(i);
    return f;
}

const Col = if (is_card) [*]addrspace(.global) f64 else [*]f64;

fn threadIndex() u32 {
    return asm ("mov.u32 %[r], %%tid.x;"
        : [r] "=r" (-> u32),
    ) + asm ("mov.u32 %[r], %%ctaid.x;"
        : [r] "=r" (-> u32),
    ) * asm ("mov.u32 %[r], %%ntid.x;"
        : [r] "=r" (-> u32),
    );
}

/// The card's entry: one thread an element, at width 1.
fn junction(v: Col, is: Col, i: Col, g: Col, count: u32) callconv(.nvptx_kernel) void {
    const t = threadIndex();
    if (t >= count) return;
    const out = Lane(1).body(v[t], is[t]);
    i[t] = out[0];
    g[t] = out[1];
}

comptime {
    if (is_card) @export(&junction, .{ .name = "junction" });
}

fn sweep(comptime W: usize, v: []const f64, is: []const f64, i: []f64, g: []f64) void {
    var n: usize = 0;
    while (n < v.len) : (n += W) {
        const out = if (W == 1) Lane(1).body(v[n], is[n]) else Lane(W).body(v[n..][0..W].*, is[n..][0..W].*);
        if (W == 1) i[n] = out[0] else i[n..][0..W].* = out[0];
        if (W == 1) g[n] = out[1] else g[n..][0..W].* = out[1];
    }
}

pub fn main() void {
    const n = 4096;
    const S = struct {
        var v: [n]f64 = undefined;
        var is: [n]f64 = undefined;
        var i: [4][n]f64 = undefined;
        var g: [4][n]f64 = undefined;
    };
    for (0..n) |k| {
        S.v[k] = -2.0 + 3.5 * @as(f64, @floatFromInt(k)) / n;
        S.is[k] = 1e-15 * (1.0 + @as(f64, @floatFromInt(k % 7)));
    }
    inline for (.{ 1, 2, 4, 8 }, 0..) |W, w| sweep(W, &S.v, &S.is, &S.i[w], &S.g[w]);
    for (1..4) |w| for (0..n) |k| {
        if (@as(u64, @bitCast(S.i[w][k])) != @as(u64, @bitCast(S.i[0][k])) or
            @as(u64, @bitCast(S.g[w][k])) != @as(u64, @bitCast(S.g[0][k]))) @panic("a wide lane differs from width 1");
    };
    var worst: f64 = 0;
    for (S.v) |v| worst = @max(worst, @abs(Lane(1).exp(v / 0.02585) / @exp(v / 0.02585) - 1.0));
    if (worst > 1e-15) @panic("exp is wrong");
    std.debug.print("widths 1, 2, 4, 8 equal bit for bit on {d} points; exp within {e:.1}\nPASS\n", .{ n, worst });
}
