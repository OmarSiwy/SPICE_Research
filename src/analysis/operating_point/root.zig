//! The operating point of a lane batch, as every analysis that solves one
//! runs it: the circuit, the technique's system, the direct solver's
//! symbolic part and one point per lane (a source at its own value, an
//! instance field at its own value, its own nodesets) in; per lane the
//! unknowns where `f(x) = 0`, whether it converged, its iterations and how
//! the continuation ladder reached it out. Newton from zero with each
//! device's limiting and ngspice's acceptance, nodesets held until it first
//! passes and then released; a lane plain Newton does not settle within
//! `itl1` climbs the ladder (gmin stepping, then source stepping) on its
//! own, and the last rungs alone (`late.zig`), and is then turned to the sides its nodesets name (`heeded.zig`). Each lane is solved on its own, so its bytes equal its run alone.
//! With the wave-order start (P4, registered item 7) Newton starts from
//! the point its pass gives (`waves.zig`), under the same acceptance; a
//! lane that start does not bring home within `itl4` climbs from zero.
//! The `op` analysis runs one point per session row; `dc` runs the points
//! of its sweeps as the lanes of one batch. The stages and their regions
//! are `op`'s (src/analysis/op.zig).
//! Cites: circuit-sim-by-hand `analyses/01-dc-operating-point.md` and
//! `analyses/02-dc-sweep-and-transfer-function.md` section 5 (a sweep's
//! points solved at once as a batch); ngspice `niiter.c` and `cktop.c`
//! through the `spice-engine` skill, step 3; build brief 4.6 (nodesets
//! cost O(nodesets), P4 as a step before Newton); docs/DECISIONS.md C1 to
//! C8 and SS5.
//!
//! Contents:
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Nodeset = struct`: a node the first solve holds near a value, or the whole of it.
//! - `pub const Field = struct`: one instance field of the circuit at a value of its own.
//! - `pub const Point = struct`: one operating point.
//! - `pub const Anchor = struct`: a node on a conductance to a voltage through every rung.
//!     - `pub fn isHeld(anchor: Anchor) bool`
//!     - `pub fn load(anchor: Anchor, pattern: core.pattern.Pattern, entry_of: ?[]const u32, planes: homotopy.Planes, share: f64) void`
//! - `pub fn Context(comptime T: type) type`: what one lane batch runs on.
//! - `pub const Initialiser = enum`: where Newton starts.
//! - `pub const Estimator = enum`: one factor per lane, or B4's shared nominal factor.
//! - `pub const Sweep = enum`: whether a sweep's points start cold or from the point before.
//! - `pub const Census`, `pub const Graph`: what P4's pass did, and what it knows of a circuit (`waves.zig`).
//! - `pub const Record`: how a lane's point was reached.
//! - `pub const adrift`: the nodes no DC current reaches (`adrift.zig`).
//! - `pub const Closed`: the resting matrix with their charges in it (`charged.zig`).
//! - `pub const Resting`: a small signal's factor at rest beside such nodes (`resting.zig`).
//! - `pub const loops`: the loops of coils and sources (`loops.zig`).
//! - `pub fn Batch(comptime T: type) type`: the working planes of one lane batch.
//!     - `pub fn init(gpa: Allocator, context: Context(T), lane_count: u32) Allocator.Error!Self`
//!     - `pub fn deinit(batch: *Self, gpa: Allocator) void`
//!     - `pub fn prepare(batch: *Self, gpa: Allocator, context: Context(T), points: []const Point) Allocator.Error!void`
//!     - `pub fn stampStepSize(batch: *Self, context: Context(T)) void`
//!     - `pub fn iterate(batch: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void`
//!     - `pub fn solve(batch: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void`
//!     - `pub fn solveNext(batch: *Self, gpa: Allocator, context: Context(T), next: Point, last: []const f64) Allocator.Error!void`
//!     - `pub fn judge(batch: *Self, gpa: Allocator, context: Context(T), lane: usize) Allocator.Error!void`
//!     - `pub fn missing(batch: *const Self, gpa: Allocator, context: Context(T), lane: usize) Allocator.Error!?nonlinear.balance.Missing`
//!     - `pub fn nameSmallPivots(batch: *Self, context: Context(T)) void`
//!     - `pub fn waveGraph(batch: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!?Graph`
//!     - `pub fn chord(batch: *Self, gpa: Allocator, context: Context(T), nominal: *const Self, chords: *newton.State) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const nonlinear = @import("nonlinear");
const device = @import("device");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const linear = @import("linear");
const newton = @import("nonlinear").newton;
const continuation = @import("nonlinear").continuation;
const homotopy = @import("nonlinear").homotopy;
const waves = @import("waves.zig");
const charged = @import("charged.zig");
const late = @import("late.zig");
const heeded = @import("heeded.zig");
/// The nodes no DC current reaches (`adrift.zig`).
pub const adrift = @import("adrift.zig");
/// `G` with the charge of each island of such nodes in the place of one of its rows (`charged.zig`).
pub const Closed = @import("charged.zig").Closed;
/// The loops of coils and sources, in which nothing says what current goes round at rest (`loops.zig`).
pub const loops = @import("loops.zig");
/// The factor of a resting circuit beside such nodes (`resting.zig`).
pub const Resting = @import("resting.zig").Resting;
/// Which of the nodes a point asks to be held need it (`held.zig`).
pub const held = @import("held.zig");
/// A point found from a known one, and whether that is the only one (`near.zig`).
pub const near = @import("near.zig");
const Circuit = core.circuit.Circuit;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// A node the first solve of an operating point holds near `volts`
/// through `homotopy.hold_siemens`, then releases (ngspice's `.nodeset`).
/// A node whose row has no diagonal entry is held by a source's branch
/// alone and is not held again.
pub const Nodeset = struct {
    node: core.circuit.NodeId,
    volts: f64,
};

/// Instance field `field` of instance `instance` of batch `batch` at
/// `value`, in place of the value the circuit was built with: a parameter
/// sweep's point. The field is in the units its model declares.
pub const Field = struct {
    batch: core.circuit.BatchId,
    field: u8,
    instance: u32,
    value: f64,
};

/// One operating point.
pub const Point = struct {
    /// The source whose value this point sets, or `none` for the circuit as built.
    source: SourceId = .none,
    /// That source's value at this point, in volts.
    volts: f64 = 0,
    /// The instance field this point sets, or null.
    field: ?Field = null,
    /// The nodes this point's first solve holds; the caller owns them for the run.
    nodesets: []const Nodeset = &.{},
    /// The nodes it holds to its end, on every rung: what a transient that starts here lets go of (ngspice's `.ic`, DECISIONS
    /// C16). None is one that a source holds at other volts (`held.of`); the caller owns them for the run.
    held: []const Nodeset = &.{},
};

/// A node on a conductance to a voltage through every rung of `lane`: one
/// that its point holds, or in a climb of C14 one without a DC path.
pub const Anchor = struct {
    node: core.UnknownId,
    lane: u32 = 0,
    volts: f64 = 0,
    siemens: f64 = 1,

    /// Whether its point holds it, so that its currents need not balance.
    pub fn isHeld(anchor: Anchor) bool {
        return anchor.siemens == homotopy.hold_siemens;
    }

    /// Adds it to its lane of `planes`, with `share` of its volts; `entry_of` says where a slot of `pattern` lies in the matrix, if not at its own number.
    pub fn load(anchor: Anchor, pattern: core.pattern.Pattern, entry_of: ?[]const u32, planes: homotopy.Planes, share: f64) void {
        const slot = homotopy.diagonalSlot(pattern, anchor.node.index()) orelse return;
        const row = laneIndex(anchor.node.index(), anchor.lane, planes.lane_count);
        planes.jacobian[laneIndex(if (entry_of) |entries| entries[slot] else slot, anchor.lane, planes.lane_count)] += anchor.siemens;
        planes.residual[row] += anchor.siemens * (planes.x[row] - share * anchor.volts);
    }
};

/// Where an operating point's Newton starts: from zero with the ladder
/// behind it (`continuation`), or from P4's wave-order pass, the ladder
/// still behind it (`wave_order`); `plan.Initialiser` names the same
/// choice, and `none` is its tag for a batch that solves no operating point.
pub const Initialiser = enum { none, continuation, wave_order };

/// How a lane's point was reached, or what kept it from one (`nonlinear.continuation`).
pub const Record = continuation.Record;

/// What P4's pass did on a batch (`waves.zig`).
pub const Census = waves.Census;

/// What P4's pass knows of a circuit before it solves one (`wave_graph.zig`).
pub const Graph = waves.Graph;

/// How an operating-point batch's lanes are factored: each its own
/// (`independent`), or B4's level on a shared factor (`multilevel`): every
/// lane iterates from the nominal operating point on the nominal factor
/// (chord), under the unchanged acceptance test, and a lane that does not
/// settle within `itl1` takes the incumbent's path from zero. `plan.Estimator`
/// names the same choice; `none` is its tag where no samples exist.
pub const Estimator = enum { none, independent, multilevel };

/// How the points of a sweep start (`plan.Sweep` names the same choice):
/// each from zero on the ladder (`cold`, the reference path), or each from
/// the point before it along a segment of the sweep, falling back to zero
/// on the ladder where that fails (`warm`, tolerance class: a point moves
/// within Newton's tolerance, as ngspice's sweep's do); `none` outside a sweep.
pub const Sweep = enum { none, cold, warm };

/// What one lane batch runs on: the topology's circuit, device layout,
/// technique system, the direct solver the plan named with its symbolic
/// part, the accuracy options, and where its kernels and regions go.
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
        /// Where Newton starts: zero, or P4's wave-order pass (registered item 7).
        initialiser: Initialiser = .continuation,
        /// P4's graph of the circuit when the caller built one to share
        /// (`Batch.waveGraph`); without it each start builds its own.
        graph: ?*const Graph = null,
        /// Whether the lanes first iterate on one nominal factor (B4's
        /// shared factor, registered item 4) or each on its own.
        estimator: Estimator = .independent,
        /// How a sweep's points start; read by `dc`.
        sweep: Sweep = .cold,
    };
}

/// The working planes of one lane batch on technique `T`.
pub fn Batch(comptime T: type) type {
    return struct {
        lane_count: u32,
        /// The iterate: one entry per unknown, then ground, kept at zero.
        x: []f64,
        /// `-r`, then the Newton step once solved.
        step: []f64,
        /// Every source's value per lane.
        volts: []f64,
        stage: assembly.Stage,
        planes: T.Planes,
        numeric: linear.Numeric,
        state: newton.State,
        ladder: continuation.Ladder,
        /// Whether `numeric` holds the one matrix a linear circuit has while no rung loads it.
        stands: bool = false,
        /// Whether every voltage stood still in the iteration before (`acceptRounding`).
        stood: bool = false,
        /// The most that a voltage moves in one iteration, in volts: bounded only where nodesets are heeded (`heeded.zig`), for BSIM-CMG and PSP103 limit nothing.
        volts_most: f64 = std.math.inf(f64),
        /// Whether a solve that ends between two states counts as failed: of sources that are stepped to follow the state a slow rise follows (`risen.zig`).
        follows: bool = false,
        /// Where a rung's terms land on the pattern.
        targets: homotopy.Targets,
        /// Every lane's held nodesets.
        holds: homotopy.Holds,
        /// What P4's pass did, when the context names it.
        census: Census = .{},
        /// Per lane, whether its point sets an instance field.
        own_fields: []bool,
        /// The nodes held through the whole climb.
        anchors: std.ArrayList(Anchor) = .empty,
        /// The loops of coils and sources, once a climb has failed for them: each coil that closes one has 1 ohm in series from then on, in which no current
        /// flows where the loop has a point, and what goes round is found behind it (`late.zig`, DECISIONS C23).
        loops: []const charged.Kept = &.{},
        /// The nodes that the points give volts for, for the start of a batch of one lane.
        names: std.ArrayList(waves.Name) = .empty,
        /// Lanes that left B4's shared factor, when the context names it.
        left_shared: u32 = 0,

        const Self = @This();

        /// Allocates the planes of `lane_count` lanes. Caller owns the
        /// result and must `deinit` it with `gpa`.
        /// Asserts that `lane_count >= 1`.
        pub fn init(gpa: Allocator, context: Context(T), lane_count: u32) Allocator.Error!Self {
            assert(lane_count >= 1);
            const n: usize = context.system.unknown_count;
            const x = try gpa.alloc(f64, (n + 1) * lane_count);
            errdefer gpa.free(x);
            const step = try gpa.alloc(f64, n * lane_count);
            errdefer gpa.free(step);
            const volts = try gpa.alloc(f64, context.circuit.voltage_sources.volts.len * lane_count);
            errdefer gpa.free(volts);
            var stage: assembly.Stage = try .init(gpa, context.circuit, context.layout, lane_count, .none);
            errdefer stage.deinit(gpa);
            stage.static = context.system.summed == null; // an operating point reads no charge, but for that of its wires
            var planes: T.Planes = try .init(gpa, context.system, lane_count);
            errdefer planes.deinit(gpa);
            var numeric: linear.Numeric = try .init(gpa, context.linear, lane_count);
            errdefer numeric.deinit(gpa);
            var state: newton.State = try .init(gpa, lane_count, context.accuracy.itl1);
            errdefer state.deinit(gpa);
            var climbs: continuation.Options = .of(context.accuracy);
            for (context.circuit.batches) |given| climbs.device_gmin = climbs.device_gmin or device.productionOf(device.kindOf(given)) != null;
            var ladder: continuation.Ladder = try .init(gpa, lane_count, context.system.unknown_count, climbs);
            errdefer ladder.deinit(gpa);
            const system = context.system;
            var targets: homotopy.Targets = try .init(gpa, system.conductance.pattern, if (context.linear.split) |split| split.entry_of else null, system.voltage, system.source_rows);
            errdefer targets.deinit(gpa);
            const own_fields = try gpa.alloc(bool, lane_count);
            errdefer gpa.free(own_fields);
            @memset(own_fields, false);
            const holds: homotopy.Holds = try .init(gpa, 0);
            assert(context.layout.entry_count == n + 1);
            return .{
                .lane_count = lane_count,
                .x = x,
                .step = step,
                .volts = volts,
                .stage = stage,
                .planes = planes,
                .numeric = numeric,
                .state = state,
                .ladder = ladder,
                .targets = targets,
                .holds = holds,
                .own_fields = own_fields,
            };
        }

        /// Frees every plane with the `gpa` they were allocated from.
        pub fn deinit(batch: *Self, gpa: Allocator) void {
            batch.anchors.deinit(gpa);
            gpa.free(batch.loops);
            batch.names.deinit(gpa);
            batch.holds.deinit(gpa);
            batch.targets.deinit(gpa);
            batch.ladder.deinit(gpa);
            batch.state.deinit(gpa);
            batch.numeric.deinit(gpa);
            batch.planes.deinit(gpa);
            batch.stage.deinit(gpa);
            gpa.free(batch.own_fields);
            gpa.free(batch.volts);
            gpa.free(batch.x);
            gpa.free(batch.step);
            batch.* = undefined;
        }

        /// Before the first iteration: every lane's source values, instance
        /// field and nodesets from its point (lane `l` solves `points[l]`),
        /// the iterate at zero but where a source sets a nodeset's node, and that as every limiting device's
        /// previous point. Allocates the holds, one per nodeset, each found
        /// by one binary search of its column. Errors: `OutOfMemory`, with
        /// the batch as it was. Asserts one point per lane of the batch,
        /// each naming a source of the circuit or none, an instance of it
        /// or none, and each nodeset a node of it.
        pub fn prepare(batch: *Self, gpa: Allocator, context: Context(T), points: []const Point) Allocator.Error!void {
            const count = batch.lane_count;
            assert(points.len == count);
            var nodesets: u32 = 0;
            for (points) |point| nodesets += @intCast(point.nodesets.len);
            const holds: homotopy.Holds = try .init(gpa, nodesets);
            batch.holds.deinit(gpa);
            batch.holds = holds;
            batch.anchors.clearRetainingCapacity();
            batch.names.clearRetainingCapacity();
            const sources = context.circuit.voltage_sources.volts;
            const pattern = context.system.conductance.pattern;
            @memset(batch.x, 0);
            for (points, 0..) |row, lane| {
                if (row.source != .none) assert(row.source.index() < sources.len);
                if (row.field) |field| {
                    batch.own_fields[lane] = true;
                    const offsets = context.layout.offsets[field.batch.index()];
                    assert(field.instance < offsets.instance_count);
                    batch.stage.setField(offsets, field.field, laneIndex(field.instance, lane, count), field.value);
                }
                for (sources, 0..) |volts, source| {
                    const set = row.source != .none and row.source.index() == source;
                    batch.volts[laneIndex(source, lane, count)] = if (set) row.volts else volts;
                }
                const holds_before = batch.holds.len;
                for (row.nodesets) |nodeset| {
                    assert(nodeset.node.index() < context.circuit.nodeCount());
                    const unknown = Circuit.unknownOf(nodeset.node).index();
                    // A source outweighs the hold there: its volts stand in the first iterate, as in ngspice's `cktic.c`.
                    if (homotopy.carriesCurrent(pattern, context.system.voltage, unknown)) batch.x[laneIndex(unknown, lane, count)] = nodeset.volts;
                    const slot = homotopy.diagonalSlot(pattern, unknown) orelse continue;
                    const entry = if (context.linear.split) |split| split.entry_of[slot] else slot;
                    batch.holds.append(unknown, entry, @intCast(lane), nodeset.volts);
                    try batch.names.append(gpa, .{ .row = unknown, .volts = nodeset.volts, .gives_way = true });
                }
                if (batch.holds.len > holds_before) batch.ladder.hold(lane);
                const held_on = (try held.of(gpa, context, row)).free;
                defer gpa.free(held_on);
                for (held_on) |hold| try batch.anchors.append(gpa, .{ .node = Circuit.unknownOf(hold.node), .lane = @intCast(lane), .volts = hold.volts, .siemens = homotopy.hold_siemens });
                for (held_on) |hold| try batch.names.append(gpa, .{ .row = Circuit.unknownOf(hold.node).index(), .volts = hold.volts, .gives_way = false });
            }
            assembly.seedJunctions(context.circuit, context.layout, &batch.stage, batch.x, context.pool);
        }

        /// The step-size plane, once per batch: its batches linearised at
        /// zero (`evaluate`), then the linear elements and the lanes' source
        /// values stamped (`stamp_linear`). Allocates nothing.
        pub fn stampStepSize(batch: *Self, context: Context(T)) void {
            // Whatever volts `prepare` starts from: what a constant device gives at a point other than zero would stay in every
            // residual as an offset. The points wait in the residual's plane meanwhile, as in `small_signal.Linearized`.
            const points = batch.x[0..batch.planes.residual.len];
            @memcpy(batch.planes.residual, points);
            @memset(points, 0);
            assembly.linearize(.step_size, context.circuit, context.layout, &batch.stage, batch.x, context.pool, context.width, context.site);
            T.stampLinear(context.system, context.circuit, batch.stage, &batch.planes, batch.volts, context.pool, context.width, context.site);
            @memcpy(points, batch.planes.residual);
            batch.stands = false;
        }

        /// One Newton iteration of every active lane, in the spine's five
        /// stages. A singular factor fails its lane's solve; a lane whose
        /// solve ends takes its next rung, or finishes and keeps its iterate
        /// from then on; a lane some limit hook moved is not accepted this
        /// iteration. Allocates only where a lane's sparse factor chooses its
        /// pivots afresh. Errors: `OutOfMemory`, after which the batch is not
        /// to be iterated.
        pub fn iterate(batch: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void {
            const lanes = batch.lane_count;
            const n = context.system.unknown_count;
            const unknowns = batch.x[0 .. @as(usize, n) * lanes];
            const site = context.site;
            assembly.linearize(.iteration, context.circuit, context.layout, &batch.stage, batch.x, context.pool, context.width, site);
            // A rung scales the sources after the assembly, so any of them may move.
            batch.planes.form = if (context.system.reduced == null) .whole else if (batch.ladder.loading()) .reduced_with_columns else .reduced;
            T.assemble(context.system, batch.stage, &batch.planes, unknowns, context.pool, context.width, site);
            T.hold(context.system, &batch.stage, &batch.planes, unknowns, context.accuracy);
            const planes: homotopy.Planes = .{ .lane_count = lanes, .jacobian = batch.planes.jacobian, .residual = batch.planes.residual, .x = unknowns, .volts = batch.volts };
            const entry_of = if (context.linear.split) |split| split.entry_of else null;
            for (batch.anchors.items) |anchor| anchor.load(context.system.conductance.pattern, entry_of, planes, batch.ladder.scale[anchor.lane]);
            for (batch.loops) |one| if (one.row == one.into) for (0..lanes) |lane| Anchor.load(.{ .node = .from(one.row), .lane = @intCast(lane) }, context.system.conductance.pattern, entry_of, planes, 1);
            if (batch.ladder.loading()) {
                const loaded = probe.begin(site.io, site.ledger);
                const entries = homotopy.load(batch.targets, batch.holds, &batch.ladder, planes, context.pool, context.width);
                probe.end(loaded, site.io, site.ledger, site.worker, site.query, .assemble, entries);
            }

            const factored = probe.begin(site.io, site.ledger);
            const values: linear.Values = .{ .jacobian = batch.planes.jacobian, .jacobian_step = batch.planes.conductance_step, .iterate = unknowns, .devices = batch.stage.padded() };
            const constant = context.circuit.isLinear() and !batch.ladder.loading();
            const pairs = if (constant and batch.stands) 0 else try linear.factor(context.linear, &batch.numeric, values, context.accuracy, gpa, context.pool, context.width);
            batch.stands = constant;
            batch.state.fail(batch.numeric.singular());
            // Without a DC path no rung has an equation for a node either: the lane goes where time finds one (DECISIONS C17).
            for (batch.numeric.singular(), batch.ladder.phases, batch.ladder.records) |fails, phase, *kept| if (fails and context.system.summed == null and (phase == .plain or phase == .cold) and batch.anchors.items.len == 0) {
                const nodes = try adrift.of(gpa, context.circuit, context.pool, site, null);
                defer gpa.free(nodes);
                kept.adrift = nodes.len > 0;
            };
            // Its last point is where a model stopped, before a rung moves it: a device that has no value there leaves none in a row.
            for (batch.numeric.singular(), batch.ladder.records, 0..) |fails, *kept, lane| if (fails and !nonlinear.balance.hasValue(batch.planes.residual, lanes, lane)) {
                kept.stopped = assembly.stopped(context.circuit, context.layout, &batch.stage, lane);
            };
            probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);

            const solved = probe.begin(site.io, site.ledger);
            try linear.step(context.linear, &batch.numeric, batch.planes.residual, batch.step, gpa, context.pool, context.width);
            probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, lanes);

            const converged = probe.begin(site.io, site.ledger);
            const iterating: u64 = std.mem.countScalar(newton.Verdict, batch.state.verdicts, .active);
            assembly.limitedLanes(context.circuit, context.layout, &batch.stage, batch.state.limited);
            if (batch.ladder.isLast(0)) try batch.acceptRounding(gpa, context);
            if (batch.volts_most != std.math.inf(f64)) newton.bound(batch.step, context.system.voltage, batch.volts_most);
            newton.accept(&batch.state, unknowns, batch.step, context.system.voltage, optionsOf(context), context.pool, context.width);
            try batch.refuseUnbalanced(gpa, context);
            if (batch.follows and batch.state.verdicts[0] == .converged) {
                try batch.judge(gpa, context, 0);
                if (batch.ladder.records[0].undecided.cells > 0) batch.state.verdicts[0] = .failed;
            }
            if (batch.ladder.advance(&batch.state, unknowns)) batch.reseed(context);
            probe.end(converged, site.io, site.ledger, site.worker, site.query, .converge, iterating);
        }

        /// Iterates until no lane runs: each lane converges, or fails on
        /// every rung of the ladder, the last of them climbed alone; with the wave-order start, from the
        /// point P4's pass gives. Allocates only where a lane's sparse
        /// factor chooses its pivots afresh, and P4's tables. Errors:
        /// `OutOfMemory`, after which the batch is not to be iterated.
        pub fn solve(batch: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void {
            if (try heeded.apart(gpa, context, batch)) return;
            if (context.estimator == .multilevel and batch.lane_count > 1 and batch.holds.len + batch.anchors.items.len == 0) {
                batch.left_shared = try @import("nominal.zig").solve(gpa, context, batch);
            } else if (context.initialiser == .wave_order) {
                try batch.startWaves(gpa, context);
            }
            const iterations_max = batch.ladder.options.iterationsMax() + batch.ladder.options.itl1 + batch.ladder.options.itl4;
            var iteration: u64 = 0;
            while (batch.state.running()) : (iteration += 1) {
                assert(iteration < iterations_max);
                try batch.iterate(gpa, context);
                // The start that heeded its nodesets was in vain: from zero they are held, as without it.
                if (batch.lane_count == 1 and batch.holds.len > 0 and batch.ladder.startsCold(0)) batch.ladder.hold(0);
            }
            // The planes hold every lane's matrix where its climb ended; an ensemble on one factor has none of its own.
            if (context.estimator != .multilevel) for (batch.state.verdicts, 0..) |verdict, lane| {
                if (verdict == .converged) try batch.judge(gpa, context, lane);
            };
            try late.climb(T, gpa, context, batch);
            // First where the supplies lead, then the sides that the deck names there.
            try @import("risen.zig").settle(T, gpa, context, batch);
            try heeded.turn(T, gpa, context, batch);
            batch.nameSmallPivots(context);
            assert(!batch.state.running());
        }

        /// Solves the one lane of the batch at `next`, a sweep's next
        /// point: warm, from `last` (its unknowns at the point before, then
        /// ground), if its last climb converged, else cold. With P4 a warm
        /// solve has `itl4` iterations, and a cold one starts from P4's
        /// pass; without it the warm solve has `itl2`, as ngspice's sweeps
        /// do. The ladder from zero stands behind either. Of the step-size
        /// planes a source moves the offset alone, a field all. Allocates as
        /// `solve` does. Errors: `OutOfMemory`, after which the batch is not
        /// to be iterated.
        /// Asserts a batch of one lane whose climb has ended, and a point with no nodesets.
        pub fn solveNext(batch: *Self, gpa: Allocator, context: Context(T), next: Point, last: []const f64) Allocator.Error!void {
            assert(batch.lane_count == 1);
            assert(next.nodesets.len == 0);
            assert(last.len == batch.x.len);
            // What a climb behind the point before remembers of its own time is that point's (`late.climb`).
            @memcpy(batch.stage.state.committed, batch.stage.state.pending);
            const ladder = &batch.ladder;
            batch.names.clearRetainingCapacity();
            if (next.field) |field| {
                batch.own_fields[0] = true;
                batch.stage.setField(context.layout.offsets[field.batch.index()], field.field, field.instance, field.value);
            }
            for (batch.volts, context.circuit.voltage_sources.volts, 0..) |*set, volts, source| {
                set.* = if (next.source != .none and next.source.index() == source) next.volts else volts;
            }
            @memset(batch.x, 0);
            if (batch.own_fields[0]) batch.stampStepSize(context) else T.stampOffset(context.system, batch.stage, &batch.planes, batch.volts, context.pool, context.width);
            const waved = context.initialiser == .wave_order;
            // Whether the lane still has P4's start to fall to.
            var waves_left = waved;
            if (batch.state.verdicts[0] == .converged) {
                const limit = ladder.warmStart(0);
                batch.state.restart(0, if (waved) ladder.options.itl4 else limit);
                @memcpy(batch.x, last);
            } else {
                batch.state.restart(0, ladder.coldStart(0));
                if (waved) try batch.startWaves(gpa, context);
                waves_left = false;
            }
            assembly.seedLimits(context.circuit, context.layout, &batch.stage, batch.x, context.pool);
            const iterations_max = ladder.options.iterationsMax() + ladder.options.itl2 + ladder.options.itl4;
            var iteration: u64 = 0;
            while (batch.state.running()) : (iteration += 1) {
                assert(iteration < iterations_max);
                try batch.iterate(gpa, context);
                // The warm solve failed: the ladder put the lane at zero.
                if (!waves_left or !ladder.moved[0]) continue;
                waves_left = false;
                try batch.startWaves(gpa, context);
            }
            try late.climb(T, gpa, context, batch);
            batch.nameSmallPivots(context);
        }

        /// The row of `lane` that does not balance where the last assembly stood (`nonlinear.balance`).
        pub fn missing(batch: *const Self, gpa: Allocator, context: Context(T), lane: usize) Allocator.Error!?nonlinear.balance.Missing {
            const point = .{ .lanes = batch.lane_count, .x = batch.x, .planes = &batch.planes, .cells = batch.stage.padded(), .residual = batch.planes.residual, .anchors = batch.anchors.items };
            if (nonlinear.balance.holds(context, point, lane)) return null;
            const room = try gpa.alloc(f64, nonlinear.balance.roomOf(context));
            defer gpa.free(room);
            return nonlinear.balance.missing(room, context, point, lane);
        }

        /// Notes in every lane's record the unknown its factors took under `pivtol`, if any.
        pub fn nameSmallPivots(batch: *Self, context: Context(T)) void {
            for (batch.ladder.records, 0..) |*record, lane| {
                record.small_pivot = batch.numeric.smallPivot(context.linear, lane) orelse record.small_pivot;
            }
        }

        /// Iterates every lane from the converged point of the single-lane
        /// batch `nominal` on its last factor, one factor value feeding
        /// every lane (`sparse_lu.solveShared`): the chord iteration B4's
        /// shared factor is, under the unchanged acceptance test, each lane
        /// as `chords` (a fresh state of the batch's lanes) bounds and
        /// judges it, until no lane of it runs. The lanes' iterates stay in
        /// `batch.x`, settled or not. Opens `evaluate`, `assemble`, `solve`
        /// and `converge` regions; factors nothing. Returns false, with
        /// `batch.x` at the nominal point, when the nominal factor is not
        /// the sparse one on its planes. Allocates its work plane. Errors:
        /// `OutOfMemory`.
        /// Asserts a single-lane nominal batch and a state of the batch's lanes.
        pub fn chord(batch: *Self, gpa: Allocator, context: Context(T), nominal: *const Self, chords: *newton.State) Allocator.Error!bool {
            const lanes = batch.lane_count;
            const n: usize = context.system.unknown_count;
            const site = context.site;
            assert(nominal.lane_count == 1);
            assert(chords.verdicts.len == lanes);
            const unknowns = batch.x[0 .. n * lanes];
            for (0..n) |unknown| @memset(unknowns[unknown * lanes ..][0..lanes], nominal.x[unknown]);
            assembly.seedLimits(context.circuit, context.layout, &batch.stage, batch.x, context.pool);
            const factor = switch (nominal.numeric.member) {
                // On the lane plan (a pinned order) there is no sparse factor to share.
                .sparse_lu => |*member| if (member.lanes == null and context.linear.split == null) &member.factor else return false,
                .dense_lu, .torn_krylov, .held_factor => return false,
            };
            const work = try gpa.alloc(f64, n * lanes);
            defer gpa.free(work);
            var iteration: u64 = 0;
            while (chords.running()) : (iteration += 1) {
                assert(iteration <= std.math.maxInt(u16));
                assembly.linearize(.iteration, context.circuit, context.layout, &batch.stage, batch.x, context.pool, context.width, site);
                T.assemble(context.system, batch.stage, &batch.planes, unknowns, context.pool, context.width, site);
                const solved = probe.begin(site.io, site.ledger);
                for (batch.step, batch.planes.residual) |*entry, residual| entry.* = -residual;
                const shared = @import("sparse_lu").solveShared(factor, batch.step, work, lanes, context.pool, context.width);
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, lanes);
                if (!shared) return false;
                const converged = probe.begin(site.io, site.ledger);
                assembly.limitedLanes(context.circuit, context.layout, &batch.stage, chords.limited);
                newton.accept(chords, unknowns, batch.step, context.system.voltage, optionsOf(context), context.pool, context.width);
                probe.end(converged, site.io, site.ledger, site.worker, site.query, .converge, lanes);
            }
            return true;
        }

        /// What P4's pass knows of the circuit as built (`waves.Graph`), not
        /// of the batch's points: through the batch's own stage and planes,
        /// its iterate untouched, when it is one lane with no field of its
        /// own, else through a batch made for it. A sweep's segments share one
        /// through `Context.graph`. Null where P4 has nothing to offer.
        /// Caller owns the result and must `deinit` it with `gpa`.
        pub fn waveGraph(batch: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!?Graph {
            return batch.graphOn(gpa, context, &batch.planes);
        }

        // ---- private ----

        /// `waveGraph` where the context's system is of the whole matrix and `planes` are its.
        fn graphOn(batch: *Self, gpa: Allocator, context: Context(T), planes: *T.Planes) Allocator.Error!?Graph {
            if (batch.isPlain()) return Graph.init(T, gpa, batch.passOf(context, planes));
            var built: Self = try .init(gpa, context, 1);
            defer built.deinit(gpa);
            try built.prepare(gpa, context, &.{.{}});
            built.stampStepSize(context);
            return Graph.init(T, gpa, built.passOf(context, &built.planes));
        }

        /// Takes back the acceptance of every lane whose climb would end at a
        /// point where some row does not balance (DECISIONS C12). Newton's last
        /// residual says so at no cost where it was already small; else the
        /// devices are evaluated once more, at the point itself. That leaves
        /// their previous points as they were, so no lane feels another's look.
        fn refuseUnbalanced(batch: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void {
            const lanes = batch.lane_count;
            var looked = false;
            for (batch.state.verdicts, 0..) |verdict, lane| {
                if (verdict != .converged or !batch.ladder.ends(lane)) continue;
                if (try batch.missing(gpa, context, lane) == null) continue;
                if (!looked) {
                    looked = true;
                    const before = try gpa.dupe(f64, batch.stage.limited);
                    defer gpa.free(before);
                    assembly.linearize(.iteration, context.circuit, context.layout, &batch.stage, batch.x, context.pool, context.width, context.site);
                    T.assemble(context.system, batch.stage, &batch.planes, batch.x[0 .. @as(usize, context.system.unknown_count) * lanes], context.pool, context.width, context.site);
                    T.hold(context.system, &batch.stage, &batch.planes, batch.x[0 .. @as(usize, context.system.unknown_count) * lanes], context.accuracy);
                    @memcpy(batch.stage.limited, before);
                }
                batch.ladder.records[lane].unbalanced = try batch.missing(gpa, context, lane) orelse continue;
                batch.state.refuse(lane);
            }
        }

        /// On the last solve of a lane that failed on every rung, which a batch of one climbs alone: accepts it where it was linearised, in the last
        /// iteration allowed, where no device limits it, every voltage stood still in that iteration and in the one before, and it is left with rounding
        /// alone (DECISIONS SC18). What refuses is then a source's current that is what remains of far larger ones, and never stands still to `abstol`.
        /// Not by the rounding alone: beside a micro-ohm that hides all the current a circuit has, wherever Newton is.
        fn acceptRounding(batch: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void {
            assert(batch.lane_count == 1);
            const unknowns = batch.x[0..context.system.unknown_count];
            const stood = batch.stood;
            batch.stood = !batch.state.limited[0] and newton.voltsStand(unknowns, batch.step, context.system.voltage, optionsOf(context), 0, 1);
            if (!batch.stood or !stood or batch.state.verdicts[0] != .active or batch.state.iterations[0] + 1 != batch.state.limits[0]) return;
            const room = try gpa.alloc(f64, unknowns.len);
            defer gpa.free(room);
            if (!T.isRounding(context.system, &batch.planes, batch.stage.padded(), unknowns, null, context.accuracy.vntol, 0, room)) return;
            batch.state.verdicts[0] = .converged;
            batch.state.iterations[0] += 1;
        }

        /// Notes in `lane`'s record the cells of its point that stand between two
        /// states, from the conductances the last assembly left.
        pub fn judge(batch: *Self, gpa: Allocator, context: Context(T), lane: usize) Allocator.Error!void {
            if (context.circuit.isLinear()) return;
            var matrix: nonlinear.undecided.Matrix = .{ .pattern = context.system.conductance.pattern, .values = batch.planes.jacobian, .lane_count = batch.lane_count, .node_count = context.circuit.nodeCount() };
            // A node that a source holds is in no loop: a split's own pattern, whose entries come first, has all that matters.
            if (context.linear.split) |part| {
                matrix.pattern = part.pattern;
                matrix.node_count -= @intCast(part.sources.len);
            }
            const found = &batch.ladder.records[lane].undecided;
            found.* = try nonlinear.undecided.find(gpa, matrix, lane);
            if (context.linear.split) |part| if (found.node < part.unknowns.len) {
                found.node = part.unknowns[found.node];
            };
        }

        /// An operating point is published after Newton's last step.
        fn optionsOf(context: Context(T)) newton.Options {
            var options: newton.Options = .of(context.accuracy);
            options.keeps_last_step = true;
            return options;
        }

        /// Whether the batch is one lane with no instance field of its own.
        fn isPlain(batch: Self) bool {
            return batch.lane_count == 1 and !batch.own_fields[0];
        }

        /// The batch as P4's pass reads and writes it, `planes` of the context's system.
        fn passOf(batch: *Self, context: Context(T), planes: *T.Planes) waves.Pass(T) {
            return .{
                .circuit = context.circuit,
                .layout = context.layout,
                .system = context.system,
                .accuracy = context.accuracy,
                .pool = context.pool,
                .width = context.width,
                .site = context.site,
                .stage = &batch.stage,
                .planes = planes,
                .volts = batch.volts,
                .names = if (batch.lane_count == 1) batch.names.items else &.{},
                .x = batch.x,
                .own_fields = batch.own_fields,
            };
        }

        /// Moves every lane to the point P4's pass gives, on the context's
        /// graph or one of its own, and tells the ladder it stands near its
        /// answer; or, where P4 has nothing to offer, leaves it at the cold
        /// start, junctions included.
        fn startWaves(batch: *Self, gpa: Allocator, context: Context(T)) Allocator.Error!void {
            // The pass sums every device on a row but evaluates only those that carry a
            // current there. The rest read zero where the graph's probes staged them; a
            // graph made elsewhere never probed this stage.
            if (context.graph != null or !batch.isPlain()) @memset(batch.stage.cells, 0);
            // The pass walks from node to node, a device's inner ones too: where the devices are closed over those it takes a system that has them.
            var whole = context;
            var system: T.System = undefined;
            var planes: T.Planes = undefined;
            const closed = context.layout.closed;
            if (closed) {
                whole.layout = context.layout.opened();
                system = try T.staticUnknowns(gpa, context.circuit, whole.layout);
                errdefer system.deinit();
                planes = try .init(gpa, &system, batch.lane_count);
                whole.system = &system;
                T.stampLinear(&system, context.circuit, batch.stage, &planes, batch.volts, context.pool, context.width, context.site);
            }
            defer if (closed) {
                planes.deinit(gpa);
                system.deinit();
            };
            const given = if (closed) &planes else &batch.planes;
            var own: ?Graph = if (context.graph == null) try batch.graphOn(gpa, whole, given) else null;
            defer if (own) |*built| built.deinit(gpa);
            if (context.graph orelse if (own) |*built| built else null) |graph| {
                batch.census = try waves.start(T, gpa, graph, batch.passOf(whole, given));
                if (graph.named.len > 0 and batch.ladder.held[0]) batch.ladder.letGo(0);
                for (batch.state.limits, 0..) |*limit, lane| limit.* = batch.ladder.nearStart(lane) orelse limit.*;
                assembly.seedLimits(context.circuit, context.layout, &batch.stage, batch.x, context.pool);
            } else assembly.seedJunctions(context.circuit, context.layout, &batch.stage, batch.x, context.pool);
        }

        /// Makes the iterate of every lane the ladder moved the previous
        /// point of its limiting devices, as `assembly.seedLimits` does for
        /// every lane before the first iteration (ngspice restores
        /// `CKTstate0` with `CKTrhsOld`). A lane set back to plain Newton
        /// from zero starts cold, junctions included, as its first would.
        fn reseed(batch: *Self, context: Context(T)) void {
            const lanes = batch.lane_count;
            const layout = context.layout;
            for (batch.stage.junction_lanes, 0..) |*flag, lane| flag.* = batch.ladder.startsCold(lane);
            for (context.circuit.batches, layout.offsets) |circuit_batch, offsets| {
                const record = device.layoutOf(device.kindOf(circuit_batch));
                if (!record.limits) continue;
                const count = @as(usize, record.unknown_count) * offsets.instance_count;
                const first = offsets.first_unknown;
                for (layout.entries[first..][0..count], first..) |unknown, entry| {
                    for (batch.ladder.moved, 0..) |moved, lane| {
                        if (moved) batch.stage.limited[laneIndex(entry, lane, lanes)] = batch.x[laneIndex(unknown, lane, lanes)];
                    }
                }
            }
        }
    };
}

// ---- tests ----

test {
    _ = waves;
    _ = late;
    _ = adrift;
}
