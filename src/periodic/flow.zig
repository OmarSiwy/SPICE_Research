//! The shooting flow: one period of the transient on a fixed grid, and how
//! its end moves with its start. A lane batch's start states, periods
//! and step count in; per lane the orbit's points, the end state, and
//! products with the period map `M = dx(T)/dx(0)` and, for an
//! autonomous circuit, `dx(T)/dT` out. The trapezoid in charge form after
//! an opening step of TR-BDF2 (below), the
//! transient's own pieces (the technique's companion assembly, the device
//! stage, Newton's acceptance with limiting, the direct factor): each step
//! solves `f(x) - b(t) + w q(x) + h = 0` with `w = 2/h`, history `h = -w
//! q_k - q'_k` and rate `q'_(k+1) = w q_(k+1) + h`. The period starts from
//! the state alone: its rate is `b(0) - f(x(0))` on every row with a charge
//! (zero elsewhere), as the collection's `tran` starts, so the map `x(0) ->
//! x(T)` is a function of `x(0)` and its fixed point a periodic orbit of
//! the discrete flow. Where asked, every solve of the period keeps its
//! matrix (Newton's last, at the point before its last step, which the orbit
//! takes: SC10) and its `C`, and the period ends with all of them factored, the lanes of
//! one replay. How a small move `X_0` of the start goes on is then the same
//! recursion, one solve a step: `(G + wC) X_(k+1) = w C_k X_k + Q'_k`,
//! `Q'_(k+1) = w C_(k+1) X_(k+1) - w C_k X_k - Q'_k`; a move of the period adds
//! the weight's own derivative, `dw/dT = -w/T`. The same sweep moves the whole
//! orbit with shooting's last step, and no other period is run (SC10, P17).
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
//!     - `pub fn init(gpa: Allocator, context: anytype, lane_count: u32, steps: u32, mapped: bool) Allocator.Error!Self`
//!     - `pub fn deinit(flow: *Self, gpa: Allocator) void`
//!     - `pub fn hold(flow: *Self, lane: usize, source: u32, volts: f64) void`
//!     - `pub fn period(flow: *Self, gpa: Allocator, context: anytype, starts: []const f64, periods: []const f64) Allocator.Error!void`
//!     - `pub fn carry(flow: *Self, context: anytype, periods: []const f64, by: []const f64, stretch: []const f64, moves: bool) []const f64`
//!     - `pub fn point(flow: *const Self, step: usize) []const f64`
//!     - `pub fn growing(flow: *const Self, gpa: Allocator, context: anytype, lane: usize, length: f64, autonomous: bool) Allocator.Error!lasting.Found`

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
const sparse_lu = solver.linear.sparse_lu;
const newton = solver.nonlinear.newton;
const companion = solver.integrate.companion;
const published = solver.integrate.published;
const waveform = core.circuit.waveform;
const ahead = @import("ahead.zig");
const lasting = @import("lasting.zig");
const oneway = @import("oneway.zig");

/// TR-BDF2's stage point, as a share of the step: with it both stages weigh `C` alike.
const gamma: f64 = 2.0 - std.math.sqrt2;

/// The share of `w (q_g - q_0)` that stands for the old rate in Gear-2's
/// history. With it Gear-2 over `(0, gamma h, h)` is the trapezoid's own
/// formula, `q'_1 = w (q_1 - q_g) - share w (q_g - q_0)`.
const opening_share: f64 = (1 - gamma) / 2;

/// One lane batch's shooting flow on technique `T`. `context` names the
/// circuit, its layout, the technique's system, the linear solver's
/// symbolic part, the accuracy options, the pool, the width and the site,
/// as every analysis context does.
pub fn Flow(comptime T: type) type {
    return struct {
        lane_count: u32,
        steps: u32,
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
        map: ?Map = null,
        /// Whether a step's Newton begins at the point its run foretells (`ahead.zig`), where its first iteration may be the last, and not
        /// at the last point. For a flow of one lane, to be set before a period.
        foretells: bool = false,

        const Self = @This();

        /// What `carry` reads of the last period.
        const Map = struct {
            /// Whether the matrix hangs on the step's weight alone: two for the period, else one a solve.
            linear: bool,
            memory: []f64,
            /// Each matrix the period was solved with, `[slot * lanes + placeOf(at) * lane_count + lane]`, and their factors.
            matrices: []f64,
            numeric: sparse_lu.Numeric,
            /// A right-hand side beside the others', as a lane's solve reads it.
            sides: []f64,
            /// `G` at the start, `C` there and then at each matrix, one plane after the other.
            conductance: []f64,
            capacitances: []f64,
            /// The charge each solve moved, a plane a solve.
            changes: []f64,
            /// The weights of the past in a solve: of the charges, of `changes` and of the rate.
            pulls: [3][]f64,

            /// Where the matrix of the period's solve `at` lies: a linear circuit's first two solves weigh `C` alike, and all others do.
            fn placeOf(map: Map, at: usize) usize {
                return if (map.linear) @min(at / 2, 1) else at;
            }
        };

        /// Allocates a flow of `steps` steps a period over `lane_count`
        /// lanes, `mapped` where `carry` will be asked for, and stamps the
        /// step-size planes once. Caller owns it and must `deinit` it.
        /// Errors: `OutOfMemory`, with nothing left allocated.
        /// Asserts at least one step and lane.
        pub fn init(gpa: Allocator, context: anytype, lane_count: u32, steps: u32, mapped: bool) Allocator.Error!Self {
            const system = context.system;
            const n: usize = system.unknown_count;
            const plane = n * lane_count;
            assert(steps >= 1);
            assert(lane_count >= 1);
            var flow: Self = undefined;
            flow.lane_count = lane_count;
            flow.steps = steps;
            flow.foretells = false;
            const memory = try gpa.alloc(f64, 2 * (plane + lane_count) + (@as(usize, steps) + 1) * plane + 7 * plane + 3 * @as(usize, lane_count));
            errdefer gpa.free(memory);
            var rest = memory;
            flow.x = take(&rest, plane + lane_count);
            flow.update = take(&rest, plane + lane_count);
            flow.orbit = take(&rest, (@as(usize, steps) + 1) * plane);
            for (&flow.charges) |*charges| charges.* = take(&rest, plane);
            inline for (.{ "rate", "history", "rhs", "base", "moved" }) |field| @field(flow, field) = take(&rest, plane);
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
            flow.map = if (mapped) try mapOf(gpa, context, lane_count, steps) else null;
            errdefer if (flow.map) |*map| {
                map.numeric.deinit(gpa);
                gpa.free(map.memory);
            };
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
            if (flow.map) |*map| {
                map.numeric.deinit(gpa);
                gpa.free(map.memory);
            }
            flow.numeric.deinit(gpa);
            flow.planes.deinit(gpa);
            flow.stage.deinit(gpa);
            gpa.free(flow.room);
            gpa.free(flow.jacobian_step);
            gpa.free(flow.volts);
            gpa.free(flow.failed.ptr[0 .. 2 * @as(usize, lanes) + flow.charge_rows.len]);
            gpa.free(flow.held.ptr[0 .. 2 * @as(usize, lanes)]);
            gpa.free(flow.x.ptr[0 .. 2 * flow.x.len + flow.orbit.len + 7 * flow.rate.len + 3 * @as(usize, lanes)]);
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
        /// lane's start state (`starts`, one plane of `n` unknowns). Afterwards
        /// `point(step)` is the orbit, `point(steps)` the end state, and `failed`
        /// the lanes whose step Newton did not converge; a mapped flow is ready
        /// for `carry`. Errors: `OutOfMemory` (a sparse lane's fallback factor).
        /// Asserts one start plane and one positive period per lane.
        pub fn period(flow: *Self, gpa: Allocator, context: anytype, starts: []const f64, periods: []const f64) Allocator.Error!void {
            const system = context.system;
            const n: usize = system.unknown_count;
            const lanes = flow.lane_count;
            const plane = n * lanes;
            assert(starts.len == plane);
            assert(periods.len == lanes);
            assert(!flow.foretells or lanes == 1);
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
            const started = probe.begin(site.io, site.ledger);
            T.capacitance(system, &flow.stage, &flow.planes, context.pool, context.width);
            T.charges(system, &flow.stage, &flow.planes, flow.x[0..plane], flow.charges[0], context.pool, context.width);
            for (0..n) |row| for (0..lanes) |lane| {
                const at = laneIndex(row, lane, lanes);
                flow.rate[at] = if (flow.charge_rows[row]) -flow.planes.residual[at] else 0;
            };
            if (flow.map) |*map| {
                @memcpy(map.conductance, flow.planes.jacobian);
                @memcpy(map.capacitances[0..flow.planes.capacitance.len], flow.planes.capacitance);
            }
            @memcpy(flow.orbit[0..plane], flow.x[0..plane]);
            probe.end(started, site.io, site.ledger, site.worker, site.query, .assemble, plane);

            for (0..@as(usize, flow.steps) + 1) |at| {
                if (at == 2) flow.weigh(context, periods, 1);
                try flow.advance(gpa, context, periods, at);
                if (at == 0) continue;
                const kept = probe.begin(site.io, site.ledger);
                @memcpy(flow.orbit[at * plane ..][0..plane], flow.x[0..plane]);
                probe.end(kept, site.io, site.ledger, site.worker, site.query, .commit_snapshot, plane * @sizeOf(f64));
            }
            if (flow.map) |*map| {
                const factored = probe.begin(site.io, site.ledger);
                const pairs = try sparse_lu.factor(context.linear.member.sparse_lu.symbolic, &map.numeric, map.matrices, .of(context.accuracy), gpa, context.pool, context.width);
                probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
            }
        }

        /// Where the last period's end goes when its start goes by `by`, one plane
        /// of `n` unknowns, and lane `l`'s period by `stretch[l]` of itself:
        /// `M by + T dx(T)/dT stretch`, to first order. One sweep through the period, a
        /// solve a step. With `moves` every point of the orbit goes along.
        /// The result is the flow's until its next call. Allocates nothing.
        /// Asserts a mapped flow, the periods of its last `period` and the sizes.
        pub fn carry(flow: *Self, context: anytype, periods: []const f64, by: []const f64, stretch: []const f64, moves: bool) []const f64 {
            const capacitance = context.system.capacitance.pattern;
            const map = &flow.map.?;
            const lanes = flow.lane_count;
            const plane = flow.x.len - lanes;
            const c_plane = flow.planes.capacitance.len;
            assert(by.len == plane and stretch.len == lanes and periods.len == lanes);
            const site = context.site;
            const carried = probe.begin(site.io, site.ledger);
            // The start: the charge `C by` and the rate `-G by` on the charge rows.
            solver.linear.apply(capacitance, map.capacitances[0..c_plane], by, flow.charges[0], lanes, context.pool, context.width);
            solver.linear.apply(context.system.conductance.pattern, map.conductance, by, flow.rate, lanes, context.pool, context.width);
            for (flow.charge_rows, 0..) |has, row| for (flow.rate[row * lanes ..][0..lanes]) |*rate| {
                rate.* = if (has) -rate.* else 0;
            };
            if (moves) add(flow.orbit[0..plane], by);
            for (0..@as(usize, flow.steps) + 1) |at| {
                if (at == 0 or at == 2) for (periods, stretch, flow.weights, map.pulls[0], map.pulls[1]) |length, share, *weight, *of_charge, *of_change| {
                    weight.* = flow.weightOf(length, if (at == 0) gamma else 1);
                    of_charge.* = -weight.*;
                    of_change.* = -weight.* * share;
                };
                const place = map.placeOf(at);
                const change = map.changes[at * plane ..][0..plane];
                companion.history(context.pool, context.width, .{ map.pulls[0], map.pulls[1], map.pulls[2] }, .{ flow.charges[0], change, flow.rate }, flow.history);
                flow.solveAt(place);
                solver.linear.apply(capacitance, map.capacitances[(place + 1) * c_plane ..][0..c_plane], flow.rhs, flow.charges[1], lanes, context.pool, context.width);
                if (at == 0) {
                    for (flow.rate, flow.charges[1], flow.charges[0], change, 0..) |*rate, new, old, moved, index| rate.* = opening_share * flow.weights[index % lanes] * (new - old - stretch[index % lanes] * moved);
                } else companion.rate(context.pool, context.width, flow.weights, flow.charges[1], flow.history, flow.rate);
                std.mem.swap([]f64, &flow.charges[0], &flow.charges[1]);
                if (moves and at > 0) add(flow.orbit[at * plane ..][0..plane], flow.rhs);
            }
            probe.end(carried, site.io, site.ledger, site.worker, site.query, .solve, (@as(u64, flow.steps) + 1) * lanes);
            return flow.rhs;
        }

        /// The orbit's point `step` (0 the start, `steps` the end), every lane.
        pub fn point(flow: *const Self, step: usize) []const f64 {
            assert(step <= flow.steps);
            const plane = flow.x.len - flow.lane_count;
            return flow.orbit[step * plane ..][0..plane];
        }

        /// The push that grows about lane `lane`'s last `period`, `length` seconds long, or null where it lasts, as far as its steps tell (`lasting.zig`): by the
        /// factors that `carry` reads, the opening one, of a step shorter by its share, among them. Nothing is sent through a circuit whose mean leaves no way back. Errors: `OutOfMemory`. Asserts a mapped flow.
        pub fn growing(flow: *const Self, gpa: Allocator, context: anytype, lane: usize, length: f64, autonomous: bool) Allocator.Error!lasting.Found {
            const map = &flow.map.?;
            assert(lane < flow.lane_count);
            const c_plane = flow.planes.capacitance.len;
            // The stage before the first step has a matrix of its own, which a linear circuit's first step shares.
            const first = map.placeOf(1);
            const last = map.placeOf(flow.steps);
            // The mean over the steps of one length, all but the first where there are others.
            const slots = context.system.capacitance_slots;
            const g = flow.planes.jacobian.len / flow.lane_count;
            const mean = try gpa.alloc(f64, g + slots.len);
            defer gpa.free(mean);
            @memset(mean, 0);
            const from = @min(first + 1, last);
            const share = 1 / @as(f64, @floatFromInt(last + 1 - from));
            const weight = flow.weightOf(length, if (last == first) gamma else 1);
            for (mean[0..g], 0..) |*sum, slot| for (from..last + 1) |place| {
                sum.* += share * map.matrices[laneIndex(slot, place * flow.lane_count + lane, map.numeric.lane_count)];
            };
            for (mean[g..], slots, 0..) |*sum, slot, entry| {
                for (from..last + 1) |place| sum.* += share * map.capacitances[(place + 1) * c_plane + laneIndex(entry, lane, flow.lane_count)];
                const weighed = weight * sum.*;
                // What a matrix holds of `C` alone leaves its last digits.
                mean[slot] = if (@abs(mean[slot] - weighed) <= 1e-12 * @abs(weighed)) 0 else mean[slot] - weighed;
            }
            if (!try oneway.returns(gpa, context.system, mean[0..g], mean[g..])) return .{};
            return lasting.growing(gpa, context, .{
                .count = flow.steps,
                .last = @intCast(last - first),
                .numerics = (&map.numeric)[0..1],
                .block = map.numeric.lane_count,
                .lane = @intCast(first * flow.lane_count + lane),
                .lane_stride = flow.lane_count,
                .matrices = .{ .values = map.matrices[first * flow.lane_count + lane ..], .entry_stride = map.numeric.lane_count, .place_stride = flow.lane_count },
                .is_weighed = true,
                .capacitance = .{ .values = map.capacitances[(first + 1) * c_plane + lane ..], .entry_stride = flow.lane_count, .place_stride = c_plane },
                .weight = flow.weightOf(length, 1),
                .opening = flow.weightOf(length, gamma),
            }, autonomous);
        }

        // ---- private ----

        /// Room for a period of `steps` steps. Caller frees `memory` and the factors.
        fn mapOf(gpa: Allocator, context: anytype, lane_count: u32, steps: u32) Allocator.Error!Map {
            const n: usize = context.system.unknown_count;
            const solves = @as(usize, steps) + 1;
            const linear = context.circuit.isLinear();
            const lanes = (if (linear) @min(2, solves) else solves) * lane_count;
            const g: usize = context.system.conductance.pattern.slotCount();
            const c: usize = context.system.capacitance.pattern.slotCount();
            const memory = try gpa.alloc(f64, (g + n + c) * lanes + (g + c + solves * n + 3) * lane_count);
            errdefer gpa.free(memory);
            var rest = memory;
            var map: Map = .{
                .linear = linear,
                .memory = memory,
                .matrices = take(&rest, g * lanes),
                .sides = take(&rest, n * lanes),
                .conductance = take(&rest, g * lane_count),
                .capacitances = take(&rest, c * (lanes + lane_count)),
                .changes = take(&rest, solves * n * lane_count),
                .pulls = undefined,
                .numeric = try .init(gpa, @intCast(lanes)),
            };
            for (&map.pulls) |*pull| pull.* = take(&rest, lane_count);
            assert(rest.len == 0);
            @memset(map.pulls[2], -1);
            return map;
        }

        /// `rhs` becomes what the matrix at `place` solves `-history` to, each lane beside the other matrices' lanes.
        fn solveAt(flow: *Self, place: usize) void {
            const map = &flow.map.?;
            const lanes = flow.lane_count;
            const stride = map.numeric.lane_count;
            for (0..lanes) |lane| {
                const beside = place * lanes + lane;
                for (0..flow.rhs.len / lanes) |row| map.sides[laneIndex(row, beside, stride)] = -flow.history[laneIndex(row, lane, lanes)];
                sparse_lu.solveLane(.direct, &map.numeric, @intCast(beside), map.sides);
                for (0..flow.rhs.len / lanes) |row| flow.rhs[laneIndex(row, lane, lanes)] = map.sides[laneIndex(row, beside, stride)];
            }
        }

        /// The weight `2 / (fraction h)` of a step `h` of a period `length`.
        fn weightOf(flow: *const Self, length: f64, fraction: f64) f64 {
            return 2 * @as(f64, @floatFromInt(flow.steps)) / (fraction * length);
        }

        /// Sets the weight `2 / (fraction h)` of every lane's step `h` and
        /// stamps the step-size plane with it (`stamp_linear`).
        fn weigh(flow: *Self, context: anytype, periods: []const f64, fraction: f64) void {
            assert(fraction > 0 and fraction <= 1);
            const site = context.site;
            const stamped = probe.begin(site.io, site.ledger);
            for (periods, flow.weights) |length, *weight| weight.* = flow.weightOf(length, fraction);
            T.stampCompanion(context.system, &flow.planes, flow.weights, flow.jacobian_step, context.pool, context.width);
            probe.end(stamped, site.io, site.ledger, site.worker, site.query, .stamp_linear, flow.jacobian_step.len);
        }

        /// Solves for the point `at` steps into the period, or, for zero, for the
        /// trapezoid stage that opens the first one, after which Gear-2 ends it, and
        /// moves the charges and the rate there. A flow with its map keeps the solve.
        fn advance(flow: *Self, gpa: Allocator, context: anytype, periods: []const f64, at: usize) Allocator.Error!void {
            const system = context.system;
            const site = context.site;
            const lanes = flow.lane_count;
            const plane = flow.x.len - lanes;
            const position = if (at == 0) gamma else @as(f64, @floatFromInt(at));
            for (flow.times, periods) |*time, length| time.* = position * length / @as(f64, @floatFromInt(flow.steps));
            flow.stampSources(context, site);
            // History `-w q_k - q'_k`: the trapezoid's previous and slope weights.
            const assembled = probe.begin(site.io, site.ledger);
            for (0..plane / lanes) |row| {
                const first = row * lanes;
                for (flow.history[first..][0..lanes], flow.charges[0][first..][0..lanes], flow.rate[first..][0..lanes], flow.weights) |*h, charge, rate, weight| h.* = -weight * charge - rate;
            }
            probe.end(assembled, site.io, site.ledger, site.worker, site.query, .assemble, plane);
            // Behind the opening stage `x` is past the last point of the run.
            const foretold = flow.foretells and at > 1;
            const failed = flow.failed[0];
            try flow.solve(gpa, context, if (foretold) at else 0);
            if (foretold and flow.failed[0] and !failed) {
                // A step is unsolved where it is so from the last point.
                flow.failed[0] = false;
                @memcpy(flow.x[0..plane], flow.point(at - 1));
                try flow.solve(gpa, context, 0);
            }
            const measured = probe.begin(site.io, site.ledger);
            T.charges(system, &flow.stage, &flow.planes, flow.x[0..plane], flow.charges[1], context.pool, context.width);
            // The point after Newton's last step, its charges with it (DECISIONS SC10).
            for (flow.settled, flow.state.verdicts) |*moves, verdict| moves.* = verdict == .converged;
            _ = published.stepsOf(flow.rhs, flow.settled, flow.update);
            T.moveTo(system, context.circuit, context.layout, &flow.stage, &flow.planes, flow.update, flow.x[0..plane], flow.charges[1], flow.moved, context.pool, context.width);
            if (at == 0) {
                for (flow.rate, flow.charges[1], flow.charges[0], 0..) |*rate, new, old, index| rate.* = opening_share * flow.weights[index % lanes] * (new - old);
            } else companion.rate(context.pool, context.width, flow.weights, flow.charges[1], flow.history, flow.rate);
            if (flow.map) |*map| {
                const place = map.placeOf(at);
                const c_plane = flow.planes.capacitance.len;
                for (0..lanes) |lane| for (0..flow.planes.jacobian.len / lanes) |slot| {
                    map.matrices[laneIndex(slot, place * lanes + lane, map.numeric.lane_count)] = flow.planes.jacobian[laneIndex(slot, lane, lanes)];
                };
                @memcpy(map.capacitances[(place + 1) * c_plane ..][0..c_plane], flow.planes.capacitance);
                for (map.changes[at * plane ..][0..plane], flow.charges[1], flow.charges[0]) |*change, new, old| change.* = new - old;
            }
            std.mem.swap([]f64, &flow.charges[0], &flow.charges[1]);
            probe.end(measured, site.io, site.ledger, site.worker, site.query, .step_control, lanes);
        }

        /// Every source at each lane's time, over the base offset (`stamp_linear`).
        fn stampSources(flow: *Self, context: anytype, site: assembly.Site) void {
            const scope = probe.begin(site.io, site.ledger);
            const sources = context.circuit.voltage_sources;
            waveform.steadyValuesAt(sources.shapes, sources.parameter_starts, sources.parameters, flow.times, flow.held, flow.held_volts, flow.volts);
            T.stampSources(context.system, &flow.planes, flow.base, flow.volts);
            probe.end(scope, site.io, site.ledger, site.worker, site.query, .stamp_linear, flow.volts.len);
        }

        /// One step's Newton solve on every lane, each limited to `itl4`,
        /// from the last point, or from the one that the `foretold` points of the run foretell;
        /// a lane that does not converge is marked failed.
        fn solve(flow: *Self, gpa: Allocator, context: anytype, foretold: usize) Allocator.Error!void {
            const system = context.system;
            const site = context.site;
            const plane = flow.x.len - flow.lane_count;
            const unknowns = flow.x[0..plane];
            const restarted = probe.begin(site.io, site.ledger);
            for (flow.state.verdicts, 0..) |*verdict, lane| {
                verdict.* = .converged;
                flow.state.restart(lane, context.accuracy.itl4);
            }
            // The last point is what devices are limited from: a guess past a junction's knee would come back a thermal voltage an iteration.
            assembly.seedLimits(context.circuit, context.layout, &flow.stage, flow.x, context.pool);
            var tested: newton.Options = .of(context.accuracy);
            if (foretold > 0) {
                ahead.guess(flow.orbit[0 .. foretold * plane], system.voltage, context.accuracy, unknowns);
                tested.first_counts = true;
            }
            probe.end(restarted, site.io, site.ledger, site.worker, site.query, .step_control, flow.lane_count);
            const step: T.Companion = .{ .weights = flow.weights, .jacobian_step = flow.jacobian_step, .history = flow.history };
            for (0..context.accuracy.itl4) |iteration| {
                if (!flow.state.running()) break;
                assembly.linearize(.iteration, context.circuit, context.layout, &flow.stage, flow.x, context.pool, context.width, site);
                T.assembleTransient(system, &flow.stage, &flow.planes, unknowns, step, context.pool, context.width, site);
                const factored = probe.begin(site.io, site.ledger);
                const pairs = try direct.factor(context.linear, &flow.numeric, .{ .jacobian = flow.planes.jacobian, .jacobian_step = flow.jacobian_step, .weights = flow.weights }, context.accuracy, gpa, context.pool, context.width);
                flow.state.fail(flow.numeric.singular());
                probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
                const solved = probe.begin(site.io, site.ledger);
                for (flow.rhs, flow.planes.residual) |*entry, residual| entry.* = -residual;
                try direct.solve(context.linear, &flow.numeric, flow.rhs, gpa, context.pool, context.width);
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, flow.lane_count);
                const converged = probe.begin(site.io, site.ledger);
                assembly.limitedLanes(context.circuit, context.layout, &flow.stage, flow.state.limited);
                newton.accept(&flow.state, unknowns, flow.rhs, system.voltage, tested, context.pool, context.width);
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
                solver.nonlinear.balance.refuse(flow.room, context, .{ .lanes = lanes, .x = flow.x, .planes = &flow.planes, .cells = flow.stage.cells, .residual = flow.planes.residual }, &flow.state, flow.rhs, lane);
            }
        }
    };
}

// ---- private ----

fn add(values: []f64, more: []const f64) void {
    for (values, more) |*value, x| value.* += x;
}
