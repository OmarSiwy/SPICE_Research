//! One lane of a window: the planes one time step is solved in, and what
//! the lanes tell each other about it. A lane belongs to one worker for the
//! whole analysis, which allocates and first touches everything here: the
//! device stage, the matrix and its factor, the Newton step, and the
//! points. A point is one step at one iterate, with what the steps after it
//! read of it; a turn is one round of a lane, the record the sweep passes
//! on. Others read a lane's points and turns while it is already rounds
//! ahead, so it keeps a ring of them and a published point as long as the
//! steps after it need one. Everything lies on whole cache lines.
//!
//! Committed device state stays at the model's start values: a window
//! refuses a circuit whose devices depend on theirs (`root.zig`), so nothing
//! commits. The reference of a transistor's linear model, when the core
//! keeps one (replay, plan item 1C), belongs beside `stage`: one a
//! transistor and lane, copied from the lane of the step before as `enter`
//! seeds the limits from it.
//! Cites: round 5 `window`, section 8 (W one-lane planes, contiguous and owned).
//!
//! Contents:
//! - `pub const rounds_kept`: rounds a lane's points and turns stay readable.
//! - `pub const past_points`: the published points a step reads.
//! - `pub const Point = struct`: one step at one iterate.
//! - `pub const Known = struct`: what a lane has heard of the published steps.
//! - `pub const Turn = struct`: one round of a lane.
//!     - `pub fn onPast(turn: *const Turn) [3][]const f64`
//! - `pub const Sizes = struct`: what a lane is sized by beside the circuit.
//! - `pub const Move = enum(u8)`: where a lane's next iterate comes from.
//! - `pub fn Lane(comptime T: type) type`
//!     - `pub fn init(lane: *Self, gpa: Allocator, context: anytype, sizes: Sizes) Allocator.Error!void`
//!     - `pub fn deinit(lane: *Self, gpa: Allocator) void`
//!     - `pub fn turnAt(lane: *Self, round: u32) *Turn`
//!     - `pub fn keep(lane: *Self, round: u32) void`
//!     - `pub fn sourcesAt(lane: *Self, context: anytype, at: f64) void`
//!     - `pub fn assemble(lane: *Self, context: anytype, charges: *const assembly.StepCharges, turn: *const Turn) void`
//!     - `pub fn evaluate(lane: *Self, gpa: Allocator, context: anytype, charges: *const assembly.StepCharges, turn: *const Turn) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const assembly = @import("assembly");
const linear = @import("linear");
const clock = @import("integrate").clock;
const waveform = core.circuit.waveform;
const LineAligned = @import("aligned.zig").LineAligned;

/// Rounds a lane's points and turns stay readable after it wrote them: a
/// lane may be two rounds ahead of the last one still sweeping, so two
/// sweeps are under way at once and no lane waits for the whole window.
pub const rounds_kept = 3;

/// The published points a step reads: ngspice's truncation test goes three back.
pub const past_points = 3;

/// One step at one iterate: what its lane evaluated and the sweep made of
/// it. Rows are the circuit's unknowns; `x` and `updated` end with ground's
/// zero; the device charges are `assembly.StepCharges`'s.
pub const Point = struct {
    /// Where the step ends, once published.
    time: f64,
    /// The iterate evaluated; never written again, since lanes behind start from it.
    x: []f64,
    /// The iterate after the sweep's Newton update; of a published step,
    /// its published values.
    updated: []f64,
    /// The rows' charges at `x`; the published ones are `carried`.
    charge: []f64,
    /// What the next steps take for this one's charges and their rate:
    /// those of a published step, else after its update.
    carried: []f64,
    rate: []f64,
    /// The devices' own charges at `x`; once published, those of the
    /// published values and their rates.
    device_charge: []f64,
    device_rate: []f64,
    /// The unknowns' rates, once published, in a window that
    /// watches a crossing; empty in any other.
    slope: []f64,
};

/// What a lane is sized by beside the circuit: the devices' charges
/// (`assembly.StepCharges`), the lanes of its window, and whether it
/// watches a crossing.
pub const Sizes = struct { device_charges: usize, lanes: u32, watches: bool };

/// Where a lane's next iterate comes from.
pub const Move = enum(u8) {
    /// Its own Newton update.
    keep,
    /// Its time moved: the window's own trajectory there.
    follow,
    /// A new step, or one taken again: the line through the two before it.
    enter,
    /// No step: the one before it ends the run.
    idle,
};

/// What a lane has heard of the published steps.
pub const Known = struct {
    /// Whether the run ended at the lane's step or before it.
    ended: bool,
    /// The last published point, and the order-2 bound of its step.
    settled: *const Point,
    last_promoted: f64,
};

/// One round of a lane, written by its owner in three phases, each read by
/// the others once its flag stands at the round. A lane does not wait for
/// the ones behind it before it goes on to its next phase, so no phase may
/// write what an earlier one of the round has shown: what changes in a
/// round is held twice (`known` and `heard`, `successor` and `onward`,
/// a point's `x` and `updated`).
pub const Turn = struct {
    round: u32,
    /// The step the lane holds, counted from the start point, step 0.
    step: u64,

    // Ready: the step, its grid and the iterate to evaluate.
    /// Whether the step lies in the run.
    live: bool,
    /// Whether every step before it is published.
    front: bool,
    attempt: clock.State,
    weights: clock.StepWeights,
    point: *Point,
    known: Known,
    /// The state the step after this one starts from, as far as known.
    successor: clock.State,
    /// The points before it, newest first: at the front from the start of
    /// the round, elsewhere once swept.
    past: [past_points]*const Point,

    // Swept: the Newton update handed on, or the step published.
    /// The step at the front of the round.
    first: u64,
    /// Whether the step was accepted, or taken again, by ngspice's test.
    published: bool,
    rejected: bool,
    /// Whether it starts over, from the published points and at its own length: it began on guesses, and did not converge at the front, or leapt there (TW15).
    over: bool,
    heard: Known,
    /// Where an accepted or rejected attempt leaves the clock.
    after: clock.State,
    /// Whether the lane stands where its bounds mean something, and
    /// whether its update was no number.
    near: bool,
    lost: bool,

    // Graded: the grid of the next round.
    move: Move,
    /// Whether the lane or one before it moved.
    changed: bool,
    next: clock.State,
    next_weights: clock.StepWeights,
    /// `successor`, for the next round.
    onward: clock.State,

    /// The weights the step puts on its past, as the companion reads them
    /// (`integrate.companion.history`): one column of one lane each.
    pub fn onPast(turn: *const Turn) [3][]const f64 {
        const weights = &turn.weights;
        return .{ (&weights.previous)[0..1], (&weights.before)[0..1], (&weights.slope)[0..1] };
    }
};

/// One lane on technique `T`.
pub fn Lane(comptime T: type) type {
    return struct {
        /// Raised to a round when the lane's part of its phase is done.
        ready: exec.Flag,
        swept: exec.Flag,
        graded: exec.Flag,

        /// What the other lanes read of this one, on lines of its own.
        turns: [rounds_kept]Turn align(exec.line_pair),
        arena: std.heap.ArenaAllocator align(exec.line_pair),
        /// Where the arena gets its nodes: each starts on a cache line, as the
        /// blocks in it do, so that the padding between them, and with it how
        /// many nodes a lane takes, does not follow the address.
        nodes: LineAligned,
        /// The step the lane holds.
        step: u64,
        /// Evaluations of the step since it entered, and rounds it led.
        iterates: u32,
        led: u32,
        /// The point of each round, and the published ones still read, oldest at `kept_next`.
        points: [rounds_kept]*Point,
        kept: []*Point,
        kept_next: u32,

        stage: assembly.Stage,
        planes: T.Planes,
        numeric: linear.Numeric,
        /// The offset with every source at zero.
        base: []f64,
        volts: []f64,
        /// `G_step + w C_step`, and the weight `w` it was stamped at.
        jacobian_step: []f64,
        stamped: f64,
        /// The right-hand side, then the Newton step, with ground's zero.
        dx: []f64,
        /// The unknowns at a crossing inside the step, in a window that watches one.
        at: []f64,
        /// What the past gives of the rows' rates, and of the devices'.
        history: []f64,
        device_history: []f64,
        /// `C dx`.
        moved: []f64,
        /// Whether a device was limited, or the factor singular, at the last evaluation.
        limited: [1]bool,
        singular: bool,

        /// What the lane did, summed over lanes at the end.
        evaluations: u32,
        moves: u32,

        const Self = @This();

        /// Allocates one lane of a window on the calling
        /// thread, which first touches it, and stamps its step-size planes
        /// at zero (`evaluate`, `stamp_linear`). `context` is the window's.
        /// Caller owns the lane and frees it with `deinit`; it must not
        /// move while the window runs. Errors: `OutOfMemory`, with nothing
        /// left allocated.
        pub fn init(lane: *Self, gpa: Allocator, context: anytype, sizes: Sizes) Allocator.Error!void {
            const n: usize = context.system.unknown_count;
            const held = rounds_kept + @divCeil(past_points, sizes.lanes);
            assert(sizes.lanes >= 1);
            lane.* = undefined;
            lane.ready = .{};
            lane.swept = .{};
            lane.graded = .{};
            lane.nodes = .{ .child = gpa };
            lane.arena = .init(lane.nodes.allocator());
            errdefer lane.arena.deinit();
            const lined: LineAligned = .{ .child = lane.arena.allocator() };
            const memory = lined.allocator();
            lane.numeric = try .init(gpa, context.linear, 1);
            errdefer lane.numeric.deinit(gpa);
            lane.stage = try .init(memory, context.circuit, context.layout, 1, .none);
            lane.stage.leaveRest(context.circuit, context.layout);
            lane.planes = try .init(memory, context.system, 1);
            lane.volts = try memory.alloc(f64, context.circuit.voltage_sources.volts.len);
            lane.jacobian_step = try memory.alloc(f64, context.system.conductance.pattern.slotCount());
            inline for (.{ "base", "history", "moved" }) |field| @field(lane, field) = try memory.alloc(f64, n);
            lane.dx = try memory.alloc(f64, n + 1);
            lane.dx[n] = 0;
            lane.at = try memory.alloc(f64, if (sizes.watches) n + 1 else 0);
            @memset(lane.at, 0);
            lane.device_history = try memory.alloc(f64, sizes.device_charges);
            const points = try memory.alloc(Point, held);
            for (points) |*point| {
                point.time = 0;
                inline for (.{ "x", "updated" }) |field| @field(point, field) = try memory.alloc(f64, n + 1);
                inline for (.{ "charge", "carried", "rate" }) |field| @field(point, field) = try memory.alloc(f64, n);
                inline for (.{ "device_charge", "device_rate" }) |field| @field(point, field) = try memory.alloc(f64, sizes.device_charges);
                point.slope = try memory.alloc(f64, if (sizes.watches) n else 0);
                inline for (.{ "x", "updated", "charge", "carried", "rate", "device_charge", "device_rate", "slope" }) |field| @memset(@field(point, field), 0);
            }
            for (&lane.points, points[0..rounds_kept]) |*into, *point| into.* = point;
            lane.kept = try memory.alloc(*Point, held - rounds_kept);
            for (lane.kept, points[rounds_kept..]) |*into, *point| into.* = point;
            lane.kept_next = 0;
            lane.stamped = std.math.nan(f64);
            lane.limited = .{false};
            lane.singular = false;
            lane.evaluations = 0;
            lane.moves = 0;
            lane.iterates = 0;
            lane.led = 0;

            const zeros = points[0].x;
            @memset(lane.volts, 0);
            assembly.linearize(.step_size, context.circuit, context.layout, &lane.stage, zeros, context.pool, context.width, context.site);
            T.stampLinear(context.system, context.circuit, lane.stage, &lane.planes, lane.volts, context.pool, context.width, context.site);
            @memcpy(lane.base, lane.planes.offset);
        }

        /// Frees the lane.
        pub fn deinit(lane: *Self, gpa: Allocator) void {
            lane.numeric.deinit(gpa);
            lane.arena.deinit();
            lane.* = undefined;
        }

        /// The lane's record of round `round`, one of the last `rounds_kept`.
        pub fn turnAt(lane: *Self, round: u32) *Turn {
            return &lane.turns[round % rounds_kept];
        }

        /// Keeps the point of round `round`, just published, for the steps
        /// after it, and gives the round the oldest kept one's planes: they
        /// are written again `rounds_kept` rounds on, when no lane reads them.
        pub fn keep(lane: *Self, round: u32) void {
            std.mem.swap(*Point, &lane.points[round % rounds_kept], &lane.kept[lane.kept_next]);
            lane.kept_next = @intCast((lane.kept_next + 1) % lane.kept.len);
        }

        /// The sources' values at `at`, the held one at its own.
        pub fn sourcesAt(lane: *Self, context: anytype, at: f64) void {
            const sources = context.circuit.voltage_sources;
            waveform.valuesAt(sources.shapes, sources.parameter_starts, sources.parameters, &.{at}, &.{context.held}, &.{context.held_volts}, lane.volts);
        }

        /// The parallel part of a round: `assemble` and the lane's factor. A
        /// singular one is flagged. Errors: `OutOfMemory`, after which the
        /// lane has no factor.
        pub fn evaluate(lane: *Self, gpa: Allocator, context: anytype, charges: *const assembly.StepCharges, turn: *const Turn) Allocator.Error!void {
            lane.assemble(context, charges, turn);
            const site = context.site;
            const factored = probe.begin(site.io, site.ledger);
            lane.singular = true;
            const linearised: T.Linearised = .{ .circuit = context.circuit, .layout = context.layout, .system = context.system, .stage = &lane.stage, .planes = &lane.planes };
            const pairs = try linear.factor(context.linear, &lane.numeric, .{ .jacobian = lane.planes.jacobian, .jacobian_step = lane.jacobian_step, .weights = &.{turn.weights.current}, .iterate = turn.point.x[0..context.system.unknown_count], .passive = linearised.passive() }, context.accuracy, gpa, context.pool, context.width);
            lane.singular = lane.numeric.singular()[0];
            probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
            lane.iterates += 1;
            lane.evaluations += 1;
        }

        /// The devices at the turn's iterate, the parts of its Newton system
        /// that no other step enters, and its charges.
        pub fn assemble(lane: *Self, context: anytype, charges: *const assembly.StepCharges, turn: *const Turn) void {
            const site = context.site;
            const n: usize = context.system.unknown_count;
            const point = turn.point;
            const weight = [1]f64{turn.weights.current};
            assert(turn.live);
            assert(turn.attempt.step > 0);

            const stamping = probe.begin(site.io, site.ledger);
            var items: u64 = lane.volts.len;
            if (lane.stamped != weight[0]) {
                T.stampCompanion(context.system, &lane.planes, &weight, lane.jacobian_step, context.pool, context.width);
                lane.stamped = weight[0];
                items += lane.jacobian_step.len;
            }
            T.stampSources(context.system, &lane.planes, lane.base, lane.volts);
            probe.end(stamping, site.io, site.ledger, site.worker, site.query, .stamp_linear, items);

            assembly.linearize(.iteration, context.circuit, context.layout, &lane.stage, point.x, context.pool, context.width, site);
            // The steps after a guess read its charges: at its iterate, not where a limited device was evaluated.
            if (!turn.front) assembly.carryCharges(context.circuit, context.layout, &lane.stage, .all, &lane.limited) else assembly.carryCharges(context.circuit, context.layout, &lane.stage, .stored, &.{turn.attempt.step <= turn.attempt.unsolved});
            T.assembleAhead(context.system, &lane.stage, &lane.planes, point.x[0..n], &weight, lane.jacobian_step, context.pool, context.width, site);

            const charged = probe.begin(site.io, site.ledger);
            T.capacitance(context.system, &lane.stage, &lane.planes, context.pool, context.width);
            T.charges(context.system, &lane.stage, &lane.planes, point.x[0..n], point.charge, context.pool, context.width);
            charges.read(context.circuit, &lane.stage, point.x, point.device_charge, context.pool, context.width);
            assembly.limitedLanes(context.circuit, context.layout, &lane.stage, &lane.limited);
            probe.end(charged, site.io, site.ledger, site.worker, site.query, .assemble, lane.planes.capacitance.len + n);
        }
    };
}
