const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const assembly = @import("assembly");
const techniques = @import("techniques");
const circuits = @import("circuits");
const cards = @import("bench_cards");
const sparse_lu = solver.linear.sparse_lu;
const technique = techniques.Module(.charge_flux_mna);
const Pattern = core.pattern.Pattern;

fn permuted(gpa: Allocator, pattern: Pattern, number: []const u32) !core.pattern.Assembly {
    const slots = pattern.slotCount();
    const rows = try gpa.alloc(core.UnknownId, slots);
    defer gpa.free(rows);
    const columns = try gpa.alloc(core.UnknownId, slots);
    defer gpa.free(columns);
    for (0..pattern.unknownCount()) |c| for (pattern.column_starts[c]..pattern.column_starts[c + 1]) |s| {
        rows[s] = .from(number[pattern.row_of[s].index()]);
        columns[s] = .from(number[c]);
    };
    return core.pattern.build(gpa, pattern.unknownCount(), rows, columns);
}

const Label = enum { best2, given, bfs_low, bfs_far, rcm, bfs_far_reversed };

/// number[u] = BFS position
fn label(gpa: Allocator, p: Pattern, how: Label, number: []u32) !void {
    const n = p.unknownCount();
    for (number, 0..) |*x, i| x.* = @intCast(i);
    if (how == .given or how == .best2) return;
    // symmetric adjacency by the pattern, which is structurally symmetric but for sources
    const degree = try gpa.alloc(u32, n);
    defer gpa.free(degree);
    for (degree, 0..) |*d, c| d.* = p.column_starts[c + 1] - p.column_starts[c];
    const seen = try gpa.alloc(bool, n);
    defer gpa.free(seen);
    const queue = try gpa.alloc(u32, n);
    defer gpa.free(queue);
    var start: u32 = 0;
    for (0..n) |u| if (degree[u] < degree[start]) {
        start = @intCast(u);
    };
    const rounds: usize = if (how == .bfs_low) 1 else 4;
    var count: usize = 0;
    for (0..rounds) |round| {
        @memset(seen, false);
        count = 0;
        var root = start;
        var scan: u32 = 0;
        while (true) {
            queue[count] = root;
            seen[root] = true;
            var head = count;
            count += 1;
            while (head < count) : (head += 1) {
                const u = queue[head];
                const first = count;
                for (p.row_of[p.column_starts[u]..p.column_starts[u + 1]]) |r| if (!seen[r.index()]) {
                    seen[r.index()] = true;
                    queue[count] = @intCast(r.index());
                    count += 1;
                };
                if (how == .rcm) std.mem.sort(u32, queue[first..count], degree, struct {
                    fn less(d: []u32, a: u32, b: u32) bool {
                        return d[a] < d[b];
                    }
                }.less);
            }
            while (scan < n and seen[scan]) scan += 1;
            if (scan == n) break;
            root = scan;
        }
        if (round + 1 < rounds) start = queue[n - 1];
    }
    for (queue, 0..) |u, at| number[u] = @intCast(if (how == .bfs_far_reversed) n - 1 - at else at);
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const n = cards.bsim4_nch.parameters;
    const p = cards.bsim4_pch.parameters;
    var list = [_]struct { name: []const u8, circuit: core.circuit.Circuit, tries: usize }{
        .{ .name = "mesh12", .circuit = try circuits.cmosGrid(gpa, .bsim4va, .{ .rows = 12, .stages = 12, .segments = 4, .n = n, .p = p }), .tries = 100 },
        .{ .name = "mesh24", .circuit = try circuits.cmosGrid(gpa, .bsim4va, .{ .rows = 24, .stages = 24, .segments = 4, .n = n, .p = p }), .tries = 60 },
        .{ .name = "sram32x64", .circuit = try circuits.sram(gpa, .{ .rows = 32, .columns = 64 }), .tries = 20 },
        .{ .name = "post_200", .circuit = try circuits.cmosChain(gpa, .bsim4va, .{ .stages = 100, .segments = 10, .pulse = true, .n = n, .p = p }), .tries = 60 },
    };
    for (&list) |*entry| {
        var layout: assembly.Layout = try .init(gpa, &entry.circuit);
        defer layout.deinit(gpa);
        var system = try technique.unknowns(gpa, &entry.circuit, layout);
        defer system.deinit();
        const pattern = system.conductance.pattern;
        const size = pattern.unknownCount();
        const number = try gpa.alloc(u32, size);
        const relabel = try gpa.alloc(u32, size);
        for (std.enums.values(Label)) |how| {
            var prng: std.Random.DefaultPrng = .init(0x5ee1);
            var pairs: [101]u64 = undefined;
            var time: i96 = 0;
            for (0..entry.tries + 1) |t| {
                for (number, 0..) |*x, i| x.* = @intCast(i);
                if (t > 0) prng.random().shuffle(u32, number);
                var a = try permuted(gpa, pattern, number);
                defer a.deinit(gpa);
                const t0: std.Io.Timestamp = .now(init.io, .awake);
                try label(gpa, a.pattern, how, relabel);
                time += t0.durationTo(.now(init.io, .awake)).nanoseconds;
                var b = try permuted(gpa, a.pattern, relabel);
                defer b.deinit(gpa);
                var s: sparse_lu.Symbolic = try .init(gpa, b.pattern, .minimum_degree);
                defer s.deinit(gpa);
                pairs[t] = s.counts.pairs;
                if (how == .best2) {
                    try label(gpa, a.pattern, .bfs_far_reversed, relabel);
                    var b2 = try permuted(gpa, a.pattern, relabel);
                    defer b2.deinit(gpa);
                    var s2: sparse_lu.Symbolic = try .init(gpa, b2.pattern, .minimum_degree);
                    defer s2.deinit(gpa);
                    pairs[t] = @min(pairs[t], s2.counts.pairs);
                    if (t == 0) {
                        const order = try gpa.alloc(u32, size);
                        defer gpa.free(order);
                        const t1: std.Io.Timestamp = .now(init.io, .awake);
                        try sparse_lu.nested_dissection.minimumDegree(gpa, a.pattern.column_starts, @ptrCast(a.pattern.row_of), order);
                        const t2: std.Io.Timestamp = .now(init.io, .awake);
                        const c = try sparse_lu.nested_dissection.countsOf(gpa, a.pattern.column_starts, @ptrCast(a.pattern.row_of), order);
                        const t3: std.Io.Timestamp = .now(init.io, .awake);
                        var s3: sparse_lu.Symbolic = try .init(gpa, a.pattern, .minimum_degree);
                        defer s3.deinit(gpa);
                        const t4: std.Io.Timestamp = .now(init.io, .awake);
                        std.debug.print("md {d} us count {d} us (pairs {d}) whole symbolic {d} us\n", .{ @divTrunc(t1.durationTo(t2).nanoseconds, 1000), @divTrunc(t2.durationTo(t3).nanoseconds, 1000), c.pairs, @divTrunc(t3.durationTo(t4).nanoseconds, 1000) });
                    }
                }
            }
            const own = pairs[0];
            std.mem.sort(u64, pairs[0 .. entry.tries + 1], {}, std.sort.asc(u64));
            std.debug.print("{s:<10} {s:<17} own {d:>9} min {d:>9} median {d:>9} max {d:>9} ratio {d:.3}  label {d} us\n", .{ entry.name, @tagName(how), own, pairs[0], pairs[(entry.tries + 1) / 2], pairs[entry.tries], @as(f64, @floatFromInt(pairs[entry.tries])) / @as(f64, @floatFromInt(pairs[0])), @divTrunc(time, 1000 * @as(i96, @intCast(entry.tries + 1))) });
        }
    }
}
