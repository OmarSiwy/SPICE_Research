//! The lane family every kernel body is generic over: a scalar type and a
//! SIMD width in, the types and operations that carry one value and one mask
//! bit per lane out. `Lanes(T, 1)` maps each operation to the scalar
//! operation it replaces, so the width-1 instantiation of a body is its
//! scalar oracle. Lanes are independent points: nothing here reduces across
//! lanes, so no decision couples them. Also the one definition of the
//! batched layout, `laneIndex`.
//! Cites: build brief 4.2 and 4.3; ported from ESpice
//! `src/solver/lane/lanes.zig` (docs/PROVENANCE.md), with the scalar type
//! made a parameter and `load`, `store` and `laneIndex` added.
//!
//! Contents:
//! - `pub const width_max`: the widest lane family, set by the mask type.
//! - `pub inline fn laneIndex(entry: usize, lane: usize, lane_count: usize) usize`: the layout rule.
//! - `pub fn Lanes(comptime T: type, comptime W: usize) type`
//!     - `pub const Scalar = T`, `pub const width = W`
//!     - `pub const V = if (W == 1) T else @Vector(W, T)`
//!     - `pub const Mask = if (W == 1) bool else @Int(.unsigned, W)`
//!     - `pub const none: Mask`, `pub const every: Mask`
//!     - `pub inline fn splat(x: T) V`
//!     - `pub inline fn load(values: anytype, first: usize) V`: a slice, an array pointer or a GPU column.
//!     - `pub inline fn store(values: anytype, first: usize, v: V) void`
//!     - `pub inline fn any(m: Mask) bool`, `pub inline fn all(m: Mask) bool`
//!     - `pub inline fn select(m: Mask, a: V, b: V) V`
//!     - `pub inline fn cmp(comptime op: std.math.CompareOperator, a: V, b: V) Mask`
//!     - `pub inline fn lane(v: V, l: usize) T`
//!     - `pub inline fn both(a: Mask, b: Mask) Mask`, `either`, `not`
//!     - `pub inline fn each(m: Mask) Iter`, `pub const Iter`, `Iter.next`
//! - `pub fn Of(comptime V: type) type`: the family whose `V` is `V`.

const std = @import("std");
const assert = std.debug.assert;

/// The widest lane family: one mask bit per lane in a `u64`.
pub const width_max = 64;

/// The index of `lane` of `entry` in a value plane holding `lane_count`
/// lanes per entry. This is the one definition of the batched layout: the
/// lanes of one entry are adjacent, which is what a SIMD lane load wants and
/// what a batched refactor on a GPU needs (the other order cost 8 to 10
/// times on an A100).
/// Asserts that `lane < lane_count`.
pub inline fn laneIndex(entry: usize, lane: usize, lane_count: usize) usize {
    assert(lane < lane_count);
    return entry * lane_count + lane;
}

/// `W` lanes of `T`. Asserts at compile time that `T` is `f32` or `f64` and
/// that `1 <= W <= width_max`.
pub fn Lanes(comptime T: type, comptime W: usize) type {
    comptime {
        assert(T == f32 or T == f64);
        assert(W >= 1);
        assert(W <= width_max);
    }
    return struct {
        /// The type of one lane's value.
        pub const Scalar = T;
        /// The lane count, for code holding only the family.
        pub const width = W;
        /// One value per lane; `T` itself at `W == 1`.
        pub const V = if (W == 1) T else @Vector(W, T);
        /// One flag per lane, bit `l` for lane `l`; `bool` itself at `W == 1`.
        /// Combine masks with `both`, `either` and `not`: `and` on two flags
        /// lowers to a different select than `&` on two one-bit masks, and
        /// the width-1 probes fold only with the former.
        pub const Mask = if (W == 1) bool else @Int(.unsigned, W);
        /// No lane set.
        pub const none: Mask = if (W == 1) false else 0;
        /// Every lane set.
        pub const every: Mask = if (W == 1) true else std.math.maxInt(Mask);

        /// `x` in every lane; `x` itself at `W == 1`.
        pub inline fn splat(x: T) V {
            return if (W == 1) x else @splat(x);
        }

        /// The `W` adjacent values starting at `values[first]`. `values` is
        /// a slice, a pointer to an array, or a many-item pointer (a GPU
        /// column), whose bound is then the caller's to keep.
        /// Asserts that `first + W <= values.len` when `values` has a length.
        pub inline fn load(values: anytype, first: usize) V {
            if (comptime hasLength(@TypeOf(values))) assert(first + W <= values.len);
            return if (W == 1) values[first] else values[first..][0..W].*;
        }

        /// Writes the lanes of `v` to the `W` adjacent values starting at
        /// `values[first]`; `values` as for `load`.
        /// Asserts that `first + W <= values.len` when `values` has a length.
        pub inline fn store(values: anytype, first: usize, v: V) void {
            if (comptime hasLength(@TypeOf(values))) assert(first + W <= values.len);
            if (W == 1) values[first] = v else values[first..][0..W].* = v;
        }

        /// Whether some lane is set; `m` itself at `W == 1`.
        pub inline fn any(m: Mask) bool {
            return m != none;
        }

        /// Whether every lane is set; `m` itself at `W == 1`.
        pub inline fn all(m: Mask) bool {
            return m == every;
        }

        /// Per lane: `a` where the bit is set, else `b`.
        pub inline fn select(m: Mask, a: V, b: V) V {
            if (W == 1) return if (m) a else b;
            return @select(T, @as(@Vector(W, bool), @bitCast(m)), a, b);
        }

        /// Per lane `a op b`, NaN comparing as IEEE does (false except `.neq`).
        pub inline fn cmp(comptime op: std.math.CompareOperator, a: V, b: V) Mask {
            if (W == 1) return std.math.compare(a, op, b);
            const r: @Vector(W, bool) = switch (op) {
                .lt => a < b,
                .lte => a <= b,
                .eq => a == b,
                .gte => a >= b,
                .gt => a > b,
                .neq => a != b,
            };
            return @bitCast(r);
        }

        /// Lane `l` of `v`. Asserts that `l < W`.
        pub inline fn lane(v: V, l: usize) T {
            assert(l < W);
            if (W == 1) return v;
            return @as([W]T, v)[l];
        }

        /// Lanes in `a` and `b`; `a and b` at `W == 1`.
        pub inline fn both(a: Mask, b: Mask) Mask {
            return if (W == 1) a and b else a & b;
        }

        /// Lanes in `a` or `b`; `a or b` at `W == 1`.
        pub inline fn either(a: Mask, b: Mask) Mask {
            return if (W == 1) a or b else a | b;
        }

        /// Lanes not in `m`.
        pub inline fn not(m: Mask) Mask {
            return if (W == 1) !m else ~m;
        }

        /// The set lanes of `m`, ascending.
        pub inline fn each(m: Mask) Iter {
            return .{ .bits = if (W == 1) @intFromBool(m) else m };
        }

        /// `each`'s cursor: a copy of the mask, cleared lowest bit first.
        pub const Iter = struct {
            bits: @Int(.unsigned, W),

            /// The lowest lane still set, cleared; null once none is.
            pub inline fn next(it: *Iter) ?usize {
                if (it.bits == 0) return null;
                const l: usize = @ctz(it.bits);
                it.bits &= it.bits - 1;
                return l;
            }
        };
    };
}

/// The `Lanes` whose `V` is `V`: `f32`, `f64`, or a vector of either.
pub fn Of(comptime V: type) type {
    return switch (@typeInfo(V)) {
        .vector => |vector| Lanes(vector.child, vector.len),
        else => Lanes(V, 1),
    };
}

// ---- private ----

/// Whether a plane of type `Plane` carries its length: a slice or a pointer
/// to an array, not a many-item pointer.
fn hasLength(comptime Plane: type) bool {
    return @typeInfo(Plane).pointer.size != .many;
}

// ---- tests ----

const testing = std.testing;

test "Lanes(T, W) primitives agree with the scalar operation in every lane, NaN included" {
    // Oracle: the scalar operation applied lane by lane (`std.math.compare`, a plain `if`).
    inline for (.{ f32, f64 }) |T| inline for (.{ 1, 2, 4, 8 }) |W| try expectScalarAgreement(T, W);
}

/// Checks every primitive of `Lanes(T, W)` against the scalar operation on a
/// pool of values that holds NaN, an infinity and both zeros.
fn expectScalarAgreement(comptime T: type, comptime W: usize) !void {
    const L = Lanes(T, W);
    const Bits = @Int(.unsigned, @bitSizeOf(T));
    const nan = std.math.nan(T);
    const pool = [_]T{ -1, 0, -0.0, 2, nan, std.math.inf(T) };
    var a: [W]T = undefined;
    var b: [W]T = undefined;
    for (0..pool.len * pool.len) |k| {
        for (&a, &b, 0..) |*x, *y, l| {
            x.* = pool[(k + l) % pool.len];
            y.* = pool[(k / pool.len + 2 * l) % pool.len];
        }
        const va = L.load(&a, 0);
        const vb = L.load(&b, 0);
        inline for (.{ .lt, .lte, .eq, .gte, .gt, .neq }) |op| {
            const m = L.cmp(op, va, vb);
            const sel = L.select(m, va, vb);
            const bits: @Int(.unsigned, W) = if (W == 1) @intFromBool(m) else m;
            var seen: @TypeOf(bits) = 0;
            var it = L.each(m);
            var prev: ?usize = null;
            while (it.next()) |l| {
                if (prev) |p| try testing.expect(l > p);
                prev = l;
                seen |= @as(@TypeOf(bits), 1) << @intCast(l);
            }
            try testing.expectEqual(bits, seen);
            const m2 = L.cmp(.gt, va, vb);
            try testing.expectEqual(L.both(m, m2), L.not(L.either(L.not(m), L.not(m2))));
            var count: usize = 0;
            for (0..W) |l| {
                const want = std.math.compare(a[l], op, b[l]);
                try testing.expectEqual(want, (bits >> @intCast(l)) & 1 != 0);
                const pick = if (want) a[l] else b[l];
                try testing.expectEqual(@as(Bits, @bitCast(pick)), @as(Bits, @bitCast(L.lane(sel, l))));
                count += @intFromBool(want);
            }
            try testing.expectEqual(count != 0, L.any(m));
            try testing.expectEqual(count == W, L.all(m));
        }
    }
    try testing.expectEqual(@as(T, 3), L.lane(L.splat(3), W - 1));
    try testing.expect(!L.any(L.none));
    try testing.expect(L.all(L.every));
    try testing.expect(Of(L.V) == L);
}

test "load and store move exactly W adjacent values" {
    // Oracle: the untouched cells around the window keep a sentinel value.
    inline for (.{ 1, 2, 4, 8 }) |W| {
        const L = Lanes(f64, W);
        var source: [W + 2]f64 = undefined;
        for (&source, 0..) |*x, i| x.* = @floatFromInt(i * i);
        var target: [W + 2]f64 = @splat(-7);
        L.store(&target, 1, L.load(&source, 1));
        try testing.expectEqual(@as(f64, -7), target[0]);
        try testing.expectEqual(@as(f64, -7), target[W + 1]);
        try testing.expectEqualSlices(f64, source[1 .. W + 1], target[1 .. W + 1]);
    }
}

test laneIndex {
    // Oracle: counting. Walking entries then lanes must visit 0 .. n * L - 1 once each, in order.
    const lane_count = 5;
    var expected: usize = 0;
    for (0..7) |entry| for (0..lane_count) |lane| {
        try testing.expectEqual(expected, laneIndex(entry, lane, lane_count));
        expected += 1;
    };
    try testing.expectEqual(@as(usize, 35), expected);
}
