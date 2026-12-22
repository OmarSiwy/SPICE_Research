//! Shows: one straight-line device body, generic over the vector width. Both arms of
//! every branch run and a select picks one (if-conversion); exp and log use no table;
//! widths 2, 4 and 8 give width 1's bits; a NaN gate voltage comes out finite, so the
//! caller tests the gathered voltages.
//! Topic: ../10-device-evaluation.md
//! Source: r5/evaluation gen/kernel.zig (K1, K5) and r5/check section 6
//! Run: python3 -m ziglang run -OReleaseFast -mcpu=native kernel_lanes.zig
const std = @import("std");

fn Kernel(comptime W: usize) type {
    return struct {
        const D = @Vector(W, f64);
        const U = @Vector(W, u64);
        const M = @Vector(W, bool);
        inline fn s(x: f64) D {
            return @splat(x);
        }
        inline fn fma(a: D, b: D, c: D) D {
            return @mulAdd(D, a, b, c);
        }
        /// exp: k ln 2 reduction, Taylor to degree 13 on |r| <= 0.347, exponent in two halves.
        inline fn exp(x0: D) D {
            const x = @min(@max(x0, s(-745.0)), s(709.7)); // this clamp turns NaN into a number
            const shift = s(0x1.8p52);
            const t = fma(x, s(0x1.71547652b82fep0), shift);
            const n = t - shift;
            const r = fma(-n, s(0x1.abc9e3b39803fp-56), fma(-n, s(0x1.62e42fefa39efp-1), x));
            const c = comptime blk: {
                var v: [14]f64 = @splat(1.0);
                for (1..14) |i| v[i] = v[i - 1] / @as(f64, @floatFromInt(i));
                break :blk v;
            };
            var p = s(c[13]);
            inline for (0..13) |i| p = fma(p, r, s(c[12 - i]));
            const q: U = @as(U, @bitCast(t)) -% @as(U, @splat(@as(u64, @bitCast(@as(f64, 0x1.8p52)))));
            const h: U = @bitCast(@as(@Vector(W, i64), @bitCast(q)) >> @splat(1));
            const one: U = @splat(@as(u64, 0x3ff0000000000000));
            const g1: D = @bitCast(one +% (h << @splat(52)));
            const g2: D = @bitCast(one +% ((q -% h) << @splat(52)));
            return p * g1 * g2;
        }
        /// log, positive normal arguments: fdlibm's reduction to [sqrt(1/2), sqrt 2) and its kernel.
        inline fn log(x: D) D {
            const bits: U = @bitCast(x);
            const e: U = @bitCast(@as(@Vector(W, i64), @bitCast(bits -% @as(U, @splat(@as(u64, 0x3fe6a09e667f3bcd))))) >> @splat(52));
            const m: D = @bitCast(bits -% (e << @splat(52)));
            const n: D = @as(D, @bitCast(@as(U, @splat(@as(u64, @bitCast(@as(f64, 0x1.8p52))))) +% e)) - s(0x1.8p52);
            const f = m - s(1.0);
            const z = f / (s(2.0) + f);
            const w = z * z;
            const w2 = w * w;
            const t1 = w2 * fma(w2, fma(w2, s(1.531383769920937332e-01), s(2.222219843214978396e-01)), s(3.999999999940941908e-01));
            const t2 = w * fma(w2, fma(w2, fma(w2, s(1.479819860511658591e-01), s(1.818357216161805012e-01)), s(2.857142874366239149e-01)), s(6.666666666666735130e-01));
            const half = s(0.5) * f * f;
            return n * s(6.93147180369123816490e-01) - ((half - fma(z, half + t2 + t1, n * s(1.90821492927058770002e-10))) - f);
        }
        /// Smoothed square-law MOS: ln(1 + exp) overdrive, then triode or saturation by select.
        /// Out: current, d/dVgs, d/dVds. No branch, one exp shared by value and slope.
        inline fn mos(vgs: D, vds: D) [3]D {
            const e = exp((vgs - s(0.45)) * s(20.0));
            const vov = s(0.05) * log(s(1.0) + e);
            const dvov = e / (s(1.0) + e);
            const triode: M = vds < vov;
            const v = @select(f64, triode, vds, vov);
            const k = s(2e-3);
            return .{ k * (vov - s(0.5) * v) * v, k * v * dvov, @select(f64, triode, k * (vov - v), s(0.0)) };
        }
    };
}

const count = 4096;

fn run(comptime W: usize, vgs: []const f64, vds: []const f64, out: [][3]f64) void {
    const K = Kernel(W);
    var i: usize = 0;
    while (i < count) : (i += W) {
        const r = K.mos(vgs[i..][0..W].*, vds[i..][0..W].*);
        for (0..W) |l| for (0..3) |k| {
            const lanes: [W]f64 = r[k];
            out[i + l][k] = lanes[l];
        };
    }
}

pub fn main() !void {
    var vgs: [count]f64 = undefined;
    var vds: [count]f64 = undefined;
    var prng = std.Random.DefaultPrng.init(1);
    for (&vgs, &vds) |*g, *d| {
        g.* = prng.random().float(f64) * 2.0 - 0.2;
        d.* = prng.random().float(f64) * 1.8;
    }
    var one: [count][3]f64 = undefined;
    run(1, &vgs, &vds, &one);
    inline for (.{ 2, 4, 8 }) |W| {
        var wide: [count][3]f64 = undefined;
        run(W, &vgs, &vds, &wide);
        if (!std.mem.eql(u8, std.mem.sliceAsBytes(&one), std.mem.sliceAsBytes(&wide))) return error.WidthChangesBits;
    }
    const h = 1e-6;
    var worst: f64 = 0;
    for (0..count) |i| {
        const K = Kernel(1);
        const up = K.mos(@splat(vgs[i] + h), @splat(vds[i]))[0][0];
        const down = K.mos(@splat(vgs[i] - h), @splat(vds[i]))[0][0];
        worst = @max(worst, @abs((up - down) / (2 * h) - one[i][1]));
        const x: f64 = -20 + 40 * vgs[i];
        const ours = K.exp(@splat(x))[0];
        if (@abs(ours - @exp(x)) > 4e-16 * @exp(x)) return error.ExpInaccurate;
    }
    if (worst > 1e-8) return error.WrongDerivative;
    // The hazard: the kernel alone hides a NaN, one test on the gathered voltages finds it.
    const nan = Kernel(8).mos(@splat(std.math.nan(f64)), @splat(1.0))[0];
    const hidden = std.math.isFinite(nan[0]);
    const gathered: @Vector(8, f64) = @splat(std.math.nan(f64));
    const caught = !@reduce(.And, @abs(gathered) < @as(@Vector(8, f64), @splat(std.math.inf(f64))));
    std.debug.print("widths 2, 4, 8 equal width 1 bit for bit; worst derivative error {e:.1} S; NaN in, finite out: {}; caught by the voltage test: {}\n", .{ worst, hidden, caught });
    if (!hidden or !caught) return error.NanNotCaught;
}
