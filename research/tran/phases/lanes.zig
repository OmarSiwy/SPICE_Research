//! VerA's `Straight` (lib/contract/straight.zig, the same operations in the same order) with its constants in one of two forms:
//! `wide` false, a scalar spread over the vector at each use, as today; `wide` true, whole vectors that lie ready in memory, so that an
//! operation takes its constant as its memory operand and no instruction spreads it.
const std = @import("std");
const cut = @import("pieces.zig");

/// The literals of `exp` and `log` and of the body, whole vectors of the widest kind, filled once by `ready`.
const own = [_]f64{ -745.0, 709.7, 0x1.8p52, 0x1.71547652b82fep0, 0x1.abc9e3b39803fp-56, 0x1.62e42fefa39efp-1, 0.5, 1.0, 1.0 / 6.0, 1.0 / 24.0, 1.0 / 120.0, 1.0 / 720.0, 1.0 / 5040.0, 1.0 / 40320.0, 1.0 / 362880.0, 1.0 / 3628800.0, 1.0 / 39916800.0, 1.0 / 479001600.0, 1.0 / 6227020800.0, std.math.floatMin(f64), 2.0, 1.531383769920937332e-01, 2.222219843214978396e-01, 3.999999999940941908e-01, 1.479819860511658591e-01, 1.818357216161805012e-01, 2.857142874366239149e-01, 6.666666666666735130e-01, 6.93147180369123816490e-01, 1.90821492927058770002e-10, 0.0, std.math.inf(f64), -std.math.inf(f64) };
const all = own ++ cut.literals;
var ready_literals: [all.len][8]f64 align(64) = undefined;

pub fn ready() void {
    for (&ready_literals, all) |*to, from| to.* = @splat(from);
}

/// The card's table as a kernel of width `W` reads it.
pub fn Constants(comptime W: usize, comptime wide: bool) type {
    return if (wide) *align(64) const [cut.constant_count][W]f64 else *const [cut.constant_count]f64;
}

pub fn Straight(comptime W: usize, comptime wide: bool) type {
    return struct {
        pub const V = @Vector(W, f64);
        pub const M = @Vector(W, bool);
        const U = @Vector(W, u64);
        const I = @Vector(W, i64);

        pub inline fn card(k: Constants(W, wide), comptime at: usize) V {
            return if (wide) k[at] else @splat(k[at]);
        }
        pub inline fn con(comptime x: f64) V {
            if (!wide) return @splat(x);
            @setEvalBranchQuota(1_000_000);
            const at = comptime for (all, 0..) |one, i| {
                if (@as(u64, @bitCast(one)) == @as(u64, @bitCast(x))) break i;
            } else @compileError("a literal that nobody listed");
            return ready_literals[at][0..W].*;
        }
        pub inline fn load(column: [*]const f64, first: usize) V {
            return column[first..][0..W].*;
        }
        pub inline fn store(column: [*]f64, first: usize, x: V) void {
            column[first..][0..W].* = x;
        }
        pub inline fn fma(a: V, b: V, c: V) V {
            return @mulAdd(V, a, b, c);
        }
        pub inline fn pick(m: M, a: V, b: V) V {
            return @select(f64, m, a, b);
        }
        pub inline fn both(a: M, b: M) M {
            return @select(bool, a, b, @as(M, @splat(false)));
        }
        pub inline fn invert(a: M) M {
            return @select(bool, a, @as(M, @splat(false)), @as(M, @splat(true)));
        }
        pub inline fn exp(x0: V) V {
            @setFloatMode(.strict);
            const x = @min(@max(x0, con(-745.0)), con(709.7));
            const shift = con(0x1.8p52);
            const t = fma(x, con(0x1.71547652b82fep0), shift);
            const n = t - shift;
            const r = fma(-n, con(0x1.abc9e3b39803fp-56), fma(-n, con(0x1.62e42fefa39efp-1), x));
            const r2 = r * r;
            const r4 = r2 * r2;
            const a = fma(con(1.0 / 6.0), r, con(0.5));
            const b = fma(con(1.0 / 120.0), r, con(1.0 / 24.0));
            const c = fma(con(1.0 / 5040.0), r, con(1.0 / 720.0));
            const d = fma(con(1.0 / 362880.0), r, con(1.0 / 40320.0));
            const e = fma(con(1.0 / 39916800.0), r, con(1.0 / 3628800.0));
            const f = fma(con(1.0 / 6227020800.0), r, con(1.0 / 479001600.0));
            const high = fma(fma(f, r2, e), r4, fma(d, r2, c));
            const y = fma(fma(high, r4, fma(b, r2, a)), r2, r) + con(1.0);
            const power: U = @as(U, @bitCast(t)) -% @as(U, @bitCast(shift));
            const half: U = @bitCast(@as(I, @bitCast(power)) >> @splat(1));
            const one: U = @bitCast(con(1.0));
            const first: V = @bitCast(one +% (half << @splat(52)));
            const second: V = @bitCast(one +% ((power -% half) << @splat(52)));
            return y * first * second;
        }
        pub inline fn log(x0: V) V {
            @setFloatMode(.strict);
            const x = @max(x0, con(std.math.floatMin(f64)));
            const bits: U = @bitCast(x);
            const root_half: U = @splat(0x3fe6a09e667f3bcd);
            const exponent: U = @bitCast(@as(I, @bitCast(bits -% root_half)) >> @splat(52));
            const m: V = @bitCast(bits -% (exponent << @splat(52)));
            const shift = con(0x1.8p52);
            const n = @as(V, @bitCast(@as(U, @bitCast(shift)) +% exponent)) - shift;
            const f = m - con(1.0);
            const z = f / (con(2.0) + f);
            const w = z * z;
            const w2 = w * w;
            const even = w2 * fma(w2, fma(w2, con(1.531383769920937332e-01), con(2.222219843214978396e-01)), con(3.999999999940941908e-01));
            const odd = w * fma(w2, fma(w2, fma(w2, con(1.479819860511658591e-01), con(1.818357216161805012e-01)), con(2.857142874366239149e-01)), con(6.666666666666735130e-01));
            const half = con(0.5) * f * f;
            const y = n * con(6.93147180369123816490e-01) - ((half - fma(z, half + odd + even, n * con(1.90821492927058770002e-10))) - f);
            const outside = pick(x0 < con(0.0), @splat(std.math.nan(f64)), con(-std.math.inf(f64)));
            return pick(x0 > con(0.0), pick(x0 < con(std.math.inf(f64)), y, x0), outside);
        }
    };
}
