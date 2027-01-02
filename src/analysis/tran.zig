//! The transient: a circuit, one parameter row per lane and the accuracy
//! options in; per lane the waveform of every unknown from t = 0 to its
//! end, the step counts and the final point out, written into the
//! session's rows. Each lane starts at the operating point its `depends`
//! names (solved first, with the continuation ladder) or at given initial
//! values, and steps on its own grid: a lane batch steps with per-lane
//! time, step, order, convergence and rejection, so a lane's bytes equal
//! its run alone. Integration is in charge form (`f(x) + dq(x)/dt = 0`,
//! never `C dv/dt` with a frozen `C`), by the trapezoid or Gear-2 with
//! backward Euler at order 1, on ngspice's grid (`integrate.policy`)
//! or on fixed steps; source edges are landed by clipping.
//! A watched crossing is located on each accepted step's
//! dense output and settled by decision 6.12 after one device evaluation
//! there; there is no joint solve for the crossing time. A step's
//! spine, each stage one region: the attempt, its weights and its first
//! iterate (ngspice's MODEINITPRED extrapolation of the last two points,
//! limited against the last) (`step_control`); the companion's step-size
//! plane when a lane's weight changed, and the sources at the attempt's
//! end (`stamp_linear`); the attempt's history (`assemble`); Newton
//! (`evaluate`, `assemble`,
//! `factor`, `solve`, `converge`); the new point's charges and its
//! truncation bound (`step_control`); crossings located (`events`, in a
//! batch that watches any) and checked (`evaluate`, `assemble`); each
//! lane's verdict (`step_control`); the accepted lanes' past moved and the
//! rejected lanes' iterate restored
//! (`commit_snapshot`); and the accepted points recorded (`output`). The
//! symbolic factor is the topology's, replayed every iteration of every step.
//! Cites: circuit-sim-by-hand `analyses/03-transient.md` (R1, R2, R4; the
//! integrators); ngspice `dctran.c` through the `spice-engine` skill, step
//! 4; build brief 4.5 (the analysis contract), 4.7 and 4.11;
//! docs/ARCHITECTURE.md section 6.2; docs/DECISIONS.md T1 to T16.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const family`, `pub const reduces`
//! - `pub const iterations_estimate`: the planner's guess of a row's Newton iterations.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Start = union(enum)`: where a lane starts.
//! - `pub const Published = enum(u8)`: the point of a converged step a row publishes.
//! - `pub const Crossing = struct`: a level a node's crossing of is an event.
//! - `pub const Params = struct`: one transient.
//!     - `pub fn corner(params: Params) f64`
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn Context(comptime T: type) type`: what one lane batch runs on.
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const probe = @import("probe");
const exec = @import("exec");
const matrix = @import("matrix");
const direct = @import("linear");
const nonlinear = @import("nonlinear");
const assembly = @import("assembly");
const technique = @import("technique");
const registry = @import("registry");
const laneIndex = core.lanes.laneIndex;
const integrate = @import("integrate");
const clock = integrate.clock;
const Past = integrate.past.Past;
const events = @import("events");
const windowed = @import("window");
const Circuit = core.circuit.Circuit;
const waveform = core.circuit.waveform;

/// The name a user asks for.
pub const name = "tran";

/// R1 (the f/q split, for charge conservation), R2 (both Jacobians) and R4
/// (index at most one and a consistent start), as A03's requirement box states them.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one });

/// The lane family the planner prices a batch of transients as.
pub const family = .transient;

/// Every matrix it factors goes through `linear.direct`, so a session of
/// such analyses is solved without the nodes that ideal sources fix.
pub const reduces = true;

/// Newton iterations the planner may expect of one row: 100 steps of 3,
/// the planner's own worked example (`plan.Features`). An estimate, never a limit.
pub const iterations_estimate = 300;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// Where a lane starts at t = 0.
pub const Start = union(enum) {
    /// At the operating point of this row of the session's `op` table,
    /// solved first; it must be the circuit with the same source override.
    operating_point: u32,
    /// At these unknowns, one per unknown of the circuit, at rest: ngspice's
    /// `uic` with every unknown given. A transistor whose inner nodes are all given as zero
    /// has them where they rest with its terminals as given, where the run solves for them inside it. The caller owns them for the run.
    initial: []const f64,
};

/// Which point of a converged step is published (`integrate.published`).
pub const Published = integrate.published.Published;

/// A level whose crossing by a node's voltage is an event (`integrate.watch`).
pub const Crossing = integrate.watch.Crossing;

/// One transient.
pub const Params = struct {
    /// The end of the run, in seconds.
    end: f64,
    /// ngspice's print step `tstep`: it sizes the first step and, by
    /// default, the longest; the step of a fixed grid.
    print_step: f64,
    /// The longest step; 0 takes ngspice's `min(print_step, end / 50)`.
    step_max: f64 = 0,
    start: Start = .{ .operating_point = 0 },
    /// Whether some of `start`'s volts are what capacitors alone were given, by an `ic` of their own (DECISIONS NL32): a junction beside them was given none.
    charged: bool = false,
    /// How far beside its start the run begins, so that it leaves a point that does not hold (`assembly.loosen`); 0 for a caller who has pushed the circuit.
    trace: f64 = assembly.loosen.trace,
    grid: clock.Grid = .ngspice,
    /// The point of each converged step the row publishes; null leaves it
    /// to the run: `.updated` in a window of steps, else ngspice's,
    /// `.linearised` (`integrate.published`). With `grid = .ngspice`,
    /// `.linearised` is ngspice mode (DECISIONS SC7); a deck on our grid asks for `.updated` (SC28).
    published: ?Published = null,
    /// The method: `.trapezoid` (ngspice's default) or `.gear2`, each
    /// opening at backward Euler; `.backward_euler` throughout is ngspice's `maxord=1`.
    method: integrate.coefficients.Method = .trapezoid,
    /// ngspice's `xmu`, 0 to 0.5: under 0.5 the trapezoid's ringing from step to step dies out (`integrate.coefficients.undamped`).
    damping: f64 = integrate.coefficients.undamped,
    /// The source whose value this lane holds constant at `volts`, or `none`.
    source: SourceId = .none,
    volts: f64 = 0,
    /// The crossings this lane watches; the caller owns them for the run.
    crossings: []const Crossing = &.{},
    /// The unknowns the row publishes, in this order; empty for every one,
    /// which a row that another analysis reads must have. Of a large circuit
    /// the points of all of them are most of what a run holds. The caller owns them for the run.
    kept: []const core.UnknownId = &.{},
    /// The time from which on the caller reads the points: of a run with more of them than memory should hold those before it may be missing.
    from: f64 = 0,

    /// The breakpoint ngspice's grid and ours have where no source has one: the first
    /// print step of a run from given values (`dctran.c`, `uic`), "to reduce
    /// ringing of current in devices"; infinity for none (DECISIONS SC14).
    pub fn corner(params: Params) f64 {
        return if (params.start == .initial and params.grid != .fixed) params.print_step else std.math.inf(f64);
    }
};

/// The most attempts one lane batch may take before a bug is assumed.
const attempts_max = 1 << 32;

/// A transient from an operating point needs that point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return switch (params.start) {
        .operating_point => |row| .{ .analyses = .{ "op", "", "", "" }, .params = .{ row, 0, 0, 0 }, .count = 1 },
        .initial => .{},
    };
}

/// The waveform of one row: the time and every unknown, or those the row
/// keeps, under their own names. Copies `points` into `arena`.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    assert(names.len == circuit.unknown_count + 1);
    const every = params.kept.len == 0;
    const varnames = try arena.alloc([]const u8, if (every) names.len else params.kept.len + 1);
    for (varnames, 0..) |*column, at| column.* = names[if (every or at == 0) at else 1 + params.kept[at - 1].index()];
    assert(points.len % varnames.len == 0);
    return .{ .plotname = "Transient Analysis", .varnames = varnames, .is_complex = false, .npoints = points.len / varnames.len, .data = try arena.dupe(f64, points) };
}

/// What one lane batch runs on, as an operating point's, and the plan's integrator.
pub fn Context(comptime T: type) type {
    return struct {
        circuit: *const Circuit,
        layout: assembly.Layout,
        system: *const T.System,
        linear: direct.Symbolic,
        accuracy: core.Accuracy,
        pool: *exec.Pool,
        width: exec.Width,
        site: assembly.Site,
        /// Whether the Newton iterations replay linear models on a budget (`ce-budget`).
        bypass: assembly.Bypass = .none,
        /// Consecutive steps iterated together (`window`), each on a worker of its own; 1 solves one at a time.
        window: u32 = 1,
        /// Where such a window's rounds run: what a card is asked for runs there or not at all.
        backend: exec.Backend = .cpu,
        /// Where it leaves such a card; null for one that was asked for by name.
        worth: ?exec.Worth = null,
    };
}

/// Runs one lane batch of transients on `technique`: lane `l` is session
/// row `lanes.rows[l]` at its row of `table`. Writes into that row of
/// `outcome` the lane's waveform (each accepted point's time and
/// unknowns), its last point, whether it reached its end, its Newton
/// iterations (saturated) and its step counts. A lane whose start did not
/// converge is cancelled by the scheduler before this runs. Allocates its
/// working planes from `gpa` and frees them before it returns. Errors:
/// `OutOfMemory`. Asserts that `outcome` holds waveforms and step counts.
pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    assert(outcome.waveforms.len == outcome.converged.len and outcome.steps.len == outcome.converged.len);
    for (lanes.rows, 0..) |row, lane| outcome.waveforms[row.index()].kept, outcome.waveforms[row.index()].from = .{ table[lanes.parameterRow(lane)].kept, table[lanes.parameterRow(lane)].from };
    try once(technique, gpa, context, lanes, table, outcome, false);
    if (context.circuit.isLinear()) return; // has no trace (`loosen`)
    // What the trace moved may bring a node that only resistors tie to it where a formula has no value, and no step leads on from there: a run that ends
    // before anything has left its start begins once more at that start itself. And one from given volts a last time, those nodes that nobody gave any, which
    // stand at 0 V, where a round puts them that finds every device at zero volts: 4 kV from the node beside it a formula that saturates sends Newton to and fro
    // for ever (DECISIONS T30).
    for (lanes.rows, 0..) |*row, lane| for ([_]bool{ false, true }) |placed| {
        const index, const id, const n: usize = .{ lanes.parameterRow(lane), row.index(), context.system.unknown_count };
        if (outcome.converged[id] or (if (placed) table[index].start != .initial or context.backend != .cpu else table[index].trace == 0) or outcome.waveforms[id].points.items.len == 0 or outcome.waveforms[id].lacks != .nothing) continue;
        for (outcome.values[id * n ..][0..context.circuit.nodeCount()], startOf(n, lanes, lane, table[index], outcome)[0..context.circuit.nodeCount()]) |ended, began| {
            if (!(@abs(ended - began) <= context.accuracy.vntol)) break;
        } else {
            const again = try gpa.dupe(Params, table);
            defer gpa.free(again);
            again[index].trace = 0;
            outcome.waveforms[id].clear();
            const alone: registry.analysis.Lanes = .{ .rows = row[0..1], .queries = lanes.queries, .prerequisite_starts = lanes.prerequisite_starts, .prerequisites = lanes.prerequisites };
            try once(technique, gpa, context, alone, again, outcome, placed);
        }
    };
}

// ---- private ----

/// `run`, each row from where its `trace` lets it begin; one row alone with the nodes at 0 V `placed`.
fn once(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome, placed: bool) Allocator.Error!void {
    const site, const count, const n: usize = .{ context.site, lanes.count(), context.system.unknown_count };
    if (!placed and (try runWindow(T, gpa, context, lanes, table, outcome) or context.backend != .cpu)) return;

    const gathered = probe.begin(site.io, site.ledger);
    var batch: Batch(T) = try .init(gpa, context, lanes, table, placed);
    defer batch.deinit(gpa);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    try batch.start(context, lanes, table, outcome);
    try batch.lines.start(batch.arena.allocator(), batch.x, batch.given);
    try batch.record(gpa, lanes, outcome, &.{}, site);
    // Every attempt moves a lane forward or shrinks its step; ngspice's
    // floor ends a lane after a bounded number of shrinks, so the bound is
    // the steps of the finest grid allowed plus the rejections on it.
    var attempts: u64 = 0;
    while (batch.clock.running()) : (attempts += 1) {
        assert(attempts < attempts_max);
        try batch.attempt(gpa, context);
        try batch.record(gpa, lanes, outcome, batch.results, site);
    }

    const published = probe.begin(site.io, site.ledger);
    for (lanes.rows, 0..) |row, lane| {
        for (outcome.values[row.index() * n ..][0..n], 0..) |*value, unknown| value.* = batch.x[laneIndex(unknown, lane, count)];
        outcome.converged[row.index()] = batch.clock.column(.status)[lane] == .done;
        outcome.tellSolves(row, batch.iterations[lane], batch.numeric.totals(), batch.numeric.smallPivot(context.linear, lane));
        outcome.steps[row.index()] = .{
            .accepted = batch.clock.column(.accepted)[lane],
            .rejected = batch.clock.column(.rejected)[lane],
            .unresolved = batch.clock.column(.unresolved)[lane],
            .restless = if (batch.clock.column(.status)[lane] == .failed) batch.watch.restless(lane) else null,
            .moved = if (batch.clock.column(.status)[lane] == .failed) batch.unknowns.mover(context.circuit, lane) else null,
            .stopped = if (batch.clock.column(.status)[lane] == .failed) assembly.stopped(context.circuit, context.layout, &batch.stage, lane) else std.math.maxInt(u32),
            .forward = batch.forward[lane],
            .iterations = batch.iterations[lane],
            .rounds = batch.iterations[lane],
            .factors = if (context.circuit.isLinear()) batch.cache.refreshes[lane] else batch.iterations[lane],
            .restamps = batch.cache.restamps[lane],
            .evaluations = assembly.evaluations(context.circuit, batch.stage.kept, lane, batch.iterations[lane]),
            .events = batch.clock.column(.events)[lane],
        };
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, count) * n * @sizeOf(f64));
}

/// Runs a batch of one transient with `context.window` steps iterated
/// together, if it is over one or a card's, and says whether it did: a window takes ngspice's grid or ours and no
/// device that depends on its own committed state, and leaves everything
/// else to the loop, having written nothing. Writes what
/// `run` writes. Errors: `OutOfMemory`.
fn runWindow(comptime T: type, gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!bool {
    const row = table[lanes.parameterRow(0)];
    if ((context.window == 1 and context.backend == .cpu) or lanes.count() != 1 or context.bypass != .none or row.grid == .fixed or context.system.delays.len > 0 or context.layout.clocks.len > 0) return false;
    const id = lanes.rows[0].index();
    const ran = try windowed.run(T, gpa, context, .{
        .lane = laneOf(row, context.circuit),
        .held = heldRow(row),
        .held_volts = row.volts,
        .start = startOf(context.system.unknown_count, lanes, 0, row, outcome),
        .charged = row.charged,
        .trace = row.trace,
        .crossings = row.crossings,
        .lanes = context.window,
        .published = .updated,
    }, &outcome.waveforms[id], outcome.values[id * context.system.unknown_count ..][0..context.system.unknown_count]);
    // What a card did not run is refused by the spine, not run here.
    const totals = if (ran == .ran) ran.ran else return ran.refused == .card;
    outcome.converged[id] = totals.done;
    outcome.tellSolves(lanes.rows[0], totals.iterations, .{}, totals.small_pivot);
    outcome.steps[id] = .{ .accepted = totals.accepted, .rejected = totals.rejected, .unresolved = totals.unresolved, .iterations = totals.iterations, .rounds = totals.rounds, .moves = totals.moves, .events = totals.events, .forward = totals.forward, .factors = totals.iterations, .evaluations = assembly.evaluations(context.circuit, null, 0, totals.iterations) };
    return true;
}

/// What the clock is asked for by `row` on `circuit`.
fn laneOf(row: Params, circuit: *const Circuit) clock.Lane {
    return .{ .end = row.end, .print_step = row.print_step, .grid = .of(assembly.longestStep(circuit, row)[0]), .kind = row.grid, .method = row.method, .damping = row.damping, .given = row.start == .initial, .corner = row.corner(), .bends = windowed.leavesLine(circuit) };
}

/// The source row `row` holds constant, `maxInt` for none.
fn heldRow(row: Params) u32 {
    return if (row.source == .none) std.math.maxInt(u32) else row.source.index();
}

/// Lane `lane`'s `n` start values: its operating point's row, or its own.
fn startOf(n: usize, lanes: registry.analysis.Lanes, lane: usize, row: Params, outcome: registry.analysis.Outcome) []const f64 {
    return if (row.start == .initial) row.start.initial[0..n] else outcome.values[lanes.prerequisite(lane, 0).index() * n ..][0..n];
}

/// The working planes of one lane batch on technique `T`.
fn Batch(comptime T: type) type {
    return struct {
        /// What every plane of the batch but its factors lives in.
        arena: std.heap.ArenaAllocator,
        lane_count: u32,
        /// The iterate: one entry per unknown, then ground, kept at zero.
        x: []f64,
        /// The dense output at each lane's `theta`, with ground: where a
        /// crossing is checked.
        interpolated: []f64,
        /// `-r`, then the Newton step once solved; then `C x~'` of a check. Ground's zeros lie behind it.
        dx: []f64,
        /// The offset with every source at zero (`T.stampSources`).
        base: []f64,
        /// The attempt's history of the charges' and the unknowns' rates.
        history: [2][]f64,
        /// The dense output's slope at each lane's `theta`, and the residual there.
        slope: []f64,
        defects: [2][]f64,
        /// Every source's value per lane at the attempt's time.
        volts: []f64,
        /// `G_step + w C_step` per lane, and the weight each lane was last stamped at.
        jacobian_step: []f64,
        stamped: []f64,
        /// The attempt's weights per lane: of `C`, on each plane `Past.reads` gives, and the first iterate's two.
        weights: [6][]f64,
        /// What the error of a step is tested by (`clock.Grid.tested`), one for the batch.
        tested: core.Accuracy,
        /// Each lane's bound at its order, and at order 2.
        bounds: [2][]f64,
        /// Where in its step each lane's crossing lies.
        theta: []f64,
        outcomes: []clock.Outcome,
        results: []clock.Result,
        flags: [3][]bool,
        /// Newton iterations each lane has run.
        iterations: []u32,
        /// The device each lane starts with too far forward (`Steps.forward`).
        forward: []u32,
        /// Lanes that start from voltages the caller gave, and the scratch
        /// a step's balance works in; empty where no step is asked for it.
        given: []bool,
        room: []f64,
        /// The key of the batch's factor, which stands while no lane's step
        /// weight moves (no device), and each lane's restamps.
        cache: matrix.cache.Cache,
        lanes: []clock.Lane,
        /// Which point of its converged steps each lane publishes; and whether the rows' charges are summed once a step, where every lane's update leads. On ngspice's
        /// grid they are summed before it and moved by `C`, whose last digits stay.
        published: []Published,
        sums_once: bool,
        /// The source each lane holds constant (`maxInt` for none), and its value.
        held: []u32,
        held_volts: []f64,
        /// Each lane's crossings, and the side of each at its last accepted point.
        crossings: [][]const Crossing,
        watch: integrate.watch.Watch,
        breakpoints: []f64,
        starts: []u32,
        clock: clock.Clock,
        charges: Past,
        unknowns: Past,
        /// The devices' own charges, which bound the step on ngspice's grid.
        bounding: assembly.StepCharges,
        /// What the lines without loss remember.
        lines: assembly.Lines,
        stage: assembly.Stage,
        planes: T.Planes,
        numeric: direct.Numeric,
        state: nonlinear.newton.State,
        /// Whether the first step begins with the round that says where the nodes stand that nobody gave volts (`run`).
        places: bool,

        const Self = @This();

        /// Allocates the planes and sets each lane's run: its parameters,
        /// breakpoints and first step. Errors: `OutOfMemory`, with nothing
        /// left allocated.
        fn init(gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, places: bool) Allocator.Error!Self {
            const count, const n: usize = .{ lanes.count(), context.system.unknown_count };
            const plane = n * count;
            var self: Self = undefined;
            self.lane_count, self.places = .{ count, places };
            self.arena = .init(gpa);
            errdefer self.arena.deinit();
            const own = self.arena.allocator();
            const unknown_planes = try own.alloc(f64, 3 * (plane + count) + 6 * plane);
            var rest = unknown_planes;
            inline for (.{ "x", "interpolated" }) |field| @field(self, field) = take(&rest, plane + count);
            inline for (.{ "base", "slope", "dx" }) |field| @field(self, field) = take(&rest, plane);
            @memset(take(&rest, count), 0);
            inline for (.{ &self.history, &self.defects }) |planes| for (planes) |*of| { of.* = take(&rest, plane); };
            self.volts = try own.alloc(f64, context.circuit.voltage_sources.volts.len * count);
            self.jacobian_step = try own.alloc(f64, @as(usize, context.system.conductance.pattern.slotCount()) * count);
            inline for (.{ "weights", "bounds", "flags" }) |field| for (&@field(self, field)) |*column| {
                column.* = try own.alloc(std.meta.Child(@TypeOf(column.*)), count);
            };
            inline for (.{ "stamped", "theta", "held_volts", "outcomes", "results", "iterations", "forward", "held", "lanes", "published", "crossings", "given" }) |field| {
                @field(self, field) = try own.alloc(std.meta.Child(@FieldType(Self, field)), count);
            }
            const runs, var longest: f64 = .{ try own.alloc(events.breakpoints.Run, count), 0 };
            for (self.lanes, self.held, self.held_volts, self.crossings, runs, 0..) |*lane, *held, *held_volts, *watched, *run_of, index| {
                const row = table[lanes.parameterRow(index)];
                assert(row.end > 0 and row.print_step > 0);
                // One bound kernel serves the batch: its lanes share the method, and ours is a grid of its own.
                assert(row.method == table[lanes.parameterRow(0)].method and (row.grid == .own) == (table[lanes.parameterRow(0)].grid == .own));
                if (row.source != .none) assert(row.source.index() < context.circuit.voltage_sources.volts.len);
                lane.*, held.* = .{ laneOf(row, context.circuit), heldRow(row) };
                held_volts.*, watched.*, self.given[index] = .{ row.volts, row.crossings, lane.given };
                longest = @max(longest, row.end);
                // The spine refused a row that asks for a point the run does not publish.
                self.published[index] = integrate.published.publishedBy(row.published, context.window, context.bypass == .budget).?;
                run_of.* = .{ .end = row.end, .merge = lane.grid.merge, .held = held.*, .corner = lane.corner };
            }
            self.tested, self.watch = .{ self.lanes[0].kind.tested(context.accuracy), try .init(own, self.crossings) };
            self.sums_once, self.starts = .{ self.lanes[0].kind == .own and std.mem.allEqual(Published, self.published, .updated), try own.alloc(u32, count + 1) };
            self.breakpoints = try events.breakpoints.gather(own, context.circuit, runs, self.starts);
            self.clock = try .init(own, self.lanes, self.breakpoints, self.starts);
            self.charges, self.unknowns = .{ try .init(own, @intCast(n), count), try .init(own, @intCast(n), count) };
            self.bounding = try .init(own, context.circuit, context.layout, count);
            self.stage = try .init(own, context.circuit, context.layout, count, context.bypass);
            self.stage.leaveRest(context.circuit, context.layout);
            self.lines = try .init(own, context.circuit, context.layout, &self.stage, context.system.conductance.pattern, context.accuracy);
            if (context.bypass == .budget) try self.stage.replay(own, context.circuit, context.layout, .of(context.accuracy, longest), context.pool.workerCount());
            self.planes = try .init(own, context.system, count);
            self.state, self.cache = .{ try .init(own, count, context.accuracy.itl4), try .init(own, count) };
            // Last, and from `gpa`: a factor may allocate as the loop runs.
            self.numeric = try .init(gpa, context.linear, count);
            self.room = if (context.circuit.isLinear() and std.mem.findScalar(bool, self.given, true) == null) &.{} else try own.alloc(f64, nonlinear.balance.roomOf(context));
            @memset(self.iterations, 0);
            @memset(self.stamped, std.math.nan(f64));
            @memset(unknown_planes[0 .. 2 * (plane + count)], 0);
            return self;
        }

        fn deinit(self: *Self, gpa: Allocator) void {
            self.numeric.deinit(gpa);
            self.arena.deinit();
            self.* = undefined;
        }

        /// The step-size planes, once, linearised at zero (`evaluate`,
        /// `stamp_linear`), with every source at zero as the base the
        /// sources are stamped over; then each lane's start point (its
        /// operating point's row, or its initial values, and a module's integral where that says nothing of it), the charges there
        /// (`evaluate`), the past of both quantities at rest there, and the
        /// side of each watched node.
        fn start(self: *Self, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
            const n: usize, const count, const site, const begun = .{ context.system.unknown_count, self.lane_count, context.site, self.interpolated };
            @memset(self.volts, 0);
            for (0..count) |lane| for (startOf(n, lanes, lane, table[lanes.parameterRow(lane)], outcome), 0..) |value, unknown| { begun[laneIndex(unknown, lane, count)] = value; };
            const integrals = try assembly.seed_inner.integrals(self.arena.allocator(), context.circuit, context.layout, &self.stage, begun, self.given, context.pool, context.width, site);
            // Linearised at zero.
            if (std.debug.runtime_safety) assert(std.mem.allEqual(f64, self.x, 0));
            assembly.linearize(.step_size, context.circuit, context.layout, &self.stage, self.x, context.pool, context.width, site);
            T.stampLinear(context.system, context.circuit, self.stage, &self.planes, self.volts, context.pool, context.width, site);
            @memcpy(self.base, self.planes.offset);
            // A start given by its nodes does not say where a transistor's own are: the devices at zero volts do.
            const given = for (0..count) |lane| (if (table[lanes.parameterRow(lane)].start == .initial) break assembly.seed_inner.ask(context.circuit, context.layout, &self.stage, self.x, context.pool, context.width, site)) else false;
            @memcpy(self.x, begun);
            for (0..count) |lane| if (table[lanes.parameterRow(lane)].start != .initial) outcome.remind(&self.stage, lane, lanes.prerequisite(lane, 0));
            assembly.seed_inner.seed(context.circuit, context.layout, &self.stage, self.x, given, integrals);
            // The run begins a trace beside its start, which is what it publishes.
            for (self.theta, 0..) |*most, lane| most.* = table[lanes.parameterRow(lane)].trace;
            try assembly.loosen.loosen(self.arena.allocator(), context.circuit, context.layout, &self.stage, self.x, self.theta, begun, context.pool, context.width, site);
            for (0..count) |lane| _ = self.watch.settle(lane, begun, 0, self.lanes[lane].grid.step_max);
            assembly.seedLimits(context.circuit, context.layout, &self.stage, begun, context.pool);
            // The start point is accepted: device state is committed there before its charges are read.
            @memset(self.flags[0], true);
            assembly.acceptStep(context.circuit, context.layout, &self.stage, begun, self.flags[0], context.pool, context.width, site);
            assembly.linearize(.iteration, context.circuit, context.layout, &self.stage, begun, context.pool, context.width, site);
            for (self.flags[0], 0..) |*charged, lane| charged.* = table[lanes.parameterRow(lane)].charged;
            assembly.startCharges(context.circuit, context.layout, &self.stage, self.flags[0], self.forward, context.pool, context.width);
            T.charges(context.system, &self.stage, &self.planes, begun[0..self.dx.len], self.dx, context.pool, context.width);
            self.charges.start(self.dx);
            self.unknowns.start(begun[0..self.dx.len]);
            self.bounding.start(context.circuit, &self.stage, begun, context.pool, context.width);
            if (self.stage.kept) |*kept| @memset(kept.evaluations, 0);
        }

        /// One attempt of every running lane, through the spine's stages.
        fn attempt(self: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void {
            const site, const count = .{ context.site, self.lane_count };
            const weights: clock.Weights = .{ .current = self.weights[0], .previous = self.weights[1], .before = self.weights[2], .slope = self.weights[3], .predict = self.weights[4], .bend = self.weights[5] };

            // The attempt, its weights, and its first iterate limited against the point it leaves.
            const controlled = probe.begin(site.io, site.ledger);
            self.clock.attempt(weights);
            const attempting: u64 = std.mem.countScalar(clock.Status, self.clock.column(.status), .running);
            assembly.seedLimits(context.circuit, context.layout, &self.stage, self.x, context.pool);
            // A run from given voltages whose first steps failed begins anew (`State.patient`) with its devices limited from zero volts, and not from where those
            // put them, a junction far forward. The iterate keeps the given volts, and with them the state of a latch.
            for (self.clock.column(.patient), self.clock.column(.accepted), self.given, 0..) |patient, accepted, given, lane| if (patient and given and accepted == 0) assembly.zeroLimits(&self.stage, lane);
            for (self.flags[0], self.clock.column(.status)) |*running, status| running.* = status == .running;
            self.unknowns.predict(self.weights[4], self.weights[5], self.flags[0], self.x, context.pool, context.width);
            probe.end(controlled, site.io, site.ledger, site.worker, site.query, .step_control, attempting);

            const stamping = probe.begin(site.io, site.ledger);
            var items: u64 = self.volts.len;
            if (!std.mem.eql(f64, self.stamped, self.weights[0])) {
                self.cache.restamp(self.stamped, self.weights[0]);
                T.stampCompanion(context.system, &self.planes, self.weights[0], self.jacobian_step, context.pool, context.width);
                @memcpy(self.stamped, self.weights[0]);
                items += self.jacobian_step.len;
            }
            if (context.system.replayed != null) self.stage.expect(self.weights[0], self.history[0]);
            self.stampSources(context, self.clock.column(.target));
            probe.end(stamping, site.io, site.ledger, site.worker, site.query, .stamp_linear, items);

            const assembled = probe.begin(site.io, site.ledger);
            integrate.companion.history(context.pool, context.width, self.onPast(), self.charges.reads(), self.history[0]);
            // The unknowns' rates are the dense output's alone, which is read where a crossing is watched.
            if (self.watch.sides.len > 0) integrate.companion.history(context.pool, context.width, self.onPast(), self.unknowns.reads(), self.history[1]);
            probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, 2 * @as(u64, context.system.unknown_count) * count);

            try self.solve(gpa, context);
            self.measure(context);
            self.locate(context);
            const settled = probe.begin(site.io, site.ledger);
            self.clock.settle(self.outcomes, self.results);
            if (self.watch.sides.len > 0) for (self.results, self.clock.column(.status), 0..) |result, *status, lane| if (result == .accepted and self.watch.settle(lane, self.x, self.clock.column(.time)[lane], self.lanes[lane].grid.step_max) and status.* == .running) { status.* = .failed; };
            probe.end(settled, site.io, site.ledger, site.worker, site.query, .step_control, attempting);
            try self.lines.accept(self.arena.allocator(), self.x, &self.clock, self.results);
            self.commit(context);
        }

        /// Every source's value per lane at `times[lane]` (the held source
        /// at its own value), stamped over the base offset.
        fn stampSources(self: *Self, context: Context(T), times: []const f64) void {
            const sources = context.circuit.voltage_sources;
            waveform.valuesAt(sources.shapes, sources.parameter_starts, sources.parameters, times, self.held, self.held_volts, self.volts);
            self.stage.tellTime(context.layout, times);
            T.stampSources(context.system, &self.planes, self.base, self.volts);
            if (self.lines.arrive(times, self.base, self.planes.offset, self.jacobian_step)) self.planes.laid_stands = false;
        }

        /// Newton on every running lane of the attempt, each limited to
        /// `clock.iterations`. In a linear circuit a step is one linear solve: a second
        /// iteration then only tests the factor, and runs on a new exact one; a
        /// held one's answers are each tested on the matrix by the solve itself.
        fn solve(self: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void {
            const unknowns, const site, const linear = .{ self.x[0 .. @as(usize, context.system.unknown_count) * self.lane_count], context.site, context.circuit.isLinear() };
            @memset(self.state.verdicts, .converged);
            for (self.clock.column(.status), self.clock.column(.patient), 0..) |status, patient, lane| if (status == .running) self.state.restart(lane, clock.iterations(patient, context.accuracy));
            // On our grid a step that goes on from the ones before it may end at its first iteration, by the test of every later one (SC30). Not beside replay, nor where a balance is asked.
            for (self.state.first_may, self.lanes, self.published, 0..) |*may, asks, published, lane| may.* = asks.kind == .own and published == .updated and self.stage.kept == null and clock.goesOn(self.clock.states.get(lane)) and !nonlinear.balance.isLoose(context, self.x, lane, self.lane_count);
            const step: T.Companion = .{ .weights = self.weights[0], .jacobian_step = self.jacobian_step, .history = self.history[0] };
            const linearised: T.Linearised = .{ .circuit = context.circuit, .layout = context.layout, .system = context.system, .stage = &self.stage, .planes = &self.planes };
            if (!linear) {
                for (self.flags[0], self.clock.column(.step), self.clock.column(.unsolved)) |*carries, taken, unsolved| carries.* = taken <= unsolved;
                if (self.places and self.clock.column(.accepted)[0] == 0) for (unknowns, self.interpolated[0..unknowns.len]) |*value, *given| { given.*, value.* = .{ value.*, 0 }; };
            }
            const renewed = !linear or self.cache.stale(.{ .epoch = 0, .block = 0, .steps = self.weights[0] });
            // The updated point is moved by the last iteration, so both run where it is published. And in the first step from given
            // voltages, whose balance is read from the residual of an iteration's start (`refuseUnbalanced`): alone it is those voltages'.
            const options: nonlinear.newton.Options = if ((self.room.len == 0 or std.mem.min(u32, self.clock.column(.accepted)) > 0) and (if (renewed) linear and self.numeric.member == .held_factor else self.cache.confirmed) and std.mem.findScalar(Published, self.published, .updated) == null) .linear else .of(context.accuracy);
            for (0..@max(context.accuracy.itl1, context.accuracy.itl4)) |iteration| {
                if (!self.state.running()) break;
                for (self.flags[1], self.state.verdicts) |*running, verdict| running.* = verdict == .active;
                assembly.linearize(.iteration, context.circuit, context.layout, &self.stage, self.x, context.pool, context.width, site);
                if (!linear and std.mem.findScalar(bool, self.flags[0], true) != null) assembly.carryCharges(context.circuit, context.layout, &self.stage, .stored, self.flags[0]);
                T.assembleTransient(context.system, &self.stage, &self.planes, unknowns, step, context.pool, context.width, site);

                // The matrix of a linear circuit is `G + w C`: its factor stands while
                // no lane's weight moves. One topology and one block per session today.
                const factored = probe.begin(site.io, site.ledger);
                const pairs = if (renewed and (iteration == 0 or !linear)) try direct.factor(context.linear, &self.numeric, .{ .jacobian = self.planes.jacobian, .jacobian_step = self.jacobian_step, .weights = self.weights[0], .iterate = unknowns, .running = self.flags[1], .passive = linearised.passive(), .devices = self.stage.padded() }, context.accuracy, gpa, context.pool, context.width) else 0;
                self.state.fail(self.numeric.singular());
                probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);

                const solved = probe.begin(site.io, site.ledger);
                try direct.step(context.linear, &self.numeric, self.planes.residual, self.dx, gpa, context.pool, context.width);
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, self.lane_count);

                const converged = probe.begin(site.io, site.ledger);
                const iterating: u64 = std.mem.countScalar(nonlinear.newton.Verdict, self.state.verdicts, .active);
                assembly.limitedLanes(context.circuit, context.layout, &self.stage, self.state.limited);
                if (iteration == 0) for (self.state.first_may, 0..) |*may, lane| { may.* = may.* and !self.watch.turns(lane, self.x, self.dx); };
                if (iteration + 2 == context.accuracy.itl4) try self.stage.foretold.keep(self.arena.allocator(), &self.stage, self.x);
                // The last iteration allowed: a lane whose devices stand where they were foretold and that is left with rounding alone stands where it was
                // linearised. Not by the rounding alone, which beside a micro-ohm hides all the current of a circuit whose Newton swings by kilovolts.
                if (iteration + 1 == context.accuracy.itl4) for (self.state.verdicts, self.state.limited, 0..) |*verdict, limited, lane| {
                    if (verdict.* != .active or limited or !self.stage.foretold.holds(context.circuit, context.layout, &self.stage, self.x, context.system.voltage, context.accuracy, lane) or !T.isRounding(context.system, context.circuit, context.layout, &self.planes, self.stage.padded(), unknowns, step, context.accuracy.vntol, lane, .{ self.interpolated[0..context.system.unknown_count], self.slope[0..context.system.unknown_count] })) continue;
                    verdict.* = .converged;
                    self.state.iterations[lane] += 1;
                };
                nonlinear.newton.accept(&self.state, unknowns, self.dx, context.system.voltage, options, context.pool, context.width);
                if (self.room.len > 0) {
                    for (self.state.verdicts, self.state.iterations, 0..) |verdict, taken, lane| if (verdict == .converged and taken == iteration + 1) self.refuseUnbalanced(context, lane);
                    if (iteration == 0 and self.places and self.clock.column(.accepted)[0] == 0) self.unknowns.startPlaced(unknowns, self.interpolated[0..unknowns.len]);
                }
                probe.end(converged, site.io, site.ledger, site.worker, site.query, .converge, iterating);
            }
            if (renewed) self.cache.confirmed = std.mem.max(u16, self.state.iterations) <= 2 and std.mem.findScalar(nonlinear.newton.Verdict, self.state.verdicts, .failed) == null;
            for (self.iterations, self.state.iterations, self.clock.column(.status)) |*total, taken, status| total.* += if (status == .running) taken else 0;
        }

        /// Takes back `lane`, which has just converged, where its currents do not
        /// balance: in its first step from given voltages (DECISIONS
        /// C12), for the devices are limited from those there, and no solve made
        /// them; and wherever some node stands so high that Newton's test lets a junction
        /// pass on its way (T23). The first passed ngspice's test and may go on to `itl1`: a shorter step
        /// would start from the same voltages.
        noinline fn refuseUnbalanced(self: *Self, context: Context(T), lane: usize) void {
            if (self.given[lane] and self.clock.column(.accepted)[lane] == 0) {
                self.state.limits[lane] = @max(context.accuracy.itl1, context.accuracy.itl4);
            } else if (!nonlinear.balance.isLoose(context, self.x, lane, self.lane_count)) return;
            nonlinear.balance.refuse(self.room, context, .{ .lanes = self.lane_count, .x = self.x, .planes = &self.planes, .cells = self.stage.padded(), .residual = self.planes.residual }, &self.state, self.dx, lane);
        }

        /// The new point's charges and rates, the devices' own and theirs, and each lane's bound,
        /// ngspice's at the lane's order and, at order 1, at order 2
        /// (`step_control`).
        fn measure(self: *Self, context: Context(T)) void {
            var measured = probe.begin(context.site.io, context.site.ledger);
            // With replay, and on our grid where it is every lane's, the update, which every converged lane then takes, reads the charges where it leads.
            if (self.stage.kept == null and !self.sums_once) T.charges(context.system, &self.stage, &self.planes, self.x[0..self.dx.len], self.charges.at[0], context.pool, context.width);
            if (std.mem.findScalar(Published, self.published, .updated) != null) self.update(context);
            exec.copy(context.pool, self.x[0..self.dx.len], self.unknowns.at[0]);
            if (self.bounding.reads_states) {
                // What the point would leave, which `commit` then need not evaluate again. Its regions are its own.
                probe.end(measured, context.site.io, context.site.ledger, context.site.worker, context.site.query, .step_control, 0);
                assembly.look(context.circuit, context.layout, &self.stage, self.x, context.pool, context.width, context.site);
                measured = probe.begin(context.site.io, context.site.ledger);
            }
            self.charges.rate(self.weights[0], self.history[0], context.pool, context.width);
            if (self.watch.sides.len > 0) self.unknowns.rate(self.weights[0], self.history[1], context.pool, context.width);
            self.bounding.measure(context.circuit, &self.stage, self.x, self.onPast(), self.weights[0], context.pool, context.width);
            self.clock.bounds(&self.bounding.past, self.tested, self.bounds, context.pool, context.width);
            for (self.outcomes, self.state.verdicts, self.bounds[0], self.bounds[1], 0..) |*outcome, verdict, bound, promoted, lane| outcome.* = .{ .converged = verdict == .converged, .bound = bound, .promoted = promoted, .lost = verdict == .failed and !self.unknowns.isFinite(lane) };
            probe.end(measured, context.site.io, context.site.ledger, context.site.worker, context.site.query, .step_control, self.lane_count);
        }

        /// Moves the new point of every running lane that converged, and
        /// publishes the updated one, past Newton's last update, its charges and all rates with it
        /// (DECISIONS TW10). Its bounds are then of that point too: the leftover of the point before
        /// depends on how many iterations the step took, and so would the grid.
        fn update(self: *Self, context: Context(T)) void {
            for (self.flags[0], self.published, self.state.verdicts, self.clock.column(.status)) |*moves, published, verdict, status| moves.* = published == .updated and verdict == .converged and status == .running;
            // One lane that moves takes Newton's step where it lies, ground's zero behind it.
            const step = if (self.lane_count == 1 and self.flags[0][0]) self.dx.ptr[0..self.interpolated.len] else integrate.published.stepsOf(self.dx, self.flags[0], self.interpolated);
            if (self.sums_once) return T.moveAndSum(context.system, context.circuit, context.layout, &self.stage, &self.planes, step, self.x[0..self.dx.len], self.charges.at[0], context.pool, context.width);
            T.moveTo(context.system, context.circuit, context.layout, &self.stage, &self.planes, step, self.x[0..self.dx.len], self.charges.at[0], self.slope, context.pool, context.width);
        }

        /// For each lane whose attempt ends a converged step and whose
        /// watched node changed side, the earliest crossing on the step's
        /// dense output (`events`), then one device evaluation there for
        /// every such lane: the residual within SPICE's tolerances cuts the
        /// step at the crossing, which becomes the step's new point;
        /// otherwise the step is rejected and its retry aimed at the
        /// crossing (decision 6.12, `events.locate.decide`), or at half the way
        /// to it where the step had been sent there and ends past it (T26).
        fn locate(self: *Self, context: Context(T)) void {
            // A batch that watches nothing has no stage here.
            if (self.watch.sides.len == 0) return;
            const site, const located = .{ context.site, probe.begin(context.site.io, context.site.ledger) };
            var found: u64 = 0;
            for (self.outcomes, self.theta, 0..) |outcome, *theta, lane| {
                theta.* = 0;
                self.flags[2][lane] = false;
                if (self.crossings[lane].len == 0 or !outcome.converged) continue;
                theta.* = self.watch.earliest(self.interpolant(), lane, self.lanes[lane].grid.merge / self.clock.column(.step)[lane], self.clock.column(.target)[lane] == self.clock.column(.aimed)[lane]) orelse continue;
                self.flags[2][lane] = true;
                found += 1;
            }
            probe.end(located, site.io, site.ledger, site.worker, site.query, .events, found);
            if (found == 0) return;
            self.residualAt(context, self.theta);
            for (self.flags[2], self.outcomes, self.theta, 0..) |checked, *outcome, theta, lane| {
                if (!checked) continue;
                const passed = integrate.watch.passes(self.planes.residual, self.dx, context.system.voltage, context.accuracy, lane);
                outcome.event = events.locate.decide(theta, passed);
                if (outcome.event != .cut) continue;
                self.cutAt(lane);
                if (self.bounding.reads_states) assembly.accept(context.circuit, context.layout, &self.stage, self.interpolated, context.pool, context.width, site);
                self.bounding.cut(context.circuit, &self.stage, self.interpolated, lane, theta * self.clock.column(.step)[lane], context.pool, context.width);
            }
        }

        /// Makes the dense output at lane `lane`'s `theta` its step's new
        /// point: the unknowns, their slopes, the charges and their rates.
        fn cutAt(self: *Self, lane: usize) void {
            const values = self.interpolated[0..self.dx.len];
            self.unknowns.replace(lane, values, self.slope);
            self.charges.replace(lane, self.defects[0], self.dx);
            for (0..values.len / self.lane_count) |row| self.x[laneIndex(row, lane, self.lane_count)] = values[laneIndex(row, lane, self.lane_count)];
        }

        /// The dense output at each lane's `theta` of its step into
        /// `interpolated` and `slope` (`events`), and one device
        /// evaluation there (`evaluate`, `assemble`): the static residual
        /// `f` into `planes.residual`, the dynamic one `C x~'` into `dx`,
        /// and the charges into `defects[0]`.
        fn residualAt(self: *Self, context: Context(T), theta: []const f64) void {
            const count, const site = .{ self.lane_count, context.site };
            const at = self.interpolated[0 .. @as(usize, context.system.unknown_count) * count];
            const interpolated = probe.begin(site.io, site.ledger);
            integrate.dense_output.interpolate(self.interpolant(), theta, at, self.slope);
            for (self.defects[1][0..count], self.clock.column(.time), self.clock.column(.step), theta) |*time, first, step, fraction| time.* = first + fraction * step;
            self.stampSources(context, self.defects[1][0..count]);
            self.stage.expect(&.{}, &.{});
            probe.end(interpolated, site.io, site.ledger, site.worker, site.query, .events, count);
            assembly.linearize(.iteration, context.circuit, context.layout, &self.stage, self.interpolated, context.pool, context.width, site);
            T.assemble(context.system, self.stage, &self.planes, at, context.pool, context.width, site);
            const charged = probe.begin(site.io, site.ledger);
            T.capacitance(context.system, &self.stage, &self.planes, context.pool, context.width);
            matrix.apply(context.system.capacitance.pattern, self.planes.capacitance, self.slope, self.dx, count, context.pool, context.width);
            T.charges(context.system, &self.stage, &self.planes, at, self.defects[0], context.pool, context.width);
            probe.end(charged, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, context.system.capacitance.pattern.slotCount()) * count);
        }

        /// The weights an attempt puts on its past, as `Past.reads` gives it.
        fn onPast(self: *const Self) [3][]const f64 {
            return .{ self.weights[1], self.weights[2], self.weights[3] };
        }

        /// The interpolant's ends: the last accepted point and the attempt's new one.
        fn interpolant(self: *const Self) integrate.dense_output.Ends {
            return .{ .x_old = self.unknowns.at[1], .x_new = self.unknowns.at[0], .rate_old = self.unknowns.rates[1], .rate_new = self.unknowns.rates[0], .step = self.clock.column(.step) };
        }

        /// The accepted lanes' past moved one point on, the rejected lanes'
        /// iterate set back to their accepted point (`commit_snapshot`, its items the bytes moved);
        /// then device state committed for the accepted lanes and set back
        /// for the others (`assembly.acceptStep`, its own `evaluate` regions).
        fn commit(self: *Self, context: Context(T)) void {
            const site, const committed = .{ context.site, probe.begin(context.site.io, context.site.ledger) };
            for (self.results, self.flags[0], self.flags[1]) |result, *accepted, *rejected| accepted.*, rejected.* = .{ result == .accepted, result == .rejected };
            for ([_]*Past{ &self.charges, &self.bounding.past, &self.unknowns }) |past| past.accept(self.flags[0]);
            self.unknowns.discard(self.flags[1], self.x);
            var moved: u64 = 0;
            for (self.results) |result| moved += result.planesMoved();
            probe.end(committed, site.io, site.ledger, site.worker, site.query, .commit_snapshot, moved * context.system.unknown_count * @sizeOf(f64));
            assembly.acceptStep(context.circuit, context.layout, &self.stage, self.x, self.flags[0], context.pool, context.width, site);
        }

        /// Appends each lane flagged accepted in `results` (every lane when
        /// it is empty: the start) to its row's waveform, its time then its
        /// unknowns, and the time of an event it completed (`output`, its
        /// items the bytes written).
        fn record(self: *Self, gpa: Allocator, lanes: registry.analysis.Lanes, outcome: registry.analysis.Outcome, results: []const clock.Result, site: assembly.Site) Allocator.Error!void {
            const recorded, var bytes: u64 = .{ probe.begin(site.io, site.ledger), 0 };
            for (lanes.rows, 0..) |row, lane| {
                if (results.len > 0 and results[lane] != .accepted) continue;
                const waveform_of = &outcome.waveforms[row.index()];
                if (!try waveform_of.append(gpa, self.clock.column(.time)[lane], self.x[0..self.dx.len], lane, self.lane_count)) self.clock.column(.status)[lane] = .failed;
                if (!std.math.isNan(self.clock.column(.event_time)[lane])) try waveform_of.events.append(gpa, self.clock.column(.event_time)[lane]);
                bytes += (if (waveform_of.kept.len > 0) waveform_of.kept.len + 1 else self.dx.len / self.lane_count + 1) * @sizeOf(f64);
            }
            probe.end(recorded, site.io, site.ledger, site.worker, site.query, .output, bytes);
        }
    };
}
