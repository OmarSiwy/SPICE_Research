//! How a `.meas` card reads samples: a result's row-major data in, one f64
//! per sample out, from a plain column (real, or one part of a complex one)
//! or a `par()` waveform folded over other columns sample by sample.
//! Cites: ngspice 45 com_measure2.c get_value (the parts of a complex
//! vector), HSPICE `par('expr')` [CR .MEASURE].
//!
//! Contents:
//! - `pub const Part = enum(u8) { real, imag, mag, phase, db, degrees }` with `pub fn fromVectype(u8) Part`, `pub fn of(Part, f64, f64) f64`
//! - `pub const Column = struct` with `pub fn get(Column, usize) f64`
//! - `pub const Waveform = union(enum) { column: Column, par: Par }` with `pub fn get(Waveform, usize) f64`
//! - `pub const Par = struct` with `pub const cache_len`, `pub inline fn get(*const Par, usize) f64`
//! - `Sample.leaf`, public for `fold`
//! - `pub fn columnIndex(names: []const []const u8, name: []const u8) ?usize`
//! - `pub fn placesOf(names: []const []const u8, vector: core.MeasureVector) ?[2]u32`
//! - `pub fn fold(ops: []const core.MeasureOp, leaves: anytype) f64`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");

/// Which number a complex sample gives a card (ngspice get_value). A real
/// column ignores it.
pub const Part = enum(u8) {
    real,
    imag,
    mag,
    /// Radians: ngspice's radtodeg() converts only under `set units=degrees`.
    phase,
    db,
    /// `lstb(p)`'s phase in degrees.
    degrees,

    /// Returns the part a clause's `vectype` letter names: `m`, `i`, `p`,
    /// `d`, `g`; any other letter (`r`, 0) reads the real part.
    pub fn fromVectype(vectype: u8) Part {
        return switch (vectype) {
            'm' => .mag,
            'i' => .imag,
            'p' => .phase,
            'd' => .db,
            'g' => .degrees,
            else => .real, // else: 'r' and an untyped column read the real part
        };
    }

    /// Returns this part of `re + im j`.
    pub fn of(part: Part, re: f64, im: f64) f64 {
        return switch (part) {
            .real => re,
            .imag => im,
            .mag => std.math.hypot(re, im),
            .phase => std.math.atan2(im, re),
            .db => 20 * std.math.log10(std.math.hypot(re, im)),
            .degrees => std.math.radiansToDegrees(std.math.atan2(im, re)),
        };
    }
};

/// One column of a result: sample `i` sits at `data[i * stride + offset]`,
/// its imaginary part next to it when `complex`. Borrows `data`.
pub const Column = struct {
    data: []const f64,
    stride: usize,
    offset: usize,
    complex: bool,
    part: Part,

    /// Returns sample `i`. Asserts that the data holds it.
    pub fn get(c: Column, i: usize) f64 {
        const at = i * c.stride + c.offset;
        assert(at + @intFromBool(c.complex) < c.data.len);
        return if (c.complex) c.part.of(c.data[at], c.data[at + 1]) else c.data[at];
    }
};

/// A `par()` waveform: postfix `ops` over the columns `names` labels, each
/// read like `base` but at its own offset. Borrows `ops` and `names`.
pub const Par = struct {
    base: Column,
    ops: []const core.MeasureOp,
    names: []const []const u8,
    /// Where each of the first `cached` vector ops in `ops` stands (`placesOf`),
    /// resolved once by name instead of per sample.
    // ponytail: 8 slots; vectors past the 8th fall back to a name lookup
    // per sample. Widen if par() expressions grow.
    columns: [cache_len][2]u32 = undefined,
    cached: u8 = 0,

    pub const cache_len = 8;

    /// Returns sample `i`; NaN where a column past the cached ones is missing.
    pub inline fn get(p: *const Par, i: usize) f64 {
        return fold(p.ops, Sample{ .par = p, .i = i });
    }
};

/// What a card reads: a plain column or a `par()` waveform.
pub const Waveform = union(enum) {
    column: Column,
    par: Par,

    /// Returns sample `i`; a `par()` waveform that names a missing column
    /// past its cached ones reads NaN there.
    pub inline fn get(w: *const Waveform, i: usize) f64 {
        return switch (w.*) {
            inline else => |*source| source.get(i),
        };
    }
};

const nan = std.math.nan(f64);

/// Sample `i` of the columns a `par()` waveform reads.
const Sample = struct {
    par: *const Par,
    i: usize,

    pub fn leaf(s: Sample, op: core.MeasureOp, v: usize) f64 {
        return switch (op) {
            .num => |x| x,
            .vector => |vector| blk: {
                const p = s.par;
                assert(p.cached <= Par.cache_len);
                const one, const other = if (v < p.cached) p.columns[v] else (placesOf(p.names, vector) orelse break :blk nan);
                const re = s.value(one, 0) - s.value(other, 0);
                if (!p.base.complex) break :blk re;
                const part: Part = if (vector.part == 0) p.base.part else .fromVectype(vector.part);
                break :blk part.of(re, s.value(one, 1) - s.value(other, 1));
            },
            .measure => nan,
            .add, .sub, .mul, .div, .call => unreachable,
        };
    }

    /// The real (0) or the imaginary (1) half of column `k` at the sample; of ground nothing.
    fn value(s: Sample, k: u32, half: usize) f64 {
        const c = s.par.base;
        return if (k == ground) 0 else c.data[s.i * c.stride + k * @as(usize, if (c.complex) 2 else 1) + half];
    }
};

/// The place of what is no column.
const ground = std.math.maxInt(u32);

/// Returns the columns of `vector` and of what is taken from it, `ground` for none; null where one is missing.
pub fn placesOf(names: []const []const u8, vector: core.MeasureVector) ?[2]u32 {
    var places: [2]u32 = @splat(ground);
    for (&places, [_][]const u8{ vector.name, vector.minus }) |*place, name| {
        if (name.len > 0) place.* = @intCast(columnIndex(names, name) orelse return null);
    }
    return places;
}

/// Returns the column labelled `name`; a bare node name reads `v(name)`,
/// as ngspice's vector lookup does. Case-insensitive. O(columns).
pub fn columnIndex(names: []const []const u8, name: []const u8) ?usize {
    var buf: [256]u8 = undefined;
    const alt = std.fmt.bufPrint(&buf, "v({s})", .{name}) catch name;
    for (names, 0..) |v, i| {
        if (std.ascii.eqlIgnoreCase(v, name) or std.ascii.eqlIgnoreCase(v, alt)) return i;
    }
    return null;
}

/// Folds measure postfix; `leaves.leaf(op, v)` values each `num`, `measure`
/// and `vector` op, `v` counting the vector ops before it. Returns NaN on a
/// stack overflow or underflow, or a malformed tail. The four operations stand
/// here and are no calls, each a branch of its own, for a wave has a million samples.
// comptime interface: the leaves vary (a PARAM card's earlier results, a
// `par()` sample's columns); two cases, and a runtime pointer per leaf would
// cost a call per sample.
pub fn fold(ops: []const core.MeasureOp, leaves: anytype) f64 {
    var stack: [core.measure_stack]f64 = undefined;
    var n: usize = 0;
    var vectors: usize = 0;
    for (ops) |op| switch (op) {
        .num => |x| {
            if (n == stack.len) return nan;
            stack[n] = x;
            n += 1;
        },
        .measure, .vector => {
            if (n == stack.len) return nan;
            stack[n] = leaves.leaf(op, vectors);
            vectors += @intFromBool(op == .vector);
            n += 1;
        },
        inline .add, .sub, .mul, .div => |_, kind| {
            if (n < 2) return nan;
            n -= 1;
            const b = stack[n];
            const x = &stack[n - 1];
            x.* = switch (kind) {
                .add => x.* + b,
                .sub => x.* - b,
                .mul => x.* * b,
                .div => x.* / b,
                else => comptime unreachable,
            };
        },
        .call => |call| {
            @branchHint(.unlikely);
            assert(call.takes > 0);
            if (n < call.takes) return nan;
            n -= call.takes;
            stack[n] = call.of(stack[n..][0..call.takes]);
            n += 1;
        },
    };
    assert(n <= stack.len);
    assert(vectors <= ops.len);
    return if (n == 1) stack[0] else nan;
}

// ---- tests ----

test "a complex column reads the part its vectype names" {
    // Oracle: 3 + 4j has magnitude 5, 20·log10(5) dB, atan2(4, 3) rad.
    const c: Column = .{ .data = &.{ 0, 0, 3, 4 }, .stride = 4, .offset = 2, .complex = true, .part = .real };
    var x = c;
    try std.testing.expectEqual(3, x.get(0));
    x.part = .fromVectype('i');
    try std.testing.expectEqual(4, x.get(0));
    x.part = .fromVectype('m');
    try std.testing.expectEqual(5, x.get(0));
    x.part = .fromVectype('d');
    try std.testing.expectApproxEqRel(20 * std.math.log10(5.0), x.get(0), 1e-15);
    x.part = .fromVectype('p');
    try std.testing.expectApproxEqRel(0.9272952180016122, x.get(0), 1e-15);
    x.part = .fromVectype('g');
    try std.testing.expectApproxEqRel(53.13010235415598, x.get(0), 1e-14);
    try std.testing.expectEqual(Part.real, Part.fromVectype('r'));
}

test columnIndex {
    const names: []const []const u8 = &.{ "time", "V(Out)", "i(v1)" };
    try std.testing.expectEqual(1, columnIndex(names, "out").?);
    try std.testing.expectEqual(2, columnIndex(names, "I(V1)").?);
    try std.testing.expectEqual(null, columnIndex(names, "v(z)"));
}
