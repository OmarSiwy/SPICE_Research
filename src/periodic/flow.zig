//! The shooting flow: one period of the transient on a fixed grid, with
//! the derivatives of its end state. A lane batch's start states, periods
//! and step count in; per lane the orbit's points, the end state, the
//! monodromy matrix `M = dx(T)/dx(0)` (one column per unknown) and, for an
//! autonomous circuit, `dx(T)/dT` out. The trapezoid in charge form after
//! an opening step of TR-BDF2 (below), the
//! transient's own pieces (the technique's companion assembly, the device
//! stage, Newton's acceptance with limiting, the direct factor): each step
//! solves `f(x) - b(t) + w q(x) + h = 0` with `w = 2/h`, history `h = -w
//! q_k - q'_k` and rate `q'_(k+1) = w q_(k+1) + h`. The period starts from
//! the state alone: its rate is `b(0) - f(x(0))` on every row with a charge
//! (zero elsewhere), as the collection's `tran` starts, so the map `x(0) ->
//! x(T)` is a function of `x(0)` and its fixed point a periodic orbit of
//! the discrete flow. Its derivative is the same recursion on the
//! sensitivities, with each step's own factor (Newton's last, at the
//! point before its last step, which the orbit takes: SC10): `(G + wC) X_(k+1) =
//! w C_k X_k + Q'_k`, `Q'_(k+1) = w C_(k+1) X_(k+1) - w C_k X_k - Q'_k`;
//! the period's column adds the weight's own derivative, `dw/dT = -w/T`.
//! Where asked, every step's `X` is kept, so that shooting's last step, a
//! move of the start, moves the whole orbit and no other period is run (SC10).
//! The first step is TR-BDF2: the trapezoid to `gamma h`, then Gear-2 to
//! `h`, both of weight `w = 2 / (gamma h)`. The trapezoid alone multiplies
//! a mode much faster than the step, or the current of a capacitor across
//! a source, by -1 a step: over an even count that is a multiplier of 1 and
//! `M - I` has no inverse. Gear-2's rate reads the charges alone, so the
//! opening step forgets such a start; its error is the trapezoid's order.
//! Every lane steps with its own period and its own Newton solve, so its
//! bytes are its run alone.
//! Cites: circuit-sim-by-hand `analyses/08-shooting-pss-and-oscillators.md`
//! section 1 (M as the product of the step maps; "the factorisations are
//! those already computed during the transient") and `scripts/models.py`
//! `tran` (the start's rate `-f(x0)` on the charge rows); build brief 4.7
//! and docs/DECISIONS.md T2 and T4 (the transient's companion and planes).
//!
//! Contents:
//! - `pub fn Flow(comptime T: type) type`: one lane batch's flow on technique `T`.
//!     - `pub fn init(gpa: Allocator, context: anytype, lane_count: u32, steps: u32, columns: u32, kept: bool) Allocator.Error!Self`
//!     - `pub fn deinit(flow: *Self, gpa: Allocator) void`
//!     - `pub fn hold(flow: *Self, lane: usize, source: u32, volts: f64) void`
//!     - `pub fn period(flow: *Self, gpa: Allocator, context: anytype, starts: []const f64, periods: []const f64) Allocator.Error!void`
//!     - `pub fn moveBy(flow: *Self, by: []const f64) void`
//!     - `pub fn point(flow: *const Self, step: usize) []const f64`
//!     - `pub fn sensitivity(flow: *const Self, column: usize) []const f64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const solver = @import("solver");
const probe = @import("probe");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const direct = solver.linear.direct;
const newton = solver.nonlinear.newton;
const companion = solver.integrate.companion;
const published = solver.integrate.published;
const waveform = core.circuit.waveform;

/// TR-BDF2's stage point, as a share of the step: with it both stages weigh `C` alike.
const gamma: f64 = 2.0 - std.math.sqrt2;

/// The share of `w (q_g - q_0)` that stands for the old rate in Gear-2's
/// history. With it Gear-2 over `(0, gamma h, h)` is the trapezoid's own
/// formula, `q'_1 = w (q_1 - q_g) - share w (q_g - q_0)`.
const opening_share: f64 = (1 - gamma) / 2;

/// What one solve moves over: a whole step, or the trapezoid stage that
/// opens the first one, after which Gear-2 ends it.
const Move = enum { opening, step };

/// One lane batch's shooting flow on technique `T`. `context` names the
/// circuit, its layout, the technique's system, the linear solver's
/// symbolic part, the accuracy options, the pool, the width and the site,
/// as every analysis context does.
pub fn Flow(comptime T: type) type {
    return struct {
        lane_count: u32,
        steps: u32,
        /// Sensitivity columns: none, one per unknown, or one more for the period.
        columns: u32,
        /// The iterate: every unknown, then ground at zero.
        x: []f64,
        /// Every point of the period, `steps + 1` planes of `n` unknowns.
        orbit: []f64,
        charges: [2][]f64,
        rate: []f64,
        history: []f64,
        rhs: []f64,
        /// How far each lane's point moves past the one its last iteration was
        /// linearised at, with ground, and the charges that moves (`T.moveTo`).
        update: []f64,
        moved: []f64,
        /// Per column: the sensitivity `X`, its charges `C X`, and their rate `Q'`.
        sensitivities: []f64,
        /// Every column's `X` at every point of the period, `steps + 1` times
        /// `columns` planes; empty where they are not kept.
        paths: []f64,
        weights: []f64,
        times: []f64,
        held_volts: []f64,
        held: []u32,
        /// Newton iterations each lane ran over the period.
        iterations: []u32,
        /// Lanes a step's Newton solve did not converge in, and those the last one did.
        failed: []bool,
        settled: []bool,
        /// Whether each unknown's row holds a charge (a structural entry of `C`).
        charge_rows: []bool,
        base: []f64,
        volts: []f64,
        jacobian_step: []f64,
        /// What the balance of a lane's currents is worked out in.
        room: []f64,
        stage: assembly.Stage,
        planes: T.Planes,
        numeric: direct.Numeric,
        state: newton.State,

        const Self = @This();

        /// Allocates a flow of `steps` steps a period over `lane_count`
        /// lanes carrying `columns` sensitivity columns, `kept` at every step
        /// for `moveBy` or not (`steady.shooting.movedBy`), and stamps the
        /// step-size planes once. Caller owns it and must `deinit` it.
        /// Errors: `OutOfMemory`, with nothing left allocated.
        /// Asserts at least one step and lane and at most `n + 1` columns.
        pub fn init(gpa: Allocator, context: anytype, lane_count: u32, steps: u32, columns: u32, kept: bool) Allocator.Error!Self {
            const system = context.system;
            const n: usize = system.unknown_count;
            const plane = n * lane_count;
            assert(steps >= 1);
            assert(lane_count >= 1);
            assert(columns <= n + 1);
            var flow: Self = undefined;
            flow.lane_count = lane_count;
            flow.steps = steps;
            flow.columns = columns;
            const points: usize = if (kept) @as(usize, steps) + 1 else 0;
            const memory = try gpa.alloc(f64, 2 * (plane + lane_count) + (@as(usize, steps) + 1) * plane + 7 * plane + (3 + points) * columns * plane + 3 * @as(usize, lane_count));
            errdefer gpa.free(memory);
            var rest = memory;
            flow.x = take(&rest, plane + lane_count);
            flow.update = take(&rest, plane + lane_count);
            flow.orbit = take(&rest, (@as(usize, steps) + 1) * plane);
            for (&flow.charges) |*charges| charges.* = take(&rest, plane);
            inline for (.{ "rate", "history", "rhs", "base", "moved" }) |field| @field(flow, field) = take(&rest, plane);
            flow.sensitivities = take(&rest, 3 * @as(usize, columns) * plane);
            flow.paths = take(&rest, points * columns * plane);
            inline for (.{ "weights", "times", "held_volts" }) |field| @field(flow, field) = take(&rest, lane_count);
            assert(rest.len == 0);
            const counters = try gpa.alloc(u32, 2 * @as(usize, lane_count));
            errdefer gpa.free(counters);
            flow.held = counters[0..lane_count];
            flow.iterations = counters[lane_count..];
            const flags = try gpa.alloc(bool, 2 * @as(usize, lane_count) + n);
            errdefer gpa.free(flags);
            flow.failed = flags[0..lane_count];
            flow.settled = flags[lane_count..][0..lane_count];
            flow.charge_rows = flags[2 * @as(usize, lane_count) ..];
            flow.volts = try gpa.alloc(f64, context.circuit.voltage_sources.volts.len * lane_count);
            errdefer gpa.free(flow.volts);
            flow.jacobian_step = try gpa.alloc(f64, @as(usize, system.conductance.pattern.slotCount()) * lane_count);
            errdefer gpa.free(flow.jacobian_step);
            flow.room = try gpa.alloc(f64, solver.nonlinear.balance.roomOf(context));
            errdefer gpa.free(flow.room);
            flow.stage = try .init(gpa, context.circuit, context.layout, lane_count, .none);
            errdefer flow.stage.deinit(gpa);
            flow.planes = try .init(gpa, system, lane_count);
            errdefer flow.planes.deinit(gpa);
            flow.numeric = try .init(gpa, context.linear, lane_count);
            errdefer flow.numeric.deinit(gpa);
            flow.state = try .init(gpa, lane_count, context.accuracy.itl4);
            @memset(flow.held, std.math.maxInt(u32));
            @memset(flow.held_volts, 0);
            @memset(flow.charge_rows, false);
            const capacitance = system.capacitance.pattern;
            for (0..capacitance.slotCount()) |slot| flow.charge_rows[capacitance.row_of[slot].index()] = true;
            // The step-size planes once, at zero with every source at zero: the base
            // each step's sources are stamped over (DECISIONS T4).
            @memset(flow.x, 0);
            @memset(flow.volts, 0);
            assembly.linearize(.step_size, context.circuit, context.layout, &flow.stage, flow.x, context.pool, context.width, context.site);
            T.stampLinear(system, context.circuit, flow.stage, &flow.planes, flow.volts, context.pool, context.width, context.site);
            @memcpy(flow.base, flow.planes.offset);
            return flow;
        }

        /// Frees the flow with the `gpa` that `init` used.
        pub fn deinit(flow: *Self, gpa: Allocator) void {
            const lanes = flow.lane_count;
            flow.state.deinit(gpa);
            flow.numeric.deinit(gpa);
            flow.planes.deinit(gpa);
            flow.stage.deinit(gpa);
            gpa.free(flow.room);
            gpa.free(flow.jacobian_step);
            gpa.free(flow.volts);
            gpa.free(flow.failed.ptr[0 .. 2 * @as(usize, lanes) + flow.charge_rows.len]);
            gpa.free(flow.held.ptr[0 .. 2 * @as(usize, lanes)]);
            gpa.free(flow.x.ptr[0 .. 2 * flow.x.len + flow.orbit.len + 7 * flow.rate.len + flow.sensitivities.len + flow.paths.len + 3 * @as(usize, lanes)]);
            flow.* = undefined;
        }

        /// Holds voltage source `source` (a row of the source table) at
        /// `volts` on lane `lane`: a sweep's point. Asserts the lane exists.
        pub fn hold(flow: *Self, lane: usize, source: u32, volts: f64) void {
            assert(lane < flow.lane_count);
            flow.held[lane] = source;
            flow.held_volts[lane] = volts;
        }

        /// Integrates one period of `periods[lane]` seconds from every
        /// lane's start state (`starts`, one plane of `n` unknowns) and
        /// carries the sensitivity columns: column `j < n` starts at the
        /// unit vector `e_j`, column `n` (the period's) at zero. Afterwards
        /// `point(step)` is the orbit, `point(steps)` the end state,
        /// `sensitivity(j)` column `j` of `dx(T)` per lane, and `failed`
        /// the lanes whose step Newton did not converge. Errors:
        /// `OutOfMemory` (a sparse lane's fallback factor).
        /// Asserts one start plane and one positive period per lane.
        pub fn period(flow: *Self, gpa: Allocator, context: anytype, starts: []const f64, periods: []const f64) Allocator.Error!void {
            const system = context.system;
            const n: usize = system.unknown_count;
            const lanes = flow.lane_count;
            const plane = n * lanes;
            assert(starts.len == plane);
            assert(periods.len == lanes);
            if (std.debug.runtime_safety) for (periods) |length| assert(length > 0);
            const site = context.site;
            flow.weigh(context, periods, gamma);
            @memset(flow.iterations, 0);
            @memset(flow.failed, false);
            @memcpy(flow.x[0..plane], starts);
            @memset(flow.x[plane..], 0);

            // The start: `G`, `C`, the charges and the rate `b(0) - f` on the charge rows.
            @memset(flow.times, 0);
            flow.stampSources(context, site);
            assembly.seedLimits(context.circuit, context.layout, &flow.stage, flow.x, context.pool);
            assembly.linearize(.iteration, context.circuit, context.layout, &flow.stage, flow.x, context.pool, context.width, context.site);
            T.assemble(system, flow.stage, &flow.planes, flow.x[0..plane], context.pool, context.width, context.site);
            const started = probe.begin(site.io);
            T.capacitance(system, &flow.stage, &flow.planes, context.pool, context.width);
            T.charges(system, &flow.stage, &flow.planes, flow.x[0..plane], flow.charges[0], context.pool, context.width);
            for (0..n) |row| for (0..lanes) |lane| {
                const at = laneIndex(row, lane, lanes);
                flow.rate[at] = if (flow.charge_rows[row]) -flow.planes.residual[at] else 0;
            };
            flow.startSensitivities(context);
            flow.keep(0);
            probe.end(started, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, flow.columns) * plane);

            for (0..flow.steps) |step| {
                if (step == 0) try flow.advance(gpa, context, periods, gamma, .opening);
                if (step == 1) flow.weigh(context, periods, 1);
                try flow.advance(gpa, context, periods, @floatFromInt(step + 1), .step);
                const kept = probe.begin(site.io);
                flow.keep(step + 1);
                probe.end(kept, site.io, site.ledger, site.worker, site.query, .commit_snapshot, (plane + flow.paths.len / (@as(u64, flow.steps) + 1)) * @sizeOf(f64));
            }
        }

        /// Moves the last period's orbit with its start: `by` holds one plane
        /// of `n` unknowns by which each lane's start moves, then, with a
        /// period's column, by how much its period does. Every point moves
        /// along its own sensitivities; nothing is evaluated.
        /// Asserts one plane a column, and that the sensitivities were kept.
        pub fn moveBy(flow: *Self, by: []const f64) void {
            const lanes = flow.lane_count;
            const plane = flow.x.len - lanes;
            assert(by.len == @as(usize, flow.columns) * lanes);
            assert(flow.paths.len == (@as(usize, flow.steps) + 1) * flow.columns * plane);
            for (0..flow.steps + 1) |step| for (0..flow.columns) |j| {
                const slope = flow.paths[(step * flow.columns + j) * plane ..][0..plane];
                for (flow.orbit[step * plane ..][0..plane], slope, 0..) |*value, x, index| value.* += x * by[laneIndex(j, index % lanes, lanes)];
            };
        }

        /// The orbit's point `step` (0 the start, `steps` the end), every lane.
        pub fn point(flow: *const Self, step: usize) []const f64 {
            assert(step <= flow.steps);
            const plane = flow.x.len - flow.lane_count;
            return flow.orbit[step * plane ..][0..plane];
        }

        /// Sensitivity column `column` of the end state, every lane.
        pub fn sensitivity(flow: *const Self, column: usize) []const f64 {
            assert(column < flow.columns);
            const plane = flow.x.len - flow.lane_count;
            return flow.sensitivities[3 * column * plane ..][0..plane];
        }

        // ---- private ----

        /// Keeps the iterate and every column's `X` as the period's point `step`.
        fn keep(flow: *Self, step: usize) void {
            const plane = flow.x.len - flow.lane_count;
            @memcpy(flow.orbit[step * plane ..][0..plane], flow.x[0..plane]);
            if (flow.paths.len != 0) for (0..flow.columns) |j| @memcpy(flow.paths[(step * flow.columns + j) * plane ..][0..plane], flow.sensitivity(j));
        }

        /// Sets the weight `2 / (fraction h)` of every lane's step `h` and
        /// stamps the step-size plane with it (`stamp_linear`).
        fn weigh(flow: *Self, context: anytype, periods: []const f64, fraction: f64) void {
            assert(fraction > 0 and fraction <= 1);
            const site = context.site;
            const stamped = probe.begin(site.io);
            for (periods, flow.weights) |length, *weight| weight.* = 2 * @as(f64, @floatFromInt(flow.steps)) / (fraction * length);
            T.stampCompanion(context.system, &flow.planes, flow.weights, flow.jacobian_step, context.pool, context.width);
            probe.end(stamped, site.io, site.ledger, site.worker, site.query, .stamp_linear, flow.jacobian_step.len);
        }

        /// Solves for the point `position` steps into the period and moves
        /// the charges, the rate and every sensitivity column there.
        fn advance(flow: *Self, gpa: Allocator, context: anytype, periods: []const f64, position: f64, move: Move) Allocator.Error!void {
            const system = context.system;
            const site = context.site;
            const lanes = flow.lane_count;
            const plane = flow.x.len - lanes;
            assert(position > 0);
            for (flow.times, periods) |*time, length| time.* = position * length / @as(f64, @floatFromInt(flow.steps));
            flow.stampSources(context, site);
            // History `-w q_k - q'_k`: the trapezoid's previous and slope weights.
            const assembled = probe.begin(site.io);
            for (flow.history, flow.charges[0], flow.rate, 0..) |*h, charge, rate, at| h.* = -flow.weights[at % lanes] * charge - rate;
            probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, plane);
            try flow.solve(gpa, context);
            const measured = probe.begin(site.io);
            T.charges(system, &flow.stage, &flow.planes, flow.x[0..plane], flow.charges[1], context.pool, context.width);
            // The point after Newton's last step, its charges with it (DECISIONS SC10).
            for (flow.settled, flow.state.verdicts) |*moves, verdict| moves.* = verdict == .converged;
            published.stepsOf(flow.rhs, flow.settled, flow.update);
            T.moveTo(system, context.circuit, context.layout, &flow.stage, &flow.planes, flow.update, flow.x[0..plane], flow.charges[1], flow.moved, context.pool, context.width);
            switch (move) {
                .opening => for (flow.rate, flow.charges[1], flow.charges[0], 0..) |*rate, new, old, at| {
                    rate.* = opening_share * flow.weights[at % lanes] * (new - old);
                },
                .step => companion.rate(context.pool, context.width, flow.weights, flow.charges[1], flow.history, flow.rate),
            }
            probe.end(measured, site.io, site.ledger, site.worker, site.query, .step_control, lanes);
            const carried = probe.begin(site.io);
            try flow.carry(gpa, context, periods, move);
            std.mem.swap([]f64, &flow.charges[0], &flow.charges[1]);
            probe.end(carried, site.io, site.ledger, site.worker, site.query, .solve, @as(u64, flow.columns) * lanes);
        }

        /// Every source at each lane's time, over the base offset (`stamp_linear`).
        fn stampSources(flow: *Self, context: anytype, site: assembly.Site) void {
            const scope = probe.begin(site.io);
            const sources = context.circuit.voltage_sources;
            waveform.valuesAt(sources.shapes, sources.parameter_starts, sources.parameters, flow.times, flow.held, flow.held_volts, flow.volts);
            T.stampSources(context.system, &flow.planes, flow.base, flow.volts);
            probe.end(scope, site.io, site.ledger, site.worker, site.query, .stamp_linear, flow.volts.len);
        }

        /// Column `j`'s three planes: `X`, `C X`, `Q'`.
        fn planesOf(flow: *Self, j: usize) [3][]f64 {
            const plane = flow.x.len - flow.lane_count;
            const first = 3 * j * plane;
            return .{ flow.sensitivities[first..][0..plane], flow.sensitivities[first + plane ..][0..plane], flow.sensitivities[first + 2 * plane ..][0..plane] };
        }

        /// The columns at the start: `X = e_j`, `C X = C e_j`, `Q' = -G e_j`
        /// on the charge rows (the start's rate is `b - f(x)`); the
        /// period's column at zero.
        fn startSensitivities(flow: *Self, context: anytype) void {
            const n: usize = context.system.unknown_count;
            const lanes = flow.lane_count;
            for (0..flow.columns) |j| {
                const planes = flow.planesOf(j);
                @memset(planes[0], 0);
                if (j == n) {
                    @memset(planes[1], 0);
                    @memset(planes[2], 0);
                    continue;
                }
                for (0..lanes) |lane| planes[0][laneIndex(j, lane, lanes)] = 1;
                solver.linear.apply(context.system.capacitance.pattern, flow.planes.capacitance, planes[0], planes[1], lanes, context.pool, context.width);
                solver.linear.apply(context.system.conductance.pattern, flow.planes.jacobian, planes[0], planes[2], lanes, context.pool, context.width);
                for (planes[2], 0..) |*rate, at| rate.* = if (flow.charge_rows[at / lanes]) -rate.* else 0;
            }
        }

        /// One step's Newton solve on every lane, each limited to `itl4`,
        /// from the last point; a lane that does not converge is marked failed.
        fn solve(flow: *Self, gpa: Allocator, context: anytype) Allocator.Error!void {
            const system = context.system;
            const site = context.site;
            const plane = flow.x.len - flow.lane_count;
            const unknowns = flow.x[0..plane];
            const restarted = probe.begin(site.io);
            for (flow.state.verdicts, 0..) |*verdict, lane| {
                verdict.* = .converged;
                flow.state.restart(lane, context.accuracy.itl4);
            }
            assembly.seedLimits(context.circuit, context.layout, &flow.stage, flow.x, context.pool);
            probe.end(restarted, site.io, site.ledger, site.worker, site.query, .step_control, flow.lane_count);
            const step: T.Companion = .{ .weights = flow.weights, .jacobian_step = flow.jacobian_step, .history = flow.history };
            for (0..context.accuracy.itl4) |iteration| {
                if (!flow.state.running()) break;
                assembly.linearize(.iteration, context.circuit, context.layout, &flow.stage, flow.x, context.pool, context.width, site);
                T.assembleTransient(system, &flow.stage, &flow.planes, unknowns, step, context.pool, context.width, site);
                const factored = probe.begin(site.io);
                const pairs = try direct.factor(context.linear, &flow.numeric, .{ .jacobian = flow.planes.jacobian, .jacobian_step = flow.jacobian_step, .weights = flow.weights }, context.accuracy, gpa, context.pool, context.width);
                flow.state.fail(flow.numeric.singular());
                probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
                const solved = probe.begin(site.io);
                for (flow.rhs, flow.planes.residual) |*entry, residual| entry.* = -residual;
                try direct.solve(context.linear, &flow.numeric, flow.rhs, gpa, context.pool, context.width);
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, flow.lane_count);
                const converged = probe.begin(site.io);
                assembly.limitedLanes(context.circuit, context.layout, &flow.stage, flow.state.limited);
                newton.accept(&flow.state, unknowns, flow.rhs, system.voltage, .of(context.accuracy), context.pool, context.width);
                flow.refuseUnbalanced(context, @intCast(iteration + 1));
                probe.end(converged, site.io, site.ledger, site.worker, site.query, .converge, flow.lane_count);
            }
            for (flow.state.verdicts, flow.state.iterations, flow.iterations, flow.failed) |verdict, taken, *total, *failed| {
                total.* += taken;
                if (verdict != .converged) failed.* = true;
            }
        }

        /// Takes back the acceptance of every lane that converged in iteration
        /// `iteration` at a point where some row does not balance (DECISIONS
        /// C12): a period starts where shooting puts it, and the devices are
        /// limited from there. Such a lane takes its step and goes on.
        fn refuseUnbalanced(flow: *Self, context: anytype, iteration: u16) void {
            const lanes = flow.lane_count;
            for (flow.state.verdicts, flow.state.iterations, 0..) |verdict, taken, lane| {
                if (verdict != .converged or taken != iteration) continue;
                if (solver.nonlinear.balance.missing(flow.room, context, .{ .lanes = lanes, .x = flow.x, .planes = &flow.planes, .cells = flow.stage.cells, .residual = flow.planes.residual }, lane) == null) continue;
                flow.state.refuse(lane);
                for (0..context.system.unknown_count) |unknown| flow.x[laneIndex(unknown, lane, lanes)] += flow.rhs[laneIndex(unknown, lane, lanes)];
            }
        }

        /// Moves every sensitivity column one step on the step's factor
        /// (Newton's last) and `C` where it was linearised; the
        /// derivative of the rate `advance` leaves after the same move.
        fn carry(flow: *Self, gpa: Allocator, context: anytype, periods: []const f64, move: Move) Allocator.Error!void {
            const n: usize = context.system.unknown_count;
            const lanes = flow.lane_count;
            // An opening's rate is a share of `w (q_g - q_0)` and holds no old rate.
            const kept: f64, const share: f64 = switch (move) { .opening => .{ 0, opening_share }, .step => .{ 1, 1 } };
            for (0..flow.columns) |j| {
                const x, const cx, const rate = flow.planesOf(j);
                for (flow.rhs, cx, rate, 0..) |*b, charge, slope, at| b.* = flow.weights[at % lanes] * charge + slope;
                // The period's column: `dw/dT (q_(k+1) - q_k)` moved to the right-hand
                // side, `dw/dT = -w/T` with the step `T / steps`.
                if (j == n) for (flow.rhs, flow.charges[1], flow.charges[0], 0..) |*b, new, old, at| {
                    b.* += flow.weights[at % lanes] / periods[at % lanes] * (new - old);
                };
                try direct.solve(context.linear, &flow.numeric, flow.rhs, gpa, context.pool, context.width);
                @memcpy(x, flow.rhs);
                // `Q'_(k+1) = w C X_(k+1) - (w C X_k + Q'_k)`, the old sum still in `rate + w cx`.
                for (rate, cx, 0..) |*slope, charge, at| slope.* = -(flow.weights[at % lanes] * charge + kept * slope.*);
                solver.linear.apply(context.system.capacitance.pattern, flow.planes.capacitance, x, cx, lanes, context.pool, context.width);
                for (rate, cx, 0..) |*slope, charge, at| slope.* += flow.weights[at % lanes] * charge;
                if (j == n) for (rate, flow.charges[1], flow.charges[0], 0..) |*slope, new, old, at| {
                    slope.* -= flow.weights[at % lanes] / periods[at % lanes] * (new - old);
                };
                for (rate) |*slope| slope.* *= share;
            }
        }
    };
}
