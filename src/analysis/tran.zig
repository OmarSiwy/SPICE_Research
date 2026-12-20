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
//! or on fixed steps; source edges are landed by clipping. Under B5 (the
//! plan's `step_machine`) each step is TR-BDF2's two stages with its own
//! estimate, and the dense output of every accepted step is audited at its
//! Gauss points. A watched crossing is located on each accepted step's
//! dense output and settled by decision 6.12 after one device evaluation
//! there; there is no joint solve for the crossing time. A step's
//! spine, each stage one region: the attempt and its weights
//! (`step_control`); the companion's step-size plane when a lane's weight
//! changed, and the sources at the attempt's end (`stamp_linear`); the
//! attempt's history (`assemble`); Newton (`evaluate`, `assemble`,
//! `factor`, `solve`, `converge`); the new point's charges and its
//! truncation bound (`step_control`); crossings located (`events`) and
//! checked (`evaluate`, `assemble`); each lane's verdict (`step_control`);
//! B5's audit (`evaluate`, `assemble`); the accepted lanes' past moved, the
//! staged lanes' stage point kept and the rejected lanes' iterate restored
//! (`commit_snapshot`); and the accepted points recorded (`output`). The
//! symbolic factor is the topology's, replayed every iteration of every step.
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
//! - `pub const Crossing = struct`: a level a node's crossing of is an event.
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
const events = @import("events");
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

/// A level whose crossing by a node's voltage is an event: located on the
/// accepted step's dense output, checked by one device evaluation, and
/// settled by cutting the step there or landing a retry on it.
pub const Crossing = struct { node: core.circuit.NodeId, threshold: f64 };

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
    /// The crossings this lane watches; the caller owns them for the run.
    crossings: []const Crossing = &.{},
};

/// The most attempts one lane batch may take before a bug is assumed.
const attempts_max = 1 << 32;

/// The source a lane holds constant (`maxInt` for none), and its value.
const Held = struct { source: u32, volts: f64 };

/// Which side of its level a watched node was on at the lane's last
/// accepted point: the sign of `v - threshold`.
const Side = enum(i8) { below = -1, above = 1 };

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
        outcome.steps[row.index()] = .{
            .accepted = batch.clock.accepted[lane],
            .rejected = batch.clock.rejected[lane],
            .iterations = batch.iterations[lane],
            .events = batch.clock.events[lane],
            .audit = batch.audit[lane],
        };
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
        /// The dense output at each lane's `theta`, with ground: where a
        /// crossing is checked and the audit samples.
        interpolated: []f64,
        /// `-r`, then the Newton step once solved; then `C x~'` of a check.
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
        /// The attempt's weights per lane: of `C` and on each plane `Past.reads` gives.
        weights: [5][]f64,
        /// Each lane's bound at its order, at order 2, and B5's.
        bounds: [2][]f64,
        /// Where in its step each lane's crossing or audit sample lies.
        theta: []f64,
        /// The worst defect each lane's audit has seen; NaN without B5.
        audit: []f64,
        orders: []u8,
        outcomes: []clock.Outcome,
        results: []clock.Result,
        flags: [3][]bool,
        /// Newton iterations each lane has run.
        iterations: []u32,
        lanes: []clock.Lane,
        held: []Held,
        /// Lane `l`'s crossings, and the side of each at its last accepted point.
        crossings: []const []const Crossing,
        sides: []Side,
        side_starts: []u32,
        breakpoints: []f64,
        starts: []u32,
        clock: clock.Clock,
        charges: Past,
        unknowns: Past,
        ledger: integrate.defect.Ledger,
        stage: assembly.Stage,
        planes: T.Planes,
        numeric: direct.Numeric,
        state: newton.State,

        const Self = @This();

        /// Allocates the planes and sets each lane's run: its parameters,
        /// breakpoints and first step. Errors: `OutOfMemory`, with nothing
        /// left allocated.
        fn init(gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, table: []const Params) Allocator.Error!Self {
            const count = lanes.count();
            const n: usize = context.system.unknown_count;
            const plane = n * count;
            var self: Self = undefined;
            self.lane_count = count;
            const unknown_planes = try gpa.alloc(f64, 2 * (plane + count) + 7 * plane);
            errdefer gpa.free(unknown_planes);
            var rest = unknown_planes;
            inline for (.{ "x", "interpolated" }) |field| @field(self, field) = take(&rest, plane + count);
            inline for (.{ "dx", "base", "slope" }) |field| @field(self, field) = take(&rest, plane);
            for (&self.history) |*history| history.* = take(&rest, plane);
            for (&self.defects) |*defect| defect.* = take(&rest, plane);
            self.volts = try gpa.alloc(f64, context.circuit.voltage_sources.volts.len * count);
            errdefer gpa.free(self.volts);
            self.jacobian_step = try gpa.alloc(f64, @as(usize, context.system.conductance.pattern.slotCount()) * count);
            errdefer gpa.free(self.jacobian_step);
            const lane_columns = try gpa.alloc(f64, 10 * @as(usize, count));
            errdefer gpa.free(lane_columns);
            var columns = lane_columns;
            for (&self.weights) |*column| column.* = take(&columns, count);
            for (&self.bounds) |*column| column.* = take(&columns, count);
            inline for (.{ "stamped", "theta", "audit" }) |field| @field(self, field) = take(&columns, count);
            self.orders = try gpa.alloc(u8, count);
            errdefer gpa.free(self.orders);
            self.outcomes = try gpa.alloc(clock.Outcome, count);
            errdefer gpa.free(self.outcomes);
            self.results = try gpa.alloc(clock.Result, count);
            errdefer gpa.free(self.results);
            const flags = try gpa.alloc(bool, 3 * @as(usize, count));
            errdefer gpa.free(flags);
            self.flags = .{ flags[0..count], flags[count..][0..count], flags[2 * count ..] };
            self.iterations = try gpa.alloc(u32, count);
            errdefer gpa.free(self.iterations);
            self.lanes = try gpa.alloc(clock.Lane, count);
            errdefer gpa.free(self.lanes);
            self.held = try gpa.alloc(Held, count);
            errdefer gpa.free(self.held);
            const crossing_lists = try gpa.alloc([]const Crossing, count);
            errdefer gpa.free(crossing_lists);
            self.crossings = crossing_lists;
            self.side_starts = try gpa.alloc(u32, count + 1);
            errdefer gpa.free(self.side_starts);
            const runs = try gpa.alloc(events.breakpoints.Run, count);
            defer gpa.free(runs);
            self.side_starts[0] = 0;
            for (self.lanes, self.held, crossing_lists, runs, 0..) |*lane, *held, *watched, *run_of, index| {
                const row = table[lanes.parameterRow(index)];
                assert(row.end > 0);
                assert(row.print_step > 0);
                // One bound kernel serves the batch: its lanes share the method.
                assert(row.method == table[lanes.parameterRow(0)].method);
                if (row.source != .none) assert(row.source.index() < context.circuit.voltage_sources.volts.len);
                const kind: clock.Grid = if (context.integrator == .step_machine) .tr_bdf2 else row.grid;
                if (kind == .tr_bdf2) assert(row.grid == .ngspice);
                lane.* = .{ .end = row.end, .print_step = row.print_step, .grid = .of(stepMax(row)), .kind = kind, .method = row.method };
                held.* = .{ .source = if (row.source == .none) std.math.maxInt(u32) else row.source.index(), .volts = row.volts };
                watched.* = row.crossings;
                run_of.* = .{ .end = row.end, .merge = lane.grid.merge, .held = held.source };
                self.side_starts[index + 1] = self.side_starts[index] + @as(u32, @intCast(row.crossings.len));
            }
            self.sides = try gpa.alloc(Side, self.side_starts[count]);
            errdefer gpa.free(self.sides);
            self.starts = try gpa.alloc(u32, count + 1);
            errdefer gpa.free(self.starts);
            self.breakpoints = try events.breakpoints.gather(gpa, context.circuit, runs, self.starts);
            errdefer gpa.free(self.breakpoints);
            self.clock = try .init(gpa, self.lanes, self.breakpoints, self.starts);
            errdefer self.clock.deinit(gpa);
            self.charges = try .init(gpa, @intCast(n), count);
            errdefer self.charges.deinit(gpa);
            self.unknowns = try .init(gpa, @intCast(n), count);
            errdefer self.unknowns.deinit(gpa);
            self.ledger = try .init(gpa, @intCast(n), count);
            errdefer self.ledger.deinit(gpa);
            self.stage = try .init(gpa, context.circuit, context.layout, count);
            errdefer self.stage.deinit(gpa);
            self.planes = try .init(gpa, context.system, count);
            errdefer self.planes.deinit(gpa);
            self.numeric = try .init(gpa, context.linear, count);
            errdefer self.numeric.deinit(gpa);
            self.state = try .init(gpa, count, context.accuracy.itl4);
            @memset(self.iterations, 0);
            @memset(self.stamped, std.math.nan(f64));
            @memset(self.audit, if (context.integrator == .step_machine) 0 else std.math.nan(f64));
            @memset(self.x, 0);
            @memset(self.interpolated, 0);
            return self;
        }

        fn deinit(self: *Self, gpa: Allocator) void {
            self.state.deinit(gpa);
            self.numeric.deinit(gpa);
            self.planes.deinit(gpa);
            self.stage.deinit(gpa);
            self.ledger.deinit(gpa);
            self.unknowns.deinit(gpa);
            self.charges.deinit(gpa);
            self.clock.deinit(gpa);
            gpa.free(self.breakpoints);
            gpa.free(self.starts);
            gpa.free(self.sides);
            gpa.free(self.side_starts);
            gpa.free(self.crossings);
            gpa.free(self.held);
            gpa.free(self.lanes);
            gpa.free(self.iterations);
            gpa.free(self.flags[0].ptr[0 .. 3 * self.lane_count]);
            gpa.free(self.results);
            gpa.free(self.outcomes);
            gpa.free(self.orders);
            gpa.free(self.weights[0].ptr[0 .. 10 * self.lane_count]);
            gpa.free(self.jacobian_step);
            gpa.free(self.volts);
            gpa.free(self.x.ptr[0 .. 2 * self.x.len + 7 * self.dx.len]);
            self.* = undefined;
        }

        /// The step-size planes, once, linearised at zero (`evaluate`,
        /// `stamp_linear`), with every source at zero as the base the
        /// sources are stamped over; then each lane's start point (its
        /// operating point's row, or its initial values), the charges there
        /// (`evaluate`), the past of both quantities at rest there, and the
        /// side of each watched node.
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
                for (self.crossings[lane], self.sides[self.side_starts[lane]..self.side_starts[lane + 1]]) |crossing, *side| {
                    side.* = sideOf(self.x[laneIndex(crossing.node.index(), lane, count)], crossing.threshold);
                }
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
            const count = self.lane_count;
            const weights: clock.Weights = .{ .current = self.weights[0], .previous = self.weights[1], .before = self.weights[2], .slope = self.weights[3], .stage = self.weights[4] };

            const controlled = probe.begin(site.io);
            self.clock.propose(weights);
            const attempting: u64 = std.mem.countScalar(clock.Status, self.clock.status, .running);
            probe.end(controlled, site.io, site.ledger, site.worker, site.query, .step_control, attempting);

            const stamping = probe.begin(site.io);
            var items: u64 = self.volts.len;
            if (!std.mem.eql(u8, std.mem.sliceAsBytes(self.stamped), std.mem.sliceAsBytes(self.weights[0]))) {
                T.stampCompanion(context.system, &self.planes, self.weights[0], self.jacobian_step, context.pool, context.width);
                @memcpy(self.stamped, self.weights[0]);
                items += self.jacobian_step.len;
            }
            self.stampSources(context, self.clock.at);
            probe.end(stamping, site.io, site.ledger, site.worker, site.query, .stamp_linear, items);

            const assembled = probe.begin(site.io);
            const read: [4][]const f64 = .{ self.weights[1], self.weights[2], self.weights[3], self.weights[4] };
            integrate.companion.history(context.pool, context.width, read, self.charges.reads(), self.history[0]);
            integrate.companion.history(context.pool, context.width, read, self.unknowns.reads(), self.history[1]);
            probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, 2 * @as(u64, context.system.unknown_count) * count);

            try self.solve(gpa, context);
            self.measure(context);
            self.locate(context);
            const settled = probe.begin(site.io);
            self.clock.settle(self.outcomes, self.results);
            self.updateSides();
            probe.end(settled, site.io, site.ledger, site.worker, site.query, .step_control, attempting);
            if (context.integrator == .step_machine) self.audited(context);
            self.commit(context);
        }

        /// Every source's value per lane at `times[lane]` (the held source
        /// at its own value), stamped over the base offset.
        fn stampSources(self: *Self, context: Context(T), times: []const f64) void {
            const count = self.lane_count;
            const sources = context.circuit.voltage_sources;
            for (0..sources.volts.len) |source| {
                const parameters = sources.parameters[sources.parameter_starts[source]..];
                for (self.held, times, 0..) |held, time, lane| {
                    self.volts[laneIndex(source, lane, count)] = if (held.source == source) held.volts else waveform.value(sources.shapes[source], parameters, time);
                }
            }
            T.stampSources(context.system, &self.planes, self.base, self.volts);
        }

        /// Newton on every running lane of the attempt, each limited to `itl4`.
        fn solve(self: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void {
            const count = self.lane_count;
            const unknowns = self.x[0 .. @as(usize, context.system.unknown_count) * count];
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
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, count);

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

        /// The new point's charges and rates and each lane's bound: B5's
        /// at the end of its two stages, else ngspice's at the lane's order
        /// and, at order 1, at order 2 (`step_control`).
        fn measure(self: *Self, context: Context(T)) void {
            const count = self.lane_count;
            const n: usize = context.system.unknown_count;
            const site = context.site;
            const measured = probe.begin(site.io);
            T.charges(context.system, &self.planes, self.x[0 .. n * count], self.charges.at[0], context.pool, context.width);
            @memcpy(self.unknowns.at[0], self.x[0 .. n * count]);
            self.charges.rate(self.weights[0], self.history[0], context.pool, context.width);
            self.unknowns.rate(self.weights[0], self.history[1], context.pool, context.width);
            const method = self.lanes[0].method;
            if (context.integrator == .step_machine) {
                integrate.step_machine.bounds(.{
                    .charge_start = self.charges.at[1],
                    .charge_end = self.charges.at[0],
                    .rate_start = self.charges.rates[1],
                    .rate_stage = self.charges.stage_point[1],
                    .rate_end = self.charges.rates[0],
                    .steps = self.clock.step,
                }, context.accuracy, self.bounds[0], context.pool, context.width);
            } else if (method.order() == 2) {
                // A fixed grid reads no bound; backward Euler throughout runs only there.
                const history: integrate.policy.History = .{
                    .charges = .{ self.charges.at[0], self.charges.at[1], self.charges.at[2], self.charges.at[3] },
                    .rates = .{ self.charges.rates[0], self.charges.rates[1] },
                    .steps = .{ self.clock.step, self.clock.taken[0], self.clock.taken[1] },
                    .lane_count = count,
                };
                integrate.policy.bounds(method, self.clock.order, history, context.accuracy, self.bounds[0], context.pool, context.width);
                @memset(self.orders, 2);
                if (std.mem.findScalar(u8, self.clock.order, 1) != null) {
                    integrate.policy.bounds(method, self.orders, history, context.accuracy, self.bounds[1], context.pool, context.width);
                }
            }
            for (self.outcomes, self.state.verdicts, self.bounds[0], self.bounds[1]) |*outcome, verdict, bound, promoted| {
                outcome.* = .{ .converged = verdict == .converged, .bound = bound, .promoted = promoted };
            }
            probe.end(measured, site.io, site.ledger, site.worker, site.query, .step_control, count);
        }

        /// For each lane whose attempt ends a converged step and whose
        /// watched node changed side, the earliest crossing on the step's
        /// dense output (`events`), then one device evaluation there for
        /// every such lane: the residual within SPICE's tolerances cuts the
        /// step at the crossing, which becomes the step's new point;
        /// otherwise the step is rejected and its retry aimed at the
        /// crossing (decision 6.12, `events.locate.decide`).
        fn locate(self: *Self, context: Context(T)) void {
            const count = self.lane_count;
            const site = context.site;
            const located = probe.begin(site.io);
            var found: u64 = 0;
            const bounds_of = self.interpolant();
            for (self.outcomes, self.theta, 0..) |outcome, *theta, lane| {
                theta.* = 0;
                self.flags[2][lane] = false;
                const own = self.crossings[lane];
                const ending = self.clock.stage[lane] == 1 or self.lanes[lane].kind != .tr_bdf2;
                if (own.len == 0 or !outcome.converged or !ending or self.clock.target[lane] == self.clock.aimed[lane]) continue;
                var earliest: f64 = 2;
                for (own, self.sides[self.side_starts[lane]..self.side_starts[lane + 1]]) |crossing, side| {
                    const node = crossing.node.index();
                    if (sideOf(bounds_of.x_new[laneIndex(node, lane, count)], crossing.threshold) == side) continue;
                    const cubic = integrate.dense_output.cubicOf(bounds_of, node, lane, crossing.threshold);
                    if (cubic[0] == 0) continue;
                    if (events.locate.earliest(cubic)) |at| earliest = @min(earliest, at);
                }
                if (earliest > 1) continue;
                theta.* = earliest;
                self.flags[2][lane] = true;
                found += 1;
            }
            probe.end(located, site.io, site.ledger, site.worker, site.query, .events, found);
            if (found == 0) return;
            self.residualAt(context, self.theta, self.clock.time);
            for (self.flags[2], self.outcomes, self.theta, 0..) |checked, *outcome, theta, lane| {
                if (!checked) continue;
                const passed = self.within(context, lane);
                outcome.event = events.locate.decide(theta, passed);
                if (outcome.event == .cut) self.cutAt(context, lane);
            }
        }

        /// Whether lane `lane`'s residual at its `theta` is within SPICE's
        /// tolerances on every row: `reltol` of the larger of its static
        /// and dynamic parts plus `abstol` on a node's current (`vntol` on
        /// a branch's voltage), the Newton row test applied to KCL.
        fn within(self: *Self, context: Context(T), lane: usize) bool {
            const count = self.lane_count;
            for (context.system.voltage, 0..) |node, row| {
                const at = laneIndex(row, lane, count);
                const static = self.planes.residual[at];
                const dynamic = self.dx[at];
                const floor = if (node) context.accuracy.abstol else context.accuracy.vntol;
                if (!(@abs(static + dynamic) <= context.accuracy.reltol * @max(@abs(static), @abs(dynamic)) + floor)) return false;
            }
            return true;
        }

        /// Makes the dense output at lane `lane`'s `theta` its step's new
        /// point: the unknowns, their slopes, the charges and their rates.
        fn cutAt(self: *Self, context: Context(T), lane: usize) void {
            const count = self.lane_count;
            for (0..context.system.unknown_count) |row| {
                const at = laneIndex(row, lane, count);
                self.x[at] = self.interpolated[at];
                self.unknowns.at[0][at] = self.interpolated[at];
                self.unknowns.rates[0][at] = self.slope[at];
                self.charges.at[0][at] = self.defects[0][at];
                self.charges.rates[0][at] = self.dx[at];
            }
        }

        /// Each watched node's side at its lane's new accepted point, the
        /// cut point for a lane that cut its step.
        fn updateSides(self: *Self) void {
            const count = self.lane_count;
            for (self.results, 0..) |result, lane| {
                if (result != .accepted) continue;
                for (self.crossings[lane], self.sides[self.side_starts[lane]..self.side_starts[lane + 1]]) |crossing, *side| {
                    side.* = sideOf(self.x[laneIndex(crossing.node.index(), lane, count)], crossing.threshold);
                }
            }
        }

        /// The dense output at each lane's `theta` of its step from
        /// `starts[lane]` into `interpolated` and `slope`, and one device
        /// evaluation there (`evaluate`, `assemble`): the static residual
        /// `f` into `planes.residual`, the dynamic one `C x~'` into `dx`,
        /// and the charges into `defects[0]`.
        fn residualAt(self: *Self, context: Context(T), theta: []const f64, starts: []const f64) void {
            const count = self.lane_count;
            const n: usize = context.system.unknown_count;
            const site = context.site;
            const at = self.interpolated[0 .. n * count];
            integrate.dense_output.interpolate(self.interpolant(), theta, at, self.slope);
            for (self.defects[1][0..count], starts, self.clock.step, theta) |*time, first, step, fraction| time.* = first + fraction * step;
            self.stampSources(context, self.defects[1][0..count]);
            assembly.linearize(.iteration, context.circuit, context.layout, &self.stage, self.interpolated, context.pool, context.width, site);
            T.assemble(context.system, self.stage, &self.planes, at, context.pool, context.width, site);
            T.capacitance(context.system, self.stage, &self.planes, context.pool, context.width);
            solver.linear.apply(context.system.capacitance.pattern, self.planes.capacitance, self.slope, self.dx, count, context.pool, context.width);
            T.deviceCharges(context.system, self.stage, &self.planes, context.pool, context.width);
            T.charges(context.system, &self.planes, at, self.defects[0], context.pool, context.width);
        }

        /// The interpolant's ends: the last accepted point and the attempt's new one.
        fn interpolant(self: *const Self) integrate.dense_output.Ends {
            return .{ .x_old = self.unknowns.at[1], .x_new = self.unknowns.at[0], .rate_old = self.unknowns.rates[1], .rate_new = self.unknowns.rates[0], .step = self.clock.step };
        }

        /// B5's audit of every accepted step: the residual of its dense
        /// output at the two Gauss points, carried in the per-row ledger
        /// and its worst on a node row kept per lane.
        fn audited(self: *Self, context: Context(T)) void {
            const count = self.lane_count;
            if (std.mem.findScalar(clock.Result, self.results, .accepted) == null) return;
            var samples: [2][]f64 = undefined;
            // The step just accepted began a step before the lane's new time.
            for (self.bounds[1], self.clock.time, self.clock.taken[0]) |*first, now, step| first.* = now - step;
            for (integrate.defect.samples, 0..) |sample, k| {
                @memset(self.theta, sample);
                self.residualAt(context, self.theta, self.bounds[1]);
                samples[k] = self.history[k];
                for (samples[k], self.planes.residual, self.dx, 0..) |*defect, static, dynamic, index| {
                    const row = index / count;
                    const lane = index % count;
                    const counted = self.results[lane] == .accepted and context.system.voltage[row];
                    defect.* = if (counted) static + dynamic else 0;
                }
            }
            self.ledger.carry(self.clock.taken[0], samples[0], samples[1]);
            for (samples) |plane| {
                integrate.defect.worst(plane, count, self.theta);
                for (self.audit, self.theta) |*audit, sampled| audit.* = if (std.math.isNan(sampled)) sampled else @max(audit.*, sampled);
            }
        }

        /// The accepted lanes' past moved one point on, the staged lanes'
        /// stage point kept, the rejected lanes' iterate set back to their
        /// accepted point (`commit_snapshot`, its items the bytes moved).
        fn commit(self: *Self, context: Context(T)) void {
            const site = context.site;
            const committed = probe.begin(site.io);
            for (self.results, self.flags[0], self.flags[1], self.flags[2]) |result, *accepted, *rejected, *staged| {
                accepted.* = result == .accepted;
                rejected.* = result == .rejected;
                staged.* = result == .staged;
            }
            self.charges.accept(self.flags[0]);
            self.unknowns.accept(self.flags[0]);
            self.charges.stage(self.flags[2]);
            self.unknowns.stage(self.flags[2]);
            self.unknowns.discard(self.flags[1], self.x);
            var moved: u64 = 0;
            for (self.results) |result| moved += switch (result) {
                .idle => 0,
                .accepted => 8,
                .staged => 4,
                .rejected => 1,
            };
            probe.end(committed, site.io, site.ledger, site.worker, site.query, .commit_snapshot, moved * context.system.unknown_count * @sizeOf(f64));
        }

        /// Appends each lane flagged accepted in `results` (every lane when
        /// it is empty: the start) to its row's waveform, its time then its
        /// unknowns, and the time of an event it completed (`output`, its
        /// items the bytes written).
        fn record(self: *Self, gpa: Allocator, lanes: registry.analysis.Lanes, outcome: registry.analysis.Outcome, results: []const clock.Result, site: assembly.Site) Allocator.Error!void {
            const recorded = probe.begin(site.io);
            const n = self.dx.len / self.lane_count;
            var bytes: u64 = 0;
            for (lanes.rows, 0..) |row, lane| {
                if (results.len > 0 and results[lane] != .accepted) continue;
                const waveform_of = &outcome.waveforms[row.index()];
                try waveform_of.points.ensureUnusedCapacity(gpa, n + 1);
                waveform_of.points.appendAssumeCapacity(self.clock.time[lane]);
                for (0..n) |unknown| waveform_of.points.appendAssumeCapacity(self.x[laneIndex(unknown, lane, self.lane_count)]);
                if (!std.math.isNan(self.clock.event_time[lane])) try waveform_of.events.append(gpa, self.clock.event_time[lane]);
                bytes += (n + 1) * @sizeOf(f64);
            }
            probe.end(recorded, site.io, site.ledger, site.worker, site.query, .output, bytes);
        }
    };
}

/// A row's longest step: its own, else ngspice's `min(print_step, end /
/// 50)`; on a fixed grid the print step itself.
fn stepMax(row: Params) f64 {
    if (row.grid == .fixed) return row.print_step;
    return if (row.step_max > 0) row.step_max else @min(row.print_step, row.end / 50);
}

/// The side of `threshold` that `value` lies on; on it counts as above.
fn sideOf(value: f64, threshold: f64) Side {
    return if (value < threshold) .below else .above;
}

/// Takes the first `len` values of `rest`.
fn take(rest: *[]f64, len: usize) []f64 {
    assert(rest.len >= len);
    const taken = rest.*[0..len];
    rest.* = rest.*[len..];
    return taken;
}
