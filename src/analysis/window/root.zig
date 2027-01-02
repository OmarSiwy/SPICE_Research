//! Many time steps at once: one transient in; its steps iterated together,
//! `lanes` consecutive ones at a time, each on a lane of its own owned by
//! one worker; the accepted points, in order, out. A round is one Newton
//! iteration of every step in the window. Each owner evaluates, assembles
//! and factors its lane alone; then one exact sweep walks the steps in time,
//! from owner to owner: a step solves its system with what the steps before
//! it changed, and hands its own change on. The first step of the window,
//! the front, so does the ordinary Newton iteration of a step solved alone,
//! and is accepted by ngspice's own test against the published step before
//! it; it then leaves, and a new step joins at the back.
//!
//! The grid ahead of the front is a guess: ngspice's rule run on the bounds
//! the present iterates give (`grid.zig`). When a step is accepted its bound
//! is exact, and a step after it that stands elsewhere is moved. No step is
//! ever kept because it passes its own test on a guessed grid.
//!
//! The sweep walks (it does not wait for the round): a lane starts its next
//! evaluation as soon as its own update is known. Lanes meet at flags alone
//! and read each other's planes only behind them, so every value is a
//! function of the round and the step: the bytes depend on `lanes`, never
//! on the workers. Within a round a worker does a phase for all its lanes, by
//! step, before the next phase, and every wait is for an earlier round,
//! phase or step: no cycle, so no deadlock, at any worker count.
//!
//! A circuit with a device whose evaluation depends on the state it
//! committed at earlier steps is refused (`Refusal.device_state`): such a
//! step cannot be evaluated before the one before it is accepted. Where no
//! evaluation depends on it, nothing commits.
//! Cites: round 5 `window` (REPORT.md sections 2 to 8, `win.cpp`); ngspice
//! `dctran.c`, `cktterr.c`, `niconv.c` through `integrate` and
//! `nonlinear.newton`; Saleh, White, Newton and
//! Sangiovanni-Vincentelli, MIT VLSI memo 88-481 (the time points factored
//! in parallel, the solves in series); docs/DECISIONS.md TW1 to TW10.
//!
//! Contents:
//! - `pub const lanes_max`: the widest window.
//! - `pub const Problem = struct`: the transient.
//! - `pub const Refusal = enum`: why a window did not run.
//! - `pub const Totals = struct`: what the time loop did.
//! - `pub const Outcome = union(enum)`: the one or the other.
//! - `pub var late_ready`: in a test build, the latest order of the lanes the waits allow.
//! - `pub var card_on_host`: in a test build, a card's rounds on the host.
//! - `pub var card_directions`: in a test build, the most directions of a card's solve.
//! - `pub const card`: a card's `kernels`, the transistors' (`images`), their `view`, the held `inverse`, `barOf`, a `Bar`: what keeps a circuit off a card, and `hasImage`: whether a card has a kernel.
//! - `pub fn run(comptime T: type, gpa: Allocator, context: anytype, problem: Problem, waveform: *registry.analysis.Waveform, last: []f64) Allocator.Error!Outcome`
//! - `pub fn leavesLine(circuit: *const core.circuit.Circuit) bool`
//!
//! `Window` is what the phases (`enter.zig`, `pass.zig` with `crossing.zig`,
//! `grade.zig`) share, with its `Technique`:
//! `turnOf` and `waited` reach another lane's turn, `wait` waits for the round.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const events = @import("events");
const exec = @import("exec");
const nonlinear = @import("nonlinear");
const device = @import("device");
const assembly = @import("assembly");
const registry = @import("registry");
const grid = @import("grid.zig");
const enter = @import("enter.zig");
const passing = @import("pass.zig");
const grading = @import("grade.zig");
const lane_file = @import("lane.zig");
const linear = @import("linear");
const integrate = @import("integrate");
const clock = integrate.clock;
const Turn = lane_file.Turn;
const Point = lane_file.Point;

/// The widest window: past it the far steps start from too long a guess
/// (round 5 `window`: evaluations double by 16 and quadruple by 32).
pub const lanes_max = 64;

/// In a test build, the latest order the waits allow: each lane readies a
/// round after the step before it is through all of it, where a window on
/// one worker readies every lane first. Between the two lie the orders
/// threads may run in, so a value one phase shows and a later one of the
/// round overwrites gives them different bytes. Needs a worker a lane.
pub var late_ready = false;

/// In a test build, a window on the host runs a card's rounds, its kernels thread by thread, and stops as a card may after so many.
pub var card_on_host: ?u32 = null;

/// In a test build, the most directions of a card's solve; null for the kernels' own.
pub var card_directions: ?u32 = null;

/// The transient a window solves.
pub const Problem = struct {
    lane: clock.Lane,
    /// The source held at `held_volts`, as its row; `maxInt` for none.
    held: u32,
    held_volts: f64,
    /// The start point, one value an unknown; the caller owns it for the run.
    start: []const f64,
    /// How far beside it the run begins (`assembly.loosen`).
    trace: f64 = assembly.loosen.trace,
    /// As `tran.Params.charged`.
    charged: bool = false,
    /// Levels whose crossing by a node is an event of the run (`integrate.watch`).
    crossings: []const integrate.watch.Crossing,
    /// Consecutive steps iterated together.
    lanes: u32,
    /// Which point of a converged step is published; over one lane only the
    /// updated one, on which the lanes behind already stand.
    published: integrate.published.Published,
};

/// Why a window did not run.
pub const Refusal = enum {
    /// A device's evaluation reads the state it committed at the step before.
    device_state,
    /// The card did not open, had no room (`Waveform.lacked`) or stopped.
    card,
};

/// What the time loop did.
pub const Totals = struct {
    /// Whether the run reached its end.
    done: bool,
    accepted: u32,
    rejected: u32,
    /// As in `registry.analysis.Steps`.
    unresolved: clock.Unresolved,
    /// Rounds: Newton iterations that had to follow one another.
    rounds: u32,
    /// Newton iterations over every lane: evaluations and factors.
    iterations: u32,
    /// Lanes whose time moved.
    moves: u32,
    /// Crossings settled.
    events: u32,
    /// The last unknown some lane's factor took under `pivtol`, by its number, or null.
    small_pivot: ?u32 = null,
    /// As in `registry.analysis.Steps`.
    forward: u32,
};

/// What became of a window: what it did, or why it did not run (nothing is
/// published then).
pub const Outcome = union(enum) { ran: Totals, refused: Refusal };

/// The window's side of a card (`run` with a `backend`).
pub const card = struct {
    pub const kernels = @import("card/kernels.zig");
    pub const images = @import("card/tables.zig").production_kernels;
    pub const inverse = @import("card/inverse.zig");
    pub const view = @import("card/view.zig");
    pub const barOf = loop.barOf;
    pub const hasImage = @import("card/tables.zig").hasImage;
    pub const Bar = @import("card/tables.zig").Bar;
    const loop = @import("card/loop.zig");
};

/// How far a stamp may move with the state a device committed before the
/// device counts as reading it: rounding, and amperes, siemens, coulombs or
/// farads far under any of the simulator's tolerances.
const state_reltol = 1e-9;
const state_floor = 1e-20;

/// How far past the sources' range a guess may start, as a share of it
/// (`win.cpp`: 0.1 V on supplies of 1.0 to 1.8 V).
const band_margin = 1.0 / 12.0;
/// The most a node without a limiter's hold moves in an iteration, as a share of the sources' range. By a card's rounds eight inverters of ASAP7 took 80 steps in 30 rounds at a half, 28 at the whole, 44 at three
/// tenths, and 155 steps with 28 rejected without; four transistors side by side 33, 45, 51 and 246.
const stride = 0.5;

/// The most rounds one transient may take before a bug is assumed.
const rounds_max = std.math.maxInt(u32) - 1;

/// Solves `problem` with `problem.lanes` steps iterated together, one
/// worker a lane while the pool has enough and several lanes a worker when
/// not. Appends each accepted point to `waveform` with `gpa`, which must be
/// safe to call from the pool's workers, and writes the last accepted
/// values into `last`. A run whose step falls under ngspice's shortest ends
/// there, `done` false. Every byte of the result depends on the circuit,
/// the problem and `lanes` alone. Allocates its lanes once and frees them
/// before it returns; a waveform's growth and a fresh pivoted factor are
/// the only allocations inside the loop. With `context.backend` a card the
/// rounds are its (`card/loop.zig`), and the steps the same. Errors: `OutOfMemory`.
/// Asserts ngspice's grid or ours and between 1 and `lanes_max` lanes.
pub fn run(comptime T: type, gpa: Allocator, context: anytype, problem: Problem, waveform: *registry.analysis.Waveform, last: []f64) Allocator.Error!Outcome {
    const n: usize = context.system.unknown_count;
    assert(problem.lanes >= 1);
    assert(problem.lanes <= lanes_max);
    assert(problem.lanes == 1 or problem.published == .updated);
    assert(problem.lane.kind != .fixed);
    assert(problem.start.len == n);
    assert(last.len == n);
    const site = context.site;
    const making = probe.begin(site.io, site.ledger);
    const edges: events.breakpoints.Run = .{ .end = problem.lane.end, .merge = problem.lane.grid.merge, .held = problem.held, .corner = problem.lane.corner };
    var starts: [2]u32 = undefined;
    const breakpoints = try events.breakpoints.gather(gpa, context.circuit, &.{edges}, &starts);
    defer gpa.free(breakpoints);
    var solo: exec.Pool = exec.Pool.init(gpa, site.io, 1) catch return error.OutOfMemory;
    defer solo.deinit(gpa);
    var window: Window(T) = undefined;
    try window.init(gpa, context.pool, .{
        .circuit = context.circuit,
        .layout = context.layout,
        .system = context.system,
        .linear = context.linear,
        .accuracy = context.accuracy,
        .pool = &solo,
        .width = context.width,
        .site = site,
        .held = problem.held,
        .held_volts = problem.held_volts,
    }, .{ .lane = problem.lane, .breakpoints = breakpoints[0..starts[1]] }, if (context.backend == .cpu and card_on_host == null) problem.lanes else 1, &problem, waveform);
    defer window.deinit();
    probe.end(making, site.io, site.ledger, site.worker, site.query, .schedule, problem.lanes);

    if (!try window.start(&problem)) return .{ .refused = .device_state };
    const begun = window.origin_point.x[0..n];
    _ = try waveform.append(gpa, 0, window.lanes[0].dx[0..n], 0, 1);
    switch (context.backend) {
        .cpu => if (builtin.is_test and card_on_host != null) return onCard(.cpu, &window, context.pool, problem.lanes, context.worth, begun, last) else context.pool.run(window.owners, &window, Window(T).own),
        inline else => |backend| return onCard(backend, &window, context.pool, problem.lanes, context.worth, begun, last),
    }
    if (window.out_of_memory.load(.acquire)) return error.OutOfMemory;
    @memcpy(last, window.last.updated[0..n]);
    return .{ .ran = window.totals() };
}

/// Whether a first iterate on `circuit` may leave the line through the last two points. Not with a device that stores charge and has no limiter to hold Newton
/// near a guess: on a parabola BSIM-CMG lost it in 4 steps of 88 where the line lost none, and in 9 of 100 for 4. A formula has no limiter either and may: by
/// measurement, for a comparator of formulas is short of its period on the line and right on the other (DECISIONS SC28).
pub fn leavesLine(circuit: *const core.circuit.Circuit) bool {
    return for (circuit.batches) |batch| {
        const model = device.layoutOf(device.kindOf(batch));
        if (batch.plane == .iteration and batch.instance_count > 0 and !model.limits and model.q_stamp_count > 0) break false;
    } else true;
}

// ---- private ----

/// The rounds of `window`, started, on a card; no point if it stopped.
fn onCard(comptime backend: exec.Backend, window: anytype, team: *exec.Pool, lanes: u32, worth: ?exec.Worth, start: []const f64, last: []f64) Outcome {
    // The charges of a card's start are those its kernels find there, and nothing takes such a junction's away again.
    const totals = (if (window.uncharged) error.Inseparable else card.loop.run(backend, window, team, lanes, worth, start, last)) catch |fault| {
        window.waveform.lacked.fault = fault;
        window.waveform.clear();
        return .{ .refused = .card };
    };
    const end = totals.end;
    return .{ .ran = .{ .done = end.status == .done, .accepted = end.accepted, .rejected = end.rejected, .unresolved = end.unresolved, .rounds = totals.rounds, .iterations = totals.iterations, .moves = totals.moves, .events = end.events, .forward = window.forward[0] } };
}

/// What every lane runs on: the transient's own context, but for a pool of
/// one worker, since a lane is one worker's.
fn Context(comptime T: type) type {
    return struct {
        circuit: *const core.circuit.Circuit,
        layout: assembly.Layout,
        system: *const T.System,
        linear: linear.Symbolic,
        accuracy: core.Accuracy,
        pool: *exec.Pool,
        width: exec.Width,
        /// Its worker is each owner's own.
        site: assembly.Site,
        held: u32,
        held_volts: f64,
    };
}

/// The range of every source's value, ground and the held source's
/// included, with a margin on both sides; everything when no source has
/// a voltage to go by.
fn bandOf(sources: *const core.circuit.VoltageSources, held_volts: f64) [2]f64 {
    var least = @min(0, held_volts);
    var greatest = @max(0, held_volts);
    for (sources.shapes, sources.parameter_starts) |shape, first| {
        const reached = core.circuit.waveform.span(shape, sources.parameters[first..]);
        least = @min(least, reached[0]);
        greatest = @max(greatest, reached[1]);
    }
    const margin = band_margin * (greatest - least);
    if (!(margin > 0)) return .{ -std.math.inf(f64), std.math.inf(f64) };
    return .{ least - margin, greatest + margin };
}

/// The most a node moves in one iteration, on the host and on a card: `stride` of the range of the sources in `band` where a device of `circuit` has no
/// limiter of its own, for nothing holds Newton near a guess then; else no bound.
fn strideOf(circuit: *const core.circuit.Circuit, band: [2]f64) f64 {
    return for (circuit.batches) |batch| {
        if (batch.plane == .iteration and batch.instance_count > 0 and !device.layoutOf(device.kindOf(batch)).limits) break stride * (band[1] - band[0]);
    } else std.math.inf(f64);
}

/// One window on technique `T`, as its owners share it.
fn Window(comptime T: type) type {
    return struct {
        gpa: Allocator,
        context: Context(T),
        /// Whether an owner may poll while it waits for another.
        awake: bool,
        track: grid.Track,
        published: integrate.published.Published,
        waveform: *registry.analysis.Waveform,
        lanes: []Lane,
        /// Workers that own lanes: lane `l` is owner `l % owners`'s.
        owners: u32,
        /// The start point and, as round 0, the turn that published it.
        origin: Turn,
        origin_point: Point,
        /// Each unknown's `vntol` or `abstol`.
        floors: []f64,
        /// Whether the caller gave the start, the device that stands too far forward there (`Steps.forward`), and whether it begins without the charge of its current.
        given: bool,
        forward: [1]u32,
        uncharged: bool,
        /// A step's residual, then the scratch its balance works in; empty where no step is asked for it.
        room: []f64,
        /// The volts a guess is held to (`enter.zig`).
        band: [2]f64,
        /// The most a node moves in one iteration (`strideOf`).
        stride: f64,
        /// The devices' charges, one list for every lane.
        charges: assembly.StepCharges,
        /// The watched crossings, and each one's side at the last published point.
        watch: integrate.watch.Watch,
        /// Raised to a round when its last lane is graded: nothing older is read again.
        finished: exec.Flag,
        /// The last published point, then where the run ended, each written
        /// by the lane at the front of the sweep.
        last: *const Point,
        end: clock.State,
        rounds: u32,
        out_of_memory: std.atomic.Value(bool),

        /// The technique, for the phases.
        pub const Technique = T;
        const Self = @This();
        const Lane = lane_file.Lane(T);

        /// Allocates the lanes, each by its owner. Errors: `OutOfMemory`,
        /// with nothing left allocated.
        fn init(window: *Self, gpa: Allocator, team: *exec.Pool, context: Context(T), track: grid.Track, lane_count: u32, problem: *const Problem, waveform: *registry.analysis.Waveform) Allocator.Error!void {
            const n: usize = context.system.unknown_count;
            window.* = undefined;
            window.gpa = gpa;
            window.context = context;
            window.awake = team.awake();
            window.track = track;
            window.published = problem.published;
            window.waveform = waveform;
            window.owners = @min(lane_count, team.workerCount());
            window.finished = .{};
            window.rounds = 0;
            window.out_of_memory = .init(false);
            window.charges = try .init(gpa, context.circuit, context.layout, 1);
            errdefer window.charges.deinit(gpa);
            window.watch = try .init(gpa, (&problem.crossings)[0..1]);
            errdefer window.watch.deinit(gpa);
            window.floors = try gpa.alloc(f64, n);
            errdefer gpa.free(window.floors);
            for (window.floors, context.system.voltage) |*floor, is_voltage| floor.* = if (is_voltage) context.accuracy.vntol else context.accuracy.abstol;
            window.given = problem.lane.given;
            window.room = try gpa.alloc(f64, if (problem.lane.given or !context.circuit.isLinear()) n + nonlinear.balance.roomOf(context) else 0);
            errdefer gpa.free(window.room);
            window.band = bandOf(&context.circuit.voltage_sources, problem.held_volts);
            window.stride = strideOf(context.circuit, window.band);
            window.lanes = try gpa.alloc(Lane, lane_count);
            errdefer gpa.free(window.lanes);
            const made = try gpa.alloc(bool, lane_count);
            defer gpa.free(made);
            const Making = struct { window: *Self, made: []bool };
            const making: Making = .{ .window = window, .made = made };
            team.run(window.owners, &making, struct {
                fn own(shared: *const Making, owner: u32, worker: u32) void {
                    const of = shared.window;
                    var on = of.context;
                    on.site.worker = worker;
                    var index = owner;
                    while (index < of.lanes.len) : (index += of.owners) {
                        of.lanes[index].init(of.gpa, on, .{ .device_charges = of.charges.history.len, .lanes = @intCast(of.lanes.len), .watches = of.watch.sides.len > 0 }) catch {
                            shared.made[index] = false;
                            continue;
                        };
                        shared.made[index] = true;
                    }
                }
            }.own);
            if (std.mem.findScalar(bool, made, false) == null) return;
            for (window.lanes, made) |*lane, whole| if (whole) lane.deinit(gpa);
            return error.OutOfMemory;
        }

        fn deinit(window: *Self) void {
            const gpa = window.gpa;
            for (window.lanes) |*lane| lane.deinit(gpa);
            gpa.free(window.lanes);
            gpa.free(window.room);
            gpa.free(window.floors);
            window.watch.deinit(gpa);
            window.charges.deinit(gpa);
            window.* = undefined;
        }

        /// Evaluates the start point on lane 0, a trace beside the caller's, publishes it as step 0 and
        /// gives every lane its first step. Leaves the start itself in that lane's `dx`. False when a device reads its
        /// committed state back.
        fn start(window: *Self, problem: *const Problem) Allocator.Error!bool {
            const context = window.context;
            const n: usize = context.system.unknown_count;
            const lane = &window.lanes[0];
            const point = lane.kept[lane.kept.len - 1];
            // A start given by its nodes does not say where a transistor's own are: the devices at zero volts do.
            @memset(lane.dx, 0);
            const given = problem.lane.given and assembly.seed_inner.ask(context.circuit, context.layout, &lane.stage, lane.dx, context.pool, context.width, context.site);
            @memcpy(lane.dx[0..n], problem.start);
            assembly.seed_inner.seed(context.circuit, context.layout, &lane.stage, lane.dx, given, &.{});
            try assembly.loosen.loosen(window.gpa, context.circuit, context.layout, &lane.stage, lane.dx, &.{problem.trace}, point.x, context.pool, context.width, context.site);
            assembly.seedLimits(context.circuit, context.layout, &lane.stage, point.x, context.pool);
            if (try window.readsState(lane, point.x)) return false;
            assembly.startCharges(context.circuit, context.layout, &lane.stage, &.{problem.charged}, &window.forward, context.pool, context.width);
            window.uncharged = problem.charged and window.forward[0] != std.math.maxInt(u32);
            T.charges(context.system, &lane.stage, &lane.planes, point.x[0..n], point.charge, context.pool, context.width);
            @memcpy(point.carried, point.charge);
            window.charges.start(context.circuit, &lane.stage, point.x, context.pool, context.width);
            @memcpy(point.device_charge, window.charges.past.at[1]);
            _ = window.watch.settle(0, point.x[0..n], 0, window.track.lane.grid.step_max);
            @memcpy(point.updated, point.x);
            window.origin_point = point.*;

            const state: clock.State = .init(window.track.lane, window.track.breakpoints[0]);
            const known: lane_file.Known = .{ .ended = false, .settled = &window.origin_point, .last_promoted = std.math.inf(f64) };
            window.origin = .{
                .round = 0,
                .step = 0,
                .live = true,
                .front = true,
                .attempt = state,
                .weights = undefined,
                .point = &window.origin_point,
                .known = known,
                .successor = state,
                .past = @splat(&window.origin_point),
                .first = 0,
                .published = true,
                .rejected = false,
                .over = false,
                .heard = known,
                .after = state,
                .near = true,
                .lost = false,
                .move = .keep,
                .changed = false,
                .next = state,
                .next_weights = undefined,
                .onward = state,
            };
            window.last = &window.origin_point;
            window.end = state;
            for (window.lanes, 0..) |*each, index| each.step = if (index == 0) window.lanes.len else index;
            return true;
        }

        /// Whether some device's evaluation depends on what it committed at
        /// an earlier step. A digital primitive's does by its definition. A
        /// production model is asked: its state is walked through four
        /// points that swing every node both ways, and where levels are watched, on which
        /// a switch turns, through four more on the other side of 0 V, all of them twice as far as the highest level; after each its
        /// evaluation at the start point `x` must be the one from its start
        /// state, but for rounding. BSIM4 passes: its path charges, `held +
        /// c (v - v_held)`, come to `c v` from any accepted point. Leaves
        /// `lane`'s stage evaluated at `x` with its start state, from
        /// which every lane then evaluates every step.
        fn readsState(window: *Self, lane: *Lane, x: []const f64) Allocator.Error!bool {
            const context = window.context;
            const stage = &lane.stage;
            for (context.circuit.batches) |batch| {
                const kind = device.kindOf(batch);
                if (device.handWrittenOf(kind) != null and device.layoutOf(kind).state_count > 0) return true;
            }
            assembly.linearize(.iteration, context.circuit, context.layout, stage, x, context.pool, context.width, context.site);
            if (context.layout.state_count == 0) return false;
            var scratch: std.heap.ArenaAllocator = .init(window.gpa);
            defer scratch.deinit();
            const from_start = try scratch.allocator().dupe(f64, stage.cells);
            const start_state = try scratch.allocator().dupe(f64, stage.state.committed);
            const swung = try scratch.allocator().alloc(f64, x.len);
            var high: f64 = 0;
            for (x) |value| high = @max(high, @abs(value));
            if (high == 0) high = 1;
            const levels = window.watch.lists[0];
            for (levels) |level| high = @max(high, 2 * (@abs(level.threshold) + level.band));
            var reads = false;
            for (0..if (levels.len > 0) 8 else 4) |walk| {
                if (walk == 4) high = -high;
                for (swung, 0..) |*value, unknown| value.* = high * @as(f64, @floatFromInt((unknown >> @intCast(walk / 2 % 2)) + walk & 1));
                swung[swung.len - 1] = 0;
                assembly.acceptStep(context.circuit, context.layout, stage, swung, &.{true}, context.pool, context.width, context.site);
                assembly.seedLimits(context.circuit, context.layout, stage, x, context.pool);
                assembly.linearize(.iteration, context.circuit, context.layout, stage, x, context.pool, context.width, context.site);
                for (from_start, stage.cells) |want, got| {
                    const tolerance = state_reltol * @max(@abs(want), @abs(got)) + state_floor;
                    reads = reads or @abs(got - want) > tolerance;
                }
            }
            @memcpy(stage.state.committed, start_state);
            @memcpy(stage.state.pending, start_state);
            assembly.linearize(.iteration, context.circuit, context.layout, stage, x, context.pool, context.width, context.site);
            return reads;
        }

        /// The life of owner `owner`: its lanes round after round, a phase
        /// at a time, until the run ends.
        fn own(window: *Self, owner: u32, worker: u32) void {
            var context = window.context;
            context.site.worker = worker;
            var held: [lanes_max]*Lane = undefined;
            var count: usize = 0;
            var index = owner;
            while (index < window.lanes.len) : (index += window.owners) {
                held[count] = &window.lanes[index];
                count += 1;
            }
            const mine = held[0..count];
            byStep(mine);
            for (mine) |lane| enter.ready(window, context, lane, 0);
            var round: u32 = 1;
            while (!mine[0].turnAt(round).heard.ended) : (round += 1) {
                assert(round < rounds_max);
                for (mine) |lane| {
                    if (lane.turnAt(round).live) lane.evaluate(window.gpa, context, &window.charges, lane.turnAt(round)) catch window.out_of_memory.store(true, .release);
                }
                for (mine) |lane| passing.pass(window, context, lane, round);
                for (mine) |lane| grading.grade(window, context, lane, round);
                byStep(mine);
                for (mine) |lane| {
                    if (builtin.is_test and late_ready) window.waitForStepBefore(lane, round);
                    enter.ready(window, context, lane, round);
                }
            }
            if (std.debug.runtime_safety) for (mine) |lane| assert(lane.turnAt(round).heard.ended);
        }

        /// Returns once the step before the one `lane` takes up next has gone
        /// through the whole round after `round` (`late_ready`); at once at
        /// the front and past the end, where no step goes before.
        fn waitForStepBefore(window: *Self, lane: *Lane, round: u32) void {
            const io = window.context.site.io;
            const before = window.laneOf(lane.step - 1);
            before.swept.wait(io, window.awake, round);
            const turn = before.turnAt(round);
            // Published in this round, or in one before and its lane now behind.
            const published = turn.step >= lane.step or (turn.step == lane.step - 1 and turn.published);
            if (turn.heard.ended or published) return;
            // A lane that took up a step past the end leaves the run without grading it.
            before.ready.wait(io, window.awake, round + 1);
            if (!before.turnAt(round + 1).known.ended) before.graded.wait(io, window.awake, round + 1);
        }

        /// The turn of step `step` in round `round`, which its lane must have reached.
        pub fn turnOf(window: *Self, step: u64, round: u32) *Turn {
            if (round == 0) {
                assert(step == 0);
                return &window.origin;
            }
            const turn = window.laneOf(step).turnAt(round);
            assert(turn.round == round);
            assert(turn.step == step);
            return turn;
        }

        fn laneOf(window: *Self, step: u64) *Lane {
            return &window.lanes[@intCast(step % window.lanes.len)];
        }

        /// The turn of step `step` in round `round` once `flag` of its lane stands there.
        fn awaitTurn(window: *Self, comptime flag: enum { ready, swept, graded }, step: u64, round: u32) *Turn {
            if (round > 0) @field(window.laneOf(step), @tagName(flag)).wait(window.context.site.io, window.awake, round);
            return window.turnOf(step, round);
        }

        /// What the lanes did together.
        fn totals(window: *const Self) Totals {
            var sum: Totals = .{ .done = window.end.status == .done, .accepted = window.end.accepted, .rejected = window.end.rejected, .unresolved = window.end.unresolved, .rounds = window.rounds, .iterations = 0, .moves = 0, .events = window.end.events, .forward = window.forward[0] };
            for (window.lanes) |lane| {
                sum.iterations += lane.evaluations;
                sum.moves += lane.moves;
                sum.small_pivot = lane.numeric.smallPivot(window.context.linear, 0) orelse sum.small_pivot;
            }
            return sum;
        }

        /// `flag.wait`, its time charged to `launch_sync`.
        pub fn wait(window: *Self, context: Context(T), flag: *exec.Flag, round: u32) void {
            const site = context.site;
            const waiting = probe.begin(site.io, site.ledger);
            flag.wait(site.io, window.awake, round);
            probe.end(waiting, site.io, site.ledger, site.worker, site.query, .launch_sync, 1);
        }

        /// `awaitTurn`, its time charged to `launch_sync`.
        pub fn waited(window: *Self, context: Context(T), comptime flag: anytype, step: u64, round: u32) *Turn {
            const site = context.site;
            const waiting = probe.begin(site.io, site.ledger);
            const turn = window.awaitTurn(flag, step, round);
            probe.end(waiting, site.io, site.ledger, site.worker, site.query, .launch_sync, 1);
            return turn;
        }

        /// Sorts an owner's lanes by the step they hold.
        fn byStep(lanes: []*Lane) void {
            std.mem.sort(*Lane, lanes, {}, struct {
                fn earlier(_: void, a: *Lane, b: *Lane) bool {
                    return a.step < b.step;
                }
            }.earlier);
        }
    };
}

// ---- tests ----

test {
    _ = grid;
    _ = @import("sweep.zig");
    _ = lane_file;
    _ = @import("aligned.zig");
}
