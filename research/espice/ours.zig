//! Our sparse solvers on dumped Newton systems (`dump.patch`): one line per file and way with the nanoseconds of the
//! set-up, the first factor, a pivoted one, a refactor and a solve, the residual, the fill and the multiply-add pairs.
//! `theirs.zig` measures ESpice's and `klu.c` KLU's the same way on the same files.
//! Usage: `espice-driver <workers> <file.sys>...`; past one worker under minimum degree alone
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
    var pool: exec.Pool = try .init(gpa, init.io, try std.fmt.parseInt(u32, arguments[1], 10));
    defer pool.deinit(gpa);
    for (arguments[2..]) |path| {
        const systems: Systems = try .read(arena, init.io, path);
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

fn measure(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, name: []const u8, systems: Systems, way: Way) !void {
    const order: sparse_lu.Ordering = if (way == .nested_dissection) .nested_dissection else .minimum_degree;
    var symbolic: sparse_lu.Symbolic = try .init(gpa, systems.pattern, order);
    defer symbolic.deinit(gpa);
    // On a thick matrix the independent sets fill, and take most of a second to order.
    if (way == .lanes and symbolic.counts.pairs > 100 * @as(u64, symbolic.n)) return;
    var plan: ?LanePlan = if (way == .lanes) try .init(gpa, systems.pattern) else null;
    defer if (plan) |*made| made.deinit(gpa);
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
            made.deinit(gpa);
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
