//! Trial B, a kernel alone: what one Krylov step's transforms cost by products of rows (trial A's) and by n log n.
//! A step takes a vector's samples to harmonics and back (the mean's solve stands between them) and the derivative of a charge.
//! `fast_transform dense|fast <samples> <turns>`: 1,024 entries, `turns` times; count it with perf. `check` compares the two on random numbers.
//! The fast form: eight real entries as four complex ones side by side, a Stockham transform of factors 3 and 5, the derivative as `j k w` between two.
const std = @import("std");
const V = @Vector(4, f64);
const entries = 1024;
const most = 256;

const Table = struct { samples: usize, cos: []f64, sin: []f64, d: []f64 };

/// One pass of radix `r`: `m` groups done, `l = samples / (m r)` left.
fn pass(comptime r: usize, table: Table, m: usize, x: *[2][most]V, y: *[2][most]V, sign: f64) void {
    const n = table.samples;
    const l = n / (m * r);
    for (0..l) |j| for (0..m) |k| {
        var re: [r]V = undefined;
        var im: [r]V = undefined;
        inline for (0..r) |q| {
            const a = x[0][(j + q * l) * m + k];
            const b = x[1][(j + q * l) * m + k];
            const at = n + (q * k * l) % n; // the row of the first harmonic
            const c: V = @splat(table.cos[at]);
            const s: V = @splat(sign * table.sin[at]);
            re[q] = a * c - b * s;
            im[q] = a * s + b * c;
        }
        const at = (j * r) * m + k;
        // The mean and the pairs `q` and `r - q`, each a sum and a difference.
        var sum_re = re[0];
        var sum_im = im[0];
        inline for (1..(r + 1) / 2) |q| {
            sum_re += re[q] + re[r - q];
            sum_im += im[q] + im[r - q];
        }
        y[0][at] = sum_re;
        y[1][at] = sum_im;
        inline for (1..(r + 1) / 2) |p| {
            var even_re = re[0];
            var even_im = im[0];
            var odd_re: V = @splat(0);
            var odd_im: V = @splat(0);
            inline for (1..(r + 1) / 2) |q| {
                const c: V = @splat(comptime @cos(2 * std.math.pi * @as(f64, @floatFromInt((p * q) % r)) / @as(f64, @floatFromInt(r))));
                const s: V = @splat(comptime @sin(2 * std.math.pi * @as(f64, @floatFromInt((p * q) % r)) / @as(f64, @floatFromInt(r))));
                even_re += c * (re[q] + re[r - q]);
                even_im += c * (im[q] + im[r - q]);
                odd_re += s * (re[q] - re[r - q]);
                odd_im += s * (im[q] - im[r - q]);
            }
            const g: V = @splat(sign);
            y[0][at + p * m] = even_re - g * odd_im;
            y[1][at + p * m] = even_im + g * odd_re;
            y[0][at + (r - p) * m] = even_re + g * odd_im;
            y[1][at + (r - p) * m] = even_im - g * odd_re;
        }
    };
}

/// `x` through the transform; which of the two buffers holds it.
fn transform(table: Table, buffers: *[2][2][most]V, sign: f64) usize {
    var m: usize = 1;
    var from: usize = 0;
    while (m < table.samples) {
        const left = table.samples / m;
        if (left % 5 == 0) {
            pass(5, table, m, &buffers[from], &buffers[1 - from], sign);
            m *= 5;
        } else {
            pass(3, table, m, &buffers[from], &buffers[1 - from], sign);
            m *= 3;
        }
        from = 1 - from;
    }
    return from;
}

/// `out` gets the derivative of every entry's samples and, first, `round` the samples through the harmonics and back, `harmonics` between them.
fn fast(table: Table, in: []const f64, round: []f64, out: []f64) void {
    const n = table.samples;
    var buffers: [2][2][most]V = undefined;
    const scale: V = @splat(1 / @as(f64, @floatFromInt(n)));
    var entry: usize = 0;
    while (entry < entries) : (entry += 8) {
        for ([2][]f64{ round, out }, [2]bool{ false, true }) |into, derived| {
            for (0..n) |s| for (0..2) |part| {
                var v: [4]f64 = undefined;
                for (&v, 0..) |*value, lane| value.* = in[(entry + 4 * part + lane) * n + s];
                buffers[0][part][s] = v;
            };
            const at = transform(table, &buffers, -1);
            const bins = &buffers[at];
            for (0..n) |k| {
                // Two real waves lie in one complex one; what is done to a harmonic here is real or `j` times real, so they stay apart.
                const harmonic: f64 = if (2 * k < n) @floatFromInt(k) else @as(f64, @floatFromInt(k)) - @as(f64, @floatFromInt(n));
                const w: V = @splat(harmonic);
                const re = bins[0][k] * scale;
                const im = bins[1][k] * scale;
                buffers[0][0][k] = if (derived) -w * im else re;
                buffers[0][1][k] = if (derived) w * re else im;
            }
            const back = transform(table, &buffers, 1);
            for (0..n) |s| for (0..2) |part| {
                const v: [4]f64 = buffers[back][part][s];
                for (v, 0..) |value, lane| into[(entry + 4 * part + lane) * n + s] = value;
            };
        }
    }
}

inline fn axpy(into: []f64, row: []const f64, by: f64) void {
    const F = @Vector(8, f64);
    var i: usize = 0;
    while (i + 8 <= into.len) : (i += 8) into[i..][0..8].* = @as(F, into[i..][0..8].*) + @as(F, @splat(by)) * @as(F, row[i..][0..8].*);
    while (i < into.len) : (i += 1) into[i] += by * row[i];
}

fn dense(table: Table, in: []const f64, round: []f64, out: []f64) void {
    const n = table.samples;
    const h = (n + 1) / 2;
    var re: [most]f64 = undefined;
    var im: [most]f64 = undefined;
    for (0..entries) |entry| {
        const x = in[entry * n ..][0..n];
        @memset(re[0..h], 0);
        @memset(im[0..h], 0);
        for (x, 0..) |value, s| {
            axpy(re[0..h], table.cos[s * n ..][0..h], value);
            axpy(im[0..h], table.sin[s * n ..][0..h], -value);
        }
        for (re[0..h], im[0..h]) |*a, *b| {
            a.* /= @floatFromInt(n);
            b.* /= @floatFromInt(n);
        }
        const y = round[entry * n ..][0..n];
        @memset(y, re[0]);
        for (1..h) |k| {
            axpy(y, table.cos[k * n ..][0..n], 2 * re[k]);
            axpy(y, table.sin[k * n ..][0..n], -2 * im[k]);
        }
        const z = out[entry * n ..][0..n];
        @memset(z, 0);
        for (x, 0..) |value, m| axpy(z, table.d[m * n ..][0..n], -value);
    }
}

pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.page_allocator;
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const n = try std.fmt.parseInt(usize, arguments[2], 10);
    const turns = try std.fmt.parseInt(usize, arguments[3], 10);
    var table: Table = .{ .samples = n, .cos = try gpa.alloc(f64, n * n), .sin = try gpa.alloc(f64, n * n), .d = try gpa.alloc(f64, n * n) };
    _ = &table;
    for (0..n) |k| for (0..n) |s| {
        const angle = 2 * std.math.pi * @as(f64, @floatFromInt((k * s) % n)) / @as(f64, @floatFromInt(n));
        table.cos[k * n + s] = @cos(angle);
        table.sin[k * n + s] = @sin(angle);
        const lag = @as(f64, @floatFromInt(k)) - @as(f64, @floatFromInt(s));
        const sign: f64 = if ((k + s) % 2 == 0) 1 else -1;
        table.d[k * n + s] = if (k == s) 0 else 0.5 * sign / @sin(std.math.pi * lag / @as(f64, @floatFromInt(n)));
    };
    const planes = try gpa.alloc(f64, 5 * entries * n);
    var prng: std.Random.DefaultPrng = .init(3);
    for (planes) |*value| value.* = prng.random().floatNorm(f64);
    const plane = entries * n;
    const in = planes[0..plane];
    for (0..turns) |_| {
        if (arguments[1][0] == 'd' or arguments[1][0] == 'c') dense(table, in, planes[plane..][0..plane], planes[2 * plane ..][0..plane]);
        if (arguments[1][0] == 'f' or arguments[1][0] == 'c') fast(table, in, planes[3 * plane ..][0..plane], planes[4 * plane ..][0..plane]);
    }
    if (arguments[1][0] == 'c') {
        var apart = [2]f64{ 0, 0 };
        for (0..plane) |i| {
            apart[0] = @max(apart[0], @abs(planes[plane + i] - planes[3 * plane + i]), @abs(planes[plane + i] - in[i]));
            apart[1] = @max(apart[1], @abs(planes[2 * plane + i] - planes[4 * plane + i]) / @as(f64, @floatFromInt(n)));
        }
        std.debug.print("S={d}: round trip {e:.1}, derivative over S {e:.1} apart\n", .{ n, apart[0], apart[1] });
        if (apart[0] > 1e-12 or apart[1] > 1e-12) return error.Apart;
    }
    std.mem.doNotOptimizeAway(planes.ptr);
}
