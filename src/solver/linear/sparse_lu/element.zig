//! The element a factor holds, real or complex, as arithmetic on lane
//! values: a lane family and the type of a value plane in; the value type
//! of one element per lane, its loads and stores, and the operations a
//! replay, a pivoted factor and a solve need out. A complex plane is two
//! planes of one layout, the real parts and the imaginary parts
//! (`Split`), so each part loads as a lane vector exactly as a real plane
//! does and the width-1 instantiation stays the scalar oracle of every
//! wider one. The element follows from the plane's type, so a body written
//! once runs on `G` at an operating point and on `G + jwC` at a frequency.
//! Complex magnitudes are ngspice's `ELEMENT_MAG`, `|re| + |im|`: no square
//! root, and the same order of magnitude as the modulus for the pivot test.
//! Cites: ngspice Sparse 1.3 `spdefs.h` (`ELEMENT_MAG`) and `spfactor.c`
//! (complex pivoting by that magnitude); build brief 4.2 (the batched
//! layout) and section 2 of the smallsignal brief (complex linear algebra
//! on the frozen pattern).
//!
//! Contents:
//! - `pub const Kind = enum(u8)`: real or complex.
//! - `pub fn Split(comptime Plane: type) type`: a complex plane, its two parts.
//! - `pub fn Plane(comptime kind: Kind) type`, `pub fn ConstPlane(comptime kind: Kind) type`: a factor's planes.
//! - `pub fn kindOf(comptime P: type) Kind`: the element a plane type holds.
//! - `pub fn lengthOf(plane: anytype) usize`: the entries a plane holds.
//! - `pub fn allocate(gpa: Allocator, comptime kind: Kind, len: usize) Allocator.Error!Plane(kind)`, `pub fn free(gpa: Allocator, plane: anytype) void`
//! - `pub fn empty(comptime kind: Kind) Plane(kind)`: a plane of no entries.
//! - `pub fn range(plane: anytype, start: usize, end: usize) @TypeOf(plane)`: entries `start .. end` of a plane.
//! - `pub fn List(comptime kind: Kind) type`: a plane grown one entry at a time.
//!     - `pub fn deinit(list: *Self, gpa: Allocator) void`
//!     - `pub fn ensureUnusedCapacity(list: *Self, gpa: Allocator, count: usize) Allocator.Error!void`
//!     - `pub fn appendAssumeCapacity(list: *Self, v: E.V) void`
//!     - `pub fn view(list: *const Self) Plane(kind)`, `pub fn toOwned(list: *Self, gpa: Allocator) Allocator.Error!Plane(kind)`
//! - `pub fn Of(comptime F: type, comptime P: type) type`: the arithmetic of planes of type `P` at lane family `F`.
//! - `pub fn Real(comptime F: type) type`, `pub fn Complex(comptime F: type) type`: the two, each with
//!     - `pub const Lane`, `pub const V`, `pub const kind`
//!     - `pub inline fn load(plane: anytype, at: usize) V`, `pub inline fn store(plane: anytype, at: usize, v: V) void`
//!     - `pub inline fn broadcast(plane: anytype, at: usize) V`: one entry in every lane.
//!     - `pub inline fn zero() V`, `pub inline fn one() V`
//!     - `pub inline fn add(a: V, b: V) V`, `pub inline fn sub(a: V, b: V) V`, `pub inline fn mul(a: V, b: V) V`, `pub inline fn div(a: V, b: V) V`
//!     - `pub inline fn magnitude(a: V) F.V`, `pub inline fn residue(a: V) F.V`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;

/// What one entry of a factor is.
pub const Kind = enum(u8) { real, complex };

/// The alignment of every plane: a cache line, so that no full-width load
/// straddles two (tiles ran 1.06 to 1.08 times faster for it, lane groups
/// up to 1.34; DECISIONS SO7).
const alignment: std.mem.Alignment = .@"64";

/// A complex value plane: the real parts in `re`, the imaginary parts in
/// `im`, each with the layout of a real plane (`entry * lane_count + lane`).
/// `Plane` is a slice, a constant slice or a GPU column.
pub fn Split(comptime Plane_: type) type {
    return struct { re: Plane_, im: Plane_ };
}

/// The mutable plane type of a factor of `kind`.
pub fn Plane(comptime kind: Kind) type {
    return switch (kind) {
        .real => []f64,
        .complex => Split([]f64),
    };
}

/// The read-only plane type of a factor of `kind`: the matrix values it factors.
pub fn ConstPlane(comptime kind: Kind) type {
    return switch (kind) {
        .real => []const f64,
        .complex => Split([]const f64),
    };
}

/// The element planes of type `P` hold: complex when `P` has the two parts of `Split`.
pub fn kindOf(comptime P: type) Kind {
    const info = @typeInfo(P);
    if (info == .@"struct" and @hasField(P, "re") and @hasField(P, "im")) return .complex;
    return .real;
}

/// The entries `plane` holds, either part of a complex one.
pub fn lengthOf(plane: anytype) usize {
    return switch (comptime kindOf(@TypeOf(plane))) {
        .real => plane.len,
        .complex => plane.re.len,
    };
}

/// A plane of `len` entries of `kind`, undefined, on a cache line. The caller owns it and
/// must `free` it with `gpa`.
pub fn allocate(gpa: Allocator, comptime kind: Kind, len: usize) Allocator.Error!Plane(kind) {
    switch (kind) {
        .real => return gpa.alignedAlloc(f64, alignment, len),
        .complex => {
            const re = try gpa.alignedAlloc(f64, alignment, len);
            errdefer gpa.free(re);
            return .{ .re = re, .im = try gpa.alignedAlloc(f64, alignment, len) };
        },
    }
}

/// A plane of `kind` with no entries, which `free` takes.
pub fn empty(comptime kind: Kind) Plane(kind) {
    return switch (kind) {
        .real => &.{},
        .complex => .{ .re = &.{}, .im = &.{} },
    };
}

/// Frees a plane `allocate` or `List.toOwned` made, with the same `gpa`.
pub fn free(gpa: Allocator, plane: anytype) void {
    switch (comptime kindOf(@TypeOf(plane))) {
        .real => freePart(gpa, plane),
        .complex => {
            assert(plane.re.len == plane.im.len);
            freePart(gpa, plane.re);
            freePart(gpa, plane.im);
        },
    }
}

/// Entries `start .. end` of `plane`, both parts of a complex one.
/// Asserts that `start <= end`.
pub fn range(plane: anytype, start: usize, end: usize) @TypeOf(plane) {
    assert(start <= end);
    return switch (comptime kindOf(@TypeOf(plane))) {
        .real => plane[start..end],
        .complex => .{ .re = plane.re[start..end], .im = plane.im[start..end] },
    };
}

/// A plane of one lane grown an entry at a time: a pivoted factor's L and
/// U, whose lengths are known only once the factor is done.
pub fn List(comptime kind: Kind) type {
    return struct {
        parts: [part_count]std.array_list.Aligned(f64, alignment) = @splat(.empty),

        const Self = @This();
        const part_count = switch (kind) {
            .real => 1,
            .complex => 2,
        };
        const E = Of(@import("core").lanes.Lanes(f64, 1), Plane(kind));

        /// Frees what the list holds.
        pub fn deinit(list: *Self, gpa: Allocator) void {
            for (&list.parts) |*part| part.deinit(gpa);
        }

        /// Room for `count` more entries. Errors: `OutOfMemory`, the list as it was.
        pub fn ensureUnusedCapacity(list: *Self, gpa: Allocator, count: usize) Allocator.Error!void {
            for (&list.parts) |*part| try part.ensureUnusedCapacity(gpa, count);
        }

        /// Appends `v`. Asserts the room `ensureUnusedCapacity` made.
        pub fn appendAssumeCapacity(list: *Self, v: E.V) void {
            switch (kind) {
                .real => list.parts[0].appendAssumeCapacity(v),
                .complex => {
                    list.parts[0].appendAssumeCapacity(v.re);
                    list.parts[1].appendAssumeCapacity(v.im);
                },
            }
        }

        /// The entries so far, as a plane of one lane.
        pub fn view(list: *const Self) Plane(kind) {
            return switch (kind) {
                .real => list.parts[0].items,
                .complex => .{ .re = list.parts[0].items, .im = list.parts[1].items },
            };
        }

        /// The entries as a plane the caller owns and must `free`; the list
        /// is left empty. Errors: `OutOfMemory`, with nothing handed over
        /// and the list still to be `deinit`ed.
        pub fn toOwned(list: *Self, gpa: Allocator) Allocator.Error!Plane(kind) {
            switch (kind) {
                .real => return list.parts[0].toOwnedSlice(gpa),
                .complex => {
                    assert(list.parts[0].items.len == list.parts[1].items.len);
                    const re = try list.parts[0].toOwnedSlice(gpa);
                    errdefer gpa.free(re);
                    return .{ .re = re, .im = try list.parts[1].toOwnedSlice(gpa) };
                },
            }
        }
    };
}

/// The element arithmetic for planes of type `P` at lane family `F`.
pub fn Of(comptime F: type, comptime P: type) type {
    return switch (comptime kindOf(P)) {
        .real => Real(F),
        .complex => Complex(F),
    };
}

/// One real number per lane: each operation is the plain one, so a real
/// body is the one it was before complex existed, bit for bit.
pub fn Real(comptime F: type) type {
    return struct {
        /// The lane family.
        pub const Lane = F;
        /// One element per lane.
        pub const V = F.V;
        /// Which element this is.
        pub const kind: Kind = .real;

        /// The element at `plane[at ..]`, one per lane.
        pub inline fn load(plane: anytype, at: usize) V {
            return F.load(plane, at);
        }

        /// Writes `v` to `plane[at ..]`, one per lane.
        pub inline fn store(plane: anytype, at: usize, v: V) void {
            F.store(plane, at, v);
        }

        /// `plane[at]` in every lane: an entry of a factor that all lanes share.
        pub inline fn broadcast(plane: anytype, at: usize) V {
            return F.splat(plane[at]);
        }

        /// Zero in every lane.
        pub inline fn zero() V {
            return F.splat(0);
        }

        /// One in every lane.
        pub inline fn one() V {
            return F.splat(1);
        }

        /// `a + b`.
        pub inline fn add(a: V, b: V) V {
            return a + b;
        }

        /// `a - b`.
        pub inline fn sub(a: V, b: V) V {
            return a - b;
        }

        /// `a * b`.
        pub inline fn mul(a: V, b: V) V {
            return a * b;
        }

        /// `a / b`.
        pub inline fn div(a: V, b: V) V {
            return a / b;
        }

        /// `|a|`: what a pivot test and the estimates compare.
        pub inline fn magnitude(a: V) F.V {
            return @abs(a);
        }

        /// Zero where `a` is finite, NaN where it is not.
        pub inline fn residue(a: V) F.V {
            return a - a;
        }
    };
}

/// One complex number per lane, its parts in two lane values.
pub fn Complex(comptime F: type) type {
    return struct {
        /// The lane family of each part.
        pub const Lane = F;
        /// One element per lane.
        pub const V = struct { re: F.V, im: F.V };
        /// Which element this is.
        pub const kind: Kind = .complex;

        /// The element at `plane.re[at ..]` and `plane.im[at ..]`, one per lane.
        pub inline fn load(plane: anytype, at: usize) V {
            return .{ .re = F.load(plane.re, at), .im = F.load(plane.im, at) };
        }

        /// Writes `v`'s parts to `plane.re[at ..]` and `plane.im[at ..]`.
        pub inline fn store(plane: anytype, at: usize, v: V) void {
            F.store(plane.re, at, v.re);
            F.store(plane.im, at, v.im);
        }

        /// `plane.re[at]` and `plane.im[at]` in every lane: an entry of a factor that all lanes share.
        pub inline fn broadcast(plane: anytype, at: usize) V {
            return .{ .re = F.splat(plane.re[at]), .im = F.splat(plane.im[at]) };
        }

        /// Zero in every lane.
        pub inline fn zero() V {
            return .{ .re = F.splat(0), .im = F.splat(0) };
        }

        /// One in every lane.
        pub inline fn one() V {
            return .{ .re = F.splat(1), .im = F.splat(0) };
        }

        /// `a + b`.
        pub inline fn add(a: V, b: V) V {
            return .{ .re = a.re + b.re, .im = a.im + b.im };
        }

        /// `a - b`.
        pub inline fn sub(a: V, b: V) V {
            return .{ .re = a.re - b.re, .im = a.im - b.im };
        }

        /// `a * b`, four products and two sums, never fused.
        pub inline fn mul(a: V, b: V) V {
            return .{ .re = a.re * b.re - a.im * b.im, .im = a.re * b.im + a.im * b.re };
        }

        /// `a / b` as `a conj(b) / |b|^2`. A pivot this divides by is above
        /// `pivtol` in magnitude, so its squared modulus neither underflows
        /// nor overflows for circuit values.
        pub inline fn div(a: V, b: V) V {
            const modulus = b.re * b.re + b.im * b.im;
            return .{ .re = (a.re * b.re + a.im * b.im) / modulus, .im = (a.im * b.re - a.re * b.im) / modulus };
        }

        /// `|re| + |im|`, ngspice's `ELEMENT_MAG`: within a factor of `sqrt 2`
        /// of the modulus, NaN when either part is.
        pub inline fn magnitude(a: V) F.V {
            return @abs(a.re) + @abs(a.im);
        }

        /// Zero where both parts are finite, NaN where either is not.
        pub inline fn residue(a: V) F.V {
            return (a.re - a.re) + (a.im - a.im);
        }
    };
}

comptime {
    assert(kindOf([]f64) == .real);
    assert(kindOf(Split([]const f64)) == .complex);
}

// ---- private ----

/// Frees one part of a plane at the alignment it was allocated with.
fn freePart(gpa: Allocator, part: []f64) void {
    if (part.len == 0) return;
    gpa.free(@as([]align(alignment.toByteUnits()) f64, @alignCast(part)));
}

// ---- tests ----

const testing = std.testing;
const Lanes = @import("core").lanes.Lanes;

test "complex arithmetic agrees with std.math.Complex at width 1 and every lane of width 4 equals width 1" {
    // Oracles: `std.math.Complex(f64)`, which computes the product and the quotient
    // its own way (the quotient in Smith's form), within a few ulps; then the width-4
    // instantiation against the width-1 one, bitwise, NaN and infinity lanes included.
    const C1 = Complex(Lanes(f64, 1));
    const C4 = Complex(Lanes(f64, 4));
    const Reference = std.math.Complex(f64);
    var prng: std.Random.DefaultPrng = .init(0xc0e1);
    const random = prng.random();
    for (0..200) |_| {
        var a: [4]C1.V = undefined;
        var b: [4]C1.V = undefined;
        for (&a, &b) |*x, *y| {
            x.* = .{ .re = random.float(f64) * 4 - 2, .im = random.float(f64) * 4 - 2 };
            y.* = .{ .re = random.float(f64) * 4 - 2, .im = random.float(f64) * 4 - 2 };
        }
        a[2].re = std.math.nan(f64);
        b[3].im = std.math.inf(f64);
        const product = C1.mul(a[0], b[0]);
        const quotient = C1.div(a[0], b[0]);
        const want_product = Reference.init(a[0].re, a[0].im).mul(.init(b[0].re, b[0].im));
        const want_quotient = Reference.init(a[0].re, a[0].im).div(.init(b[0].re, b[0].im));
        try testing.expectApproxEqRel(want_product.re, product.re, 1e-14);
        try testing.expectApproxEqRel(want_product.im, product.im, 1e-14);
        try testing.expectApproxEqRel(want_quotient.re, quotient.re, 1e-12);
        try testing.expectApproxEqRel(want_quotient.im, quotient.im, 1e-12);

        const wide_a: C4.V = .{ .re = .{ a[0].re, a[1].re, a[2].re, a[3].re }, .im = .{ a[0].im, a[1].im, a[2].im, a[3].im } };
        const wide_b: C4.V = .{ .re = .{ b[0].re, b[1].re, b[2].re, b[3].re }, .im = .{ b[0].im, b[1].im, b[2].im, b[3].im } };
        const results = .{ C4.mul(wide_a, wide_b), C4.div(wide_a, wide_b), C4.sub(wide_a, wide_b) };
        inline for (results, .{ C1.mul, C1.div, C1.sub }) |wide, narrow| {
            const parts: [2][4]f64 = .{ wide.re, wide.im };
            for (0..4) |lane| {
                const one = narrow(a[lane], b[lane]);
                try testing.expectEqual(@as(u64, @bitCast(one.re)), @as(u64, @bitCast(parts[0][lane])));
                try testing.expectEqual(@as(u64, @bitCast(one.im)), @as(u64, @bitCast(parts[1][lane])));
            }
        }
    }
}

test "the magnitude is |re| + |im| and the residue flags a non-finite part" {
    // Oracle: worked by hand.
    const C1 = Complex(Lanes(f64, 1));
    try testing.expectEqual(@as(f64, 7), C1.magnitude(.{ .re = -3, .im = 4 }));
    try testing.expectEqual(@as(f64, 0), C1.residue(.{ .re = -3, .im = 4 }));
    try testing.expect(std.math.isNan(C1.residue(.{ .re = 1, .im = std.math.inf(f64) })));
    try testing.expect(std.math.isNan(C1.magnitude(.{ .re = std.math.nan(f64), .im = 0 })));
    const R1 = Real(Lanes(f64, 1));
    try testing.expectEqual(@as(f64, 3), R1.magnitude(-3));
    try testing.expect(std.math.isNan(R1.residue(-std.math.inf(f64))));
}
