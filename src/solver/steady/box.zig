//! A circuit driven by several tones that share no useful period, as a box of phases: each tone's frequency, its harmonics
//! and its phases in; the products of the harmonics, and the sums between them and the values at the phases, out. A wave has
//! one phase a tone, and is the sum of `Y_k exp(j k.p)` over the products `k` of the box, `|k_a| <= K_a`.
//! The first axis is the strongest tone's and has `2 K + 1` phases, as an axis between the first and the last has. The last
//! has `K + 2`: a device gives its slopes with its value, and a slope along the axis is a second sample. With `A_k` the
//! plain mean of `F exp(-j k.p)` over the phases and `B_k` that of `-j F' exp(-j k.p)`, `F' = dF/dp` along that axis,
//! `F_k = A_k + sign(k) (B_k - k A_k) / N` takes away what `N` phases mistake for harmonic `k` nearest by, `k - N sign(k)`.
//!
//! The rules of this design, for whoever changes it:
//! - Every node and every device has every product of the box. None is cut from it, and the phases are a full product of
//!   equal spacings, an axis at a time: no lattice.
//! - No node and no device has harmonics of its own, and the counts are the user's from the first round to the last.
//! - Each round solves for all products at once with the slopes at the present wave, never one order after the other with
//!   the slopes of the strongest tone's orbit.
//! - Devices that were to sleep along an axis would keep their own slopes; they are never summed into one matrix.
//! - There is one preconditioner and one answer.
//! - What is printed of the box is the reader's to choose, and changes nothing here.
//! Cites: L. O. Chua and A. Ushida, memorandum UCB/ERL M80/55, 16 December 1980 (a wave as the sum over all products of the
//! harmonics, and its balance by Fourier analysis in as many dimensions as there are tones, which they call known); M. Unser and
//! J. Zerubia, IEEE Trans. Circuits and Systems II 45(8), 1998, on A. Papoulis, the same 24(11), 1977 (a wave from samples of itself and of its derivative at half
//! the rate); docs/DECISIONS.md P37.
//!
//! Contents:
//! - `pub const axes_max`: the most tones.
//! - `pub const at_zero`: how near zero what is left of two frequencies is nothing.
//! - `pub const Last = enum`: how many phases the last axis has.
//! - `pub const Axis = struct`, `pub const Mix`: a tone, and a product by its harmonic of each.
//! - `pub fn productOf(axes: []const Axis, hertz: f64) ?Mix`: the product of lowest order at a frequency.
//! - `pub const Box = struct`: the products and the sums of one box.
//!     - `pub fn init(gpa: Allocator, axes: []const Axis, last_axis: Last) Allocator.Error!Box`
//!     - `pub fn deinit(box: *Box, gpa: Allocator) void`
//!     - `pub fn find(box: *const Box, mix: Mix) ?u32`
//!     - `pub fn weakOrder(box: *const Box, product: usize) u32`
//!     - `pub fn taperOf(box: *const Box, product: usize) f64`
//!     - `pub fn turn(box: *Box, shift: f64) void`
//!     - `pub fn angle(box: *const Box, axis: usize, phase: usize) f64`
//!     - `pub fn waves(box: *const Box, kind: Kind, harmonics: []const f64, out: []f64, room: []f64) void`
//!     - `pub fn project(box: *const Box, values: []const f64, slopes: []const f64, out: []f64, room: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const Split = @import("sparse_lu").Split;

/// The most tones of a box.
pub const axes_max = 8;

/// A sum of tones and a frequency that are this near each other, as a share of that, are one.
pub const at_zero = 1e-9;

/// A product by its harmonic of each axis.
pub const Mix = [axes_max]i16;

/// A tone: its frequency, and how many of its harmonics there are.
pub const Axis = struct { hertz: f64, harmonics: u16 };

/// The phases of the last axis: `K + 2` with the slopes as samples, or `2 K + 1` without.
pub const Last = enum { slopes, plain };

/// The products and the sums of one box. A wave is real, so of a product and its conjugate one stands for both, that at a frequency of zero or more. An entry's
/// harmonics are `2 H` numbers side by side, the real parts of `H` products and then the imaginary ones; its values `P`, the first axis's phases the fastest and the last's the slowest.
pub const Box = struct {
    axes: [axes_max]Axis,
    count: u8,
    /// The phases of each axis, and of all together.
    phases: [axes_max]u32,
    all: u32,
    /// Rows of the first axis's phases, and of its harmonics `0 .. K`, each one combination of the others'.
    rows: u32,
    bands: u32,
    /// The products by rising frequency, the mean first: the harmonic of each axis, and the angular frequency.
    mixes: []const Mix,
    omega: []const f64,
    /// For each cell of the harmonics' grid, `[band][k]`, its product and the sign of its imaginary part there; for each product a cell of its own.
    product_of: []const u32,
    sign_of: []const f64,
    cell_of: []const u32,
    arena: std.heap.ArenaAllocator,
    /// The phases begin at this share of a spacing.
    shift: f64 = 0,
    /// Cosines and sines of the first axis, `[k][phase]` and `[phase][k]`, a row padded to whole lanes.
    strong: [2]Split([]f64),
    /// Of the other axes: harmonics to phases, phases to harmonics; and of the last, by its slopes.
    outward: [axes_max]Matrix,
    inward: [axes_max]Matrix,
    outward_slope: Matrix,
    inward_slope: Matrix,
    /// The derivative along the last axis at each of its phases, by the values at all of them: `[phase][phase]`.
    derivative: []f64,
    /// What `waves` and `project` want of `room`.
    room: usize,

    /// What `waves` gives: the values, or their derivative along the last axis.
    pub const Kind = enum { value, slope };

    /// The box of `axes`, its phases at no shift. Caller owns it and must `deinit` it with `gpa`. Errors: `OutOfMemory`.
    /// Asserts two axes at least, each of a harmonic and a frequency above zero.
    pub fn init(gpa: Allocator, axes: []const Axis, last_axis: Last) Allocator.Error!Box {
        assert(axes.len >= 2 and axes.len <= axes_max);
        if (std.debug.runtime_safety) for (axes) |axis| assert(axis.harmonics >= 1 and axis.hertz > 0);
        var box: Box = undefined;
        box.arena = .init(gpa);
        errdefer box.arena.deinit();
        const arena = box.arena.allocator();
        box.count, box.shift = .{ @intCast(axes.len), 0 };
        @memcpy(box.axes[0..axes.len], axes);
        box.all, box.bands = .{ 1, 1 };
        var most: usize = 1;
        for (axes, box.phases[0..axes.len], 0..) |axis, *phases, at| {
            const harmonics = 2 * @as(u32, axis.harmonics) + 1;
            phases.* = if (at + 1 == axes.len and last_axis == .slopes) axis.harmonics + 2 else harmonics;
            box.all *= phases.*;
            if (at > 0) box.bands *= harmonics;
            if (at > 0) most *= @max(phases.*, harmonics);
        }
        box.rows = box.all / box.phases[0];
        box.room = 8 * most * rowOf(axes[0].harmonics + 1) + 2 * rowOf(box.phases[0]);

        // One of each pair: the first harmonic that is not zero is positive, then the whole turned where its frequency is under zero.
        const Product = struct { mix: Mix, omega: f64 };
        const products = try arena.alloc(Product, (@as(usize, box.bands) * (2 * @as(usize, axes[0].harmonics) + 1) + 1) / 2);
        var next: usize = 0;
        for (0..box.bands) |band| for (0..2 * @as(usize, axes[0].harmonics) + 1) |k| {
            const mix = box.mixOf(band, @as(i32, @intCast(k)) - axes[0].harmonics);
            const leading = for (mix) |one| {
                if (one != 0) break one;
            } else 0;
            if (leading < 0) continue;
            var omega: f64 = 0;
            for (axes, mix[0..axes.len]) |axis, one| omega += 2 * std.math.pi * axis.hertz * @as(f64, @floatFromInt(one));
            products[next] = .{ .mix = if (omega < 0) negated(mix) else mix, .omega = @abs(omega) };
            next += 1;
        };
        assert(next == products.len);
        std.mem.sort(Product, products, {}, struct {
            fn before(_: void, a: Product, b: Product) bool {
                if (orderOf(&a.mix) == 0 or orderOf(&b.mix) == 0) return orderOf(&a.mix) == 0 and orderOf(&b.mix) > 0;
                return a.omega < b.omega;
            }
        }.before);
        const mixes, const omegas = .{ try arena.alloc(Mix, next), try arena.alloc(f64, next) };
        for (products, mixes, omegas) |product, *mix, *omega| mix.*, omega.* = .{ product.mix, product.omega };
        box.mixes, box.omega = .{ mixes, omegas };

        const columns = @as(usize, axes[0].harmonics) + 1;
        const product_of, const sign_of, const cell_of = .{ try arena.alloc(u32, box.bands * columns), try arena.alloc(f64, box.bands * columns), try arena.alloc(u32, next) };
        for (mixes, 0..) |mix, product| for ([_]f64{ -1, 1 }) |sign| {
            const own = if (sign < 0) negated(mix) else mix;
            if (own[0] < 0) continue;
            const cell = box.bandOf(own) * columns + @as(usize, @intCast(own[0]));
            product_of[cell], sign_of[cell], cell_of[product] = .{ @intCast(product), sign, @intCast(cell) };
        };
        box.product_of, box.sign_of, box.cell_of = .{ product_of, sign_of, cell_of };

        for (&box.strong, [2]usize{ columns * rowOf(box.phases[0]), box.phases[0] * rowOf(columns) }) |*table, size| table.* = .{ .re = try arena.alloc(f64, size), .im = try arena.alloc(f64, size) };
        for (1..axes.len) |at| {
            const harmonics = 2 * @as(usize, axes[at].harmonics) + 1;
            box.outward[at] = try .init(arena, box.phases[at], harmonics);
            box.inward[at] = try .init(arena, harmonics, box.phases[at]);
        }
        const last = axes.len - 1;
        box.outward_slope = try .init(arena, box.outward[last].rows, box.outward[last].columns);
        box.inward_slope = try .init(arena, box.inward[last].rows, box.inward[last].columns);
        const count = box.phases[last];
        box.derivative = try arena.alloc(f64, count * count);
        for (0..count) |to| for (0..count) |from| {
            const lag = @as(f64, @floatFromInt(to)) - @as(f64, @floatFromInt(from));
            const half = std.math.pi * lag / @as(f64, @floatFromInt(count));
            const sign: f64 = if (@mod(lag, 2) == 0) 0.5 else -0.5;
            box.derivative[to * count + from] = if (to == from) 0 else sign / if (count % 2 == 1) @sin(half) else @tan(half);
        };
        box.turn(0);
        return box;
    }

    /// Frees the tables with the `gpa` that `init` used.
    pub fn deinit(box: *Box, _: Allocator) void {
        box.arena.deinit();
        box.* = undefined;
    }

    /// The product that is `mix` or its conjugate, and is at a frequency of zero or more; null outside of the box.
    pub fn find(box: *const Box, mix: Mix) ?u32 {
        for (box.mixes, 0..) |own, product| if (std.meta.eql(own, mix) or std.meta.eql(own, negated(mix))) return @intCast(product);
        return null;
    }

    /// The order of `product` in all tones but the first.
    pub fn weakOrder(box: *const Box, product: usize) u32 {
        return orderOf(box.mixes[product][1..]);
    }

    /// What `project` gives of `product` where its `slopes` are zero, as a share of the plain mean over the phases.
    pub fn taperOf(box: *const Box, product: usize) f64 {
        const last = box.count - 1;
        return 1 - @as(f64, @floatFromInt(@abs(box.mixes[product][last]))) / @as(f64, @floatFromInt(box.phases[last]));
    }

    /// Has the phases of every axis begin at `shift` of a spacing.
    pub fn turn(box: *Box, shift: f64) void {
        box.shift = shift;
        const harmonics, const phases = .{ @as(usize, box.axes[0].harmonics) + 1, box.phases[0] };
        for (box.strong) |table| for ([2][]f64{ table.re, table.im }) |part| @memset(part, 0);
        for (0..phases) |phase| for (0..harmonics) |k| {
            const turned = @as(f64, @floatFromInt(k)) * box.angle(0, phase);
            box.strong[0].re[k * rowOf(phases) + phase], box.strong[0].im[k * rowOf(phases) + phase] = .{ @cos(turned), @sin(turned) };
            box.strong[1].re[phase * rowOf(harmonics) + k], box.strong[1].im[phase * rowOf(harmonics) + k] = .{ @cos(turned), @sin(turned) };
        };
        for (1..box.count) |at| {
            const is_last = at + 1 == box.count;
            const all: f64 = @floatFromInt(box.phases[at]);
            for (0..box.phases[at]) |phase| for (0..box.outward[at].columns) |column| {
                const k = @as(f64, @floatFromInt(column)) - @as(f64, @floatFromInt(box.axes[at].harmonics));
                const cos, const sin = .{ @cos(k * box.angle(at, phase)), @sin(k * box.angle(at, phase)) };
                box.outward[at].set(phase, column, cos, sin);
                const share = if (is_last) (1 - @abs(k) / all) / all else 1 / all;
                box.inward[at].set(column, phase, share * cos, -share * sin);
                if (!is_last) continue;
                box.outward_slope.set(phase, column, -k * sin, k * cos);
                // `-j exp(-j k p)`, by the sign of `k`.
                const own = std.math.sign(k) / (all * all);
                box.inward_slope.set(column, phase, -own * sin, -own * cos);
            };
        }
    }

    /// The angle of `phase` of an axis, in radians.
    pub fn angle(box: *const Box, axis: usize, phase: usize) f64 {
        return 2 * std.math.pi * (@as(f64, @floatFromInt(phase)) + box.shift) / @as(f64, @floatFromInt(box.phases[axis]));
    }

    /// One entry's values at the phases, or its slopes along the last axis there, from its `harmonics`. Allocates nothing. Asserts the sizes, `room` of `box.room`.
    pub fn waves(box: *const Box, kind: Kind, harmonics: []const f64, out: []f64, room: []f64) void {
        const products, const columns = .{ box.mixes.len, @as(usize, box.axes[0].harmonics) + 1 };
        assert(harmonics.len == 2 * products and out.len == box.all);
        const row = rowOf(columns);
        var rest = room[0..box.room];
        const half = (rest.len - 2 * rowOf(box.phases[0])) / 4;
        var from: Split([]f64) = .{ .re = take(&rest, half), .im = take(&rest, half) };
        var into: Split([]f64) = .{ .re = take(&rest, half), .im = take(&rest, half) };
        for (0..box.bands) |band| {
            for (0..columns) |k| {
                const cell = band * columns + k;
                from.re[band * row + k] = harmonics[box.product_of[cell]];
                from.im[band * row + k] = box.sign_of[cell] * harmonics[products + box.product_of[cell]];
            }
            for (columns..row) |k| from.re[band * row + k], from.im[band * row + k] = .{ 0, 0 };
        }
        // The axes from the last on, each with the others' harmonics below it and their phases above.
        var outer: usize = 1;
        var inner = @as(usize, box.bands) * row;
        var at: usize = box.count;
        while (at > 1) {
            at -= 1;
            const matrix = if (kind == .slope and at + 1 == box.count) &box.outward_slope else &box.outward[at];
            inner /= matrix.columns;
            matrix.along(outer, inner, .set, from, into);
            outer *= matrix.rows;
            std.mem.swap(Split([]f64), &from, &into);
        }
        const phases = box.phases[0];
        for (0..box.rows) |line| {
            const lanes = rest[0..rowOf(phases)];
            const re, const im = .{ from.re[line * row ..][0..columns], from.im[line * row ..][0..columns] };
            var first: usize = 0;
            while (first < phases) : (first += width) {
                var sums = F.splat(0);
                for (re[1..], im[1..], 1..) |a, b, k| {
                    const place = k * rowOf(phases) + first;
                    sums += F.splat(a) * F.load(box.strong[0].re, place) - F.splat(b) * F.load(box.strong[0].im, place);
                }
                F.store(lanes, first, F.splat(re[0]) + sums + sums);
            }
            @memcpy(out[line * phases ..][0..phases], lanes[0..phases]);
        }
    }

    /// The harmonics `out` of one entry from its `values` at the phases and its `slopes` along the last axis there. Allocates nothing. Asserts the sizes, `room` of `box.room`.
    pub fn project(box: *const Box, values: []const f64, slopes: []const f64, out: []f64, room: []f64) void {
        const products, const columns = .{ box.mixes.len, @as(usize, box.axes[0].harmonics) + 1 };
        assert(values.len == box.all and slopes.len == box.all and out.len == 2 * products);
        const row, const phases = .{ rowOf(columns), box.phases[0] };
        var rest = room[0..box.room];
        const half = (rest.len - 2 * rowOf(phases)) / 8;
        var made: [2]Split([]f64) = undefined;
        const last = box.count - 1;
        for ([2][]const f64{ values, slopes }, &made) |samples, *result| {
            var from: Split([]f64) = .{ .re = take(&rest, half), .im = take(&rest, half) };
            var into: Split([]f64) = .{ .re = take(&rest, half), .im = take(&rest, half) };
            const share = F.splat(1 / @as(f64, @floatFromInt(phases)));
            for (0..box.rows) |line| {
                var first: usize = 0;
                while (first < row) : (first += width) {
                    var re, var im = .{ F.splat(0), F.splat(0) };
                    for (samples[line * phases ..][0..phases], 0..) |value, phase| {
                        re += F.splat(value) * F.load(box.strong[1].re, phase * row + first);
                        im -= F.splat(value) * F.load(box.strong[1].im, phase * row + first);
                    }
                    F.store(from.re, line * row + first, re * share);
                    F.store(from.im, line * row + first, im * share);
                }
            }
            var outer = @as(usize, box.rows);
            var inner = row;
            for (1..last) |at| {
                outer /= box.inward[at].columns;
                box.inward[at].along(outer, inner, .set, from, into);
                inner *= box.inward[at].rows;
                std.mem.swap(Split([]f64), &from, &into);
            }
            result.* = from;
        }
        // The last axis takes both into one. What is over of the slopes' half is where it goes.
        const inner = @as(usize, box.bands) / box.inward[last].rows * row;
        var spare = room[0 .. 2 * half];
        if (made[0].re.ptr == spare.ptr) spare = room[2 * half ..][0 .. 2 * half];
        const sum: Split([]f64) = .{ .re = spare[0..half], .im = spare[half..] };
        box.inward[last].along(1, inner, .set, made[0], sum);
        box.inward_slope.along(1, inner, .add, made[1], sum);
        for (box.cell_of, out[0..products], out[products..]) |cell, *re, *im| {
            const place = cell / columns * row + cell % columns;
            re.*, im.* = .{ sum.re[place], box.sign_of[cell] * sum.im[place] };
        }
    }

    // ---- private ----

    /// The harmonics of combination `band` of the axes after the first, the second the fastest, with `k` of the first.
    fn mixOf(box: *const Box, band: usize, k: i32) Mix {
        var mix: Mix = @splat(0);
        mix[0] = @intCast(k);
        var left = band;
        for (box.axes[1..box.count], mix[1..box.count]) |axis, *own| {
            const size = 2 * @as(usize, axis.harmonics) + 1;
            own.* = @intCast(@as(i32, @intCast(left % size)) - axis.harmonics);
            left /= size;
        }
        return mix;
    }

    /// The combination that `mix` has of the axes after the first.
    fn bandOf(box: *const Box, mix: Mix) usize {
        var band: usize = 0;
        var at: usize = box.count;
        while (at > 1) {
            at -= 1;
            band = band * (2 * @as(usize, box.axes[at].harmonics) + 1) + @as(usize, @intCast(@as(i32, mix[at]) + box.axes[at].harmonics));
        }
        return band;
    }
};

/// The strong harmonics or phases that one pass makes, and the padding of their rows.
const width = 8;
const F = core.lanes.Lanes(f64, width);

/// A complex matrix along one axis, by rows.
const Matrix = struct {
    rows: usize,
    columns: usize,
    re: []f64,
    im: []f64,

    fn init(arena: Allocator, rows: usize, columns: usize) Allocator.Error!Matrix {
        return .{ .rows = rows, .columns = columns, .re = try arena.alloc(f64, rows * columns), .im = try arena.alloc(f64, rows * columns) };
    }

    fn set(matrix: *const Matrix, row: usize, column: usize, re: f64, im: f64) void {
        matrix.re[row * matrix.columns + column], matrix.im[row * matrix.columns + column] = .{ re, im };
    }

    /// `into[outer][rows][inner] = matrix from[outer][columns][inner]`, or that added to it. Asserts whole lanes of `inner`.
    fn along(matrix: *const Matrix, outer: usize, inner: usize, comptime how: enum { set, add }, from: Split([]f64), into: Split([]f64)) void {
        assert(inner % width == 0);
        for (0..outer) |block| for (0..matrix.rows) |row| {
            const to = (block * matrix.rows + row) * inner;
            var first: usize = 0;
            while (first < inner) : (first += width) {
                var re = if (how == .add) F.load(into.re, to + first) else F.splat(0);
                var im = if (how == .add) F.load(into.im, to + first) else F.splat(0);
                for (matrix.re[row * matrix.columns ..][0..matrix.columns], matrix.im[row * matrix.columns ..][0..matrix.columns], 0..) |a, b, column| {
                    const place = (block * matrix.columns + column) * inner + first;
                    const x, const y = .{ F.load(from.re, place), F.load(from.im, place) };
                    re += F.splat(a) * x - F.splat(b) * y;
                    im += F.splat(a) * y + F.splat(b) * x;
                }
                F.store(into.re, to + first, re);
                F.store(into.im, to + first, im);
            }
        };
    }
};

/// The product of lowest order `sum |k_a|` of `axes` that stands at `hertz`, which is not zero, up to the digits that are typed; null where the box has none.
pub fn productOf(axes: []const Axis, hertz: f64) ?Mix {
    var mix: Mix = @splat(0);
    for (axes, mix[0..axes.len]) |axis, *k| k.* = -@as(i16, @intCast(axis.harmonics));
    var found: ?Mix = null;
    var least: u32 = std.math.maxInt(u32);
    while (true) {
        var at: f64 = 0;
        for (axes, mix[0..axes.len]) |axis, k| at += @as(f64, @floatFromInt(k)) * axis.hertz;
        if (orderOf(&mix) < least and @abs(at - hertz) <= 1e-6 * @abs(hertz)) found, least = .{ mix, orderOf(&mix) };
        // The first axis turns the fastest.
        for (axes, mix[0..axes.len]) |axis, *k| {
            k.* += 1;
            if (k.* <= axis.harmonics) break;
            k.* = -@as(i16, @intCast(axis.harmonics));
        } else return found;
    }
}

// ---- private ----

/// `count` values in whole lanes.
fn rowOf(count: usize) usize {
    return std.mem.alignForward(usize, count, width);
}

fn negated(mix: Mix) Mix {
    var other = mix;
    for (&other) |*k| k.* = -k.*;
    return other;
}

fn orderOf(mix: []const i16) u32 {
    var order: u32 = 0;
    for (mix) |k| order += @abs(k);
    return order;
}

// ---- tests ----

const testing = std.testing;

/// The value of the wave `harmonics` at the angles `at`, or of its derivative by the last, as the sum over the whole box: the definition.
fn plain(box: *const Box, harmonics: []const f64, at: []const f64, kind: Box.Kind) f64 {
    var sum: f64 = 0;
    for (box.mixes, 0..) |mix, product| {
        var turned: f64 = 0;
        for (mix[0..box.count], at) |k, one| turned += @as(f64, @floatFromInt(k)) * one;
        const re, const im = .{ harmonics[product], harmonics[box.mixes.len + product] };
        const both: f64 = if (orderOf(&mix) == 0) 1 else 2;
        const k: f64 = @floatFromInt(mix[box.count - 1]);
        sum += both * if (kind == .value) re * @cos(turned) - im * @sin(turned) else -k * (re * @sin(turned) + im * @cos(turned));
    }
    return sum;
}

test "a box's waves are the sums over its products, and the projection gives the harmonics back" {
    // Oracle: the sum of every product at every phase as the definition has it; and for the way back the harmonics that the waves were made of.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(5);
    for ([_][]const Axis{
        &.{ .{ .hertz = 1e3, .harmonics = 3 }, .{ .hertz = 1.3e3, .harmonics = 2 } },
        &.{ .{ .hertz = 1e9, .harmonics = 9 }, .{ .hertz = 1.01e9, .harmonics = 1 }, .{ .hertz = 13e6, .harmonics = 3 } },
        &.{ .{ .hertz = 1, .harmonics = 1 }, .{ .hertz = std.math.sqrt2, .harmonics = 1 }, .{ .hertz = 3.3, .harmonics = 2 }, .{ .hertz = 0.17, .harmonics = 2 } },
    }) |axes| {
        var box: Box = try .init(gpa, axes, .slopes);
        defer box.deinit(gpa);
        box.turn(1.0 / 3.0);
        const harmonics = try gpa.alloc(f64, 4 * box.mixes.len);
        defer gpa.free(harmonics);
        const values = try gpa.alloc(f64, 2 * box.all + box.room);
        defer gpa.free(values);
        for (harmonics) |*value| value.* = prng.random().floatNorm(f64);
        harmonics[box.mixes.len] = 0; // the mean is real
        const given, const back = .{ harmonics[0 .. 2 * box.mixes.len], harmonics[2 * box.mixes.len ..] };
        box.waves(.value, given, values[0..box.all], values[2 * box.all ..]);
        box.waves(.slope, given, values[box.all..][0..box.all], values[2 * box.all ..]);
        for (0..box.all) |phase| {
            var at: [axes_max]f64 = undefined;
            var left = phase;
            for (0..box.count) |axis| {
                at[axis] = box.angle(axis, left % box.phases[axis]);
                left /= box.phases[axis];
            }
            try testing.expectApproxEqAbs(plain(&box, given, at[0..box.count], .value), values[phase], 1e-11);
            try testing.expectApproxEqAbs(plain(&box, given, at[0..box.count], .slope), values[box.all + phase], 1e-11);
        }
        box.project(values[0..box.all], values[box.all..][0..box.all], back, values[2 * box.all ..]);
        for (given, back) |want, got| try testing.expectApproxEqAbs(want, got, 1e-12);
    }
}

test "with slopes K + 2 phases tell K + 1 harmonics, which they mistake for others without" {
    // Oracle: by hand. `cos(3 p)` has no harmonic up to 2, and on the 4 phases of an axis of 2 harmonics it has the values of `cos(p)`.
    const gpa = testing.allocator;
    var box: Box = try .init(gpa, &.{ .{ .hertz = 1, .harmonics = 1 }, .{ .hertz = 0.1, .harmonics = 2 } }, .slopes);
    defer box.deinit(gpa);
    try testing.expectEqual(4, box.phases[1]);
    const room = try gpa.alloc(f64, box.room);
    defer gpa.free(room);
    var values: [12]f64 = undefined;
    var slopes: [12]f64 = undefined;
    for (&values, &slopes, 0..) |*value, *slope, phase| {
        value.*, slope.* = .{ @cos(3 * box.angle(1, phase / 3)), -3 * @sin(3 * box.angle(1, phase / 3)) };
        try testing.expectApproxEqAbs(@cos(box.angle(1, phase / 3)), value.*, 1e-15);
    }
    var harmonics: [16]f64 = undefined;
    try testing.expectEqual(8, box.mixes.len);
    box.project(&values, &slopes, &harmonics, room);
    for (harmonics) |value| try testing.expectApproxEqAbs(0, value, 1e-15);
}

test "the products stand by rising frequency, one for each pair" {
    // Oracle: by hand, 1 and 1.3 kHz with two harmonics each: the frequencies |k1 1000 + k2 1300|, and every product or its conjugate once.
    const gpa = testing.allocator;
    var box: Box = try .init(gpa, &.{ .{ .hertz = 1e3, .harmonics = 2 }, .{ .hertz = 1.3e3, .harmonics = 2 } }, .slopes);
    defer box.deinit(gpa);
    const due = [_]f64{ 0, 300, 600, 700, 1000, 1300, 1600, 2000, 2300, 2600, 3300, 3600, 4600 };
    try testing.expectEqual(due.len, box.omega.len);
    for (due, box.omega, box.mixes) |hertz, omega, mix| {
        try testing.expectApproxEqAbs(hertz, omega / (2 * std.math.pi), 1e-9);
        try testing.expectApproxEqAbs(hertz, 1e3 * @as(f64, @floatFromInt(mix[0])) + 1.3e3 * @as(f64, @floatFromInt(mix[1])), 1e-9);
    }
    // A sine between them: 2 f2 - f1, and one that no product has.
    try testing.expectEqual(Mix{ -1, 2, 0, 0, 0, 0, 0, 0 }, productOf(box.axes[0..2], 1600).?);
    try testing.expectEqual(null, productOf(box.axes[0..2], 1550));
    try testing.expectEqual(6, box.find(.{ 1, -2, 0, 0, 0, 0, 0, 0 }).?);
}
