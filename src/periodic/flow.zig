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
//! sensitivities, with each step's own factor (the Newton factor at the
//! converged point, which Newton's acceptance keeps): `(G + wC) X_(k+1) =
//! w C_k X_k + Q'_k`, `Q'_(k+1) = w C_(k+1) X_(k+1) - w C_k X_k - Q'_k`;
//! the period's column adds the weight's own derivative, `dw/dT = -w/T`.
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
//!     - `pub fn init(gpa: Allocator, context: anytype, lane_count: u32, steps: u32, columns: u32) Allocator.Error!Self`
//!     - `pub fn deinit(flow: *Self, gpa: Allocator) void`
//!     - `pub fn hold(flow: *Self, lane: usize, source: u32, volts: f64) void`
//!     - `pub fn period(flow: *Self, gpa: Allocator, context: anytype, starts: []const f64, periods: []const f64) Allocator.Error!void`
//!     - `pub fn point(flow: *const Self, step: usize) []const f64`
//!     - `pub fn sensitivity(flow: *const Self, column: usize, row: usize, lane: usize) f64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const solver = @import("solver");
const probe = @import("probe");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const Lanes = core.lanes.Lanes;
const direct = solver.linear.direct;
const newton = solver.nonlinear.newton;
const companion = solver.integrate.companion;
const gamma = solver.integrate.step_machine.gamma;
const waveform = core.circuit.waveform;

/// The share of `w (q_g - q_0)` that stands for the old rate in Gear-2's
/// history. With it Gear-2 over `(0, gamma h, h)` is the trapezoid's own
/// formula, `q'_1 = w (q_1 - q_g) - share w (q_g - q_0)`.
const opening_share: f64 = (1 - gamma) / 2;

/// Columns `carry` moves at once.
const column_block = 8;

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
        /// Every column's sensitivity `X`, its charges `C X`, and their rate
        /// `Q'`: `n` rows of each lane's columns side by side, the lanes of
        /// one solve on the lane's factor (`entryOf`).
        sensitivities: [3][]f64,
        /// The columns' right-hand sides in the same layout, and the solve's scratch.
        column_rhs: []f64,
        column_work: []f64,
        weights: []f64,
        times: []f64,
        held_volts: []f64,
        held: []u32,
        /// Newton iterations each lane ran over the period.
        iterations: []u32,
        /// Lanes a step's Newton solve did not converge in.
        failed: []bool,
        /// Whether each unknown's row holds a charge (a structural entry of `C`).
        charge_rows: []bool,
        base: []f64,
        volts: []f64,
        jacobian_step: []f64,
        stage: assembly.Stage,
        planes: T.Planes,
        numeric: direct.Numeric,
        state: newton.State,

        const Self = @This();

        /// Allocates a flow of `steps` steps a period over `lane_count`
        /// lanes carrying `columns` sensitivity columns, and stamps the
        /// step-size planes once. Caller owns it and must `deinit` it.
        /// Errors: `OutOfMemory`, with nothing left allocated.
        /// Asserts at least one step and lane and at most `n + 1` columns.
        pub fn init(gpa: Allocator, context: anytype, lane_count: u32, steps: u32, columns: u32) Allocator.Error!Self {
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
            const memory = try gpa.alloc(f64, (plane + lane_count) + (@as(usize, steps) + 1) * plane + 6 * plane + 5 * @as(usize, columns) * plane + 3 * @as(usize, lane_count));
            errdefer gpa.free(memory);
            var rest = memory;
            flow.x = take(&rest, plane + lane_count);
            flow.orbit = take(&rest, (@as(usize, steps) + 1) * plane);
            for (&flow.charges) |*charges| charges.* = take(&rest, plane);
            inline for (.{ "rate", "history", "rhs", "base" }) |field| @field(flow, field) = take(&rest, plane);
            for (&flow.sensitivities) |*sensitivities| sensitivities.* = take(&rest, @as(usize, columns) * plane);
            inline for (.{ "column_rhs", "column_work" }) |field| @field(flow, field) = take(&rest, @as(usize, columns) * plane);
            inline for (.{ "weights", "times", "held_volts" }) |field| @field(flow, field) = take(&rest, lane_count);
            assert(rest.len == 0);
            const counters = try gpa.alloc(u32, 2 * @as(usize, lane_count));
            errdefer gpa.free(counters);
            flow.held = counters[0..lane_count];
            flow.iterations = counters[lane_count..];
            const flags = try gpa.alloc(bool, lane_count + n);
            errdefer gpa.free(flags);
            flow.failed = flags[0..lane_count];
            flow.charge_rows = flags[lane_count..];
            flow.volts = try gpa.alloc(f64, context.circuit.voltage_sources.volts.len * lane_count);
            errdefer gpa.free(flow.volts);
            flow.jacobian_step = try gpa.alloc(f64, @as(usize, system.conductance.pattern.slotCount()) * lane_count);
            errdefer gpa.free(flow.jacobian_step);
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
            gpa.free(flow.jacobian_step);
            gpa.free(flow.volts);
            gpa.free(flow.failed.ptr[0 .. lanes + flow.charge_rows.len]);
            gpa.free(flow.held.ptr[0 .. 2 * @as(usize, lanes)]);
            gpa.free(flow.x.ptr[0 .. flow.x.len + flow.orbit.len + 6 * flow.rate.len + 5 * flow.column_rhs.len + 3 * @as(usize, lanes)]);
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
        /// `sensitivity(j, row, lane)` column `j` of `dx(T)`, and `failed`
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
            for (periods) |length| assert(length > 0);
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
            T.capacitance(system, flow.stage, &flow.planes, context.pool, context.width);
            T.deviceCharges(system, flow.stage, &flow.planes, context.pool, context.width);
            T.charges(system, &flow.planes, flow.x[0..plane], flow.charges[0], context.pool, context.width);
            for (0..n) |row| for (0..lanes) |lane| {
                const at = laneIndex(row, lane, lanes);
                flow.rate[at] = if (flow.charge_rows[row]) -flow.planes.residual[at] else 0;
            };
            flow.startSensitivities(context);
            @memcpy(flow.orbit[0..plane], flow.x[0..plane]);
            probe.end(started, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, flow.columns) * plane);

            for (0..flow.steps) |step| {
                if (step == 0) try flow.advance(gpa, context, periods, gamma, .opening);
                if (step == 1) flow.weigh(context, periods, 1);
                try flow.advance(gpa, context, periods, @floatFromInt(step + 1), .step);
                const kept = probe.begin(site.io);
                @memcpy(flow.orbit[(step + 1) * plane ..][0..plane], flow.x[0..plane]);
                probe.end(kept, site.io, site.ledger, site.worker, site.query, .commit_snapshot, plane * @sizeOf(f64));
            }
        }

        /// The orbit's point `step` (0 the start, `steps` the end), every lane.
        pub fn point(flow: *const Self, step: usize) []const f64 {
            assert(step <= flow.steps);
            const plane = flow.x.len - flow.lane_count;
            return flow.orbit[step * plane ..][0..plane];
        }

        /// Entry `row` of sensitivity column `column` of the end state on lane `lane`.
        pub fn sensitivity(flow: *const Self, column: usize, row: usize, lane: usize) f64 {
            return flow.sensitivities[0][flow.entryOf(row, lane, column)];
        }

        // ---- private ----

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
            T.capacitance(system, flow.stage, &flow.planes, context.pool, context.width);
            T.charges(system, &flow.planes, flow.x[0..plane], flow.charges[1], context.pool, context.width);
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

        /// Where column `column` of lane `lane` keeps its entry `row` in a
        /// plane of columns: a row's lanes adjacent, a lane's columns adjacent.
        inline fn entryOf(flow: *const Self, row: usize, lane: usize, column: usize) usize {
            return laneIndex(laneIndex(row, lane, flow.lane_count), column, flow.columns);
        }

        /// The columns at the start: `X = e_j`, `C X = C e_j`, `Q' = -G e_j`
        /// on the charge rows (the start's rate is `b - f(x)`); the
        /// period's column at zero.
        fn startSensitivities(flow: *Self, context: anytype) void {
            const n: usize = context.system.unknown_count;
            const lanes = flow.lane_count;
            const x, const cx, const rate = flow.sensitivities;
            @memset(x, 0);
            for (0..@min(n, flow.columns)) |j| for (0..lanes) |lane| {
                x[flow.entryOf(j, lane, j)] = 1;
            };
            if (flow.columns == 0) return;
            flow.applyColumns(context.system.capacitance.pattern, flow.planes.capacitance, x, cx, context);
            flow.applyColumns(context.system.conductance.pattern, flow.planes.jacobian, x, rate, context);
            // The period's column, its start zero, comes out zero like any other.
            for (flow.charge_rows, 0..) |holds, row| {
                const first = flow.entryOf(row, 0, 0);
                for (rate[first..][0 .. lanes * flow.columns]) |*value| value.* = if (holds) -value.* else 0;
            }
        }

        /// `y = A x` for every column of every lane, `A` each lane's own values.
        fn applyColumns(flow: *const Self, pattern: core.pattern.Pattern, values: []const f64, x: []const f64, y: []f64, context: anytype) void {
            if (flow.lane_count == 1) return solver.linear.applyShared(pattern, values, x, y, flow.columns, context.pool, context.width);
            @memset(y, 0);
            for (0..pattern.unknownCount()) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                for (0..flow.lane_count) |lane| {
                    const into = y[flow.entryOf(pattern.row_of[slot].index(), lane, 0)..][0..flow.columns];
                    const from = x[flow.entryOf(column, lane, 0)..][0..flow.columns];
                    for (into, from) |*sum, value| sum.* += values[laneIndex(slot, lane, flow.lane_count)] * value;
                }
            };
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
            for (0..context.accuracy.itl4) |_| {
                if (!flow.state.running()) break;
                assembly.linearize(.iteration, context.circuit, context.layout, &flow.stage, flow.x, context.pool, context.width, site);
                T.assembleTransient(system, flow.stage, &flow.planes, unknowns, step, context.pool, context.width, site);
                const factored = probe.begin(site.io);
                const pairs = try direct.factor(context.linear, &flow.numeric, .{ .jacobian = flow.planes.jacobian, .jacobian_step = flow.jacobian_step, .weights = flow.weights }, context.accuracy, gpa, context.pool, context.width);
                flow.state.fail(flow.numeric.singular());
                probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
                const solved = probe.begin(site.io);
                for (flow.rhs, flow.planes.residual) |*entry, residual| entry.* = -residual;
                try direct.solve(context.linear, &flow.numeric, flow.rhs, gpa, context.pool, context.width);
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, flow.lane_count);
                const converged = probe.begin(site.io);
                assembly.limitedLanes(context.circuit, context.layout, flow.stage, flow.state.limited);
                newton.accept(&flow.state, unknowns, flow.rhs, system.voltage, .of(context.accuracy), context.pool, context.width);
                probe.end(converged, site.io, site.ledger, site.worker, site.query, .converge, flow.lane_count);
            }
            for (flow.state.verdicts, flow.state.iterations, flow.iterations, flow.failed) |verdict, taken, *total, *failed| {
                total.* += taken;
                if (verdict != .converged) failed.* = true;
            }
        }

        /// Moves every sensitivity column one step on the step's factor
        /// (Newton's last, at the converged point) and `C` there; the
        /// derivative of the rate `advance` leaves after the same move.
        fn carry(flow: *Self, gpa: Allocator, context: anytype, periods: []const f64, move: Move) Allocator.Error!void {
            const n: usize = context.system.unknown_count;
            const lanes = flow.lane_count;
            const columns: usize = flow.columns;
            if (columns == 0) return;
            // An opening's rate is a share of `w (q_g - q_0)` and holds no old rate.
            const kept: f64, const share: f64 = switch (move) { .opening => .{ 0, opening_share }, .step => .{ 1, 1 } };
            const x, const cx, const rate = flow.sensitivities;
            for (0..n) |row| for (0..lanes) |lane| {
                const at = flow.entryOf(row, lane, 0);
                carryBefore(flow.column_rhs[at..][0..columns], cx[at..][0..columns], rate[at..][0..columns], flow.weights[lane], kept);
                // The period's column: `dw/dT (q_(k+1) - q_k)` moved to the right-hand
                // side, `dw/dT = -w/T` with the step `T / steps`.
                if (columns == n + 1) flow.column_rhs[at + n] += flow.periodTerm(periods, row, lane);
            };
            if (lanes == 1) {
                try direct.solveMany(context.linear, &flow.numeric, flow.column_rhs, flow.column_work, flow.columns, gpa, context.pool, context.width);
            } else for (0..columns) |j| {
                // Lanes with factors of their own: column after column, every lane's at once.
                for (0..n) |row| for (0..lanes) |lane| {
                    flow.rhs[laneIndex(row, lane, lanes)] = flow.column_rhs[flow.entryOf(row, lane, j)];
                };
                try direct.solve(context.linear, &flow.numeric, flow.rhs, gpa, context.pool, context.width);
                for (0..n) |row| for (0..lanes) |lane| {
                    flow.column_rhs[flow.entryOf(row, lane, j)] = flow.rhs[laneIndex(row, lane, lanes)];
                };
            }
            @memcpy(x, flow.column_rhs);
            flow.applyColumns(context.system.capacitance.pattern, flow.planes.capacitance, x, cx, context);
            // `Q'_(k+1) = w C X_(k+1) - (w C X_k + Q'_k)`, the old sum already in `rate`.
            for (0..n) |row| for (0..lanes) |lane| {
                const at = flow.entryOf(row, lane, 0);
                carryAfter(rate[at..][0..columns], cx[at..][0..columns], flow.weights[lane]);
                if (columns == n + 1) rate[at + n] -= flow.periodTerm(periods, row, lane);
                for (rate[at..][0..columns]) |*slope| slope.* *= share;
            };
        }

        /// `w/T (q_(k+1) - q_k)` at `row` on lane `lane`.
        inline fn periodTerm(flow: *const Self, periods: []const f64, row: usize, lane: usize) f64 {
            const at = laneIndex(row, lane, flow.lane_count);
            return flow.weights[lane] / periods[lane] * (flow.charges[1][at] - flow.charges[0][at]);
        }
    };
}

// ---- private ----

/// One row of `carry` before its solve: the columns' right-hand sides `w C X
/// + Q'`, and the old sum `-(w C X + kept Q')` left in `rate`.
fn carryBefore(rhs: []f64, charges: []const f64, rate: []f64, weight: f64, kept: f64) void {
    assert(charges.len == rhs.len and rate.len == rhs.len);
    var at: usize = 0;
    inline for (.{ column_block, 1 }) |W| while (at + W <= rhs.len) : (at += W) {
        const F = Lanes(f64, W);
        const charged = F.splat(weight) * F.load(charges, at);
        const slope = F.load(rate, at);
        F.store(rhs, at, charged + slope);
        F.store(rate, at, -(charged + F.splat(kept) * slope));
    };
}

/// One row of `carry` after its solve: `w C X` of the new point added.
fn carryAfter(rate: []f64, charges: []const f64, weight: f64) void {
    assert(charges.len == rate.len);
    var at: usize = 0;
    inline for (.{ column_block, 1 }) |W| while (at + W <= rate.len) : (at += W) {
        const F = Lanes(f64, W);
        F.store(rate, at, F.load(rate, at) + F.splat(weight) * F.load(charges, at));
    };
}
