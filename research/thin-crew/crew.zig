//! One factor and one Newton step on the thin factor of a case's own
//! matrix, by one worker and by more, in turn. A description
//! (`../vs-ngspice/driver.zig`) in; microseconds a round out.
//! The pattern is the case's, without the nodes its sources hold; the values
//! are made up, each row's diagonal the greatest, for a replay does the same
//! work whatever they are. Before every round the workers write the
//! matrix and the residual anew, each its share, as the assembly does, and after it
//! each reads its share of the step, as Newton's test does, so that a line lies on
//! the core that wrote it; neither is timed.
//!
//! Usage: `thin-crew <description> <workers>...`, on as many real cores as the most of them.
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

/// Blocks of rounds each way, in turn, and the rounds of one.
const block_count = 31;
const rounds = 200;

/// What a run of the pool is given.
const Sharing = struct {
    from: []const f64,
    to: []f64,
    residual_from: []const f64,
    residual: []f64,
    x: []const f64,
    sums: []f64,

    fn span(sharing: *const Sharing, length: usize, index: u32) [2]usize {
        return .{ length * index / sharing.sums.len, length * (index + 1) / sharing.sums.len };
    }

    fn write(sharing: *const Sharing, index: u32, _: u32) void {
        const a = sharing.span(sharing.to.len, index);
        @memcpy(sharing.to[a[0]..a[1]], sharing.from[a[0]..a[1]]);
        const b = sharing.span(sharing.residual.len, index);
        @memcpy(sharing.residual[b[0]..b[1]], sharing.residual_from[b[0]..b[1]]);
    }

    fn read(sharing: *const Sharing, index: u32, _: u32) void {
        const a = sharing.span(sharing.x.len, index);
        var sum: f64 = 0;
        for (sharing.x[a[0]..a[1]]) |value| sum += value;
        sharing.sums[index] = sum;
    }
};

/// One number of workers: its plan, its factor and what it took.
const Way = struct {
    workers: u32,
    plan: Plan,
    member: direct.Symbolic,
    numeric: direct.Numeric,
    factor: [block_count]f64 = undefined,
    step: [block_count]f64 = undefined,
    answer: u64 = 0,
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 3) return error.Usage;
    const text = try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30));
    var circuit = try description.build(arena, try description.parse(arena, text));
    const layout: assembly.Layout = try .init(arena, &circuit);
    var system = try technique.systemOf(arena, &circuit, layout, .{ .charges = true, .reduced = true, .laying = .grouped });
    const split = if (system.reduced) |*reduced| &reduced.split else return error.NothingHeld;
    const pattern = split.pattern;
    const n = pattern.unknownCount();
    const symbolic: sparse_lu.Symbolic = try .init(arena, pattern, .minimum_degree);
    const order: lanes.Order = try .init(arena, pattern);
    std.debug.print("{s}: {d} unknowns, {d} operations\n", .{ std.fs.path.stem(arguments[1]), n, order.operations });

    const ways = try arena.alloc(Way, arguments.len - 1);
    var most: u32 = 1;
    for (ways, 0..) |*way, index| {
        const workers = if (index == 0) 1 else try std.fmt.parseInt(u32, arguments[1 + index], 10);
        most = @max(most, workers);
        way.* = .{ .workers = workers, .plan = try .of(arena, &order, std.math.floorPowerOfTwo(u32, workers)), .member = undefined, .numeric = undefined };
        way.member = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic, .lanes = &way.plan } }, .split = split };
        way.numeric = try .init(gpa, way.member, 1);
    }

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

    var pool: exec.Pool = try .init(gpa, io, most);
    defer pool.deinit(gpa);
    const sums = try arena.alloc(f64, most);
    for (0..block_count) |block| for (ways) |*way| {
        var team = pool.first(way.workers);
        const sharing: Sharing = .{ .from = made, .to = plane, .residual_from = residual_made, .residual = residual, .x = x, .sums = sums[0..way.workers] };
        var spent: [2]i96 = .{ 0, 0 };
        for (0..rounds) |_| {
            team.run(way.workers, &sharing, Sharing.write);
            const start: std.Io.Timestamp = .now(io, .awake);
            _ = try direct.factor(way.member, &way.numeric, .{ .jacobian = plane, .jacobian_step = &.{} }, .{}, gpa, &team, .w4);
            const factored: std.Io.Timestamp = .now(io, .awake);
            try direct.step(way.member, &way.numeric, residual, x, gpa, &team, .w4);
            const stepped: std.Io.Timestamp = .now(io, .awake);
            team.run(way.workers, &sharing, Sharing.read);
            spent[0] += start.durationTo(factored).nanoseconds;
            spent[1] += factored.durationTo(stepped).nanoseconds;
        }
        way.factor[block] = micro(spent[0]);
        way.step[block] = micro(spent[1]);
        way.answer = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(x));
    };
    var alone: f64 = 0;
    for (ways, 0..) |*way, index| {
        const factor, const step = .{ median(&way.factor), median(&way.step) };
        if (index == 0) alone = factor + step;
        std.debug.print("  {d:>2} worker(s): factor {d:.1} us, step {d:.1}, both {d:.1}; one over it {d:.3}; the longest way {d}; {s}\n", .{ way.workers, factor, step, factor + step, alone / (factor + step), way.plan.counts.longest, if (way.answer == ways[0].answer) "same bits" else "BITS DIFFER" });
    }
    try held(io, split, plane, residual, x);
}

// ---- private ----

/// The held rows alone (docs/DECISIONS.md SO10), least of many: as the core sums them, and each product waiting for the one before, as it did.
fn held(io: std.Io, split: *const solver.linear.reduction.Reduction, plane: []const f64, residual: []const f64, x: []f64) !void {
    var least: [2]i96 = @splat(1 << 60);
    for (0..100 * rounds) |_| {
        const start: std.Io.Timestamp = .now(io, .awake);
        split.leaveStep(plane, residual, x);
        const lanes_done: std.Io.Timestamp = .now(io, .awake);
        for (split.sources, 0..) |source, k| {
            const from = split.row_starts[k];
            const to = split.row_starts[k + 1];
            var left = -residual[source.node];
            for (plane[from..to], split.row_columns[from - split.row_starts[0] ..][0 .. to - from]) |entry, column| left -= entry * x[column];
            std.mem.doNotOptimizeAway(left);
        }
        const chained: std.Io.Timestamp = .now(io, .awake);
        least[0] = @min(least[0], start.durationTo(lanes_done).nanoseconds);
        least[1] = @min(least[1], lanes_done.durationTo(chained).nanoseconds);
    }
    std.debug.print("  the held rows {d:.2} us, summed one after another {d:.2}\n", .{ micro(least[0] * rounds), micro(least[1] * rounds) });
}

fn micro(nanoseconds: i96) f64 {
    return @as(f64, @floatFromInt(nanoseconds)) / 1000 / rounds;
}

fn median(values: []f64) f64 {
    std.mem.sort(f64, values, {}, std.sort.asc(f64));
    return values[values.len / 2];
}
