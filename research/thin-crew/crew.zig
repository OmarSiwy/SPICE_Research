//! One factor and one Newton step on the thin factor of a case's own
//! matrix, by one worker and by two, in turn; where the time of two goes. A
//! description (`../vs-ngspice/driver.zig`) in; microseconds a round out.
//! The pattern is the case's, without the nodes its sources hold; the values
//! are made up, each row's diagonal the greatest, for a replay does the same
//! work whatever they are. Before every round the workers write the
//! matrix and the residual anew, each its half, as the assembly does, and after it
//! each reads its half of the step, as Newton's test does, so that a line lies on
//! the core that wrote it; neither is timed.
//!
//! Usage: `thin-crew <description> [rounds=<n>]`, on two real cores.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const assembly = @import("assembly");
const description = @import("description");
const solver = @import("solver");
const technique = @import("techniques").Module(.charge_flux_mna);
const direct = solver.linear.direct;
const sparse_lu = solver.linear.sparse_lu;
const lanes = sparse_lu.row_lanes;
const Plan = lanes.Plan(lanes.host_width);

/// Blocks of rounds each way, in turn.
const block_count = 31;

/// What a run of the pool is given.
const Halves = struct {
    from: []const f64,
    to: []f64,
    residual_from: []const f64,
    residual: []f64,
    x: []const f64,
    sums: *[2]f64,
    count: u32,

    fn span(halves: *const Halves, length: usize, index: u32) [2]usize {
        return .{ length * index / halves.count, length * (index + 1) / halves.count };
    }

    fn write(halves: *const Halves, index: u32, _: u32) void {
        const a = halves.span(halves.to.len, index);
        @memcpy(halves.to[a[0]..a[1]], halves.from[a[0]..a[1]]);
        const b = halves.span(halves.residual.len, index);
        @memcpy(halves.residual[b[0]..b[1]], halves.residual_from[b[0]..b[1]]);
    }

    fn read(halves: *const Halves, index: u32, _: u32) void {
        const a = halves.span(halves.x.len, index);
        var sum: f64 = 0;
        for (halves.x[a[0]..a[1]]) |value| sum += value;
        halves.sums[index] = sum;
    }
};

/// One round's step by two workers as `lane_crew` walks it, with every worker's clock at each turn, in the median
/// microsecond after the caller's start: the worker begins, its forward sweep
/// is done, (the top, by its owner), its backward sweep begins, ends, its unknowns are written; then the held rows.
const Traced = struct {
    io: std.Io,
    start: std.Io.Timestamp,
    plan: *const Plan,
    numeric: *sparse_lu.lane_crew.Numeric(lanes.host_width),
    split: *const solver.linear.reduction.Reduction,
    residual: []const f64,
    x: []f64,
    at: [2][6]f64 = undefined,

    const Own = struct { run: *Traced, index: u32 };

    fn stamp(run: *Traced, index: u32, place: usize) void {
        run.at[index][place] = micro(run.start.durationTo(.now(run.io, .awake)).nanoseconds, 1);
    }

    fn work(run: *Traced, index: u32, _: u32) void {
        run.stamp(index, 0);
        var worker: sparse_lu.lane_cut.Worker = .of(&run.numeric.crew, index);
        const own: Own = .{ .run = run, .index = index };
        const shares = &run.plan.shared.?.cut.shares;
        worker.walk(shares, .up, &own, forward);
        run.stamp(index, 2);
        worker.walk(shares, .down, &own, backward);
        run.stamp(index, 5);
        if (index == 0) run.numeric.last = worker;
    }

    fn forward(own: *const Own, set: u32) void {
        const run = own.run;
        run.numeric.rows.forward(run.plan, run.plan.shared.?.marks[set..][0..2].*, .{ .values = run.residual, .places = run.split.unknowns, .negated = true });
        if (set == own.index) run.stamp(own.index, 1);
    }

    fn backward(own: *const Own, set: u32) void {
        const run = own.run;
        const shared = &run.plan.shared.?;
        if (set == own.index) run.stamp(own.index, 3);
        run.numeric.rows.backward(run.plan, shared.marks[set..][0..2].*);
        if (set == own.index) run.stamp(own.index, 4);
        for (shared.columns[shared.column_starts[set]..shared.column_starts[set + 1]]) |column| run.x[run.split.unknowns[column]] = run.numeric.rows.unknowns[run.plan.position_of_column[column]];
    }
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 2) return error.Usage;
    const rounds = if (arguments.len > 2) try std.fmt.parseInt(u32, arguments[2]["rounds=".len..], 10) else 200;
    const text = try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30));
    var circuit = try description.build(gpa, try description.parse(arena, text));
    defer circuit.deinit();
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var system = try technique.systemOf(gpa, &circuit, layout, .{ .charges = true, .reduced = true, .laying = .grouped });
    defer system.deinit();
    const split = if (system.reduced) |*reduced| &reduced.split else return error.NothingHeld;
    const pattern = split.pattern;
    const n = pattern.unknownCount();

    var symbolic: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    var order: lanes.Order = try .init(gpa, pattern);
    defer order.deinit();
    var whole: Plan = try .of(gpa, &order, 1);
    defer whole.deinit(gpa);
    var shared = [1]Plan{try .of(gpa, &order, 2)};
    defer shared[0].deinit(gpa);
    std.debug.print("{s}: {d} unknowns, {d} operations, the longest way {d}\n", .{ std.fs.path.stem(arguments[1]), n, whole.counts.operations, shared[0].counts.longest });
    const member: direct.Symbolic = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic, .lanes = .{ .whole = &whole, .shared = &shared } } }, .split = split };

    var prng: std.Random.DefaultPrng = .init(0x7c1);
    const random = prng.random();
    const made = try arena.alloc(f64, split.entryCount());
    for (made) |*value| value.* = -random.float(f64);
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        if (pattern.row_of[slot].index() == column) made[slot] = 64;
    };
    const residual_made = try arena.alloc(f64, split.whole_count);
    for (residual_made) |*value| value.* = random.float(f64) - 0.5;
    // No source moves, as in most iterations.
    for (split.sources) |source| residual_made[source.branch] = 0;
    const plane = try arena.alignedAlloc(f64, .@"64", made.len);
    const residual = try arena.alignedAlloc(f64, .@"64", residual_made.len);
    const x = try arena.alignedAlloc(f64, .@"64", residual_made.len);

    var pool: exec.Pool = try .init(gpa, io, 2);
    defer pool.deinit(gpa);
    var sums: [2]f64 = undefined;
    var times: [2][2][block_count]f64 = undefined;
    var answer: [2]u64 = undefined;
    var numerics: [2]direct.Numeric = undefined;
    for (&numerics) |*numeric| numeric.* = try .init(gpa, member, 1);
    defer for (&numerics) |*numeric| numeric.deinit(gpa);
    for (0..block_count) |block| for (0..2) |way| {
        var team = pool.first(@intCast(way + 1));
        const halves: Halves = .{ .from = made, .to = plane, .residual_from = residual_made, .residual = residual, .x = x, .sums = &sums, .count = @intCast(way + 1) };
        var spent: [2]i96 = .{ 0, 0 };
        for (0..rounds) |_| {
            team.run(halves.count, &halves, Halves.write);
            const start: std.Io.Timestamp = .now(io, .awake);
            _ = try direct.factor(member, &numerics[way], .{ .jacobian = plane, .jacobian_step = &.{} }, .{}, gpa, &team, .w4);
            const factored: std.Io.Timestamp = .now(io, .awake);
            try direct.step(member, &numerics[way], residual, x, gpa, &team, .w4);
            const stepped: std.Io.Timestamp = .now(io, .awake);
            team.run(halves.count, &halves, Halves.read);
            spent[0] += start.durationTo(factored).nanoseconds;
            spent[1] += factored.durationTo(stepped).nanoseconds;
        }
        for (spent, 0..) |total, part| times[way][part][block] = micro(total, rounds);
        answer[way] = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(x));
    };
    if (answer[0] != answer[1]) return error.OtherBits;
    var totals: [2]f64 = undefined;
    for (&times, [_][]const u8{ "one worker", "two workers" }, &totals) |*own, name, *total| {
        const factor, const step = .{ median(&own[0]), median(&own[1]) };
        total.* = factor + step;
        std.debug.print("  {s:<12} factor {d:.1} us, step {d:.1}, both {d:.1}\n", .{ name, factor, step, total.* });
    }
    std.debug.print("  one over two {d:.3}\n", .{totals[0] / totals[1]});
    const thin = &numerics[1].member.sparse_lu;
    try trace(gpa, io, &pool, &shared[0], &thin.lanes.?.crews[0], split, plane, made, residual, residual_made, x, &sums, rounds);
    try parts(io, &pool, &shared[0], &numerics[1].member.sparse_lu.lanes.?.crews[0], split, plane, residual, x, rounds);
}

// ---- private ----

fn trace(gpa: std.mem.Allocator, io: std.Io, pool: *exec.Pool, plan: *const Plan, numeric: anytype, split: anytype, plane: []f64, made: []const f64, residual: []f64, residual_made: []const f64, x: []f64, sums: *[2]f64, rounds: u32) !void {
    const kept = try gpa.alloc([2][6]f64, rounds);
    defer gpa.free(kept);
    const ends = try gpa.alloc([3]f64, rounds);
    defer gpa.free(ends);
    const scratch = try gpa.alloc(f64, x.len);
    defer gpa.free(scratch);
    const halves: Halves = .{ .from = made, .to = plane, .residual_from = residual_made, .residual = residual, .x = x, .sums = sums, .count = 2 };
    for (kept, ends) |*round, *end| {
        pool.run(2, &halves, Halves.write);
        const factoring: std.Io.Timestamp = .now(io, .awake);
        _ = numeric.factor(plan, plane[0..plan.slot_count], 1e-13, pool);
        const run = try gpa.create(Traced);
        defer gpa.destroy(run);
        run.* = .{ .io = io, .start = .now(io, .awake), .plan = plan, .numeric = numeric, .split = split, .residual = residual, .x = x };
        end[0] = micro(factoring.durationTo(run.start).nanoseconds, 1);
        numeric.crew.begin(pool, 2);
        pool.run(2, run, Traced.work);
        numeric.crew.end(&numeric.last);
        end[1] = micro(run.start.durationTo(.now(io, .awake)).nanoseconds, 1);
        split.leaveInPlace(plane, x, scratch, pool);
        end[2] = micro(run.start.durationTo(.now(io, .awake)).nanoseconds, 1);
        round.* = run.at;
        pool.run(2, &halves, Halves.read);
    }
    const one = try gpa.alloc(f64, rounds);
    defer gpa.free(one);
    for (0..2) |worker| {
        std.debug.print("  worker {d}: ", .{worker});
        for ([_][]const u8{ "begins", "forward", "up", "goes down", "backward", "written" }, 0..) |name, place| {
            for (one, kept) |*value, round| value.* = round[worker][place];
            std.debug.print("{s} {d:.1}, ", .{ name, median(one) });
        }
        std.debug.print("\n", .{});
    }
    for ([_][]const u8{ "  before it the factor", ", after it all are back", ", the held rows" }, 0..) |name, place| {
        for (one, ends) |*value, end| value.* = end[place];
        std.debug.print("{s} {d:.1}", .{ name, median(one) });
    }
    std.debug.print("\n", .{});
}

/// The least time of each set's passes on one thread, of what is left of the step
/// after them, and of a run of the pool that does nothing.
fn parts(io: std.Io, pool: *exec.Pool, plan: *const Plan, numeric: anytype, split: anytype, plane: []const f64, residual: []const f64, x: []f64, rounds: u32) !void {
    const marks = plan.shared.?.marks;
    for (0..marks.len - 1) |set| {
        var least: [3]i96 = @splat(1 << 60);
        for (0..rounds) |_| {
            var pass = numeric.gathered[0];
            const a: std.Io.Timestamp = .now(io, .awake);
            numeric.rows.eliminate(plan, marks[set..][0..2].*, plane, &pass, numeric.buffers.ptr);
            const b: std.Io.Timestamp = .now(io, .awake);
            numeric.rows.forward(plan, marks[set..][0..2].*, .{ .values = residual, .places = split.unknowns, .negated = true });
            const c: std.Io.Timestamp = .now(io, .awake);
            numeric.rows.backward(plan, marks[set..][0..2].*);
            const d: std.Io.Timestamp = .now(io, .awake);
            for (&least, [_]i96{ a.durationTo(b).nanoseconds, b.durationTo(c).nanoseconds, c.durationTo(d).nanoseconds }) |*kept, own| kept.* = @min(kept.*, own);
        }
        std.debug.print("  set {d}: factor {d:.1} us, forward {d:.1}, backward {d:.1}\n", .{ set, micro(least[0], 1), micro(least[1], 1), micro(least[2], 1) });
    }
    var least: i96 = 1 << 60;
    for (0..rounds) |_| {
        const a: std.Io.Timestamp = .now(io, .awake);
        split.leaveInPlace(plane, x, &.{}, pool);
        least = @min(least, a.durationTo(.now(io, .awake)).nanoseconds);
    }
    var nothing: u32 = 0;
    const start: std.Io.Timestamp = .now(io, .awake);
    for (0..100 * rounds) |_| pool.run(2, &nothing, struct {
        fn work(_: *u32, _: u32, _: u32) void {}
    }.work);
    std.debug.print("  the held rows {d:.1} us, an empty run of the pool {d:.2}\n", .{ micro(least, 1), micro(start.durationTo(.now(io, .awake)).nanoseconds, 100 * rounds) });
}

fn micro(nanoseconds: i96, rounds: u32) f64 {
    return @as(f64, @floatFromInt(nanoseconds)) / 1000 / @as(f64, @floatFromInt(rounds));
}

fn median(values: []f64) f64 {
    std.mem.sort(f64, values, {}, std.sort.asc(f64));
    return values[values.len / 2];
}
