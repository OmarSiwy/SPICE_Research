const std = @import("std");
const solver = @import("solver");
const core = @import("core");
const exec = @import("exec");
const held = solver.linear.held;
const system = solver.linear.system;
const sparse_lu = solver.linear.sparse_lu;
const Record = struct { weight: f64, plane: []const f64, rhs: []const f64, iterate: []const f64 };
const Passive = struct { weight: f64, values: []const f64 };
var passives: std.ArrayList(Passive) = .empty;
var fill_ns: u64 = 0;
fn fill(_: *const anyopaque, _: std.mem.Allocator, _: *exec.Pool, _: usize, weight: f64, out: []f64) std.mem.Allocator.Error!void {
    var best: usize = 0;
    for (passives.items, 0..) |p, i| if (@abs(@log(p.weight / weight)) < @abs(@log(passives.items[best].weight / weight))) { best = i; };
    @memcpy(out, passives.items[best].values);
}
fn now(io: std.Io) i96 { return std.Io.Timestamp.now(io, .awake).nanoseconds; }
pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.smp_allocator;
    const io = init.io;
    var args = try init.minimal.args.iterateAllocator(gpa);
    _ = args.next();
    const path = args.next().?;
    const workers = try std.fmt.parseInt(u32, args.next().?, 10);
    const crew = try std.fmt.parseInt(u32, args.next().?, 10);
    const parts_asked = try std.fmt.parseInt(u32, args.next().?, 10);
    const parts = parts_asked % 100;
    const trace_units: u32 = if (@hasDecl(held, "trace")) crew else 0;
    const rounds = try std.fmt.parseInt(u32, args.next().?, 10);
    const bytes = try std.Io.Dir.cwd().readFileAllocOptions(io, path, gpa, .unlimited, .@"8", null);
    var at: usize = 0;
    const T = struct {
        fn words(b: []align(8) const u8, p: *usize) []const u32 {
            const n = std.mem.bytesToValue(u64, b[p.*..][0..8]);
            p.* += 8;
            const r: []const u32 = @alignCast(std.mem.bytesAsSlice(u32, b[p.*..][0 .. 4 * n]));
            p.* += 4 * n;
            return r;
        }
        fn reals(b: []align(8) const u8, p: *usize, n: usize, g: std.mem.Allocator) ![]const f64 {
            const out = try g.alloc(f64, n);
            @memcpy(std.mem.sliceAsBytes(out), b[p.*..][0 .. 8 * n]);
            p.* += 8 * n;
            return out;
        }
    };
    const starts = T.words(bytes, &at);
    const rows = T.words(bytes, &at);
    var order = T.words(bytes, &at);
    const n = starts.len - 1;
    const pattern: core.pattern.Pattern = .{ .column_starts = starts, .row_of = @ptrCast(rows) };
    var records: std.ArrayList(Record) = .empty;
    while (at + 8 <= bytes.len) {
        const kind = std.mem.bytesToValue(u64, bytes[at..][0..8]);
        at += 8;
        const weight = (try T.reals(bytes, &at, 1, gpa))[0];
        const values = try T.reals(bytes, &at, rows.len, gpa);
        if (kind == 0) { try passives.append(gpa, .{ .weight = weight, .values = values }); continue; }
        try records.append(gpa, .{ .weight = weight, .plane = values, .rhs = try T.reals(bytes, &at, n, gpa), .iterate = try T.reals(bytes, &at, n, gpa) });
    }
    std.debug.print("n {d} slots {d} records {d} passives {d}\n", .{ n, rows.len, records.items.len, passives.items.len });
    var exact: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    if (@hasDecl(held, "trace")) if (args.next()) |v| {
        held.trace.vw = try std.fmt.parseFloat(f64, v);
        held.trace.mw = try std.fmt.parseFloat(f64, args.next().?);
    };
    const mode: []const u8 = if (@hasDecl(held, "trace")) "rec" else if (args.next()) |m| m else "rec";
    if (parts_asked >= 100) {
        const nd: sparse_lu.Symbolic = try .init(gpa, pattern, .nested_dissection);
        order = nd.column_of_step;
    }
    var structure = (try held.Structure.init(gpa, pattern, order)).?;
    const t0 = now(io);
    if (@hasDecl(held, "fit")) {
        if (parts > 1) {
            var columns = (try held.nodes.columnsOf(gpa, &structure, passives.items[0].values, 1e-3)).?;
            const t1 = now(io);
            try structure.cut(gpa, pattern, columns.starts.items, columns.others.items, parts);
            std.debug.print("factor {d} us cut {d} us\n", .{ @divTrunc(t1 - t0, 1000), @divTrunc(now(io) - t1, 1000) });
            columns.deinit(gpa);
        }
        for (structure.tree.nodes) |node| std.debug.print("{d} ", .{node.rows.to - node.rows.from});
        std.debug.print("\n", .{});
    }
    if (@hasDecl(held, "nodes") and rounds == 0) {
        const other: sparse_lu.Symbolic = try .init(gpa, pattern, .nested_dissection);
        for ([_][]const u32{ order, other.column_of_step }, [_][]const u8{ "minimum degree", "nested dissection" }) |by, name| {
            for (passives.items[0..@min(3, passives.items.len)]) |passive| {
            var made = (try held.Structure.init(gpa, pattern, by)).?;
            const a0 = now(io);
            const c0 = (try held.nodes.columnsOf(gpa, &made, passive.values, 1e-3)).?;
            const a1 = now(io);
            try made.cut(gpa, pattern, c0.starts.items, c0.others.items, parts);
            const a2 = now(io);
            const whole = (try held.Structure.init(gpa, pattern, made.unknown_of)).?;
            const c = (try held.nodes.columnsOf(gpa, &whole, passive.values, 1e-3)).?;
            const tree = made.tree;
            std.debug.print("{s}: entries of L {d}; columns {d} us cut {d} us\n", .{ name, c.others.items.len, @divTrunc(a1 - a0, 1000), @divTrunc(a2 - a1, 1000) });
            var work: [64]u64 = @splat(0);
            var inner: [64]u64 = @splat(0);
            for (0..n) |j| {
                const v = tree.node_of[j];
                work[v] += c.starts.items[j + 1] - c.starts.items[j];
                for (c.others.items[c.starts.items[j]..c.starts.items[j + 1]]) |r| inner[v] += @intFromBool(tree.node_of[r] == v);
            }
            var road: [64]u64 = @splat(0);
            for (tree.nodes, 0..) |node, v| {
                road[v] = work[v];
                if (node.children) |ch| road[v] += @max(road[ch[0]], road[ch[1]]);
                if (v >= tree.parts) std.debug.print("  node {d} over {d}: rows {d} entries {d} inner {d}\n", .{ v, node.hi - node.lo, node.rows.to - node.rows.from, work[v], inner[v] });
            }
            for ([_]f64{ 1e-3, 3e-3, 1e-2, 3e-2 }) |limit| {
                std.debug.print("  inverse at {d}:", .{limit});
                for (tree.nodes[tree.parts..]) |node| {
                    const m = node.rows.to - node.rows.from;
                    if (m == 0) continue;
                    const lo = node.rows.from;
                    const inv = try gpa.alloc(f64, m * m);
                    defer gpa.free(inv);
                    @memset(inv, 0);
                    // columns of L^-1: x = e_j, forward substitution by columns
                    var count: usize = 0;
                    for (0..m) |j| {
                        const x = inv[j * m ..][0..m];
                        x[j] = 1;
                        for (j..m) |k| if (x[k] != 0) for (c.starts.items[lo + k]..c.starts.items[lo + k + 1]) |e| {
                            const r = c.others.items[e];
                            if (r < node.rows.to) x[r - lo] -= x[k] * c.values.items[e];
                        };
                        for (x[j + 1 ..]) |v| count += @intFromBool(@abs(v) >= limit);
                    }
                    std.debug.print(" {d}/{d}", .{ count, m });
                }
                std.debug.print("\n", .{});
            }
            std.debug.print("  parts' most {d}, path {d} = {d:.3} of all\n", .{ std.mem.max(u64, work[0..tree.parts]), road[tree.nodes.len - 1], @as(f64, @floatFromInt(road[tree.nodes.len - 1])) / @as(f64, @floatFromInt(c.others.items.len)) });
            }
        }
        return;
    }
    for ([_]u32{ 2, 4, 16 }) |units| if (structure.tree.parts >= units) {
        const tree = structure.tree;
        const owner = try gpa.alloc(u32, n);
        for (0..tree.parts) |p| for (tree.spansOf(@intCast(p))) |span| for (span.from..span.to) |row| { owner[row] = @intCast(p * units / tree.parts); };
        const mark = try gpa.alloc(u32, n);
        @memset(mark, 0);
        var lines: [16]usize = @splat(0);
        var total: usize = 0;
        for (0..units) |u| for (0..n) |i| if (owner[i] == u) for (structure.columns[structure.row_starts[i]..structure.row_starts[i + 1]]) |j| if (owner[j] != u) {
            total += 1;
            if (mark[j / 16] == u + 1) continue;
            mark[j / 16] = @intCast(u + 1);
            lines[u] += 1;
        };
        std.debug.print("units {d}: remote lines a product reads: most {d} of {d} own; remote entries {d} of {d}\n", .{ units, std.mem.max(usize, &lines), n / 16 / units, total, structure.slot_count });
    };
    var pool: exec.Pool = try .init(gpa, io, workers);
    defer pool.deinit(gpa);
    var symbolic: held.Symbolic = .{ .structure = &structure, .exact = .{ .symbolic = &exact } };
    if (@hasField(held.Options, "crew")) @field(symbolic.options, "crew") = if (crew == 0) null else crew;
    const rhs = try gpa.alloc(f64, n);
    // Who writes the product's values before a solve.
    const Writing = struct {
        from: []const f64 = &.{},
        to: []f64,
        writer: []u8,
        fn write(w: *const @This(), chunk: u32, _: u32) void {
            for (w.to, w.from, w.writer) |*value, given, writer| if (writer == chunk) {
                value.* = given;
            };
        }
    };
    var writing: Writing = .{ .to = try gpa.alloc(f64, rows.len), .writer = try gpa.alloc(u8, rows.len) };
    @memset(writing.writer, if (std.mem.eql(u8, mode, "other")) 1 else 0);
    const split = std.mem.eql(u8, mode, "split");
    if (split or std.mem.eql(u8, mode, "swap")) for (0..structure.tree.parts) |p| for (structure.tree.spansOf(@intCast(p))) |span| for (structure.slots[structure.row_starts[span.from]..structure.row_starts[span.to]]) |slot| {
        const unit: u8 = @intFromBool(p >= structure.tree.parts / 2);
        writing.writer[slot] = if (split) unit else 1 - unit;
    };
    if (std.mem.eql(u8, mode, "half")) for (writing.writer, 0..) |*w, slot| {
        w.* = @intFromBool(slot >= rows.len / 2);
    };
    const live = !std.mem.eql(u8, mode, "rec");
    const clean = std.mem.eql(u8, mode, "clean");
    var best: [2]i96 = .{ std.math.maxInt(i96), std.math.maxInt(i96) };
    var least_sum: i96 = std.math.maxInt(i96);
    var hash: u64 = 0;
    var totals: system.Totals = .{};
    if (@hasDecl(held, "trace")) held.trace.units = trace_units;
    for (0..rounds) |_| {
        var numeric: held.Numeric = try .init(gpa, symbolic, 1);
        defer numeric.deinit(gpa);
        var spent: [2]i96 = .{ 0, 0 };
        var h: std.hash.Wyhash = .init(0);
        const one: u8 = 0;
        for (records.items) |record| {
            if (live) {
                writing.from = record.plane;
                if (workers > 1) pool.run(2, &writing, Writing.write) else writing.write(0, 0);
            }
            const plane: []const f64 = if (live) writing.to else record.plane;
            const values: system.Values = .{ .jacobian = plane, .jacobian_step = plane, .weights = &.{record.weight}, .iterate = record.iterate, .passive = .{ .context = &one, .fill = fill } };
            @memcpy(rhs, record.rhs);
            const a = now(io);
            _ = try held.factor(symbolic, &numeric, values, .{}, gpa, &pool, .w1);
            if (clean) {
                try held.solve(symbolic, &numeric, rhs, gpa, &pool, .w1);
                @memcpy(rhs, record.rhs);
            }
            const b = now(io);
            try held.solve(symbolic, &numeric, rhs, gpa, &pool, .w1);
            const c = now(io);
            spent[0] += b - a;
            spent[1] += c - b;
            h.update(std.mem.sliceAsBytes(rhs));
        }
        for (&best, spent) |*l, v| l.* = @min(l.*, v);
        least_sum = @min(least_sum, spent[0] + spent[1]);
        hash = h.final();
        totals = numeric.totals();
    }
    std.debug.print("mode {s} ", .{mode});
    std.debug.print("workers {d} crew {d} parts {d}: factor {d} us, solve {d} us, both {d} us; hash {x}; directions {d} held {d} own {d} fallbacks {d}\n", .{ workers, crew, parts, @divTrunc(best[0], 1000), @divTrunc(best[1], 1000), @divTrunc(least_sum, 1000), hash, totals.iterations, totals.held_factors, totals.own_factors, totals.fallbacks });
    report();
}

fn report() void {
    if (!@hasDecl(held, "trace")) return;
    const t = held.trace;
    const ms = 1.0 / 2.3e6;
    var all: u64 = 0;
    for (t.sum) |x| all += x;
    std.debug.print("  trace {d} units: all {d:.1} ms, path {d:.1}; sweeps {d:.1} (shared sets {d:.1}), take {d:.1}, measure {d:.1}, multiply {d:.1}, dots {d:.1}, subtract {d:.1}, finish {d:.1}; meets {d} shared visits {d}; making {d:.1} path {d:.1}; dparts {d:.1} dabove {d:.1} dsides {d:.1} inverting {d:.1} products above {d} parts {d}\n", .{ t.units, @as(f64, @floatFromInt(all)) * ms, @as(f64, @floatFromInt(t.path[0])) * ms, @as(f64, @floatFromInt(t.sum[0])) * ms, @as(f64, @floatFromInt(t.top)) * ms, @as(f64, @floatFromInt(t.sum[1])) * ms, @as(f64, @floatFromInt(t.sum[2])) * ms, @as(f64, @floatFromInt(t.sum[3])) * ms, @as(f64, @floatFromInt(t.sum[4])) * ms, @as(f64, @floatFromInt(t.sum[5])) * ms, @as(f64, @floatFromInt(t.sum[6])) * ms, t.meets, t.visits, @as(f64, @floatFromInt(t.making[0])) * ms, @as(f64, @floatFromInt(t.making[1])) * ms, @as(f64, @floatFromInt(t.parts_made[0])) * ms, @as(f64, @floatFromInt(t.parts_made[1])) * ms, @as(f64, @floatFromInt(t.parts_made[2])) * ms, @as(f64, @floatFromInt(t.inverting)) * ms, t.above_products, t.part_products });
}
