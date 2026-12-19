//! The scalar family device bodies compute in: a lane family and the set of
//! unknowns that carry a derivative in, value types out. A value is one
//! point value per lane plus one derivative lane per carried unknown it
//! depends on, and every operation moves the derivatives along (forward
//! mode), so a Jacobian entry cannot disagree with its residual. The
//! dependency set is part of the type: a structural zero costs no
//! arithmetic, and a row's declared pattern is checked by the compiler.
//! `Family(F, 0)` carries no derivative and is the residual-only
//! instantiation; its values are bit-identical to the value half of every
//! other instantiation, because the value half never reads a lane.
//! Cites: VerA 0.23.0 `lib/contract/family.zig` (`RefFamily`, the numerics
//! table) and `docs/host/families.md` (docs/PROVENANCE.md); the
//! `spice-engine` skill, step 5; docs/DEVICE_INTERFACE.md section 3.
//!
//! Contents:
//! - `pub const Mask = u64`: one bit per unknown of a device.
//! - `pub const unknowns_max`: the most unknowns a device may declare.
//! - `pub fn Family(comptime F: type, comptime carried: Mask) type`
//!     - `pub const Lane = F`, `pub const V = F.V`, `pub const Flags = F.Mask`, `pub const derivatives`
//!     - `pub inline fn con(c: F.Scalar) Of(0)`, `pub inline fn lift(v: V) Of(0)`
//!     - `pub inline fn probe(comptime unknown: comptime_int, v: V) Of(1 << unknown)`
//!     - `pub inline fn sel(flags: Flags, a: anytype, b: anytype) Of(a.mask | b.mask)`
//!     - `pub fn Of(comptime depends: Mask) type`: a value depending on `depends`.
//!         - `pub const mask`, `pub const lanes`, `pub const lane_count`
//!         - `val`, `ddxAt`, `to`, `neg`, `add`, `sub`, `mul`, `scale`, `exp`, `lt`, `le`

const std = @import("std");
const assert = std.debug.assert;
const math = @import("exec").math;

/// One bit per unknown of a device: bit `u` is the unknown whose tag value is `u`.
pub const Mask = u64;

/// The most unknowns a device may declare: one bit each in a `Mask`.
pub const unknowns_max = @bitSizeOf(Mask);

/// The scalar family over lane family `F` that carries a derivative lane
/// for each unknown in `carried`. Every operation is exact per point lane
/// and reads no neighbouring lane, so the width-1 instantiation is the
/// oracle of every wider one, bitwise.
pub fn Family(comptime F: type, comptime carried: Mask) type {
    return struct {
        /// The lane family: which points one value holds.
        pub const Lane = F;
        /// One unknown's value at every point.
        pub const V = F.V;
        /// The result of a comparison: one flag per point.
        pub const Flags = F.Mask;
        /// The unknowns this family differentiates by.
        pub const derivatives: Mask = carried;

        /// The constant `c` at every point.
        pub inline fn con(c: F.Scalar) Of(0) {
            return .{ .v = F.splat(c), .d = .{} };
        }

        /// A per-point value that depends on no unknown: an instance field.
        pub inline fn lift(v: V) Of(0) {
            return .{ .v = v, .d = .{} };
        }

        /// Unknown `unknown` at value `v`: its own derivative is one.
        pub inline fn probe(comptime unknown: comptime_int, v: V) Of(1 << unknown) {
            return .{ .v = v, .d = @splat(F.splat(1)) };
        }

        /// Per point: `a` where the flag is set, else `b`, derivatives included.
        pub inline fn sel(flags: Flags, a: anytype, b: anytype) Of(@TypeOf(a).mask | @TypeOf(b).mask) {
            const A = @TypeOf(a);
            const B = @TypeOf(b);
            const R = Of(A.mask | B.mask);
            var r: R = .{ .v = F.select(flags, a.v, b.v), .d = undefined };
            inline for (&r.d, 0..) |*lane, k| {
                const unknown = comptime unknownAt(R.lanes, k);
                lane.* = F.select(flags, laneOr(a, unknown, F.splat(0)), laneOr(b, unknown, F.splat(0)));
            }
            return r;
        }

        /// A value that can depend on the unknowns in `depends` and on no other.
        pub fn Of(comptime depends: Mask) type {
            return struct {
                /// The value at every point.
                v: V,
                /// One derivative per carried unknown of `depends`, ascending.
                d: [lane_count]V,

                const Self = @This();

                /// The unknowns this value can depend on.
                pub const mask: Mask = depends;
                /// The unknowns this value holds a derivative lane for.
                pub const lanes: Mask = depends & carried;
                /// How many derivative lanes this value holds.
                pub const lane_count = @popCount(lanes);

                /// The value at every point.
                pub inline fn val(a: Self) V {
                    return a.v;
                }

                /// The derivative by `unknown` at every point; zero for an
                /// unknown outside `mask`. A compile error when the value
                /// depends on `unknown` and the family carries no lane for it.
                pub inline fn ddxAt(a: Self, comptime unknown: comptime_int) V {
                    if (depends & (1 << unknown) == 0) return F.splat(0);
                    if (carried & (1 << unknown) == 0) @compileError(std.fmt.comptimePrint(
                        "ddxAt({d}): the family carries no derivative lane for that unknown; declare it in `ddx_reads`",
                        .{unknown},
                    ));
                    return a.d[comptime slotOf(lanes, unknown).?];
                }

                /// The same value typed as depending on `wider`; the new
                /// lanes are zero. A compile error unless `mask` is inside `wider`.
                pub inline fn to(a: Self, comptime wider: Mask) Of(wider) {
                    if (depends & ~wider != 0) @compileError(std.fmt.comptimePrint(
                        "to(0x{x}): the value depends on 0x{x}, which is not inside it",
                        .{ wider, depends },
                    ));
                    const R = Of(wider);
                    var r: R = .{ .v = a.v, .d = undefined };
                    inline for (&r.d, 0..) |*lane, k| lane.* = laneOr(a, comptime unknownAt(R.lanes, k), F.splat(0));
                    return r;
                }

                /// `-a`.
                pub inline fn neg(a: Self) Self {
                    var r: Self = .{ .v = -a.v, .d = undefined };
                    inline for (&r.d, a.d) |*lane, d| lane.* = -d;
                    return r;
                }

                /// `a + b`.
                pub inline fn add(a: Self, b: anytype) Of(depends | @TypeOf(b).mask) {
                    return combine(.add, a, b, a.v + b.v);
                }

                /// `a - b`.
                pub inline fn sub(a: Self, b: anytype) Of(depends | @TypeOf(b).mask) {
                    return combine(.sub, a, b, a.v - b.v);
                }

                /// `a * b`. A lane both operands hold is `a.d * b.v + b.d * a.v`,
                /// two products and one sum, never fused.
                pub inline fn mul(a: Self, b: anytype) Of(depends | @TypeOf(b).mask) {
                    return combine(.mul, a, b, a.v * b.v);
                }

                /// `a * c` for a constant `c`.
                pub inline fn scale(a: Self, c: F.Scalar) Self {
                    const factor = F.splat(c);
                    var r: Self = .{ .v = a.v * factor, .d = undefined };
                    inline for (&r.d, a.d) |*lane, d| lane.* = d * factor;
                    return r;
                }

                /// `exp(a)`, through the device-safe `exp`: the same bits at
                /// every lane width and on a GPU.
                pub inline fn exp(a: Self) Self {
                    const e = math.exp(a.v);
                    var r: Self = .{ .v = e, .d = undefined };
                    inline for (&r.d, a.d) |*lane, d| lane.* = d * e;
                    return r;
                }

                /// Per point `a < b`, on the values; a NaN compares false.
                pub inline fn lt(a: Self, b: anytype) Flags {
                    return F.cmp(.lt, a.v, b.v);
                }

                /// Per point `a <= b`, on the values; a NaN compares false.
                pub inline fn le(a: Self, b: anytype) Flags {
                    return F.cmp(.lte, a.v, b.v);
                }
            };
        }

        // ---- private ----

        const Operation = enum { add, sub, mul };

        /// The result of a binary operation whose value is `v`: each lane
        /// from the operands that hold it.
        inline fn combine(
            comptime operation: Operation,
            a: anytype,
            b: anytype,
            v: V,
        ) Of(@TypeOf(a).mask | @TypeOf(b).mask) {
            const R = Of(@TypeOf(a).mask | @TypeOf(b).mask);
            var r: R = .{ .v = v, .d = undefined };
            inline for (&r.d, 0..) |*lane, k| {
                const unknown = comptime unknownAt(R.lanes, k);
                const in_a = comptime slotOf(@TypeOf(a).lanes, unknown);
                const in_b = comptime slotOf(@TypeOf(b).lanes, unknown);
                comptime assert(in_a != null or in_b != null);
                lane.* = switch (operation) {
                    .add => if (in_b == null) a.d[in_a.?] else if (in_a == null) b.d[in_b.?] else a.d[in_a.?] + b.d[in_b.?],
                    .sub => if (in_b == null) a.d[in_a.?] else if (in_a == null) -b.d[in_b.?] else a.d[in_a.?] - b.d[in_b.?],
                    .mul => if (in_b == null)
                        a.d[in_a.?] * b.v
                    else if (in_a == null)
                        b.d[in_b.?] * a.v
                    else
                        a.d[in_a.?] * b.v + b.d[in_b.?] * a.v,
                };
            }
            return r;
        }

        /// The lane of `x` for `unknown`, or `otherwise` when `x` holds none.
        inline fn laneOr(x: anytype, comptime unknown: comptime_int, otherwise: V) V {
            const slot = comptime slotOf(@TypeOf(x).lanes, unknown);
            return if (slot) |index| x.d[index] else otherwise;
        }
    };
}

comptime {
    assert(unknowns_max == 64);
}

// ---- private ----

/// The position of `unknown` among the set bits of `lanes`, ascending, or
/// null when its bit is clear.
fn slotOf(comptime lanes: Mask, comptime unknown: comptime_int) ?usize {
    assert(unknown < unknowns_max);
    const bit = @as(Mask, 1) << unknown;
    if (lanes & bit == 0) return null;
    return @popCount(lanes & (bit - 1));
}

/// The unknown of the `position`-th set bit of `lanes`, ascending.
fn unknownAt(comptime lanes: Mask, comptime position: usize) comptime_int {
    assert(position < @popCount(lanes));
    var rest = lanes;
    for (0..position) |_| rest &= rest - 1;
    return @ctz(rest);
}

// ---- tests ----

const testing = std.testing;
const Lanes = @import("core").lanes.Lanes;

test "slotOf and unknownAt invert each other on every set bit" {
    // Oracle: counting the set bits below each bit by hand for one mask.
    comptime {
        const lanes: Mask = 0b1011_0100;
        const unknowns = [_]comptime_int{ 2, 4, 5, 7 };
        for (unknowns, 0..) |unknown, position| {
            assert(slotOf(lanes, unknown).? == position);
            assert(unknownAt(lanes, position) == unknown);
        }
        assert(slotOf(lanes, 0) == null);
        assert(slotOf(lanes, 6) == null);
    }
}

test "every derivative lane matches a central finite difference of the value" {
    // Oracle: (f(x + h) - f(x - h)) / 2h on the values-only family, which
    // shares no derivative code with the lanes under test.
    const F = Lanes(f64, 1);
    var prng: std.Random.DefaultPrng = .init(0xfa417);
    const random = prng.random();
    for (0..200) |_| {
        var x: [3]f64 = undefined;
        for (&x) |*value| value.* = random.float(f64) * 2 - 1;
        const full = sample(Family(F, 0b111), x);
        try testing.expectEqual(@as(usize, 3), @TypeOf(full).lane_count);
        for (0..3) |unknown| {
            const h = 1e-6;
            var up = x;
            var down = x;
            up[unknown] += h;
            down[unknown] -= h;
            const slope = (sample(Family(F, 0), up).v - sample(Family(F, 0), down).v) / (2 * h);
            try testing.expectApproxEqAbs(slope, full.d[unknown], 1e-7 * @max(1, @abs(slope)));
        }
    }
}

test "the value does not depend on which derivative lanes are carried, bitwise" {
    // Oracle: the values-only instantiation; a NaN and an infinity included.
    const F = Lanes(f64, 1);
    const points = [_][3]f64{
        .{ 0.3, -0.7, 0.2 },
        .{ std.math.nan(f64), 1, 2 },
        .{ 700, std.math.inf(f64), -0.0 },
    };
    for (points) |x| {
        const plain: u64 = @bitCast(sample(Family(F, 0), x).v);
        inline for (.{ 0b001, 0b010, 0b101, 0b111 }) |carried| {
            const value = sample(Family(F, carried), x);
            try testing.expectEqual(plain, @as(u64, @bitCast(value.v)));
            try testing.expectEqual(@as(usize, @popCount(@as(Mask, carried))), @TypeOf(value).lane_count);
        }
    }
}

test "a value holds lanes only for carried unknowns it depends on" {
    // Oracle: the dependency sets worked by hand from the expressions.
    const S = Family(Lanes(f64, 4), 0b011);
    const a = S.probe(0, @splat(1.5));
    const c = S.probe(2, @splat(-2.0));
    try testing.expectEqual(@as(Mask, 0b101), @TypeOf(a.mul(c)).mask);
    try testing.expectEqual(@as(Mask, 0b001), @TypeOf(a.mul(c)).lanes);
    try testing.expectEqual(@as(usize, 0), @TypeOf(c.exp()).lane_count);
    try testing.expectEqual(@as(usize, 0), @TypeOf(S.con(3).add(S.lift(@splat(1)))).lane_count);
    // d(a * c)/da = c, and the derivative by an unknown outside the mask is zero.
    try testing.expectEqual(@as(@Vector(4, f64), @splat(-2.0)), a.mul(c).ddxAt(0));
    try testing.expectEqual(@as(@Vector(4, f64), @splat(0.0)), a.ddxAt(1));
    const widened = a.to(0b111);
    try testing.expectEqual(@as(usize, 2), @TypeOf(widened).lane_count);
    try testing.expectEqual(@as(@Vector(4, f64), @splat(0.0)), widened.d[1]);
}

/// An expression through every primitive: both arms of a select, a shared
/// and a one-sided lane in each binary operation.
fn sample(comptime S: type, x: [3]f64) S.Of(0b111) {
    const a = S.probe(0, x[0]);
    const b = S.probe(1, x[1]);
    const c = S.probe(2, x[2]);
    const product = a.mul(b).add(c.scale(0.5)).sub(a.mul(a));
    const grown = product.exp().mul(S.lift(1.25)).add(S.con(-0.5));
    const other = b.neg().sub(c).mul(a.add(b));
    return S.sel(a.lt(b), grown, other).add(S.sel(c.le(S.con(0)), a, c.to(0b110)));
}
