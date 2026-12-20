//! The transient: a circuit, one parameter row per lane and the accuracy
//! options in; per lane the waveform of every unknown from t = 0 to its
//! end, the step counts and the final point out, written into the
//! session's rows. Each lane starts at the operating point its `depends`
//! names (solved first, with the continuation ladder) or at given initial
//! values, and steps on its own grid: a lane batch steps with per-lane
//! time, step, order, convergence and rejection, so a lane's bytes equal
//! its run alone. Integration is in charge form (`f(x) + dq(x)/dt = 0`,
//! never `C dv/dt` with a frozen `C`), by the trapezoid or Gear-2 with
//! backward Euler at order 1, on ngspice's grid (`solver.integrate.policy`)
//! or on fixed steps; source edges are landed by clipping. A step's
//! spine, each stage one region: the attempt and its weights
//! (`step_control`); the companion's step-size plane when a lane's weight
//! changed, and the sources at the attempt's end (`stamp_linear`); the
//! attempt's history (`assemble`); Newton (`evaluate`, `assemble`,
//! `factor`, `solve`, `converge`); the new point's charges, its truncation
//! bound and each lane's verdict (`step_control`); the accepted lanes'
//! past moved and the rejected lanes' iterate restored (`commit_snapshot`);
//! and the accepted points recorded (`output`). The symbolic factor is the
//! topology's, replayed every iteration of every step.
//! Cites: circuit-sim-by-hand `analyses/03-transient.md` (R1, R2, R4; the
//! integrators); ngspice `dctran.c` through the `spice-engine` skill, step
//! 4; build brief 4.5 (the analysis contract), 4.7 and 4.11;
//! docs/ARCHITECTURE.md section 6.2; docs/DECISIONS.md T1 to T12.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const default_technique`, `pub const forms_lane_batches`, `pub const family`
//! - `pub const iterations_estimate`: the planner's guess of a row's Newton iterations.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Integrator = enum(u8)`: the plan's choice of integrator.
//! - `pub const Start = union(enum)`: where a lane starts.
//! - `pub const Params = struct`: one transient.
//! - `pub fn schema(circuit: *const Circuit) core.QuerySchema`
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn evaluations(params: Params, circuit: *const Circuit) u64`
//! - `pub fn Context(comptime T: type) type`: what one lane batch runs on.
//! - `pub fn run(comptime technique: techniques.Tag, gpa: Allocator, context: Context(...), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const solver = @import("solver");
const assembly = @import("assembly");
const techniques = @import("techniques");
const registry = @import("registry");
const laneIndex = core.lanes.laneIndex;
const direct = solver.linear.direct;
const newton = solver.nonlinear.newton;
const integrate = solver.integrate;
const clock = integrate.clock;
const Past = integrate.past.Past;
const Circuit = core.circuit.Circuit;
const waveform = core.circuit.waveform;

/// The name a user asks for.
pub const name = "tran";

/// R1 (the f/q split, for charge conservation), R2 (both Jacobians) and R4
/// (index at most one and a consistent start), as A03's requirement box states them.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one });

/// The formulation a transient is written in unless the plan says otherwise.
pub const default_technique = .charge_flux_mna;

/// Transients of one circuit are independent: a sweep's points are lanes.
pub const forms_lane_batches = true;

/// The lane family the planner prices a batch of transients as.
pub const family = .transient;

/// Newton iterations the planner may expect of one row: 100 steps of 3,
/// the planner's own worked example (`plan.Features`). An estimate, never a limit.
pub const iterations_estimate = 300;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// The plan's integrator, by its tag name in `plan.Integrator`: the
/// incumbent (the trapezoid or Gear-2 on ngspice's grid), or B5.
pub const Integrator = enum(u8) { trapezoid_gear2, step_machine };

/// Where a lane starts at t = 0.
pub const Start = union(enum) {
    /// At the operating point of this row of the session's `op` table,
    /// solved first; it must be the circuit with the same source override.
    operating_point: u32,
    /// At these unknowns, one per unknown of the circuit, at rest: ngspice's
    /// `uic` with every unknown given. The caller owns them for the run.
    initial: []const f64,
};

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
    grid: clock.Grid = .ngspice,
    /// The method: `.trapezoid` (ngspice's default) or `.gear2`, each
    /// opening at backward Euler; `.backward_euler` throughout on a fixed grid only.
    method: integrate.coefficients.Method = .trapezoid,
    /// The source whose value this lane holds constant at `volts`, or `none`.
    source: SourceId = .none,
    volts: f64 = 0,
};

/// The most attempts one lane batch may take before a bug is assumed.
const attempts_max = 1 << 32;

/// The source a lane holds constant (`maxInt` for none), and its value.
const Held = struct { source: u32, volts: f64 };

/// What a transient publishes on `circuit`: the time, then one column per unknown.
pub fn schema(circuit: *const Circuit) core.QuerySchema {
    assert(circuit.unknown_count >= 1);
    return .{ .kind = .tran, .columns = circuit.unknown_count + 1, .portless = false, .plotname = "Transient Analysis", .scale = "time" };
}

/// A transient from an operating point needs that point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return switch (params.start) {
        .operating_point => |row| .{ .analyses = .{ "op", "", "", "" }, .params = .{ row, 0, 0, 0 }, .count = 1 },
        .initial => .{},
    };
}

/// The device evaluations one row is expected to cost.
pub fn evaluations(params: Params, circuit: *const Circuit) u64 {
    _ = params;
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    return instances * iterations_estimate;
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
        integrator: Integrator = .trapezoid_gear2,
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
pub fn run(
    comptime technique: techniques.Tag,
    gpa: Allocator,
    context: Context(techniques.Module(technique)),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = techniques.Module(technique);
    const site = context.site;
    const count = lanes.count();
    const n: usize = context.system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);
    assert(outcome.steps.len == outcome.converged.len);
    assert(context.integrator == .trapezoid_gear2);

    const gathered = probe.begin(site.io);
    var batch: Batch(T) = try .init(gpa, context, lanes, table);
    defer batch.deinit(gpa);
    probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, count);

    batch.start(context, lanes, table, outcome);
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

    const published = probe.begin(site.io);
    for (lanes.rows, 0..) |row, lane| {
        const values = outcome.values[row.index() * n ..][0..n];
        for (values, 0..) |*value, unknown| value.* = batch.x[laneIndex(unknown, lane, count)];
        outcome.converged[row.index()] = batch.clock.status[lane] == .done;
        outcome.iterations[row.index()] = @intCast(@min(batch.iterations[lane], std.math.maxInt(u16)));
        outcome.steps[row.index()] = .{ .accepted = batch.clock.accepted[lane], .rejected = batch.clock.rejected[lane], .iterations = batch.iterations[lane] };
    }
    probe.end(published, site.io, site.ledger, site.worker, site.query, .output, @as(u64, count) * n * @sizeOf(f64));
}


// ---- private ----

/// The working planes of one lane batch on technique `T`.
fn Batch(comptime T: type) type {
    return struct {
        lane_count: u32,
        /// The iterate: one entry per unknown, then ground, kept at zero.
        x: []f64,
        /// `-r`, then the Newton step once solved.
        dx: []f64,
        /// Every source's value per lane at the attempt's end.
        volts: []f64,
        /// The offset with every source at zero (`T.stampSources`).
        base: []f64,
        /// `G_step + w C_step` per lane, and the weight each lane was last stamped at.
        jacobian_step: []f64,
        stamped: []f64,
        /// The attempt's history of the charges' and the unknowns' rates.
        history: [2][]f64,
        /// The attempt's weights per lane: of `C` and on each plane `Past.reads` gives.
        weights: [5][]f64,
        /// Each lane's truncation bound at its order, and at order 2.
        bounds: [2][]f64,
        orders: []u8,
        outcomes: []clock.Outcome,
        results: []clock.Result,
        flags: [2][]bool,
        /// Newton iterations each lane has run.
        iterations: []u32,
        lanes: []clock.Lane,
        /// The source each lane holds constant, and its value.
        held: []Held,
        breakpoints: []f64,
        starts: []u32,
        clock: clock.Clock,
        charges: Past,
        unknowns: Past,
        stage: assembly.Stage,
        planes: T.Planes,
        numeric: direct.Numeric,
        state: newton.State,

        const Self = @This();

        /// Allocates the planes and starts each lane: its parameters, its
        /// breakpoints, its first step and its start point. Errors:
        /// `OutOfMemory`, with nothing left allocated.
        fn init(gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params) Allocator.Error!Self {
            const count = lanes.count();
            const n: usize = context.system.unknown_count;
            const sources = context.circuit.voltage_sources.volts.len;
            const slots = context.system.conductance.pattern.slotCount();
            var self: Self = undefined;
            self.lane_count = count;
            self.x = try gpa.alloc(f64, (n + 1) * count);
            errdefer gpa.free(self.x);
            const unknown_planes = try gpa.alloc(f64, 4 * n * count);
            errdefer gpa.free(unknown_planes);
            self.dx = unknown_planes[0 .. n * count];
            self.base = unknown_planes[n * count ..][0 .. n * count];
            self.history = .{ unknown_planes[2 * n * count ..][0 .. n * count], unknown_planes[3 * n * count ..][0 .. n * count] };
            self.volts = try gpa.alloc(f64, sources * count);
            errdefer gpa.free(self.volts);
            self.jacobian_step = try gpa.alloc(f64, @as(usize, slots) * count);
            errdefer gpa.free(self.jacobian_step);
            const lane_columns = try gpa.alloc(f64, 8 * @as(usize, count));
            errdefer gpa.free(lane_columns);
            for (&self.weights, 0..) |*column, k| column.* = lane_columns[k * count ..][0..count];
            for (&self.bounds, 0..) |*column, k| column.* = lane_columns[(5 + k) * count ..][0..count];
            self.stamped = lane_columns[7 * count ..][0..count];
            self.orders = try gpa.alloc(u8, count);
            errdefer gpa.free(self.orders);
            self.outcomes = try gpa.alloc(clock.Outcome, count);
            errdefer gpa.free(self.outcomes);
            self.results = try gpa.alloc(clock.Result, count);
            errdefer gpa.free(self.results);
            const flags = try gpa.alloc(bool, 2 * @as(usize, count));
            errdefer gpa.free(flags);
            self.flags = .{ flags[0..count], flags[count..] };
            self.iterations = try gpa.alloc(u32, count);
            errdefer gpa.free(self.iterations);
            self.lanes = try gpa.alloc(clock.Lane, count);
            errdefer gpa.free(self.lanes);
            self.held = try gpa.alloc(Held, count);
            errdefer gpa.free(self.held);
            self.starts = try gpa.alloc(u32, count + 1);
            errdefer gpa.free(self.starts);
            self.breakpoints = try breakpointsOf(gpa, context.circuit, lanes, table, self.starts);
            errdefer gpa.free(self.breakpoints);
            for (self.lanes, 0..) |*lane, index| {
                const row = table[lanes.parameterRow(index)];
                assert(row.end > 0);
                assert(row.print_step > 0);
                assert(row.grid == .fixed or row.method.order() == 2);
                const step_max = stepMax(row);
                lane.* = .{ .end = row.end, .print_step = row.print_step, .grid = .of(step_max), .kind = row.grid, .method = row.method };
                // One bound kernel serves the batch: its lanes share the method.
                assert(row.method == table[lanes.parameterRow(0)].method);
                if (row.source != .none) assert(row.source.index() < context.circuit.voltage_sources.volts.len);
                self.held[index] = .{ .source = if (row.source == .none) std.math.maxInt(u32) else row.source.index(), .volts = row.volts };
            }
            self.clock = try .init(gpa, self.lanes, self.breakpoints, self.starts);
            errdefer self.clock.deinit(gpa);
            self.charges = try .init(gpa, @intCast(n), count);
            errdefer self.charges.deinit(gpa);
            self.unknowns = try .init(gpa, @intCast(n), count);
            errdefer self.unknowns.deinit(gpa);
            self.stage = try .init(gpa, context.circuit, context.layout, count);
            errdefer self.stage.deinit(gpa);
            self.planes = try .init(gpa, context.system, count);
            errdefer self.planes.deinit(gpa);
            self.numeric = try .init(gpa, context.linear, count);
            errdefer self.numeric.deinit(gpa);
            self.state = try .init(gpa, count, context.accuracy.itl4);
            @memset(self.iterations, 0);
            @memset(self.stamped, std.math.nan(f64));
            @memset(self.x, 0);
            return self;
        }

        fn deinit(self: *Self, gpa: Allocator) void {
            self.state.deinit(gpa);
            self.numeric.deinit(gpa);
            self.planes.deinit(gpa);
            self.stage.deinit(gpa);
            self.unknowns.deinit(gpa);
            self.charges.deinit(gpa);
            self.clock.deinit(gpa);
            gpa.free(self.breakpoints);
            gpa.free(self.starts);
            gpa.free(self.held);
            gpa.free(self.lanes);
            gpa.free(self.iterations);
            gpa.free(self.flags[0].ptr[0 .. 2 * self.lane_count]);
            gpa.free(self.results);
            gpa.free(self.outcomes);
            gpa.free(self.orders);
            gpa.free(self.weights[0].ptr[0 .. 8 * self.lane_count]);
            gpa.free(self.jacobian_step);
            gpa.free(self.volts);
            gpa.free(self.dx.ptr[0 .. 4 * self.dx.len]);
            gpa.free(self.x);
            self.* = undefined;
        }

        /// The step-size planes, once, linearised at zero (`evaluate`,
        /// `stamp_linear`), with every source at zero as the base the
        /// sources are stamped over; then each lane's start point (its
        /// operating point's row, or its initial values), the charges there
        /// (`evaluate`) and the past of both quantities at rest there.
        fn start(self: *Self, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) void {
            const n: usize = context.system.unknown_count;
            const count = self.lane_count;
            const site = context.site;
            const unknowns = self.x[0 .. n * count];
            @memset(self.volts, 0);
            assert(std.mem.allEqual(f64, self.x, 0));
            assembly.linearize(.step_size, context.circuit, context.layout, &self.stage, self.x, context.pool, context.width, site);
            T.stampLinear(context.system, context.circuit, self.stage, &self.planes, self.volts, context.pool, context.width, site);
            @memcpy(self.base, self.planes.offset);
            for (0..count) |lane| {
                const row = table[lanes.parameterRow(lane)];
                for (0..n) |unknown| self.x[laneIndex(unknown, lane, count)] = switch (row.start) {
                    .operating_point => outcome.values[lanes.prerequisite(lane, 0).index() * n + unknown],
                    .initial => |values| values[unknown],
                };
            }
            assembly.seedLimits(context.circuit, context.layout, &self.stage, self.x, context.pool);
            assembly.linearize(.iteration, context.circuit, context.layout, &self.stage, self.x, context.pool, context.width, site);
            T.deviceCharges(context.system, self.stage, &self.planes, context.pool, context.width);
            T.charges(context.system, &self.planes, unknowns, self.dx, context.pool, context.width);
            self.charges.start(self.dx);
            self.unknowns.start(unknowns);
        }

        /// One attempt of every running lane, through the spine's stages.
        fn attempt(self: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void {
            const site = context.site;
            const lanes = self.lane_count;
            const weights: clock.Weights = .{ .current = self.weights[0], .previous = self.weights[1], .before = self.weights[2], .slope = self.weights[3] };

            const controlled = probe.begin(site.io);
            self.clock.propose(weights);
            @memset(self.weights[4], 0);
            const attempting: u64 = std.mem.countScalar(clock.Status, self.clock.status, .running);
            probe.end(controlled, site.io, site.ledger, site.worker, site.query, .step_control, attempting);

            self.stampStep(context);

            const assembled = probe.begin(site.io);
            const read: [4][]const f64 = .{ self.weights[1], self.weights[2], self.weights[3], self.weights[4] };
            integrate.companion.history(context.pool, context.width, read, self.charges.reads(), self.history[0]);
            integrate.companion.history(context.pool, context.width, read, self.unknowns.reads(), self.history[1]);
            probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, 2 * @as(u64, context.system.unknown_count) * lanes);

            try self.solve(gpa, context);
            self.judge(context);
            self.commit(context);
        }

        /// The companion's step-size plane when some lane's weight of `C`
        /// changed, and every source at each lane's attempt end
        /// (`stamp_linear`, its items the entries written).
        fn stampStep(self: *Self, context: Context(T)) void {
            const site = context.site;
            const lanes = self.lane_count;
            const stamping = probe.begin(site.io);
            var items: u64 = 0;
            if (!std.mem.eql(u8, std.mem.sliceAsBytes(self.stamped), std.mem.sliceAsBytes(self.weights[0]))) {
                T.stampCompanion(context.system, &self.planes, self.weights[0], self.jacobian_step, context.pool, context.width);
                @memcpy(self.stamped, self.weights[0]);
                items += self.jacobian_step.len;
            }
            const sources = context.circuit.voltage_sources;
            for (0..sources.volts.len) |source| {
                const parameters = sources.parameters[sources.parameter_starts[source]..];
                for (self.held, 0..) |held, lane| {
                    if (self.clock.status[lane] != .running) continue;
                    const shaped = waveform.value(sources.shapes[source], parameters, self.clock.target[lane]);
                    self.volts[laneIndex(source, lane, lanes)] = if (held.source == source) held.volts else shaped;
                }
            }
            T.stampSources(context.system, &self.planes, self.base, self.volts);
            items += self.volts.len;
            probe.end(stamping, site.io, site.ledger, site.worker, site.query, .stamp_linear, items);
        }

        /// Newton on every running lane of the attempt, each limited to `itl4`.
        fn solve(self: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void {
            const lanes = self.lane_count;
            const n = context.system.unknown_count;
            const unknowns = self.x[0 .. @as(usize, n) * lanes];
            const site = context.site;
            for (self.state.verdicts, self.clock.status, 0..) |*verdict, status, lane| {
                verdict.* = .converged;
                if (status == .running) self.state.restart(lane, context.accuracy.itl4);
            }
            assembly.seedLimits(context.circuit, context.layout, &self.stage, self.x, context.pool);
            const step: T.Companion = .{ .weights = self.weights[0], .jacobian_step = self.jacobian_step, .history = self.history[0] };
            for (0..context.accuracy.itl4) |_| {
                if (!self.state.running()) break;
                assembly.linearize(.iteration, context.circuit, context.layout, &self.stage, self.x, context.pool, context.width, site);
                T.assembleTransient(context.system, self.stage, &self.planes, unknowns, step, context.pool, context.width, site);

                const factored = probe.begin(site.io);
                const pairs = try direct.factor(context.linear, &self.numeric, self.planes.jacobian, context.accuracy, gpa, context.pool, context.width);
                self.state.fail(self.numeric.singular());
                probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);

                const solved = probe.begin(site.io);
                for (self.dx, self.planes.residual) |*entry, residual| entry.* = -residual;
                direct.solve(context.linear, &self.numeric, self.dx, context.pool, context.width);
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, lanes);

                const converged = probe.begin(site.io);
                const iterating: u64 = std.mem.countScalar(newton.Verdict, self.state.verdicts, .active);
                assembly.limitedLanes(context.circuit, context.layout, self.stage, self.state.limited);
                newton.accept(&self.state, unknowns, self.dx, context.system.voltage, .of(context.accuracy), context.pool, context.width);
                probe.end(converged, site.io, site.ledger, site.worker, site.query, .converge, iterating);
            }
            for (self.iterations, self.state.iterations, self.clock.status) |*total, taken, status| {
                if (status == .running) total.* += taken;
            }
        }

        /// The new point's charges and rates, the truncation bounds, and
        /// each lane's verdict (`step_control`, its items the lanes judged).
        fn judge(self: *Self, context: Context(T)) void {
            const lanes = self.lane_count;
            const n: usize = context.system.unknown_count;
            const site = context.site;
            const judged = probe.begin(site.io);
            T.charges(context.system, &self.planes, self.x[0 .. n * lanes], self.charges.at[0], context.pool, context.width);
            @memcpy(self.unknowns.at[0], self.x[0 .. n * lanes]);
            self.charges.rate(self.weights[0], self.history[0], context.pool, context.width);
            self.unknowns.rate(self.weights[0], self.history[1], context.pool, context.width);
            const history: integrate.policy.History = .{
                .charges = .{ self.charges.at[0], self.charges.at[1], self.charges.at[2], self.charges.at[3] },
                .rates = .{ self.charges.rates[0], self.charges.rates[1] },
                .steps = .{ self.clock.step, self.clock.taken[0], self.clock.taken[1] },
                .lane_count = lanes,
            };
            // A fixed grid reads no bound; backward Euler throughout runs only there.
            const method = self.lanes[0].method;
            if (method.order() == 2) {
                integrate.policy.bounds(method, self.clock.order, history, context.accuracy, self.bounds[0], context.pool, context.width);
                @memset(self.orders, 2);
                if (std.mem.findScalar(u8, self.clock.order, 1) != null) {
                    integrate.policy.bounds(method, self.orders, history, context.accuracy, self.bounds[1], context.pool, context.width);
                }
            }
            for (self.outcomes, self.state.verdicts, self.bounds[0], self.bounds[1]) |*outcome, verdict, bound, promoted| {
                outcome.* = .{ .converged = verdict == .converged, .bound = bound, .promoted = promoted };
            }
            self.clock.settle(self.outcomes, self.results);
            probe.end(judged, site.io, site.ledger, site.worker, site.query, .step_control, lanes);
        }

        /// The accepted lanes' past moved one point on, the rejected lanes'
        /// iterate set back to their accepted point (`commit_snapshot`, its
        /// items the bytes moved).
        fn commit(self: *Self, context: Context(T)) void {
            const site = context.site;
            const committed = probe.begin(site.io);
            for (self.results, self.flags[0], self.flags[1]) |result, *accepted, *rejected| {
                accepted.* = result == .accepted;
                rejected.* = result == .rejected;
            }
            self.charges.accept(self.flags[0]);
            self.unknowns.accept(self.flags[0]);
            self.unknowns.discard(self.flags[1], self.x);
            const moved = std.mem.countScalar(bool, self.flags[0], true) * 8 + std.mem.countScalar(bool, self.flags[1], true);
            probe.end(committed, site.io, site.ledger, site.worker, site.query, .commit_snapshot, moved * context.system.unknown_count * @sizeOf(f64));
        }

        /// Appends each lane flagged accepted in `results` (every lane when
        /// it is empty: the start) to its row's waveform: its time, then
        /// its unknowns (`output`, its items the bytes written).
        fn record(self: *Self, gpa: Allocator, lanes: registry.analysis.Lanes, outcome: registry.analysis.Outcome, results: []const clock.Result, site: assembly.Site) Allocator.Error!void {
            const recorded = probe.begin(site.io);
            const n = self.unknowns.at[1].len / self.lane_count;
            var bytes: u64 = 0;
            for (lanes.rows, 0..) |row, lane| {
                if (results.len > 0 and results[lane] != .accepted) continue;
                const points = &outcome.waveforms[row.index()].points;
                try points.ensureUnusedCapacity(gpa, n + 1);
                points.appendAssumeCapacity(self.clock.time[lane]);
                for (0..n) |unknown| points.appendAssumeCapacity(self.x[laneIndex(unknown, lane, self.lane_count)]);
                bytes += (n + 1) * @sizeOf(f64);
            }
            probe.end(recorded, site.io, site.ledger, site.worker, site.query, .output, bytes);
        }
    };
}

/// Every lane's breakpoints, in one allocation the caller owns: the edges
/// of each source's shape inside the lane's run (none for the source the
/// lane holds constant), merged within the lane's grid, then its end.
/// Lane `l`'s are at `[starts[l] .. starts[l + 1]]`.
fn breakpointsOf(gpa: Allocator, circuit: *const Circuit, lanes: registry.analysis.Lanes, table: []const Params, starts: []u32) Allocator.Error![]f64 {
    const sources = circuit.voltage_sources;
    var total: usize = 0;
    for (0..lanes.count()) |lane| {
        const row = table[lanes.parameterRow(lane)];
        for (0..sources.volts.len) |source| {
            if (row.source != .none and row.source.index() == source) continue;
            total += waveform.breakpoints(sources.shapes[source], sources.parameters[sources.parameter_starts[source]..], row.end, null);
        }
        total += 1;
    }
    const list = try gpa.alloc(f64, total);
    errdefer gpa.free(list);
    var next: u32 = 0;
    for (0..lanes.count()) |lane| {
        const row = table[lanes.parameterRow(lane)];
        starts[lane] = next;
        for (0..sources.volts.len) |source| {
            if (row.source != .none and row.source.index() == source) continue;
            next += waveform.breakpoints(sources.shapes[source], sources.parameters[sources.parameter_starts[source]..], row.end, list[next..]);
        }
        list[next] = row.end;
        next += 1;
        const own = list[starts[lane]..next];
        std.mem.sort(f64, own, {}, std.sort.asc(f64));
        next = starts[lane] + merge(own, integrate.policy.Grid.of(stepMax(row)).merge, row.end);
    }
    starts[lanes.count()] = next;
    assert(next <= total);
    return list;
}

/// A row's longest step: its own, else ngspice's `min(print_step, end /
/// 50)`; on a fixed grid the print step itself.
fn stepMax(row: Params) f64 {
    if (row.grid == .fixed) return row.print_step;
    return if (row.step_max > 0) row.step_max else @min(row.print_step, row.end / 50);
}

/// Merges breakpoints closer than `within` (keeping the later), drops any
/// past `end`, and keeps `end` itself last. Returns how many remain.
fn merge(list: []f64, within: f64, end: f64) u32 {
    var kept: u32 = 0;
    for (list) |time| {
        if (time > end) continue;
        if (kept > 0 and time - list[kept - 1] <= within) {
            list[kept - 1] = time;
            continue;
        }
        list[kept] = time;
        kept += 1;
    }
    assert(kept >= 1);
    assert(list[kept - 1] == end);
    return kept;
}
