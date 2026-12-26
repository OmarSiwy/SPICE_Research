//! `core-tiles <pattern> <minimum_degree|nested_dissection> [repeats]`: the core's symbolic step and its tile replay
//! on a pattern file (`n, nnz, starts, rows`, u32), one thread, diagonally dominant values. One line of JSON out.

const std = @import("std");
const core = @import("core");
const solver = @import("solver");
const sparse_lu = solver.linear.sparse_lu;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const ordering = std.meta.stringToEnum(sparse_lu.Ordering, arguments[2]) orelse return error.Usage;
    const repeats = if (arguments.len > 3) try std.fmt.parseInt(u32, arguments[3], 10) else 3;

    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], gpa, .limited(1 << 30));
    defer gpa.free(bytes);
    const words = try gpa.alloc(u32, bytes.len / 4);
    defer gpa.free(words);
    for (words, 0..) |*word, at| word.* = std.mem.readInt(u32, bytes[4 * at ..][0..4], .little);
    const n = words[0];
    const pattern: core.pattern.Pattern = .{ .column_starts = words[2..][0 .. n + 1], .row_of = @ptrCast(words[3 + n ..]) };

    const begun: std.Io.Timestamp = .now(io, .awake);
    var symbolic: sparse_lu.Symbolic = try .init(gpa, pattern, ordering);
    defer symbolic.deinit(gpa);
    const analysed = seconds(io, begun);

    const values = try gpa.alloc(f64, symbolic.step_of_slot.len);
    defer gpa.free(values);
    var prng: std.Random.DefaultPrng = .init(0xfac7);
    for (0..n) |step| {
        const column = symbolic.column_of_step[step];
        const start = symbolic.column_starts[column];
        const end = symbolic.column_starts[column + 1];
        for (start..end) |slot| values[slot] = if (symbolic.step_of_slot[slot] == step) 2 + @as(f64, @floatFromInt(end - start)) else -prng.random().float(f64);
    }
    const width = comptime sparse_lu.front.tileWidth(f64);
    var plan: sparse_lu.tile.Plan(width) = try .init(gpa, &symbolic, sparse_lu.tile.lane_use_min);
    defer plan.deinit(gpa);
    const lower = try gpa.alloc(f64, symbolic.lower_steps.len);
    const upper = try gpa.alloc(f64, symbolic.upper_steps.len);
    const diagonal = try gpa.alloc(f64, n);
    const work = try gpa.alloc(f64, n);
    const tile = try gpa.alloc(f64, @as(usize, n) * width);
    @memset(work, 0);
    @memset(tile, 0);
    var estimates: [2]f64 = undefined;
    var least: f64 = std.math.inf(f64);
    for (0..repeats) |_| {
        const from: std.Io.Timestamp = .now(io, .cpu_process);
        std.mem.doNotOptimizeAway(sparse_lu.tile.refactor(f64, width, &symbolic, &plan, values, .{ .lower = lower, .upper = upper, .diagonal = diagonal, .work = work, .tile = tile }, estimates[0..1], estimates[1..2], 1e-3, 1e-13));
        least = @min(least, @as(f64, @floatFromInt(from.durationTo(.now(io, .cpu_process)).nanoseconds)) * 1e-9);
    }
    const counts = symbolic.counts;
    var buffer: [512]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.print("{{\"n\": {d}, \"ordering\": \"{s}\", \"pairs\": {d}, \"nonzeros\": {d}, \"width\": {d}, \"tiled\": {d:.3}, \"symbolic_s\": {d:.3}, \"factor_s\": {d:.4}}}\n", .{ n, @tagName(ordering), counts.pairs, counts.nonzeros, width, @as(f64, @floatFromInt(plan.tiled_pairs)) / @as(f64, @floatFromInt(counts.pairs)), analysed, least });
    try out.interface.flush();
}

fn seconds(io: std.Io, from: std.Io.Timestamp) f64 {
    return @as(f64, @floatFromInt(from.durationTo(.now(io, .awake)).nanoseconds)) * 1e-9;
}
