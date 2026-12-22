//! The lane factor on ngspice's own matrices: files round 5's `solver`
//! research dumped from ngspice 45.2 (its `dump/hook.c`: every Jacobian,
//! right-hand side and solution of a case, in KLU's column form) in; per
//! file, for its own numbering and for random ones, the plan's counts, the
//! time of one factor and one solve in lanes and through the general sparse
//! factor, one thread, and the worst distance of both answers from
//! ngspice's, in its tolerances, out. Eight matrices spread over the run;
//! the two solvers take turns on them.
//!
//! Usage: `lanes-driver <dump>... [shuffles=<n>] [repeats=<n>] [each=true]`
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const sparse_lu = @import("solver").linear.sparse_lu;
const lanes = sparse_lu.row_lanes;
const width = lanes.host_width;

/// Matrices timed per file.
const picked_max = 8;

/// A case as ngspice solved it: one pattern, many systems.
const Dump = struct {
    n: u32,
    column_starts: []u32,
    rows: []u32,
    values: std.ArrayList([]const f64) = .empty,
    rhs: std.ArrayList([]const f64) = .empty,
    x: std.ArrayList([]const f64) = .empty,
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    var shuffles: u32 = 0;
    var repeats: u32 = 200;
    var each = false;
    for (arguments[1..]) |argument| {
        if (std.mem.startsWith(u8, argument, "shuffles=")) shuffles = try std.fmt.parseInt(u32, argument["shuffles=".len..], 10);
        if (std.mem.eql(u8, argument, "each=true")) each = true;
        if (std.mem.startsWith(u8, argument, "repeats=")) repeats = try std.fmt.parseInt(u32, argument["repeats=".len..], 10);
    }
    for (arguments[1..]) |argument| {
        if (std.mem.findScalar(u8, argument, '=') != null) continue;
        const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, argument, arena, .unlimited);
        try measure(init.gpa, init.io, std.fs.path.basename(argument), try read(arena, bytes), shuffles, repeats, each);
    }
}

// ---- private ----

/// The records of a dump: a tag and a count, then the payload. 1 is the
/// pattern, 2 a matrix, 4 and 5 the last matrix's right-hand side and
/// solution; the others mark the run's stages and hold no payload.
fn read(arena: Allocator, bytes: []const u8) !Dump {
    var dump: Dump = .{ .n = 0, .column_starts = &.{}, .rows = &.{} };
    var at: usize = 0;
    while (at + 8 <= bytes.len) {
        const tag = std.mem.readInt(u32, bytes[at..][0..4], .little);
        const count = std.mem.readInt(u32, bytes[at + 4 ..][0..4], .little);
        at += 8;
        switch (tag) {
            1 => {
                dump.n = count;
                dump.column_starts = try arena.alloc(u32, count + 1);
                @memcpy(std.mem.sliceAsBytes(dump.column_starts), bytes[at..][0 .. 4 * (count + 1)]);
                at += 4 * (count + 1);
                const entries = dump.column_starts[count];
                dump.rows = try arena.alloc(u32, entries);
                @memcpy(std.mem.sliceAsBytes(dump.rows), bytes[at..][0 .. 4 * entries]);
                at += 4 * entries;
            },
            2, 4, 5 => {
                const plane = try arena.alloc(f64, count);
                @memcpy(std.mem.sliceAsBytes(plane), bytes[at..][0 .. 8 * count]);
                at += 8 * count;
                const systems = dump.values.items.len;
                if (tag == 2) try dump.values.append(arena, plane);
                if (tag == 4 and dump.rhs.items.len + 1 == systems) try dump.rhs.append(arena, plane);
                if (tag == 5 and dump.x.items.len + 1 == systems) try dump.x.append(arena, plane);
            },
            3, 6, 7, 8 => {},
            else => return error.UnknownRecord,
        }
    }
    return dump;
}

fn measure(gpa: Allocator, io: std.Io, name: []const u8, dump: Dump, shuffles: u32, repeats: u32, each: bool) !void {
    const systems = @min(dump.rhs.items.len, dump.x.items.len);
    var prng: std.Random.DefaultPrng = .init(0x1a9e);
    const number = try gpa.alloc(u32, dump.n);
    defer gpa.free(number);
    for (number, 0..) |*to, from| to.* = @intCast(from);
    var worst: [2]f64 = @splat(0);
    const sums = try gpa.alloc(f64, shuffles + 1);
    defer gpa.free(sums);
    var refused_everywhere: u32 = 0;
    for (0..shuffles + 1) |draw| {
        if (draw > 0) prng.random().shuffle(u32, number);
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        // Rows sorted inside each column, as the core's patterns are.
        const rows = try arena.alloc(core.UnknownId, dump.rows.len);
        const columns = try arena.alloc(core.UnknownId, dump.rows.len);
        for (0..dump.n) |column| for (dump.column_starts[column]..dump.column_starts[column + 1]) |slot| {
            rows[slot] = .from(number[dump.rows[slot]]);
            columns[slot] = .from(number[column]);
        };
        const built = try core.pattern.build(arena, dump.n, rows, columns);
        // Named so: `@min` with a constant narrows to four bits, and twice eight wraps to nothing.
        const count: usize = @min(picked_max, systems);
        var values: [picked_max][]f64 = undefined;
        var rhs: [picked_max][]f64 = undefined;
        var known: [picked_max][]f64 = undefined;
        for (0..count) |pick| {
            const system = (2 * pick + 1) * systems / (2 * count);
            values[pick] = try arena.alloc(f64, dump.rows.len);
            for (built.slot_map.cell_of, dump.values.items[system]) |cell, value| values[pick][cell.index()] = value;
            rhs[pick] = try arena.alloc(f64, dump.n);
            known[pick] = try arena.alloc(f64, dump.n);
            for (number, dump.rhs.items[system], dump.x.items[system]) |to, b, x| {
                rhs[pick][to] = b;
                known[pick][to] = x;
            }
        }

        const planned: std.Io.Timestamp = .now(io, .awake);
        var plan: lanes.Plan(width) = try .init(gpa, built.pattern);
        defer plan.deinit(gpa);
        const plan_us = @as(f64, @floatFromInt(planned.durationTo(.now(io, .awake)).nanoseconds)) / 1e3;
        var numeric: lanes.Numeric(width) = try .init(gpa, &plan);
        defer numeric.deinit(gpa);
        const analysed: std.Io.Timestamp = .now(io, .awake);
        var symbolic: sparse_lu.Symbolic = try .init(gpa, built.pattern, .minimum_degree);
        defer symbolic.deinit(gpa);
        const symbolic_us = @as(f64, @floatFromInt(analysed.durationTo(.now(io, .awake)).nanoseconds)) / 1e3;
        var pool: exec.Pool = try .init(gpa, io, 1);
        defer pool.deinit(gpa);
        var general: sparse_lu.Numeric = try .init(gpa, 1);
        defer general.deinit(gpa);
        const x = try arena.alloc(f64, dump.n);

        var best: [2][2]f64 = @splat(@splat(std.math.inf(f64)));
        var distance: [2]f64 = @splat(0);
        var refused: u32 = 0;
        for (0..repeats) |_| {
            var spent: [2][2]f64 = @splat(@splat(0));
            for (0..count) |pick| for (0..2) |which| {
                const start: std.Io.Timestamp = .now(io, .awake);
                if (which == 0) refused += @intFromBool(!numeric.factor(&plan, values[pick], 1e-13)) else _ = try sparse_lu.factor(&symbolic, &general, values[pick], .{ .relative = 1e-3, .absolute = 1e-13 }, gpa, &pool, .w1);
                const factored: std.Io.Timestamp = .now(io, .awake);
                @memcpy(x, rhs[pick]);
                if (which == 0) numeric.solve(&plan, x) else sparse_lu.solve(&general, x, &pool, .w1);
                const ended: std.Io.Timestamp = .now(io, .awake);
                spent[which][0] += @floatFromInt(start.durationTo(factored).nanoseconds);
                spent[which][1] += @floatFromInt(factored.durationTo(ended).nanoseconds);
                for (x, known[pick]) |got, want| distance[which] = @max(distance[which], if (std.math.isNan(got)) std.math.inf(f64) else @abs(got - want) / (1e-3 * @abs(want) + 1e-6));
            };
            for (&best, spent) |*least, total| for (least, total) |*one, sum| {
                one.* = @min(one.*, sum / 1e3 / @as(f64, @floatFromInt(count)));
            };
        }
        for (&worst, distance) |*high, here| high.* = @max(high.*, here);
        sums[draw] = best[0][0] + best[0][1];
        refused_everywhere += refused;
        if (each) std.debug.print("  draw {d}: {d:.2} us, {d} operations\n", .{ draw, sums[draw], plan.counts.operations });
        if (draw > 0 and shuffles > 4) continue;
        const counts = plan.counts;
        std.debug.print(
            \\{s} numbering {d}: n {d}, slots {d}, systems {d}; plan {d:.0} us (minimum degree's {d:.0}), {d} levels, {d} groups, {d:.3} of rows in lanes, {d} operations against {d} pairs + {d} entries
            \\  lanes    factor {d:>8.2} us, solve {d:>7.2}, sum {d:>8.2}; worst {e:.1} tolerances from ngspice, growth {e:.1}, refused {d}
            \\  general  factor {d:>8.2} us, solve {d:>7.2}, sum {d:>8.2}; worst {e:.1}, fallbacks {d}
            \\
        , .{
            name,                 draw,       dump.n,                      dump.rows.len,   systems,                                                                             plan_us,         symbolic_us, counts.levels, plan.groups.len, @as(f64, @floatFromInt(counts.rows_in_lanes)) / @as(f64, @floatFromInt(dump.n)), counts.operations, symbolic.counts.pairs, symbolic.counts.nonzeros,
            best[0][0],           best[0][1], best[0][0] + best[0][1],     distance[0],     numeric.growth,                                                                      refused,
            best[1][0],           best[1][1], best[1][0] + best[1][1],     distance[1],     general.fallback_count,
        });
    }
    std.mem.sortUnstable(f64, sums, {}, std.sort.asc(f64));
    if (shuffles > 4) std.debug.print("  over {d} numberings: lanes {d:.2} us least, {d:.2} median, {d:.2} most, refused {d}, worst {e:.1} tolerances; general worst {e:.1}\n", .{ shuffles + 1, sums[0], sums[sums.len / 2], sums[sums.len - 1], refused_everywhere, worst[0], worst[1] });
}
