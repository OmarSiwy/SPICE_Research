//! The card path of a window, whole: a circuit description in; the steps and
//! points of the loop (`loop.zig`) on a card or on the host, held against the
//! core's own window of the same width, and its time, out. The operating
//! point is the session's; the system is built here as a session builds it.
//!
//! Usage: `card-window <description> on=<cuda|hip|cpu> lanes=<n> workers=<n> runs=<n> [check=1] [kernels=1] [ahead=<0|1>] [pieces=<n>]`;
//! `check=1` runs the CPU's window too and says how far apart they are;
//! `kernels=1` waits for every launch alone and gives the time by kernel;
//! `ahead=1` and `pieces=` are `loop.zig`'s `Asked`, for a card that has not been tuned for.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const solver = @import("solver");
const assembly = @import("assembly");
const techniques = @import("techniques");
const events = @import("events");
const run = @import("run");
const bottleneck = @import("bottleneck");
const description = @import("description");
const loops = @import("loop.zig");
const inverses = @import("inverse.zig");
const held = solver.linear.held;
const sparse_lu = solver.linear.sparse_lu;
const technique = techniques.Module(.charge_flux_mna);
const integrate = solver.integrate;

/// The weight the session's own trial cuts the structure at (`run/admission.zig`).
const trial_weight = 2e12;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 6) return error.Usage;
    const backend = std.meta.stringToEnum(exec.Backend, arguments[2]["on=".len..]) orelse return error.Usage;
    const lanes = try std.fmt.parseInt(u32, arguments[3]["lanes=".len..], 10);
    const workers = try std.fmt.parseInt(u32, arguments[4]["workers=".len..], 10);
    const runs = try std.fmt.parseInt(u32, arguments[5]["runs=".len..], 10);
    var checks = false;
    var by_kernel = false;
    var ahead = false;
    var pieces: u32 = 64;
    for (arguments[6..]) |argument| {
        if (std.mem.eql(u8, argument, "check=1")) checks = true else if (std.mem.eql(u8, argument, "kernels=1")) by_kernel = true else if (std.mem.startsWith(u8, argument, "ahead=")) ahead = argument["ahead=".len] == '1' else if (std.mem.startsWith(u8, argument, "pieces=")) {
            pieces = try std.fmt.parseInt(u32, argument["pieces=".len..], 10);
        } else return error.Usage;
    }

    const parsed = try description.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30)));
    if (parsed.analysis != .tran) return error.NotATransient;
    var circuit = try description.build(gpa, parsed);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, io, workers);
    defer pool.deinit(gpa);
    const session = try description.sessionOf(arena, &circuit, parsed, &bottleneck.machine);
    const columns = @as(usize, circuit.unknown_count) + 1;

    var first: []const f64 = &.{};
    for (0..runs) |turn| {
        var results: std.heap.ArenaAllocator = .init(gpa);
        defer results.deinit();
        var ledger: probe.Ledger = try .init(gpa, workers, 2);
        defer ledger.deinit(gpa);
        const started = inverses.now(io);
        var asked = session;
        asked.queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }};
        const point: []const f64 = switch (session.parameters.tran[0].start) {
            .initial => |given| given[0 .. columns - 1],
            .operating_point => solved: {
                const report = try run.run(gpa, results.allocator(), io, &pool, &ledger, asked);
                if (report.statuses[0] != .complete) return error.NoOperatingPoint;
                break :solved report.results[0].data;
            },
        };
        const standing = inverses.now(io);
        const start = try results.allocator().alloc(f64, columns);
        @memcpy(start[0 .. columns - 1], point[point.len - (columns - 1) ..]);
        start[columns - 1] = 0;
        const Points = std.ArrayList(f64);
        var points: Points = .empty;
        defer points.deinit(gpa);
        const totals = try transient(backend, gpa, io, &pool, &circuit, session.parameters.tran[0], start, lanes, .{ .by_kernel = by_kernel, .ahead = ahead, .pieces = pieces }, &points) orelse return error.NotForACard;
        const ended = inverses.now(io);
        std.debug.print("{t} lanes {d}: {d} steps, {d} rejected, {d} rounds, {d} applications (and {d}), {d} evaluations, {d} inverses, {d} given up, done {}; ms: op {d:.1}, transient {d:.1} (system {d:.1}, loop {d:.1}: tables {d:.1}, inverses {d:.1}, waits {d:.1})\n", .{
            backend,                              lanes,             totals.accepted,      totals.rejected,        totals.rounds,       totals.applications, totals.unread, totals.iterations, totals.inverses, totals.given_up, totals.done, ms(standing - started), ms(ended - standing),
            ms(ended - standing - totals.all_ns), ms(totals.all_ns), ms(totals.tables_ns), ms(totals.inverses_ns), ms(totals.waits_ns),
        });
        if (by_kernel) for (loops.names, totals.kernels_ns, totals.launches) |name, ns, launches| {
            if (launches > 0) std.debug.print("{s:>24} {d:>7} launches {d:>9.1} ms {d:>8.1} us each\n", .{ name, launches, ms(ns), ms(ns) * 1e3 / @as(f64, @floatFromInt(launches)) });
        };
        if (turn == 0) {
            first = try arena.dupe(f64, points.items);
            std.debug.print("hash of the points: {x}\n", .{std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(first))});
        } else std.debug.print("bytes of the first run: {}\n", .{std.mem.eql(u8, std.mem.sliceAsBytes(first), std.mem.sliceAsBytes(points.items))});
    }
    if (!checks) return;

    var results: std.heap.ArenaAllocator = .init(gpa);
    defer results.deinit();
    var ledger: probe.Ledger = try .init(gpa, workers, 2);
    defer ledger.deinit(gpa);
    var asked = session;
    asked.overrides.window = lanes;
    asked.overrides.bypass = .none;
    const report = try run.run(gpa, results.allocator(), io, &pool, &ledger, asked);
    if (report.statuses[0] != .complete) return error.RunFailed;
    const want = report.results[0].data;
    const steps = report.steps[0];
    std.debug.print("the CPU's window: {d} steps, {d} rejected, {d} rounds, {d} evaluations\n", .{ steps.accepted, steps.rejected, steps.rounds, steps.iterations });
    const common = @min(want.len, first.len) / columns;
    var late: f64 = 0;
    var apart: f64 = 0;
    var where: [2]usize = .{ 0, 0 };
    var current: f64 = 0;
    for (0..common) |k| {
        const ours = first[k * columns ..][0..columns];
        const theirs = want[k * columns ..][0..columns];
        late = @max(late, @abs(ours[0] - theirs[0]));
        for (ours[1..], theirs[1..], 0..) |a, b, unknown| {
            if (unknown >= circuit.nodeCount()) {
                current = @max(current, @abs(a - b));
            } else if (!(@abs(a - b) <= apart)) {
                apart = @abs(a - b);
                where = .{ k, unknown };
            }
        }
    }
    if (want.len != first.len) for (0..common) |k| {
        if (@abs(first[k * columns] - want[k * columns]) <= 1e-9 * want[k * columns]) continue;
        std.debug.print("apart from point {d} on:", .{k});
        for (k -| 3..@min(common, k + 3)) |at| {
            var most: f64 = 0;
            for (first[at * columns + 1 ..][0..circuit.nodeCount()], want[at * columns + 1 ..][0..circuit.nodeCount()]) |x, y| most = @max(most, @abs(x - y));
            std.debug.print(" ({e:.9} for {e:.9}, {e:.1} V)", .{ first[at * columns], want[at * columns], most });
        }
        std.debug.print("\n", .{});
        break;
    };
    std.debug.print("{s}: {d} points for {d}; farthest {e:.2} V (point {d}, {s}), {e:.2} A, {e:.2} s\n", .{ if (want.len == first.len) "every step" else "DIFFERENT STEPS", first.len / columns, want.len / columns, apart, where[0], parsed.names[where[1]], current, late });
}

// ---- private ----

fn ms(nanoseconds: u64) f64 {
    return @as(f64, @floatFromInt(nanoseconds)) / 1e6;
}

/// One transient by the loop, with the system it needs, as a session makes it.
fn transient(backend: exec.Backend, gpa: Allocator, io: std.Io, pool: *exec.Pool, circuit: *const core.circuit.Circuit, row: anytype, start: []const f64, lanes: u32, how: struct { by_kernel: bool, ahead: bool, pieces: u32 }, out: *std.ArrayList(f64)) !?loops.Totals {
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), 1);
    defer ledger.deinit(gpa);
    const site: assembly.Site = .{ .io = io, .ledger = &ledger, .worker = 0, .query = .from(0) };
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, circuit, layout);
    defer system.deinit();
    if (!try technique.reduce(&system, gpa, circuit)) return null;
    const split = &system.reduced.?.split;
    var sparse: sparse_lu.Symbolic = try .init(gpa, split.pattern, .minimum_degree);
    defer sparse.deinit(gpa);
    var structure = (try held.Structure.init(gpa, split.pattern, sparse.column_of_step)) orelse return null;
    defer structure.deinit();
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var planes: technique.Planes = try .init(gpa, &system, 1);
    defer planes.deinit(gpa);
    assembly.seedLimits(circuit, layout, &stage, start, pool);
    assembly.linearize(.step_size, circuit, layout, &stage, start, pool, .w1, site);
    technique.stampLinear(&system, circuit, stage, &planes, circuit.voltage_sources.volts, pool, .w1, site);
    assembly.linearize(.iteration, circuit, layout, &stage, start, pool, .w1, site);
    const linearised: technique.Linearised = .{ .circuit = circuit, .layout = layout, .system = &system, .stage = &stage, .planes = &planes };
    const passive = linearised.passive();
    const plane = try gpa.alloc(f64, structure.slot_count);
    defer gpa.free(plane);
    try passive.fill(passive.context, gpa, pool, 0, trial_weight, plane);
    _ = try held.fit(gpa, split.pattern, &structure, plane) orelse return null;

    const grid: integrate.policy.Grid = .of(integrate.policy.stepMax(row.step_max, row.print_step, row.end));
    const lane: integrate.clock.Lane = .{ .end = row.end, .print_step = row.print_step, .grid = grid, .kind = .ngspice, .method = .trapezoid };
    var starts: [2]u32 = undefined;
    const breakpoints = try events.breakpoints.gather(gpa, circuit, &.{.{ .end = row.end, .merge = grid.merge, .held = std.math.maxInt(u32) }}, &starts);
    defer gpa.free(breakpoints);
    const asked: loops.Asked = .{
        .tables = .{ .circuit = circuit, .split = split, .structure = &structure, .accuracy = .{}, .lanes = lanes, .pool = pool },
        .passive = passive,
        .symbolic = .{ .structure = &structure, .exact = .{ .symbolic = &sparse }, .options = .{ .cut = loops.cut } },
        .start = start[0..circuit.unknown_count],
        .track = .{ .lane = lane, .breakpoints = breakpoints },
        .by_kernel = how.by_kernel,
        .ahead = how.ahead,
        .pieces = how.pieces,
    };
    return switch (backend) {
        inline else => |on| loops.Loop(on).run(gpa, io, pool, asked, out),
    };
}
