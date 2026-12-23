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
//! - `pub fn Linearized(comptime T: type) type`: `G` and `C` of a lane batch of operating points.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const T.System, lane_count: u32) Allocator.Error!Self`
//!     - `pub fn deinit(linearized: *Self, gpa: Allocator) void`
//!     - `pub fn set(linearized: *Self, lane: usize, unknowns: []const f64) void`
//!     - `pub fn evaluate(linearized: *Self, circuit: *const Circuit, layout: assembly.Layout, system: *const T.System, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//!     - `pub fn reevaluate(linearized: *Self, circuit: *const Circuit, layout: assembly.Layout, system: *const T.System, batch: u32, first: u32, end: u32, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//!     - `pub fn conductance(linearized: Self) []const f64`, `pub fn capacitance(linearized: Self) []const f64`, `pub fn residual(linearized: Self) []const f64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;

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
            assembly.linearize(.iteration, circuit, layout, &linearized.stage, points, pool, width, site);
            T.assemble(system, linearized.stage, &linearized.planes, points[0 .. n * lanes], pool, width, site);
            const reduced = probe.begin(site.io);
            T.capacitance(system, linearized.stage, &linearized.planes, pool, width);
            probe.end(reduced, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, system.capacitance.pattern.slotCount()) * lanes);
        }

        /// The residual and `G` at every lane's point again, where of
        /// `circuit` only devices `first .. end` of batch `batch` differ from
        /// the last evaluation: those alone are evaluated, but for a
        /// step-size batch, whose share is stamped with the linear elements.
        /// `C` stands as it was. Allocates nothing.
        /// Asserts that `evaluate` has run and that the devices exist.
        pub fn reevaluate(
            linearized: *Self,
            circuit: *const Circuit,
            layout: assembly.Layout,
            system: *const T.System,
            batch: u32,
            first: u32,
            end: u32,
            pool: *exec.Pool,
            width: exec.Width,
            site: assembly.Site,
        ) void {
            if (circuit.batches[batch].plane == .step_size) return linearized.evaluate(circuit, layout, system, pool, width, site);
            const unknowns = linearized.x[0 .. @as(usize, system.unknown_count) * linearized.lane_count];
            assembly.linearizeInstances(circuit, layout, &linearized.stage, linearized.x, batch, first, end, pool, width, site);
            T.assemble(system, linearized.stage, &linearized.planes, unknowns, pool, width, site);
        }

        /// The residual `f(x)` at each lane's point, every source at zero volts; valid after `evaluate`.
        pub fn residual(linearized: Self) []const f64 {
            return linearized.planes.residual;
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
