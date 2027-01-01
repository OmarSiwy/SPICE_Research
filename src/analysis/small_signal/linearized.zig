//! The circuit linearised at its operating points: a circuit, the
//! technique's system and one operating point per lane in; `G = df/dx` and
//! `C = dq/dx` there out, on the technique's two patterns, lanes adjacent.
//! The step-size batches are evaluated at zero and stamped with the linear
//! elements, as an operating point stamps them; the iteration batches are
//! evaluated at the point with every limiting device's previous point set
//! to it, so no limit hook moves it; then the technique assembles `G` and
//! reduces `C`. No Newton iteration: every small-signal analysis starts here.
//! Cites: circuit-sim-by-hand `analyses/04-ac-polezero-sparameters.md`
//! section 1, steps 1 and 2 ("Each device returns G and C there"); build
//! brief 4.2 ("Two value planes"); docs/DECISIONS.md T2 and T4 (one pattern
//! for `G` and `C`; the step-size devices linearised at zero).
//!
//! Contents:
//! - `pub const Time = enum`: whether it moves at the points.
//! - `pub fn Context(comptime T: type) type`: what a lane batch of small-signal rows runs on.
//! - `pub fn Linearized(comptime T: type) type`: `G` and `C` of a lane batch of operating points.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const T.System, lane_count: u32) Allocator.Error!Self`
//!     - `pub fn at(gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, outcome: registry.analysis.Outcome, time: Time) Allocator.Error!Self`
//!     - `pub fn deinit(linearized: *Self, gpa: Allocator) void`
//!     - `pub fn set(linearized: *Self, lane: usize, unknowns: []const f64) void`
//!     - `pub fn evaluate(linearized: *Self, circuit: *const Circuit, layout: assembly.Layout, system: *const T.System, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//!     - `pub fn conductance(linearized: Self) []const f64`, `pub fn capacitance(linearized: Self) []const f64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const linear = @import("linear");
const assembly = @import("assembly");
const registry = @import("registry");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;

/// Whether time moves at a linearised point: an integral of a model is its value at rest where it stands, as in an operating point, and follows what it
/// integrates where it moves.
pub const Time = enum { stands, moves };

/// What a lane batch of small-signal rows runs on, as an operating point's.
pub fn Context(comptime T: type) type {
    return struct {
        circuit: *const Circuit,
        layout: assembly.Layout,
        system: *const T.System,
        linear: linear.Symbolic,
        accuracy: core.Accuracy,
        pool: *exec.Pool,
        width: exec.Width,
        site: assembly.Site,
    };
}

/// `G` and `C` at the operating point of each of `lane_count` lanes, on
/// technique `T` (its `System`, `Planes`, `stampLinear`, `assemble` and
/// `capacitance`).
pub fn Linearized(comptime T: type) type {
    return struct {
        lane_count: u32,
        /// The operating points: one entry per unknown, then ground, kept at zero.
        x: []f64,
        /// Every source's value per lane, zero: a source moves no Jacobian.
        volts: []f64,
        stage: assembly.Stage,
        planes: T.Planes,

        const Self = @This();

        /// Allocates the planes of `lane_count` operating points, every
        /// unknown at zero. Caller owns the result and must `deinit` it with `gpa`.
        /// Asserts that `lane_count >= 1` and that the layout is the system's.
        pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const T.System, lane_count: u32) Allocator.Error!Self {
            assert(lane_count >= 1);
            assert(layout.entry_count == system.unknown_count + 1);
            const x = try gpa.alloc(f64, @as(usize, layout.entry_count) * lane_count);
            errdefer gpa.free(x);
            const volts = try gpa.alloc(f64, circuit.voltage_sources.volts.len * lane_count);
            errdefer gpa.free(volts);
            var stage: assembly.Stage = try .init(gpa, circuit, layout, lane_count, .none);
            errdefer stage.deinit(gpa);
            const planes: T.Planes = try .init(gpa, system, lane_count);
            @memset(x, 0);
            @memset(volts, 0);
            return .{ .lane_count = lane_count, .x = x, .volts = volts, .stage = stage, .planes = planes };
        }

        /// `G` and `C` at the operating points of `lanes`, whose rows need theirs first: read from `outcome`, with the positions
        /// their devices hold there, and where time moves with the resistors' own values for small signals (`Circuit.alternating`). Caller owns the result and must `deinit` it with `gpa`.
        pub fn at(gpa: Allocator, context: Context(T), lanes: registry.analysis.Lanes, outcome: registry.analysis.Outcome, time: Time) Allocator.Error!Self {
            const site = context.site;
            const n: usize = context.system.unknown_count;
            const gathered = probe.begin(site.io, site.ledger);
            var linearized = try init(gpa, context.circuit, context.layout, context.system, lanes.count());
            errdefer linearized.deinit(gpa);
            if (time == .moves) linearized.stage.leaveRest(context.circuit, context.layout);
            for (0..lanes.count()) |lane| {
                const rested = lanes.prerequisite(lane, 0);
                linearized.set(lane, outcome.values[rested.index() * n ..][0..n]);
                outcome.remind(&linearized.stage, lane, rested);
            }
            probe.end(gathered, site.io, site.ledger, site.worker, site.query, .schedule, lanes.count());
            if (time == .stands or context.circuit.alternating.len == 0) {
                linearized.evaluate(context.circuit, context.layout, context.system, context.pool, context.width, site);
                return linearized;
            }
            var memory: std.heap.ArenaAllocator = .init(gpa);
            defer memory.deinit();
            var circuit = context.circuit.*;
            const siemens = try memory.allocator().dupe(f64, circuit.resistors.siemens);
            for (circuit.alternating) |one| siemens[one.resistor] = one.siemens;
            circuit.resistors.siemens = siemens;
            const system = try T.withValues(context.system, memory.allocator(), &circuit, context.layout);
            linearized.evaluate(&circuit, context.layout, &system, context.pool, context.width, site);
            return linearized;
        }

        /// Frees the planes with the `gpa` they were allocated from.
        pub fn deinit(linearized: *Self, gpa: Allocator) void {
            linearized.planes.deinit(gpa);
            linearized.stage.deinit(gpa);
            gpa.free(linearized.volts);
            gpa.free(linearized.x);
            linearized.* = undefined;
        }

        /// Makes `unknowns` (one value per unknown) lane `lane`'s operating point.
        /// Asserts that the lane exists and that `unknowns` holds every unknown.
        pub fn set(linearized: *Self, lane: usize, unknowns: []const f64) void {
            const lanes = linearized.lane_count;
            assert(lane < lanes);
            assert(unknowns.len * lanes + lanes == linearized.x.len);
            for (unknowns, 0..) |value, unknown| linearized.x[laneIndex(unknown, lane, lanes)] = value;
        }

        /// Writes `G` and `C` at every lane's operating point: the
        /// step-size batches at zero (`evaluate`) and the linear elements
        /// (`stamp_linear`), the iteration batches at the point
        /// (`evaluate`), `G` assembled (`assemble`) and `C` reduced
        /// (`assemble`). Allocates nothing.
        pub fn evaluate(
            linearized: *Self,
            circuit: *const Circuit,
            layout: assembly.Layout,
            system: *const T.System,
            pool: *exec.Pool,
            width: exec.Width,
            site: assembly.Site,
        ) void {
            const lanes = linearized.lane_count;
            const n: usize = system.unknown_count;
            // The step-size batches at zero, as an operating point stamps them; the
            // points wait in the residual's plane meanwhile.
            const points = linearized.x;
            const zero = linearized.planes.residual;
            assert(zero.len == n * lanes);
            @memcpy(zero, points[0 .. n * lanes]);
            @memset(points[0 .. n * lanes], 0);
            assembly.linearize(.step_size, circuit, layout, &linearized.stage, points, pool, width, site);
            T.stampLinear(system, circuit, linearized.stage, &linearized.planes, linearized.volts, pool, width, site);
            @memcpy(points[0 .. n * lanes], zero);
            assert(points[n * lanes] == 0);

            assembly.seedLimits(circuit, layout, &linearized.stage, points, pool);
            // A device with a memory rests at its operating point, as a transient starts: what it remembers is that point.
            if (layout.state_count != 0) {
                assembly.accept(circuit, layout, &linearized.stage, points, pool, width, site);
                @memcpy(linearized.stage.state.committed, linearized.stage.state.pending);
            }
            assembly.linearize(.iteration, circuit, layout, &linearized.stage, points, pool, width, site);
            T.assemble(system, linearized.stage, &linearized.planes, points[0 .. n * lanes], pool, width, site);
            const reduced = probe.begin(site.io, site.ledger);
            T.capacitance(system, &linearized.stage, &linearized.planes, pool, width);
            probe.end(reduced, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, system.capacitance.pattern.slotCount()) * lanes);
        }

        /// `G` at each lane's point, `G[laneIndex(slot, lane, lane_count)]` on the
        /// conductance pattern; valid after `evaluate`.
        pub fn conductance(linearized: Self) []const f64 {
            return linearized.planes.jacobian;
        }

        /// `C` at each lane's point on the capacitance pattern; valid after `evaluate`.
        pub fn capacitance(linearized: Self) []const f64 {
            return linearized.planes.capacitance;
        }
    };
}
