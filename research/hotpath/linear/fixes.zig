//! What the proposed packed loops give, timed beside the solver's own on
//! the same inputs, with the outputs compared bit for bit: the dense
//! elimination's row update, the real transform with its table over
//! harmonics, and the sparse product
//! with every lane of a slot taken together.
//!
//! Contents:
//! - `pub fn run(gpa: Allocator, bench: anytype, pattern: core.pattern.Pattern) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const Lanes = core.lanes.Lanes;
const spectral = solver.steady.spectral;
const V = @Vector(8, f64);

pub fn run(gpa: Allocator, bench: anytype, pattern: core.pattern.Pattern) !void {
    var prng: std.Random.DefaultPrng = .init(11);
    const random = prng.random();
    if (bench.wanted("fix/dense")) inline for (.{ 200, 600 }) |n| {
        const memory = try gpa.alloc(f64, 3 * n * n + 3 * n);
        defer gpa.free(memory);
        for (memory) |*value| value.* = random.float(f64) - 0.5;
        const Context = struct { from: []f64, work: []f64, right: []f64, rhs: []f64 };
        inline for (.{ false, true }) |wide| {
            const at = if (wide) 2 * n * n else n * n;
            const context: Context = .{ .from = memory[0 .. n * n], .work = memory[at..][0 .. n * n], .right = memory[3 * n * n ..][0..n], .rhs = memory[3 * n * n + n + (if (wide) n else 0) ..][0..n] };
            bench.time(std.fmt.comptimePrint("fix/dense/n{d}/{s}", .{ n, if (wide) "packed" else "source" }), 2.0 / 3.0 * @as(f64, n) * n * n, &context, struct {
                fn body(c: *const Context) void {
                    @memcpy(c.work, c.from);
                    @memcpy(c.rhs, c.right);
                    (if (wide) solveDense(n, c.work, c.rhs) else solver.linear.dense_lu.solveDense(n, c.work, c.rhs)) catch unreachable;
                }
            }.body);
        }
        std.debug.print("  same bits {}\n", .{std.mem.eql(u8, std.mem.sliceAsBytes(memory[3 * n * n + n ..][0..n]), std.mem.sliceAsBytes(memory[3 * n * n + 2 * n ..][0..n]))});
    };
    if (bench.wanted("fix/spectral")) inline for (.{ 17, 65 }) |samples| try transforms(samples, gpa, bench, random);
    if (bench.wanted("fix/apply")) try product(17, gpa, bench, pattern);
    if (bench.wanted("fix/apply")) try product(64, gpa, bench, pattern);
}

// ---- private ----

fn solveDense(order: usize, matrix: []f64, rhs: []f64) error{Singular}!void {
    for (0..order) |k| {
        var pivot = k;
        for (k + 1..order) |row| {
            if (@abs(matrix[row * order + k]) > @abs(matrix[pivot * order + k])) pivot = row;
        }
        const value = matrix[pivot * order + k];
        if (value == 0 or !std.math.isFinite(value)) return error.Singular;
        if (pivot != k) {
            for (0..order) |column| std.mem.swap(f64, &matrix[k * order + column], &matrix[pivot * order + column]);
            std.mem.swap(f64, &rhs[k], &rhs[pivot]);
        }
        const source = matrix[k * order ..][0..order];
        for (k + 1..order) |row| {
            const target = matrix[row * order ..][0..order];
            const multiplier = target[k] / value;
            if (multiplier == 0) continue;
            var column = k;
            while (column + 8 <= order) : (column += 8) {
                const held: V = target[column..][0..8].*;
                target[column..][0..8].* = held - @as(V, @splat(multiplier)) * @as(V, source[column..][0..8].*);
            }
            while (column < order) : (column += 1) target[column] -= multiplier * source[column];
            rhs[row] -= multiplier * rhs[k];
        }
    }
    var k = order;
    while (k > 0) {
        k -= 1;
        var sum = rhs[k];
        for (k + 1..order) |column| sum -= matrix[k * order + column] * rhs[column];
        rhs[k] = sum / matrix[k * order + k];
    }
}

fn transforms(comptime samples: usize, gpa: Allocator, bench: anytype, random: std.Random) !void {
    const entries = 1000;
    const harmonics = (samples + 1) / 2;
    const padded = (harmonics + 7) / 8 * 8;
    const plane = entries * samples;
    const memory = try gpa.alloc(f64, plane + 4 * entries * harmonics + 2 * samples * padded + 2 * samples);
    defer gpa.free(memory);
    var rest = memory;
    const x = core.take(&rest, plane);
    const out = [2]sparseSplit{ .{ .re = core.take(&rest, entries * harmonics), .im = core.take(&rest, entries * harmonics) }, .{ .re = core.take(&rest, entries * harmonics), .im = core.take(&rest, entries * harmonics) } };
    const cos = core.take(&rest, samples * padded);
    const sin = core.take(&rest, samples * padded);
    const roots: spectral.Roots = .{ .cos = core.take(&rest, samples), .sin = core.take(&rest, samples) };
    roots.fill();
    for (x) |*value| value.* = random.float(f64) - 0.5;
    @memset(cos, 0);
    @memset(sin, 0);
    for (0..samples) |n| for (0..harmonics) |k| {
        cos[n * padded + k] = roots.cos[(k * n) % samples];
        sin[n * padded + k] = roots.sin[(k * n) % samples];
    };
    const Context = struct { roots: spectral.Roots, x: []f64, out: sparseSplit, cos: []f64, sin: []f64 };
    const flops: f64 = 4 * entries * harmonics * samples;
    bench.time(std.fmt.comptimePrint("fix/spectral/S{d}/source", .{samples}), flops, &Context{ .roots = roots, .x = x, .out = out[0], .cos = cos, .sin = sin }, struct {
        fn body(c: *const Context) void {
            spectral.forwardReal(c.roots, c.x, .{ .re = c.out.re, .im = c.out.im });
        }
    }.body);
    bench.time(std.fmt.comptimePrint("fix/spectral/S{d}/packed", .{samples}), flops, &Context{ .roots = roots, .x = x, .out = out[1], .cos = cos, .sin = sin }, struct {
        fn body(c: *const Context) void {
            const scale: f64 = 1 / @as(f64, samples);
            for (0..entries) |entry| {
                const row = c.x[entry * samples ..][0..samples];
                var re: [padded / 8]V = @splat(@splat(0));
                var im: [padded / 8]V = @splat(@splat(0));
                for (row, 0..) |value, n| {
                    const v: V = @splat(value);
                    inline for (0..padded / 8) |block| {
                        re[block] += v * @as(V, c.cos[n * padded + 8 * block ..][0..8].*);
                        im[block] -= v * @as(V, c.sin[n * padded + 8 * block ..][0..8].*);
                    }
                }
                const flat_re: [padded]f64 = @bitCast(re);
                const flat_im: [padded]f64 = @bitCast(im);
                for (0..harmonics) |k| {
                    c.out.re[entry * harmonics + k] = flat_re[k] * scale;
                    c.out.im[entry * harmonics + k] = flat_im[k] * scale;
                }
            }
        }
    }.body);
    std.debug.print("  same bits {}\n", .{std.mem.eql(u8, std.mem.sliceAsBytes(out[0].re), std.mem.sliceAsBytes(out[1].re)) and std.mem.eql(u8, std.mem.sliceAsBytes(out[0].im), std.mem.sliceAsBytes(out[1].im))});
}

const sparseSplit = struct { re: []f64, im: []f64 };

fn product(comptime lanes: usize, gpa: Allocator, bench: anytype, pattern: core.pattern.Pattern) !void {
    const n: usize = pattern.unknownCount();
    const rows: []const u32 = @ptrCast(pattern.row_of);
    const memory = try gpa.alloc(f64, (pattern.slotCount() + 3 * n) * lanes);
    defer gpa.free(memory);
    for (memory, 0..) |*value, at| value.* = 1 / @as(f64, @floatFromInt(1 + at % 13));
    const Context = struct { starts: []const u32, rows: []const u32, values: []f64, x: []f64, y: []f64 };
    const slots = pattern.slotCount() * lanes;
    const flops: f64 = @floatFromInt(2 * slots);
    const y = [2][]f64{ memory[slots + n * lanes ..][0 .. n * lanes], memory[slots + 2 * n * lanes ..][0 .. n * lanes] };
    bench.time(std.fmt.comptimePrint("fix/apply/L{d}/source", .{lanes}), flops, &Context{ .starts = pattern.column_starts, .rows = rows, .values = memory[0..slots], .x = memory[slots..][0 .. n * lanes], .y = y[0] }, struct {
        fn body(c: *const Context) void {
            var first: usize = 0;
            while (first + 8 <= lanes) : (first += 8) solver.linear.multiply(Lanes(f64, 8), c.starts, c.rows, c.values.ptr, c.x.ptr, c.y.ptr, lanes, first);
            while (first < lanes) : (first += 1) solver.linear.multiply(Lanes(f64, 1), c.starts, c.rows, c.values.ptr, c.x.ptr, c.y.ptr, lanes, first);
        }
    }.body);
    bench.time(std.fmt.comptimePrint("fix/apply/L{d}/packed", .{lanes}), flops, &Context{ .starts = pattern.column_starts, .rows = rows, .values = memory[0..slots], .x = memory[slots..][0 .. n * lanes], .y = y[1] }, struct {
        fn body(c: *const Context) void {
            const All = @Vector(lanes, f64);
            @memset(c.y, 0);
            for (0..c.starts.len - 1) |column| {
                const xj: All = c.x[column * lanes ..][0..lanes].*;
                for (c.starts[column]..c.starts[column + 1]) |slot| {
                    const target = c.y[@as(usize, c.rows[slot]) * lanes ..][0..lanes];
                    target.* = @as(All, target.*) + @as(All, c.values[slot * lanes ..][0..lanes].*) * xj;
                }
            }
        }
    }.body);
    std.debug.print("  same bits {}\n", .{std.mem.eql(u8, std.mem.sliceAsBytes(y[0]), std.mem.sliceAsBytes(y[1]))});
}
