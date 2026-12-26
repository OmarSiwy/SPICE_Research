//! Our sparse solvers on dumped Newton systems (`dump.patch`): one line per file and way with the nanoseconds of the
//! set-up, the first factor, a pivoted one, a refactor and a solve, the residual, the fill and the multiply-add pairs.
//! `theirs.zig` measures ESpice's and `klu.c` KLU's the same way on the same files.
//! Usage: `espice-driver <workers> <file.sys>...`; past one worker under minimum degree alone. `espice-driver dense`: the dense LU
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const linear = @import("solver").linear;
const sparse_lu = linear.sparse_lu;
const Allocator = std.mem.Allocator;
const LanePlan = sparse_lu.row_lanes.Plan(sparse_lu.row_lanes.host_width);

const budget_ns = 150_000_000;
const rounds_max = 2001;
const Way = enum { minimum_degree, nested_dissection, lanes };

/// The systems of one file: a pattern, then the values and the right-hand side of each.
const Systems = struct {
    pattern: core.pattern.Pattern,
    plane: []const f64,

    fn read(arena: Allocator, io: std.Io, path: []const u8) !Systems {
        const bytes = try std.Io.Dir.cwd().readFileAllocOptions(io, path, arena, .unlimited, .@"64", null);
        const words: []const u32 = @ptrCast(bytes[0 .. bytes.len / 4 * 4]);
        const n = words[0];
        const slots = words[1];
        const plane = try arena.alloc(f64, (bytes.len - 4 * (3 + @as(usize, n) + slots)) / 8);
        @memcpy(std.mem.sliceAsBytes(plane), bytes[4 * (3 + @as(usize, n) + slots) ..][0 .. plane.len * 8]);
        return .{ .pattern = .{ .column_starts = words[2..][0 .. n + 1], .row_of = @ptrCast(words[3 + n ..][0..slots]) }, .plane = plane };
    }
    fn count(s: Systems) usize {
        return s.plane.len / (s.pattern.row_of.len + s.pattern.unknownCount());
    }
    fn values(s: Systems, k: usize) []const f64 {
        const slots = s.pattern.row_of.len;
        return s.plane[k * (slots + s.pattern.unknownCount()) ..][0..slots];
    }
    fn right(s: Systems, k: usize) []const f64 {
        const slots = s.pattern.row_of.len;
        return s.plane[k * (slots + s.pattern.unknownCount()) + slots ..][0..s.pattern.unknownCount()];
    }
    /// The largest |b - A x| over |A||x| + |b|, row by row.
    fn residual(s: Systems, arena: Allocator, k: usize, x: []const f64) !f64 {
        const r = try arena.dupe(f64, s.right(k));
        const size = try arena.alloc(f64, r.len);
        for (size, r) |*a, b| a.* = @abs(b);
        for (x, 0..) |factor, c| for (s.pattern.column_starts[c]..s.pattern.column_starts[c + 1]) |p| {
            const row = s.pattern.row_of[p].index();
            r[row] -= s.values(k)[p] * factor;
            size[row] += @abs(s.values(k)[p] * factor);
        };
        var worst: f64 = 0;
        for (r, size) |a, b| worst = @max(worst, if (b > 0) @abs(a) / b else 0);
        return worst;
    }
};

pub fn main(init: std.process.Init) !void {
    const gpa = std.heap.c_allocator;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (std.mem.eql(u8, arguments[1], "dense")) return dense(gpa, arena, init.io);
    var pool: exec.Pool = try .init(gpa, init.io, try std.fmt.parseInt(u32, arguments[1], 10));
    defer pool.deinit(gpa);
    for (arguments[2..]) |path| {
        const systems: Systems = try .read(arena, init.io, path);
        if (pool.workerCount() == 1) {
            try orders(gpa, init.io, std.fs.path.stem(path), systems);
            try batch(gpa, arena, init.io, &pool, std.fs.path.stem(path), systems);
        }
        for (std.enums.values(Way)) |way| if (way == .minimum_degree or pool.workerCount() == 1) try measure(gpa, arena, init.io, &pool, std.fs.path.stem(path), systems, way);
    }
}

fn now(io: std.Io) i96 {
    return std.Io.Timestamp.now(io, .awake).nanoseconds;
}

fn median(times: []u64) u64 {
    std.mem.sort(u64, times, {}, std.sort.asc(u64));
    return times[times.len / 2];
}

/// The two orders alone, with the matching before them and the choice between two numberings: their time, entries and pairs.
fn orders(gpa: Allocator, io: std.Io, name: []const u8, systems: Systems) !void {
    for ([_]sparse_lu.Ordering{ .minimum_degree, .nested_dissection }) |ordering| {
        var times: [5]u64 = undefined;
        for (&times) |*time| {
            const start = now(io);
            var pivots: sparse_lu.Pivots = try .init(gpa, systems.pattern, ordering);
            time.* = @intCast(now(io) - start);
            pivots.deinit(gpa);
        }
        var symbolic: sparse_lu.Symbolic = try .init(gpa, systems.pattern, ordering);
        defer symbolic.deinit(gpa);
        std.debug.print("{s} {s} 1 setup {d} fill {d} pairs {d}\n", .{ name, if (ordering == .minimum_degree) "order" else "dissection", median(&times), symbolic.counts.nonzeros, symbolic.counts.pairs });
    }
}

/// Eight of the file's matrices as one batch under minimum degree: a refactor and a solve of all.
fn batch(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, name: []const u8, systems: Systems) !void {
    const lanes = 8;
    const n = systems.pattern.unknownCount();
    const slots = systems.pattern.row_of.len;
    var symbolic: sparse_lu.Symbolic = try .init(gpa, systems.pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    const values = try arena.alloc(f64, slots * lanes);
    const right = try arena.alloc(f64, n * lanes);
    const x = try arena.alloc(f64, n * lanes);
    for (0..lanes) |lane| {
        for (systems.values(lane % systems.count()), 0..) |value, slot| values[slot * lanes + lane] = value;
        for (systems.right(lane % systems.count()), 0..) |value, row| right[row * lanes + lane] = value;
    }
    var numeric: sparse_lu.Numeric = try .init(gpa, lanes);
    defer numeric.deinit(gpa);
    var factors: [rounds_max]u64 = undefined;
    var solves: [rounds_max]u64 = undefined;
    var done: usize = 0;
    const begin = now(io);
    while (done < rounds_max and (done < 3 or now(io) - begin < budget_ns)) : (done += 1) {
        @memcpy(x, right);
        const t0 = now(io);
        _ = try sparse_lu.factor(&symbolic, &numeric, values, .of(.{}), gpa, pool, .w4);
        const t1 = now(io);
        sparse_lu.solve(&numeric, x, pool, .w4);
        solves[done] = @intCast(now(io) - t1);
        factors[done] = @intCast(t1 - t0);
    }
    std.debug.print("{s} batch8 1 refactor {d} solve {d}\n", .{ name, median(factors[0..done]), median(solves[0..done]) });
}

/// The dense LU on the matrices `theirs.zig` draws, a factor and a solve of one lane.
fn dense(gpa: Allocator, arena: Allocator, io: std.Io) !void {
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    var prng: std.Random.DefaultPrng = .init(7);
    for ([_]u32{ 8, 16, 32, 64, 128, 256, 512 }) |n| {
        const values = try arena.alloc(f64, @as(usize, n) * n);
        for (values) |*value| value.* = prng.random().float(f64) - 0.5;
        const starts = try arena.alloc(u32, n + 1);
        const rows = try arena.alloc(core.UnknownId, values.len);
        for (starts, 0..) |*start, column| start.* = @intCast(column * n);
        for (rows, 0..) |*row, slot| row.* = .from(slot % n);
        var symbolic: linear.dense_lu.Symbolic = try .init(gpa, .{ .column_starts = starts, .row_of = rows });
        defer symbolic.deinit(gpa);
        var numeric: linear.dense_lu.Numeric = try .init(gpa, symbolic, 1);
        defer numeric.deinit(gpa);
        const x = try arena.alloc(f64, n);
        const rounds: usize = std.math.clamp(200_000_000 / values.len / n, 5, rounds_max);
        const factors = try arena.alloc(u64, rounds);
        const solves = try arena.alloc(u64, rounds);
        for (factors, solves) |*factoring, *solving| {
            @memset(x, 1);
            const t0 = now(io);
            linear.dense_lu.factor(symbolic, &numeric, values, 1e-13, &pool, .w4);
            const t1 = now(io);
            linear.dense_lu.solve(&numeric, x, &pool, .w4);
            solving.* = @intCast(now(io) - t1);
            factoring.* = @intCast(t1 - t0);
        }
        std.debug.print("dense{d} dense 1 refactor {d} solve {d}\n", .{ n, median(factors), median(solves) });
        // What shooting calls: one system, a factor and its solve in one.
        const matrix = try arena.alloc(f64, values.len);
        for (factors) |*time| {
            @memcpy(matrix, values);
            @memset(x, 1);
            const t0 = now(io);
            _ = try linear.dense_lu.solveDense(n, matrix, x);
            time.* = @intCast(now(io) - t0);
        }
        std.debug.print("dense{d} once 1 refactor {d}\n", .{ n, median(factors) });
    }
}

fn measure(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, name: []const u8, systems: Systems, way: Way) !void {
    const order: sparse_lu.Ordering = if (way == .nested_dissection) .nested_dissection else .minimum_degree;
    var symbolic: sparse_lu.Symbolic = try .init(gpa, systems.pattern, order);
    defer symbolic.deinit(gpa);
    // On a thick matrix the independent sets fill, and take most of a second to order.
    if (way == .lanes and symbolic.counts.pairs > 100 * @as(u64, symbolic.n)) return;
    var plan: ?LanePlan = if (way == .lanes) try .init(gpa, systems.pattern) else null;
    defer if (plan) |*made| made.deinit();
    const part: linear.exact.Exact = .{ .symbolic = &symbolic, .lanes = if (plan) |*made| made else null };

    // A matrix whose first pivot no replay takes: the pivoted factor runs from the first step on.
    const refusing = try arena.dupe(f64, systems.values(0));
    const step = for (0..symbolic.n) |k| {
        if (symbolic.lower_starts[k + 1] > symbolic.lower_starts[k]) break k;
    } else return error.Diagonal;
    const column = symbolic.column_of_step[step];
    for (symbolic.column_starts[column]..symbolic.column_starts[column + 1]) |slot| {
        if (symbolic.step_of_slot[slot] == step) refusing[slot] *= 1e-9;
    }
    var setup: [5]u64 = undefined;
    var first: [5]u64 = undefined;
    var pivoted: [5]u64 = undefined;
    for (&setup, &first, &pivoted) |*a, *b, *c| {
        const t0 = now(io);
        if (way == .lanes) {
            var made: LanePlan = try .init(gpa, systems.pattern);
            made.deinit();
        } else {
            var made: sparse_lu.Symbolic = try .init(gpa, systems.pattern, order);
            made.deinit(gpa);
        }
        a.* = @intCast(now(io) - t0);
        for ([_]*u64{ b, c }, [_][]const f64{ systems.values(0), refusing }) |time, values| {
            const t1 = now(io);
            var numeric: linear.exact.Numeric = try .init(gpa, part, 1);
            _ = try numeric.refactor(part, values, .{}, gpa, pool, .w4);
            time.* = @intCast(now(io) - t1);
            numeric.deinit(gpa);
        }
    }

    var numeric: linear.exact.Numeric = try .init(gpa, part, 1);
    defer numeric.deinit(gpa);
    _ = try numeric.refactor(part, systems.values(0), .{}, gpa, pool, .w4);
    const x = try arena.alloc(f64, symbolic.n);
    const count = systems.count();
    var factors: [rounds_max]u64 = undefined;
    var solves: [rounds_max]u64 = undefined;
    var worst: f64 = 0;
    var refused: u32 = 0;
    // Of every solution of the first round: the same for any number of workers.
    var sum: u64 = 0;
    var pairs: u64 = 0;
    var done: usize = 0;
    const begin = now(io);
    while (done < rounds_max and (done < 3 or now(io) - begin < budget_ns)) : (done += 1) {
        var factoring: i96 = 0;
        var solving: i96 = 0;
        for (0..count) |k| {
            @memcpy(x, systems.right(k));
            const t0 = now(io);
            pairs = try numeric.refactor(part, systems.values(k), .{}, gpa, pool, .w4);
            const t1 = now(io);
            numeric.solve(part, x, pool, .w4);
            solving += now(io) - t1;
            factoring += t1 - t0;
            if (numeric.lanes) |*own| refused += @intFromBool(own.refused[0]);
            if (done == 0) for (x) |value| {
                sum = sum *% 31 +% @as(u64, @bitCast(value));
            };
            if (done == 0) worst = @max(worst, try systems.residual(arena, k, x));
        }
        factors[done] = @intCast(@divTrunc(factoring, count));
        solves[done] = @intCast(@divTrunc(solving, count));
    }
    if (numeric.lanes == null) refused = @intCast(numeric.factor.fallback_count);
    std.debug.print("{s} {s} {d} setup {d} first {d} pivoted {d} refactor {d} solve {d} residual {e:.1} fill {d} pairs {d} refused {d} sum {x}\n", .{ name, @tagName(way), pool.workerCount(), median(&setup), median(&first), median(&pivoted), median(factors[0..done]), median(solves[0..done]), worst, if (plan) |made| made.counts.values else symbolic.counts.nonzeros, pairs, refused, sum });
}
