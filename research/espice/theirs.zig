//! ESpice's sparse solvers on dumped Newton systems (`dump.patch`): one line per file and way with the nanoseconds of the
//! set-up, the first pivoted factor, a refactor and a solve, the residual, the fill and the multiply-add pairs.
//! Compiled inside a worktree of ESpice, copied beside its solver files (`build.sh`).
//! Usage: `theirs <threads> <file.sys>...`; past one thread only the refactors that take several run.

const std = @import("std");
const num = @import("core").numerics;
const direct = @import("direct.zig");
const subtree = @import("subtree.zig");
const lu_kernels = @import("kernels/lu.zig");
const order = @import("order.zig");
const options = @import("bench_options");

const Systems = struct {
    n: u32,
    starts: []const u32,
    rows: []const u32,
    /// Values, then the right-hand side, of each system.
    plane: []const f64,

    fn read(arena: std.mem.Allocator, io: std.Io, path: []const u8) !Systems {
        const bytes = try std.Io.Dir.cwd().readFileAllocOptions(io, path, arena, .unlimited, .@"64", null);
        const words: []const u32 = @ptrCast(bytes[0 .. bytes.len / 4 * 4]);
        const n = words[0];
        const slots = words[1];
        const head = 8 + 4 * (@as(usize, n) + 1 + slots);
        const plane = try arena.alloc(f64, (bytes.len - head) / 8);
        @memcpy(std.mem.sliceAsBytes(plane), bytes[head..][0 .. plane.len * 8]);
        return .{ .n = n, .starts = words[2..][0 .. n + 1], .rows = words[2 + n + 1 ..][0..slots], .plane = plane };
    }
    fn count(s: Systems) usize {
        return s.plane.len / (s.rows.len + s.n);
    }
    fn values(s: Systems, k: usize) []const f64 {
        return s.plane[k * (s.rows.len + s.n) ..][0..s.rows.len];
    }
    fn right(s: Systems, k: usize) []const f64 {
        return s.plane[k * (s.rows.len + s.n) + s.rows.len ..][0..s.n];
    }
    /// The largest |b - A x| over |A||x| + |b|, row by row.
    fn residual(s: Systems, arena: std.mem.Allocator, k: usize, x: []const f64) !f64 {
        const r = try arena.dupe(f64, s.right(k));
        const size = try arena.alloc(f64, s.n);
        for (size, r) |*a, b| a.* = @abs(b);
        for (0..s.n) |c| for (s.starts[c]..s.starts[c + 1]) |p| {
            const term = s.values(k)[p] * x[c];
            r[s.rows[p]] -= term;
            size[s.rows[p]] += @abs(term);
        };
        var worst: f64 = 0;
        for (r, size) |a, b| worst = @max(worst, if (b > 0) @abs(a) / b else 0);
        return worst;
    }
};

extern "c" fn clock_gettime(clock: c_int, time: *[2]i64) c_int;
fn now() u64 {
    var t: [2]i64 = undefined;
    _ = clock_gettime(1, &t);
    return @intCast(t[0] * 1_000_000_000 + t[1]);
}
fn median(times: []u64) u64 {
    std.mem.sort(u64, times, {}, std.sort.asc(u64));
    return times[times.len / 2];
}

const budget_ns = 150_000_000;
const rounds_max = 2001;

pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.c_allocator;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const threads = try std.fmt.parseInt(u8, arguments[1], 10);
    for (arguments[2..]) |path| {
        const s: Systems = try .read(arena, io, path);
        const name = std.fs.path.stem(path);
        if (threads > 1) {
            try several(gpa, arena, io, name, s, threads);
            continue;
        }
        inline for (options.ways) |way| try alone(gpa, arena, name, s, way);
        try bordered(gpa, arena, name, s);
    }
}

fn knobsOf(comptime way: []const u8) direct.Knobs {
    var knobs: direct.Knobs = .{};
    if (comptime std.mem.eql(u8, way, "main")) return knobs;
    if (comptime std.mem.indexOf(u8, way, "runs") != null) knobs.perf.c1 = true;
    if (comptime std.mem.indexOf(u8, way, "nd") != null) knobs.nd_order = true;
    return knobs;
}

fn alone(gpa: std.mem.Allocator, arena: std.mem.Allocator, name: []const u8, s: Systems, comptime way: []const u8) !void {
    var setup: [5]u64 = undefined;
    var first: [5]u64 = undefined;
    for (&setup, &first) |*a, *b| {
        const t0 = now();
        var one: direct.Solver = try .init(gpa, s.n, s.starts, s.rows, null, knobsOf(way));
        const t1 = now();
        try one.factor(s.values(0), .{});
        b.* = now() - t1;
        a.* = t1 - t0;
        one.deinit();
    }
    var solver: direct.Solver = try .init(gpa, s.n, s.starts, s.rows, null, knobsOf(way));
    defer solver.deinit();
    try solver.factor(s.values(0), .{});
    const tri = solver.engine == .tri;
    const lu = if (tri) undefined else solver.sparse().?;
    const x = try arena.alloc(f64, s.n);
    const count = s.count();
    var factors: [rounds_max]u64 = undefined;
    var solves: [rounds_max]u64 = undefined;
    var refused: u32 = 0;
    var worst: f64 = 0;
    var done: usize = 0;
    const begin = now();
    while (done < rounds_max and (done < 3 or now() - begin < budget_ns)) : (done += 1) {
        var factoring: u64 = 0;
        var solving: u64 = 0;
        for (0..count) |k| {
            const t0 = now();
            // The kernel alone: no compare with the last values, no copy of them.
            if (tri) solver.engine.tri.factor(s.values(k), direct.pivot_tol) catch return error.TridiagonalPivot else lu.refactor(s.starts, s.values(k), solver.params.refactor_growth_limit) catch {
                refused += 1;
                try lu.factor(gpa, s.starts, s.rows, s.values(k), direct.pivot_tol);
            };
            const t1 = now();
            if (tri) {
                @memcpy(x, s.right(k));
                solver.engine.tri.solve(x);
            } else lu.solve(s.right(k), x);
            const t2 = now();
            factoring += t1 - t0;
            solving += t2 - t1;
            if (done == 0) worst = @max(worst, try s.residual(arena, k, x));
        }
        factors[done] = factoring / count;
        solves[done] = solving / count;
    }
    if (tri) {
        std.debug.print("{s} {s}-tridiagonal 1 setup {d} first {d} refactor {d} solve {d} residual {e:.1}\n", .{ name, way, median(&setup), median(&first), median(factors[0..done]), median(solves[0..done]), worst });
        return;
    }
    var pairs: u64 = 0;
    for (lu.ui.items) |i| pairs += lu.lp[i + 1] - lu.lp[i];
    std.debug.print("{s} {s} 1 setup {d} first {d} refactor {d} solve {d} residual {e:.1} fill {d} pairs {d} refused {d}\n", .{ name, way, median(&setup), median(&first), median(factors[0..done]), median(solves[0..done]), worst, lu.li.items.len + lu.ui.items.len + s.n, pairs, refused });
}

/// The refactors that take several threads: by ticket (`HostRefactor`) and by subtrees, whether ESpice's prices admit them or not.
fn several(gpa: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io, name: []const u8, s: Systems, threads: u8) !void {
    var solver: direct.Solver = try .init(gpa, s.n, s.starts, s.rows, null, .{});
    defer solver.deinit();
    try solver.factor(s.values(0), .{});
    const lu = solver.sparse() orelse return;
    const growth = solver.params.refactor_growth_limit;
    try solver.factor(s.values(1), .{ .io = io, .threads = threads, .lu_threads = threads });
    const admitted: []const u8 = if (solver.par != null) "ticket" else if (solver.sub != null) "subtree" else "none";
    if (lu.tv.items.len != 0) return;
    var ticket: lu_kernels.HostRefactor = try .init(gpa, lu, s.starts, growth);
    defer ticket.deinit(gpa);
    var trees = try subtree.Plan.init(gpa, lu, s.starts, threads, .{ .min_speedup = 0 });
    defer if (trees) |*p| p.deinit(gpa);
    const x = try arena.alloc(f64, s.n);
    for (0..2) |which| {
        if (which == 1 and trees == null) continue;
        var times: [rounds_max]u64 = undefined;
        var done: usize = 0;
        var worst: f64 = 0;
        const begin = now();
        while (done < rounds_max and (done < 3 or now() - begin < budget_ns)) : (done += 1) {
            var factoring: u64 = 0;
            for (0..s.count()) |k| {
                const t0 = now();
                if (which == 0) try ticket.run(lu, s.values(k), io, threads) else try trees.?.run(lu, s.starts, s.values(k), growth, io);
                factoring += now() - t0;
                if (done > 0) continue;
                lu.solve(s.right(k), x);
                worst = @max(worst, try s.residual(arena, k, x));
            }
            times[done] = factoring / s.count();
        }
        std.debug.print("{s} {s} {d} refactor {d} residual {e:.1} admitted {s}\n", .{ name, if (which == 0) "ticket" else "subtree", threads, median(times[0..done]), worst, admitted });
    }
}

/// The bordered block form on the best partition a flat circuit has for it: the unknowns of most neighbours in the border,
/// as many as its limits let in, the components of the rest its blocks. ESpice takes the partition from the netlist's instances.
fn bordered(gpa: std.mem.Allocator, arena: std.mem.Allocator, name: []const u8, s: Systems) !void {
    const n = s.n;
    const by_degree = try arena.alloc(u32, n);
    for (by_degree, 0..) |*u, i| u.* = @intCast(i);
    std.mem.sort(u32, by_degree, s.starts, struct {
        fn more(starts: []const u32, a: u32, b: u32) bool {
            return starts[a + 1] - starts[a] > starts[b + 1] - starts[b];
        }
    }.more);
    const parent = try arena.alloc(u32, n);
    const size = try arena.alloc(u32, n);
    var border: u32 = 0;
    const largest = while (border < @min(511, n / 2 - 1)) : (border = if (border == 0) 1 else border * 2) {
        const cut = by_degree[0..border];
        for (parent, 0..) |*p, i| p.* = @intCast(i);
        @memset(size, 1);
        for (cut) |u| size[u] = 0;
        var most: u32 = 1;
        for (0..n) |c| if (size[c] != 0 or parent[c] != c) for (s.rows[s.starts[c]..s.starts[c + 1]]) |r| {
            if (std.mem.indexOfScalar(u32, cut, r) != null or std.mem.indexOfScalar(u32, cut, @intCast(c)) != null) continue;
            const a = find(parent, @intCast(c));
            const b = find(parent, r);
            if (a == b) continue;
            parent[a] = b;
            size[b] += size[a];
            most = @max(most, size[b]);
        };
        if (most <= 64) break most;
    } else {
        std.debug.print("{s} bbd: no partition of blocks to 64 with a border to 511\n", .{name});
        return;
    };
    // Position 0 is ground's: an unknown of its own there, coupled to nothing.
    const place = try arena.alloc(u32, n);
    var blocks: std.ArrayList(num.BbdBlock) = .empty;
    var at: u32 = 1;
    for (0..n) |root| {
        if (parent[root] != root or std.mem.indexOfScalar(u32, by_degree[0..border], @intCast(root)) != null) continue;
        const from = at;
        for (0..n) |u| if (find(parent, @intCast(u)) == root) {
            place[u] = at;
            at += 1;
        };
        try blocks.append(arena, .{ .start = from, .size = at - from });
    }
    const coupling = at;
    for (by_degree[0..border]) |u| {
        place[u] = at;
        at += 1;
    }
    const inverse = try arena.alloc(u32, n + 1);
    for (place, 0..) |p, u| inverse[p] = @intCast(u);
    const starts = try arena.alloc(u32, n + 2);
    const rows = try arena.alloc(u32, s.rows.len + 1);
    const from = try arena.alloc(u32, s.rows.len);
    starts[0] = 0;
    starts[1] = 1;
    rows[0] = 0;
    var q: u32 = 1;
    for (1..n + 1) |c| {
        for (s.starts[inverse[c]]..s.starts[inverse[c] + 1]) |p| {
            rows[q] = place[s.rows[p]];
            from[q - 1] = @intCast(p);
            q += 1;
        }
        starts[c + 1] = q;
    }
    var solver: direct.Solver = try .init(gpa, n + 1, starts, rows, .{ .blocks = blocks.items, .coupling_start = coupling, .coupling_size = border }, .{});
    defer solver.deinit();
    const values = try arena.alloc(f64, rows.len);
    const x = try arena.alloc(f64, n + 1);
    const own = try arena.alloc(f64, n);
    var times: [2][101]u64 = undefined;
    var worst: f64 = 0;
    for (0..101) |round| {
        const k = round % s.count();
        values[0] = 1;
        for (values[1..], from) |*v, p| v.* = s.values(k)[p];
        x[0] = 0;
        for (place, s.right(k)) |p, b| x[p] = b;
        const t0 = now();
        try solver.factor(values, .{});
        const t1 = now();
        solver.solve(x, x);
        times[1][round] = now() - t1;
        times[0][round] = t1 - t0;
        for (own, place) |*u, p| u.* = x[p];
        if (round < s.count()) worst = @max(worst, try s.residual(arena, k, own));
    }
    std.debug.print("{s} bbd-{s} 1 blocks {d} largest {d} border {d} refactor {d} solve {d} residual {e:.1}\n", .{ name, @tagName(solver.engine), blocks.items.len, largest, border, median(&times[0]), median(&times[1]), worst });
}

fn find(parent: []u32, u: u32) u32 {
    var i = u;
    while (parent[i] != i) {
        parent[i] = parent[parent[i]];
        i = parent[i];
    }
    return i;
}
