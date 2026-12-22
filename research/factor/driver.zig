//! The factor's microbenchmark: the bench's and the comparison's circuit
//! structures in; per structure, the symbolic step's counts, a census of
//! where its pairs lie (source runs, target tiles) and the time per factor
//! and per pair of each replay path at one lane, one thread, out.
//! Values are synthetic: each column's pivot entry dominates, so every
//! frozen pivot passes; a replay does the same work whatever the values.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const exec = @import("exec");
const assembly = @import("assembly");
const techniques = @import("techniques");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const sparse_lu = solver.linear.sparse_lu;
const Lanes = core.lanes.Lanes;
const technique = techniques.Module(.charge_flux_mna);

var measure_fresh = false;

const Structure = enum { mesh, thick, post_200, post_2k, thin_ring, thin_ring_nd, post_2k_nd };

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    var chosen: [8]Structure = undefined;
    var count: usize = 0;
    for (arguments[1..]) |arg| {
        if (std.mem.eql(u8, arg, "fresh")) {
            measure_fresh = true;
            continue;
        }
        chosen[count] = std.meta.stringToEnum(Structure, arg) orelse return error.UnknownStructure;
        count += 1;
    }
    if (count == 0) {
        for (std.enums.values(Structure), 0..) |structure, at| chosen[at] = structure;
        count = std.enums.values(Structure).len;
    }
    for (chosen[0..count]) |structure| try measure(gpa, io, structure);
}

fn build(gpa: Allocator, structure: Structure) !core.circuit.Circuit {
    const n = cards.bsim4_nch.parameters;
    const p = cards.bsim4_pch.parameters;
    return switch (structure) {
        .mesh => circuits.cmosGrid(gpa, .bsim4va, .{ .rows = 24, .stages = 24, .segments = 4, .n = n, .p = p }),
        .thick => circuits.sram(gpa, .{ .rows = 64, .columns = 192 }),
        .post_200 => circuits.cmosChain(gpa, .bsim4va, .{ .stages = 100, .segments = 10, .pulse = true, .n = n, .p = p }),
        .post_2k => circuits.cmosChain(gpa, .bsim4va, .{ .stages = 1000, .segments = 10, .pulse = true, .n = n, .p = p }),
        .thin_ring, .thin_ring_nd => circuits.ring(gpa, .{ .stages = 6667, .segments = 10 }),
        .post_2k_nd => circuits.cmosChain(gpa, .bsim4va, .{ .stages = 1000, .segments = 10, .pulse = true, .n = n, .p = p }),
    };
}

fn measure(gpa: Allocator, io: std.Io, structure: Structure) !void {
    var circuit = try build(gpa, structure);
    defer circuit.deinit();
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, &circuit, layout);
    defer system.deinit();
    const pattern = system.conductance.pattern;
    var symbolic: sparse_lu.Symbolic = try .init(gpa, pattern, if (structure == .thin_ring_nd or structure == .post_2k_nd) .nested_dissection else .minimum_degree);
    defer symbolic.deinit(gpa);
    const counts = symbolic.counts;
    std.debug.print("{s}: n {d}, slots {d}, pairs {d}, nnz(L+U) {d}, depth {d}, widest front {d}, supernodes {d}, widest {d}\n", .{
        @tagName(structure), symbolic.n, pattern.slotCount(), counts.pairs, counts.nonzeros, counts.depth, counts.widest_front, counts.supernodes, counts.widest_supernode,
    });
    census(&symbolic);
    try timePaths(gpa, io, &symbolic, counts.pairs);
    for ([_]f64{0.25}) |growth| if (try sparse_lu.relax.relax(gpa, &symbolic, growth)) |made| {
        var relaxed = made;
        defer relaxed.deinit(gpa);
        std.debug.print("  relaxed {d}: pairs {d} ({d:.3}x), nnz(L+U) {d}, supernodes {d}, widest {d}\n", .{ growth, relaxed.counts.pairs, @as(f64, @floatFromInt(relaxed.counts.pairs)) / @as(f64, @floatFromInt(counts.pairs)), relaxed.counts.nonzeros, relaxed.counts.supernodes, relaxed.counts.widest_supernode });
        try timePaths(gpa, io, &relaxed, counts.pairs);
    };
}

/// Times each replay path on `symbolic`, per pair of the fundamental
/// structure (`pairs`), and checks each against the column walk.
fn timePaths(gpa: Allocator, io: std.Io, symbolic: *const sparse_lu.Symbolic, fundamental_pairs: u64) !void {
    const counts = symbolic.counts;

    const values = try valuesOf(gpa, symbolic);
    defer gpa.free(values);
    const planes: Planes = try .init(gpa, symbolic);
    defer planes.deinit(gpa);
    const reference: Planes = try .init(gpa, symbolic);
    defer reference.deinit(gpa);
    const relative = 1e-3;
    const absolute = 1e-13;
    var estimates: [4]f64 = undefined;
    const pairs: f64 = @floatFromInt(fundamental_pairs);
    const repeats: u32 = @intCast(std.math.clamp(@divTrunc(400_000_000, counts.pairs + 10 * @as(u64, symbolic.n)), 3, 2000));
    _ = replay(.columns, symbolic, values, reference, estimates[0..2], relative, absolute);
    const width = sparse_lu.front.tileWidth(f64);
    var plan: sparse_lu.tile.Plan(width) = try .init(gpa, symbolic, sparse_lu.tile.lane_use_min, &.{});
    defer plan.deinit(gpa);
    std.debug.print("  tiles {d} of width {d}, {d:.3} of the pairs\n", .{ plan.tile_count, width, @as(f64, @floatFromInt(plan.tiled_pairs)) / pairs });
    const tile_plane = try gpa.alloc(f64, @as(usize, symbolic.n) * 16);
    defer gpa.free(tile_plane);
    var plan16: sparse_lu.tile.Plan(16) = try .init(gpa, symbolic, sparse_lu.tile.lane_use_min, &.{});
    defer plan16.deinit(gpa);
    std.debug.print("  tiles {d} of width 16, {d:.3} of the pairs\n", .{ plan16.tile_count, @as(f64, @floatFromInt(plan16.tiled_pairs)) / pairs });
    const tiled16: Tiled = .{ .lower = planes.lower, .upper = planes.upper, .diagonal = planes.diagonal, .work = planes.work, .tile = tile_plane };
    const tiled: Tiled = .{ .lower = planes.lower, .upper = planes.upper, .diagonal = planes.diagonal, .work = planes.work, .tile = tile_plane[0 .. @as(usize, symbolic.n) * width] };
    inline for (.{ Path.columns, Path.supernodes, Path.tiles, Path.tiles16 }) |path| {
        var times: [5]u64 = undefined;
        for (&times) |*time| {
            const start: std.Io.Timestamp = .now(io, .awake);
            for (0..repeats) |_| std.mem.doNotOptimizeAway(if (path == .tiles)
                sparse_lu.tile.refactor(f64, width, symbolic, &plan, values, tiled, estimates[2..3], estimates[3..4], relative, absolute)
            else if (path == .tiles16)
                sparse_lu.tile.refactor(f64, 16, symbolic, &plan16, values, tiled16, estimates[2..3], estimates[3..4], relative, absolute)
            else
                replay(path, symbolic, values, planes, estimates[2..4], relative, absolute));
            time.* = @intCast(start.durationTo(.now(io, .awake)).nanoseconds);
        }
        std.mem.sort(u64, &times, {}, std.sort.asc(u64));
        const per: f64 = @as(f64, @floatFromInt(times[2])) / @as(f64, @floatFromInt(repeats));
        const got = planes;
        const same = std.mem.eql(u8, std.mem.sliceAsBytes(got.lower), std.mem.sliceAsBytes(reference.lower)) and
            std.mem.eql(u8, std.mem.sliceAsBytes(got.upper), std.mem.sliceAsBytes(reference.upper)) and
            std.mem.eql(u8, std.mem.sliceAsBytes(got.diagonal), std.mem.sliceAsBytes(reference.diagonal));
        std.debug.print("  {s:<12} {d:>10.3} us/factor {d:>7.3} ns/pair  bitwise {}\n", .{ @tagName(path), per / 1e3, per / pairs, same });
    }
    if (measure_fresh and symbolic.counts.pairs == fundamental_pairs) try fresh(gpa, io, symbolic, values);
}

/// A batch's first factor where the last step's pivot fails its trial: the
/// trial replay, then a fresh pivoted factor.
fn fresh(gpa: Allocator, io: std.Io, symbolic: *const sparse_lu.Symbolic, values: []f64) !void {
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    var last: u32 = 0;
    while (symbolic.lower_starts[last + 1] == symbolic.lower_starts[last]) last += 1;
    const column = symbolic.column_of_step[last];
    var kept: f64 = 0;
    var at: usize = 0;
    for (symbolic.column_starts[column]..symbolic.column_starts[column + 1]) |slot| {
        if (symbolic.step_of_slot[slot] != last) continue;
        at = slot;
        kept = values[slot];
        values[slot] = 1e-9;
    }
    defer values[at] = kept;
    var times: [5]u64 = undefined;
    var pairs: u64 = 0;
    for (&times) |*time| {
        var numeric: sparse_lu.Numeric = try .init(gpa, 1);
        defer numeric.deinit(gpa);
        const start: std.Io.Timestamp = .now(io, .awake);
        pairs = try sparse_lu.factor(symbolic, &numeric, values, .{ .relative = 1e-3, .absolute = 1e-13 }, gpa, &pool, .w1);
        time.* = @intCast(start.durationTo(.now(io, .awake)).nanoseconds);
        assert(numeric.fallback_count == 0);
    }
    std.mem.sort(u64, &times, {}, std.sort.asc(u64));
    const per: f64 = @floatFromInt(times[2]);
    const fresh_pairs: f64 = @floatFromInt(pairs - symbolic.counts.pairs);
    std.debug.print("  trial+fresh  {d:>10.3} us/factor, fresh pairs {d}, {d:>7.3} ns/pair over both\n", .{ per / 1e3, pairs - symbolic.counts.pairs, per / (fresh_pairs + @as(f64, @floatFromInt(symbolic.counts.pairs))) });
}

const Path = enum { columns, supernodes, tiles, tiles16 };

const Tiled = struct { lower: []f64, upper: []f64, diagonal: []f64, work: []f64, tile: []f64 };

const Planes = struct {
    lower: []f64,
    upper: []f64,
    diagonal: []f64,
    work: []f64,

    fn init(gpa: Allocator, symbolic: *const sparse_lu.Symbolic) !Planes {
        const planes: Planes = .{
            .lower = try gpa.alloc(f64, symbolic.lower_steps.len),
            .upper = try gpa.alloc(f64, symbolic.upper_steps.len),
            .diagonal = try gpa.alloc(f64, symbolic.n),
            .work = try gpa.alloc(f64, symbolic.n),
        };
        @memset(planes.work, 0);
        return planes;
    }

    fn deinit(planes: Planes, gpa: Allocator) void {
        inline for (.{ planes.lower, planes.upper, planes.diagonal, planes.work }) |plane| gpa.free(plane);
    }
};

fn replay(comptime path: Path, symbolic: *const sparse_lu.Symbolic, values: []const f64, planes: Planes, estimates: []f64, relative: f64, absolute: f64) bool {
    const F = Lanes(f64, 1);
    return switch (path) {
        .columns => sparse_lu.refactorLanes(F, symbolic, values, planes, estimates[0..1], estimates[1..2], symbolic.n, 1, 0, relative, absolute),
        .supernodes => sparse_lu.refactorSupernodes(F, symbolic, values, planes, estimates[0..1], estimates[1..2], symbolic.n, 1, 0, relative, absolute),
        .tiles, .tiles16 => unreachable,
    };
}

/// Each column's pivot entry 2 + the column's entry count, the others in [-1, 0).
fn valuesOf(gpa: Allocator, symbolic: *const sparse_lu.Symbolic) ![]f64 {
    const values = try gpa.alloc(f64, symbolic.step_of_slot.len);
    var prng: std.Random.DefaultPrng = .init(0xfac7);
    const random = prng.random();
    for (0..symbolic.n) |step| {
        const column = symbolic.column_of_step[step];
        const start = symbolic.column_starts[column];
        const end = symbolic.column_starts[column + 1];
        for (start..end) |slot| {
            values[slot] = if (symbolic.step_of_slot[slot] == step) 2 + @as(f64, @floatFromInt(end - start)) else -random.float(f64);
        }
    }
    return values;
}

/// Where the pairs lie: by the length of the run of one source supernode
/// that feeds a target column (stage 1), and by how densely a tile of
/// `tile` consecutive target steps of one supernode uses its lanes.
fn census(symbolic: *const sparse_lu.Symbolic) void {
    const n = symbolic.n;
    var by_run: [6]u64 = @splat(0); // 1, 2-3, 4-7, 8-15, 16-31, 32+
    for (0..n) |step| {
        var entry: usize = symbolic.upper_starts[step];
        const end = symbolic.upper_starts[step + 1];
        while (entry < end) {
            const earlier = symbolic.upper_steps[entry];
            const last = symbolic.supernode_starts[symbolic.supernode_of_step[earlier] + 1] - 1;
            const length = @min(last, @as(u32, @intCast(step)) - 1) - earlier + 1;
            var pairs: u64 = 0;
            for (entry..entry + length) |at| {
                const t = symbolic.upper_steps[at];
                pairs += symbolic.lower_starts[t + 1] - symbolic.lower_starts[t];
            }
            const bucket: usize = @min(5, std.math.log2_int(u32, length));
            by_run[bucket] += pairs;
            entry += length;
        }
    }
    const total: f64 = @floatFromInt(symbolic.counts.pairs);
    std.debug.print("  pairs by source run length 1 / 2-3 / 4-7 / 8-15 / 16-31 / 32+: ", .{});
    for (by_run) |pairs| std.debug.print("{d:.3} ", .{@as(f64, @floatFromInt(pairs)) / total});
    std.debug.print("\n", .{});

    // Target supernodes by width, pair-weighted (pairs into the target).
    var by_width: [8]u64 = @splat(0); // 1, 2-3, 4-7, 8-15, 16-31, 32-63, 64-127, 128+
    for (0..symbolic.counts.supernodes) |supernode| {
        const first = symbolic.supernode_starts[supernode];
        const last = symbolic.supernode_starts[supernode + 1];
        var pairs: u64 = 0;
        for (first..last) |step| for (symbolic.upper_steps[symbolic.upper_starts[step]..symbolic.upper_starts[step + 1]]) |t| {
            pairs += symbolic.lower_starts[t + 1] - symbolic.lower_starts[t];
        };
        by_width[@min(7, std.math.log2_int(u32, last - first))] += pairs;
    }
    std.debug.print("  pairs into target supernodes of width 1 / 2-3 / 4-7 / 8-15 / 16-31 / 32-63 / 64-127 / 128+: ", .{});
    for (by_width) |pairs| std.debug.print("{d:.3} ", .{@as(f64, @floatFromInt(pairs)) / total});
    std.debug.print("\n", .{});

    inline for (.{ 4, 8, 16 }) |tile| tileCensus(symbolic, tile, total);
    inline for (.{ 4, 8 }) |tile| windowCensus(symbolic, tile, total);
}

/// Windows of `tile` consecutive steps, supernodes or not: the share of
/// pairs in windows whose lane use is at least a half, and that lane use.
fn windowCensus(symbolic: *const sparse_lu.Symbolic, comptime tile: u32, total: f64) void {
    var seen = std.AutoHashMap(u32, void).init(std.heap.page_allocator);
    defer seen.deinit();
    var good_pairs: u64 = 0;
    var good_spent: u64 = 0;
    var start: u32 = 0;
    while (start + tile <= symbolic.n) : (start += tile) {
        seen.clearRetainingCapacity();
        var pairs: u64 = 0;
        var spent: u64 = 0;
        for (start..start + tile) |step| for (symbolic.upper_steps[symbolic.upper_starts[step]..symbolic.upper_starts[step + 1]]) |t| {
            const below = symbolic.lower_starts[t + 1] - symbolic.lower_starts[t];
            pairs += below;
            const entry = seen.getOrPut(t) catch unreachable;
            if (!entry.found_existing) spent += @as(u64, tile) * below;
        };
        if (2 * pairs >= spent) {
            good_pairs += pairs;
            good_spent += spent;
        }
    }
    std.debug.print("  windows of {d}: {d:.3} of pairs in windows of lane use 0.5+, their lane use {d:.3}\n", .{ tile, @as(f64, @floatFromInt(good_pairs)) / total, @as(f64, @floatFromInt(good_pairs)) / @as(f64, @floatFromInt(@max(good_spent, 1))) });
}

/// Tiles of `tile` consecutive steps of one target supernode: the pairs
/// they do over the lane-pairs a masked tile spends (every source step
/// any of its columns names, times its L entries, times `tile`).
fn tileCensus(symbolic: *const sparse_lu.Symbolic, comptime tile: u32, total: f64) void {
    var useful: u64 = 0;
    var spent: u64 = 0;
    var tiled_pairs: u64 = 0;
    var seen = std.AutoHashMap(u32, void).init(std.heap.page_allocator);
    defer seen.deinit();
    for (0..symbolic.counts.supernodes) |supernode| {
        const first = symbolic.supernode_starts[supernode];
        const last = symbolic.supernode_starts[supernode + 1];
        var start = first;
        while (start < last) : (start += tile) {
            const end = @min(last, start + tile);
            if (end - start < 2) break;
            seen.clearRetainingCapacity();
            var pairs: u64 = 0;
            for (start..end) |step| for (symbolic.upper_steps[symbolic.upper_starts[step]..symbolic.upper_starts[step + 1]]) |t| {
                const below = symbolic.lower_starts[t + 1] - symbolic.lower_starts[t];
                pairs += below;
                if (t >= start) continue;
                const entry = seen.getOrPut(t) catch unreachable;
                if (!entry.found_existing) spent += @as(u64, tile) * below;
            };
            useful += pairs;
            tiled_pairs += pairs;
        }
    }
    std.debug.print("  tiles of {d}: {d:.3} of pairs in tiles of 2+, lane use {d:.3}\n", .{ tile, @as(f64, @floatFromInt(tiled_pairs)) / total, @as(f64, @floatFromInt(useful)) / @as(f64, @floatFromInt(@max(spent, 1))) });
}
