//! Reads a graphics card's prices off the card that is there: whole transients of three chains, each at two lengths, in; what a
//! process, a run and a round cost on it (`forecast.Card`) out. The two lengths of a chain differ in rounds alone, so their
//! difference prices a round; the three chains differ in transistors and in what they have to solve. A second or two, once a machine.
//! Cites: `research/campaign/card/choice/KILL.md`; docs/DECISIONS.md CH1.
//!
//! Contents:
//! - `pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, machine: *const plan.machine.Machine) !?forecast.Card`: null where no card runs them.
//! - `pub fn solved(rows: [3]Row) [3]f64`, `pub const Row`: a price for nothing, a transistor and a solve, from three chains.

const std = @import("std");
const Allocator = std.mem.Allocator;
const bench_cards = @import("bench_cards");
const circuits = @import("circuits");
const device = @import("device");
const exec = @import("exec");
const forecast = @import("forecast");
const plan = @import("plan");
const run = @import("run");
const Circuit = @import("core").circuit.Circuit;

/// What one chain took, and what it has of that which is paid for.
pub const Row = struct { took: f64, transistors: f64, solves: f64 };

/// Drain and source areas: with them the bench's BSIM4 has the kernel that has an image.
const areas = [_]device.Parameter{ .{ .name = "ad", .value = 1e-13 }, .{ .name = "as", .value = 1e-13 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } };
/// Inverters and segments of wire between them: hardly anything, transistors, and wires. Longer wires take the host so long to invert that
/// its spread hides the rounds: 355 to 385 ms at 600 and 20, for 140 of rounds.
const chains = [3][2]u32{ .{ 60, 0 }, .{ 4000, 0 }, .{ 2000, 3 } };
/// The two ends of a chain's transients, in seconds.
const ends = [2]f64{ 0.5e-9, 8e-9 };
/// Timed runs of each, of which the quickest counts.
const repeats = 2;
/// The steps a card iterates together (`plan`'s own count for it).
const window = 12;

/// One transient in nanoseconds, its set-up as a preview takes it, and what of its circuit is priced: `bare` is a pass of its transistors on a thread of the host, `solve` its solve there.
const Taken = struct { seconds: f64, set_up: f64, rounds: u32, bare: f64, solve: f64, unknowns: f64 };

/// Measures the first card there is against `machine`, whose rows price a transistor. Errors: `run.run`'s, and the pool's.
pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, machine: *const plan.machine.Machine) !?forecast.Card {
    const kind = std.meta.stringToEnum(device.Kind, bench_cards.bsim4_nch.model) orelse return null;
    const opening: std.Io.Timestamp = .now(io, .awake);
    const backend: exec.Backend = for ([_]exec.Backend{ .cuda, .hip }) |each| {
        if (exec.capability(each).available()) break each;
    } else return null;
    const name = try exec.cardName(backend, arena) orelse return null;
    const opened = since(io, opening);
    var pool: exec.Pool = try .init(gpa, io, @min(4, exec.coresAllowed(io)));
    defer pool.deinit(gpa);
    var rounds: [3]Row = undefined;
    var starts: [3][2]f64 = undefined;
    for (chains, &rounds, &starts) |shape, *round, *start| {
        var circuit = try circuits.cmosChain(gpa, kind, .{ .stages = shape[0], .segments = shape[1], .pulse = true, .n = bench_cards.bsim4_nch.parameters ++ areas, .p = bench_cards.bsim4_pch.parameters ++ areas });
        defer circuit.deinit();
        const low = try circuits.cmosLow(gpa, .{ .stages = shape[0], .segments = shape[1], .pulse = true, .n = &.{}, .p = &.{} });
        defer gpa.free(low);
        var took: [2]Taken = undefined;
        for (ends, &took) |end, *one| one.* = try timed(gpa, io, &pool, &circuit, low, end, backend, machine) orelse return null;
        if (took[1].rounds <= took[0].rounds) return null;
        const count: f64 = @floatFromInt(took[1].rounds - took[0].rounds);
        const each = (took[1].seconds - took[0].seconds) / count;
        round.* = .{ .took = each, .transistors = took[0].bare * window, .solves = took[0].solve * window };
        start.* = .{ took[0].seconds - took[0].set_up - each * @as(f64, @floatFromInt(took[0].rounds)), took[0].unknowns };
    }
    const least, const evaluation, const solve = solved(rounds);
    const made = @max(0, (starts[2][0] - starts[0][0]) / (starts[2][1] - starts[0][1]));
    return .{ .name = name, .backend = backend, .start = opened, .run = @max(0, starts[0][0] - made * starts[0][1]), .made = made, .round_least = least, .solve = solve, .evaluation = evaluation };
}

/// The three prices under which each chain took what it took; none is below nothing. Asserts that the second and third are not in one
/// line with the first.
pub fn solved(rows: [3]Row) [3]f64 {
    const a, const b = .{ less(rows[1], rows[0]), less(rows[2], rows[0]) };
    const area = a.transistors * b.solves - a.solves * b.transistors;
    std.debug.assert(area != 0);
    const transistor = @max(0, (a.took * b.solves - a.solves * b.took) / area);
    const solve = @max(0, (a.transistors * b.took - a.took * b.transistors) / area);
    return .{ @max(0, rows[0].took - transistor * rows[0].transistors - solve * rows[0].solves), transistor, solve };
}

// ---- private ----

/// The quickest of the runs of `circuit` from `low` to `end` on `backend`; null where the card does not finish one.
fn timed(gpa: Allocator, io: std.Io, pool: *exec.Pool, circuit: *const Circuit, low: []const f64, end: f64, backend: exec.Backend, machine: *const plan.machine.Machine) !?Taken {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const session: run.Session = .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }},
        .parameters = .{ .tran = &.{.{ .end = end, .print_step = 10e-12, .start = .{ .initial = low } }} },
        .machine = machine,
        .overrides = .{ .evaluate = backend, .linear = .held_factor },
    };
    const planning: std.Io.Timestamp = .now(io, .awake);
    const planned = try run.preview(gpa, arena, io, session);
    const set_up = since(io, planning);
    if (planned.refusal != null) return null;
    const features = &planned.rows[0].features;
    var taken: Taken = .{ .seconds = std.math.inf(f64), .set_up = set_up, .rounds = 0, .bare = 1e3 * plan.cost.hostEvaluate(&machine.host, features, 1), .solve = forecast.Card.solveOf(features), .unknowns = @floatFromInt(features.unknowns) };
    // The first of a process loads what the driver keeps.
    for (0..repeats + 1) |repeat| {
        const started: std.Io.Timestamp = .now(io, .awake);
        const report = try run.run(gpa, arena, io, pool, null, session);
        if (report.statuses[0] != .complete) return null;
        if (repeat > 0) taken.seconds = @min(taken.seconds, since(io, started));
        taken.rounds = report.steps[0].rounds;
    }
    return taken;
}

fn since(io: std.Io, started: std.Io.Timestamp) f64 {
    return @floatFromInt(started.durationTo(.now(io, .awake)).nanoseconds);
}

fn less(a: Row, b: Row) Row {
    return .{ .took = a.took - b.took, .transistors = a.transistors - b.transistors, .solves = a.solves - b.solves };
}

// ---- tests ----

test solved {
    // Oracle: hand arithmetic. 100 for nothing, 2 a transistor, 3 a solve.
    const rows = [3]Row{ .{ .took = 100 + 2 * 10 + 3 * 30, .transistors = 10, .solves = 30 }, .{ .took = 100 + 2 * 1000 + 3 * 3000, .transistors = 1000, .solves = 3000 }, .{ .took = 100 + 2 * 100 + 3 * 5000, .transistors = 100, .solves = 5000 } };
    for (solved(rows), [3]f64{ 100, 2, 3 }) |got, want| try std.testing.expectApproxEqRel(want, got, 1e-12);
}
