//! The device stage of the spine: a circuit and an unknown plane in, every
//! batch evaluated into the staging plane and a destination plane pulled
//! out of it. This is where the device kernels are driven, so it is also
//! where the `evaluate` and `assemble` regions open: once per batch and
//! once per destination plane, never per element. The layout (where each
//! batch's columns and cells sit, and which plane entry each terminal
//! reads) lives as long as the topology; the stage (the gathered columns,
//! the per-lane instance fields and the staged cells) as long as one lane
//! batch (`stage.zig`). Dispatch on the device kind is one switch per
//! batch (`run.zig`).
//! For a Newton iteration, `linearize` evaluates the batches of one value
//! plane, and a batch whose model declares `limit` is evaluated at its
//! unknowns limited against the point it was last evaluated at, with its
//! currents carried back to the iterate along its own Jacobian
//! (`kernel.limit`); the limited point is kept in the stage for the next
//! iteration. A stage that runs with bit-equal bypass (`Stage.init`'s `bypass`)
//! evaluates only the instances whose inputs changed, each distinct state
//! once, and stages the same bits (`bypass.zig`). One that replays
//! (`Stage.replay`) evaluates only the transistors that left their budget and
//! reads the others off their last linear models (`replay.zig`). A stateful model reads its
//! committed state plane while it is evaluated; `accept` writes the pending
//! plane from a point, and `acceptStep` ends the step for both.
//! Root of the `assembly` module: imports `core`, `probe`, `exec`, `events`,
//! `device`, `kernel` and `solver`. It sits above `kernel`, which is why it
//! is not part of the `device` module beside it.
//! Cites: build brief 4.2, 4.3 and 4.11; docs/ARCHITECTURE.md section 3
//! (stages 7 and 8); ngspice `niiter.c` (limiting inside the load) through
//! the `spice-engine` skill's NUMERICS.md; build brief 4.4 and 4.7 (the
//! state protocol); build brief 2.5 item 6 (bypass); docs/DECISIONS.md D8.
//!
//! Contents:
//! - `pub const Mode`: `linearize` or `residual`, from the contract.
//! - `pub const Site = struct`: where a region is recorded.
//! - `pub const Offsets`, `pub const Layout`, `pub const Staged`, `pub const Stage`, `pub const Bypass`, `pub const Remembered`, `pub const Kept`, `pub const stateCount`: the layout and the planes (`stage.zig`).
//! - `pub const Place`, `pub const places_max`, `pub const placesOf`: where a staged output enters the planes (`staged.zig`).
//! - `pub const Foretold`: whether a lane's devices stand where their slopes foretold them (`foretold.zig`).
//! - `pub const Lines`, `pub const Delay`, `pub const setMoving`, `pub const longestStep`, `pub const delaysOf`: what the lines without loss remember, and what of the matrix turns with the frequency (`lines.zig`).
//! - `pub const StepCharges`: the devices' charges that bound a transient's step (`step_charges.zig`).
//! - `pub const Blocked`, `pub const Source`: a transistor's own block of the Newton matrix (`blocks.zig`).
//! - `pub const inner`: its inner nodes, taken out of the matrix inside it.
//! - `pub const seed_inner`: those a start leaves at zero, at the volts of their terminals (`seed_inner.zig`).
//! - `pub const carryCharges`, `pub const moveCharges`: staged charges moved along their linear models (`moved_charges.zig`).
//! - `pub fn evaluate(mode: Mode, circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site) void`
//! - `pub fn seedLimits(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool) void`
//! - `pub fn zeroLimits(stage: *Stage, lane: usize) void`
//! - `pub fn seedJunctions(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool) void`
//! - `pub fn seedInstances(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, index: usize, first: u32, end: u32, pool: *exec.Pool) void`
//! - `pub fn linearize(plane: ValuePlane, circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site) void`
//! - `pub fn linearizeInstances(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, index: usize, first: u32, end: u32, pool: *exec.Pool, width: exec.Width, site: Site) void`
//! - `pub fn linearizeMoved(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, index: usize, unknown: u8, by: f64, pool: *exec.Pool, width: exec.Width, site: Site) void`
//! - `pub fn limitedLanes(circuit: *const Circuit, layout: Layout, stage: *const Stage, limited: []bool) void`
//! - `pub const canReplay`: whether replay on a budget takes a batch (`replay.zig`).
//! - `pub fn evaluations(circuit: *const Circuit, kept: ?Kept, lane: usize, iterations: u32) u64`
//! - `pub fn assemble(map: PullMap, stage: Stage, plane: []f64, pool: *exec.Pool, width: exec.Width, site: Site) void`
//! - `pub fn accept(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site) void`
//! - `pub fn look(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site) void`
//! - `pub fn acceptStep(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, accepted: []const bool, pool: *exec.Pool, width: exec.Width, site: Site) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const planes = @import("stage.zig");
const staged = @import("staged.zig");
const run = @import("run.zig");
const bypass = @import("bypass.zig");
const replay = @import("replay.zig");
const step_charges = @import("step_charges.zig");
const blocks = @import("blocks.zig");
/// The inner nodes of transistors, taken out of the matrix inside each.
pub const inner = @import("inner.zig");
/// Puts those a transient's start leaves at zero at the volts of their terminals.
pub const seed_inner = @import("seed_inner.zig");
const kept_shape = @import("kept_shape.zig");
const moved_charges = @import("moved_charges.zig");
const staging = device.staging;
const contract = device.contract;
const Batch = core.circuit.Batch;
const Circuit = core.circuit.Circuit;
const ValuePlane = core.circuit.ValuePlane;
const PullMap = staging.PullMap;

/// The lines without loss of a transient.
pub const Lines = @import("lines.zig").Lines;
/// Whether a lane's devices stand where their slopes foretold them.
pub const Foretold = @import("foretold.zig").Foretold;
/// A slot of the matrix that turns with the frequency, and those of a circuit.
pub const Delay = @import("lines.zig").Delay;
pub const delaysOf = @import("lines.zig").delaysOf;
/// Sets them moving in a stage.
pub const setMoving = @import("lines.zig").setMoving;
/// The longest step a transient may take beside them.
pub const longestStep = @import("lines.zig").longestStep;
/// The devices' charges that bound a transient's step, and their past.
pub const StepCharges = step_charges.StepCharges;
/// The staged charges of limiting batches back at the iterate, and every batch's at a step from it.
pub const carryCharges = moved_charges.carryCharges;
pub const moveCharges = moved_charges.moveCharges;
/// The transistors' own blocks of the Newton matrix: which batches have them.
pub const Blocked = blocks.Blocked;
/// A staged partial and which of its places an entry of such a block is.
pub const Source = kept_shape.Source;
/// `linearize` or `residual`: which planes an evaluation fills.
pub const Mode = contract.Mode;

/// Where a region is recorded: the clock, the ledger, and the worker and
/// query it is charged to. The thread that calls `evaluate` or `assemble`
/// must be `worker`.
pub const Site = struct { io: std.Io, ledger: ?*probe.Ledger, worker: u32, query: core.QueryId };

/// Where one batch sits in the layout.
pub const Offsets = planes.Offsets;
/// The offsets of every batch and the gather tape, built once per topology.
pub const Layout = planes.Layout;
/// What one batch stages per instance.
pub const Staged = staged.Staged;
/// Where an output of a layout record enters a plane, and the most places one has.
pub const Place = staged.Place;
pub const places_max = staged.places_max;
pub const placesOf = staged.placesOf;
/// The planes of one lane batch.
pub const Stage = planes.Stage;
/// Whether a lane batch's `linearize` evaluates every instance or runs bit-equal bypass.
pub const Bypass = planes.Bypass;
/// What bit-equal bypass keeps for one lane batch.
pub const Remembered = planes.Remembered;
/// What replay on a budget keeps for one lane batch (`Stage.replay`).
pub const Kept = replay.Kept;
/// Whether replay on a budget takes a batch.
pub const canReplay = replay.canReplay;
/// The committed state fields of one instance of a batch.
pub const stateCount = planes.stateCount;

/// Evaluates every batch of `circuit` at the unknowns `x` into the staging
/// cells of `stage`, in `mode`. `x` holds `layout.entry_count` entries of
/// `stage.lane_count` lanes; its last entry is ground. Opens one
/// `evaluate` region per batch, with the batch's instances times lanes as
/// items. The staged bytes do not depend on the pool's worker count, nor on
/// `width`. Every instance is evaluated: a later bypassed `linearize`
/// remembers nothing from before this. Allocates nothing.
/// Asserts the size of `x` and that its ground entry is zero in every lane.
pub fn evaluate(
    mode: Mode,
    circuit: *const Circuit,
    layout: Layout,
    stage: *Stage,
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
    site: Site,
) void {
    const lane_count = stage.lane_count;
    assert(x.len == @as(usize, layout.entry_count) * lane_count);
    if (std.debug.runtime_safety) for (x[x.len - lane_count ..]) |ground| assert(ground == 0);
    for (circuit.batches, layout.offsets, 0..) |batch, offsets, index| {
        const scope = probe.begin(site.io, site.ledger);
        run.gather(device.layoutOf(device.kindOf(batch)).unknown_count, stage.unknowns, offsets, layout, lane_count, x, pool);
        run.evaluate(mode, batch, offsets, stage, pool, layout.widthOf(index, width));
        const items = @as(u64, batch.instance_count) * lane_count;
        probe.end(scope, site.io, site.ledger, site.worker, site.query, .evaluate, items);
    }
    if (stage.bypass) |*remembered| @memset(remembered.remembered, false);
    @memset(stage.block_weights, std.math.nan(f64));
}

/// Makes `x` the previous point of every limiting batch, so that the first
/// `linearize` of a Newton solve evaluates each at its own unknowns. Call
/// it once before the first iteration. Allocates nothing.
/// Asserts the size of `x`.
pub fn seedLimits(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool) void {
    assert(x.len == @as(usize, layout.entry_count) * stage.lane_count and layout.offsets.len == circuit.batches.len);
    kernel.gather.run(pool, x, stage.lane_count, layout.entries, stage.limited);
    stage.moved_known = false;
    @memset(stage.junction_lanes, false);
}

/// Behind `seedLimits`, makes zero volts the previous point of `lane`'s
/// limiting batches: their first `linearize` then comes up to the lane's
/// unknowns as far as a limiter lets it, as ngspice's devices begin a
/// transient from given voltages. Asserts a lane of the stage.
pub fn zeroLimits(stage: *Stage, lane: usize) void {
    assert(lane < stage.lane_count);
    for (0..stage.limited.len / stage.lane_count) |entry| stage.limited[entry * stage.lane_count + lane] = 0;
}

/// A cold start of every lane, SPICE's `MODEINITJCT`: `seedLimits`, and the
/// next `linearize` evaluates every limiting batch, without limiting, at its
/// iterate but for the unknowns its model seeds (`seeds`), which take the
/// model's cold-start values, its currents carried back to the iterate along
/// its own Jacobian as a limited point's are. Call it once before the first
/// iteration of a solve from no earlier point; one lane starts cold alone by
/// its flag in `stage.junction_lanes`. Allocates nothing.
/// Asserts the size of `x`.
pub fn seedJunctions(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool) void {
    seedLimits(circuit, layout, stage, x, pool);
    @memset(stage.junction_lanes, true);
}

/// `seedLimits` for instances `first .. end` of batch `index` alone, before
/// the first `linearizeInstances` of a solve on them. Allocates nothing.
/// Asserts the size of `x` and that the instances lie in the batch.
pub fn seedInstances(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, index: usize, first: u32, end: u32, pool: *exec.Pool) void {
    assert(x.len == @as(usize, layout.entry_count) * stage.lane_count);
    assert(first < end);
    assert(end <= layout.offsets[index].instance_count);
    if (device.layoutOf(device.kindOf(circuit.batches[index])).limits) gatherInstances(circuit, layout, stage.limited, stage.lane_count, x, index, first, end, pool);
}

/// Evaluates, for one Newton iteration at the unknowns `x`, every batch of
/// `circuit` that stamps `plane`, in `linearize`. A batch whose model
/// declares `limit` is evaluated at the point its `limit` hook gives from
/// `x` and from its previous point in `stage.limited`, and its staged `f`
/// is then carried back to `x` along its staged `g`; `stage.limited` keeps
/// that point for the next iteration. Every other batch is evaluated as
/// `evaluate` evaluates it. With bypass, only the instances whose inputs
/// changed are evaluated, each distinct state once, and the staged bytes
/// are the same. But for a cold start and with bypass, the production
/// batches go as one run across `pool`, cut over all of them
/// (`kernel.library.run`). Opens one `evaluate` region for those and one for
/// every other batch, with the instances evaluated times lanes as items; the
/// limiting kernels run inside it. The
/// staged bytes do not depend on the worker count, nor on `width`.
/// Allocates nothing.
/// Asserts the size of `x` and that its ground entry is zero in every lane.
pub fn linearize(
    plane: ValuePlane,
    circuit: *const Circuit,
    layout: Layout,
    stage: *Stage,
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
    site: Site,
) void {
    const lane_count = stage.lane_count;
    assert(x.len == @as(usize, layout.entry_count) * lane_count);
    if (std.debug.runtime_safety) for (x[x.len - lane_count ..]) |ground| assert(ground == 0);
    if (stage.bypass) |*remembered| bypass.observe(remembered, plane, x);
    // Every limiting batch stamps the iteration plane and is evaluated whole below, but for a bypassed one's elements
    // and a replaying one's: those not evaluated stand at their iterate, on their own line, and have not moved.
    if (plane == .iteration) {
        @memset(stage.moved_lanes, false);
        stage.moved_known = stage.bypass == null;
    }
    // Limiting batches stamp the iteration plane: its pass spends the start.
    const starting = plane == .iteration and std.mem.findScalar(bool, stage.junction_lanes, true) != null;
    const alone = std.mem.allEqual(bool, stage.junction_lanes, true);
    // Batches that replay go together, as one region.
    if (stage.kept != null and plane == .iteration) {
        assert(!starting);
        const scope = probe.begin(site.io, site.ledger);
        probe.end(scope, site.io, site.ledger, site.worker, site.query, .evaluate, replay.linearize(circuit, layout, stage, x, pool, width));
    }
    const asked: planes.Asked = .{ .circuit = circuit, .plane = plane, .starting = starting, .static = stage.static, .replays = stage.kept != null, .width = width };
    if (!std.meta.eql(stage.shared.asked, asked)) share(circuit, layout, stage, asked);
    const shared = &stage.shared;
    if (shared.count > 0) {
        const scope = probe.begin(site.io, site.ledger);
        kernel.gather.run(pool, x, lane_count, layout.entries[shared.first..shared.end], stage.unknowns[shared.first * lane_count .. shared.end * lane_count]);
        kernel.library.run(pool, stage.shares[0..shared.count]);
        probe.end(scope, site.io, site.ledger, site.worker, site.query, .evaluate, shared.elements);
    }
    if (shared.others) for (circuit.batches, layout.offsets, 0..) |batch, offsets, index| {
        if (wayOf(stage, asked, batch, index) != .alone) continue;
        const scope = probe.begin(site.io, site.ledger);
        const record = device.layoutOf(device.kindOf(batch));
        run.gather(record.unknown_count, stage.unknowns, offsets, layout, lane_count, x, pool);
        const cold = starting and record.limits;
        const own = layout.widthOf(index, width);
        const all: run.Range = .{ .first = 0, .end = @as(usize, batch.instance_count) * lane_count };
        const items: u64 = if (stage.bypass != null and !cold) bypass.linearize(&stage.bypass.?, index, batch, offsets, layout.entries, stage, pool, own) else every: {
            // Beside lanes under way, their points first: then every lane at its own.
            if (!cold or !alone) run.linearize(batch, offsets, stage, all, if (cold) .nothing else .moved, pool, own);
            if (cold) {
                run.seed(batch, offsets, stage);
                stage.unlimited = true;
                run.linearize(batch, offsets, stage, all, .moved, pool, own);
                stage.unlimited = false;
            }
            // A cold start's point is none bypass remembers.
            if (stage.bypass) |*remembered| remembered.remembered[index] = false;
            break :every @as(u64, all.end) * (1 + @intFromBool(cold and !alone));
        };
        probe.end(scope, site.io, site.ledger, site.worker, site.query, .evaluate, items);
    };
    if (starting) @memset(stage.junction_lanes, false);
}

/// Evaluates instances `first .. end` of batch `index` of `circuit` in
/// `linearize` at the unknowns `x`, every lane, as `linearize` evaluates
/// them (limited against `stage.limited`, which keeps their new points):
/// the sub-batch evaluation P4 solves one wave with. Every instance is
/// computed alone, so their staged bytes are those of evaluating the whole
/// batch at `x`. A bypassed stage forgets the batch. Opens one `evaluate`
/// region, with the instances times lanes as items. Allocates nothing.
/// Asserts the size of `x` and that the instances lie in the batch.
pub fn linearizeInstances(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, index: usize, first: u32, end: u32, pool: *exec.Pool, width: exec.Width, site: Site) void {
    const lanes = stage.lane_count;
    const offsets = layout.offsets[index];
    const batch = circuit.batches[index];
    assert(x.len == @as(usize, layout.entry_count) * lanes);
    assert(first < end);
    assert(end <= offsets.instance_count);
    const scope = probe.begin(site.io, site.ledger);
    gatherInstances(circuit, layout, stage.unknowns, lanes, x, index, first, end, pool);
    run.linearize(batch, offsets, stage, .{ .first = @as(usize, first) * lanes, .end = @as(usize, end) * lanes }, .nothing, pool, layout.widthOf(index, width));
    stage.moved_known = false;
    @memset(stage.block_weights, std.math.nan(f64));
    if (stage.bypass) |*remembered| remembered.remembered[index] = false;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .evaluate, @as(u64, end - first) * lanes);
}

/// `linearizeInstances` of all of batch `index`, with one lane, where every
/// device reads its own unknown `unknown`, and each that its card merges into
/// it, `by` more than `x` holds, and the rest of its unknowns as they are: the
/// column a derivative by a device's own unknown needs, for the whole batch.
/// Allocates nothing. Asserts one lane and an unknown nothing merges away.
pub fn linearizeMoved(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, index: usize, unknown: u8, by: f64, pool: *exec.Pool, width: exec.Width, site: Site) void {
    assert(stage.lane_count == 1);
    assert(x.len == layout.entry_count);
    const batch = circuit.batches[index];
    const offsets = layout.offsets[index];
    const count: usize = offsets.instance_count;
    assert(batch.merges.len == 0 or batch.merges[unknown] == unknown);
    const scope = probe.begin(site.io, site.ledger);
    gatherInstances(circuit, layout, stage.unknowns, 1, x, index, 0, offsets.instance_count, pool);
    for (0..batch.terminal_count + batch.internal_count) |own| {
        if ((if (batch.merges.len == 0) own else batch.merges[own]) != unknown) continue;
        for (stage.unknowns[offsets.first_unknown + own * count ..][0..count]) |*value| value.* += by;
    }
    run.linearize(batch, offsets, stage, .{ .first = 0, .end = count }, .nothing, pool, layout.widthOf(index, width));
    stage.moved_known = false;
    if (stage.bypass) |*remembered| remembered.remembered[index] = false;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .evaluate, count);
}

/// Writes into `limited` whether each lane had some instance's branch
/// voltage moved by its limit hook in the last `linearize`, or has a NaN
/// iterate or point. A Newton step on such a lane is not accepted.
/// `linearize` has seen it as it evaluated; the walk over every instance is
/// for a stage that bypasses or was evaluated in part. Allocates nothing.
/// Asserts that `limited` holds one flag per lane.
pub fn limitedLanes(circuit: *const Circuit, layout: Layout, stage: *const Stage, limited: []bool) void {
    assert(limited.len == stage.lane_count);
    if (!stage.moved_known) return walkedLanes(circuit, layout, stage, limited);
    @memcpy(limited, stage.moved_lanes);
    // The walk agrees, in every checked build.
    if (std.debug.runtime_safety) walkedLanes(circuit, layout, stage, stage.moved_lanes);
    if (std.debug.runtime_safety) assert(std.mem.eql(bool, limited, stage.moved_lanes));
}

/// The device instances that `iterations` calls of `linearize` evaluated in
/// lane `lane`: all of them each time, but in a batch that replays (`kept`) those its
/// budget woke since `kept.evaluations` was last set to zero.
pub fn evaluations(circuit: *const Circuit, kept: ?Kept, lane: usize, iterations: u32) u64 {
    var count: u64 = if (kept) |replaying| replaying.evaluations[lane] else 0;
    for (circuit.batches, 0..) |batch, index| {
        const replays = if (kept) |replaying| replaying.replays(index) else false;
        if (!replays) count += @as(u64, iterations) * batch.instance_count;
    }
    return count;
}

/// Pulls one destination plane out of the staged cells: every slot of
/// `map` becomes the signed sum of its terms, in term order. Opens one
/// `assemble` region with the slots times lanes as items, as `evaluate`
/// counts instances times lanes. Allocates nothing.
/// Asserts that `plane` holds the map's slots at the stage's lane count.
pub fn assemble(map: PullMap, stage: Stage, plane: []f64, pool: *exec.Pool, width: exec.Width, site: Site) void {
    assert(plane.len == @as(usize, map.slotCount()) * stage.lane_count);
    const scope = probe.begin(site.io, site.ledger);
    kernel.reduce.run(pool, width, map, stage.cells, plane, stage.lane_count);
    const items = @as(u64, map.slotCount()) * stage.lane_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .assemble, items);
}

/// Writes into the pending state plane, for every batch whose model
/// declares `State`, the state its `accept` gives at the unknowns `x`: what
/// an accepted point leaves. The caller then commits it
/// (`stage.state.commit`) or drops it (`discard`). Opens one `evaluate`
/// region per such batch, with its instances times lanes as items. The
/// pending bytes do not depend on the worker count, nor on `width`.
/// Allocates nothing.
/// Asserts the size of `x` and that its ground entry is zero in every lane.
pub fn accept(
    circuit: *const Circuit,
    layout: Layout,
    stage: *Stage,
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
    site: Site,
) void {
    const lane_count = stage.lane_count;
    assert(x.len == @as(usize, layout.entry_count) * lane_count);
    if (std.debug.runtime_safety) for (x[x.len - lane_count ..]) |ground| assert(ground == 0);
    for (circuit.batches, layout.offsets, 0..) |batch, offsets, index| {
        const kind = device.kindOf(batch);
        if (device.layoutOf(kind).state_count == 0) continue;
        const scope = probe.begin(site.io, site.ledger);
        run.gather(device.layoutOf(kind).unknown_count, stage.unknowns, offsets, layout, lane_count, x, pool);
        run.accept(batch, offsets, stage, pool, layout.widthOf(index, width));
        const items = @as(u64, batch.instance_count) * lane_count;
        probe.end(scope, site.io, site.ledger, site.worker, site.query, .evaluate, items);
    }
    stage.looked = false;
}

/// `accept` at the point an attempt has reached, before it is known to be
/// taken: `acceptStep` at the same point then evaluates nothing.
pub fn look(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site) void {
    accept(circuit, layout, stage, x, pool, width, site);
    stage.looked = true;
}

/// Ends a time step for device state: every stateful batch's update at
/// the unknowns `x` (`accept`), committed for the lanes `accepted` flags
/// and set back for every other, so a rejected or staged lane's committed
/// state is what it was before the step (`events.state.Planes.settle`).
/// Does nothing for a circuit without state, and evaluates nothing when no
/// lane was accepted, since the two planes already agree then, nor after a
/// `look` at `x`. Allocates nothing. Asserts one flag per lane.
pub fn acceptStep(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, accepted: []const bool, pool: *exec.Pool, width: exec.Width, site: Site) void {
    assert(accepted.len == stage.lane_count);
    if (layout.state_count == 0) return;
    if (!stage.looked) {
        if (std.mem.findScalar(bool, accepted, true) == null) return;
        accept(circuit, layout, stage, x, pool, width, site);
    }
    stage.looked = false;
    stage.state.settle(accepted);
    if (std.debug.runtime_safety) assert(std.mem.eql(u8, std.mem.sliceAsBytes(stage.state.pending), std.mem.sliceAsBytes(stage.state.committed)));
}

// ---- private ----

/// Makes the shares of the run `asked` for: every pointer in one holds for as long as the stage does.
fn share(circuit: *const Circuit, layout: Layout, stage: *Stage, asked: planes.Asked) void {
    stage.shared = .{ .asked = asked, .first = layout.entries.len };
    const made = &stage.shared;
    var columns = stage.columns[stage.columns.len / 2 ..];
    for (circuit.batches, layout.offsets, 0..) |batch, offsets, index| {
        const way = wayOf(stage, asked, batch, index);
        made.others = made.others or way == .alone;
        if (way != .shared) continue;
        const elements = @as(usize, batch.instance_count) * stage.lane_count;
        stage.shares[made.count] = run.shareOf(columns, batch, offsets, stage, .{ .first = 0, .end = elements }, .moved, layout.widthOf(index, asked.width));
        columns = columns[planes.columnsNeeded(batch)..];
        // One gather for them all: what lies between is gathered from the same iterate, or not read again.
        made.first = @min(made.first, offsets.first_unknown);
        made.end = offsets.first_unknown + @as(usize, device.layoutOf(device.kindOf(batch)).unknown_count) * batch.instance_count;
        made.count += 1;
        made.elements += elements;
    }
}

/// How `linearize` evaluates batch `index`, but for one it does not or that replays: in the run shared out over batches,
/// where it goes through its library whole and at its own iterate, or alone.
fn wayOf(stage: *const Stage, asked: planes.Asked, batch: Batch, index: usize) ?enum { shared, alone } {
    if (batch.plane != asked.plane or (asked.replays and stage.kept.?.replays(index))) return null;
    const kind = device.kindOf(batch);
    const alone = stage.bypass != null or device.handWrittenOf(kind) != null or (asked.starting and device.layoutOf(kind).limits);
    return if (alone) .alone else .shared;
}

/// Gathers the unknowns of instances `first .. end` of batch `index` from
/// `x` into their columns of `plane` (`stage.unknowns` or `stage.limited`).
fn gatherInstances(circuit: *const Circuit, layout: Layout, plane: []f64, lanes: u32, x: []const f64, index: usize, first: u32, end: u32, pool: *exec.Pool) void {
    const offsets = layout.offsets[index];
    for (0..device.layoutOf(device.kindOf(circuit.batches[index])).unknown_count) |unknown| {
        const column = offsets.first_unknown + unknown * offsets.instance_count;
        kernel.gather.run(pool, x, lanes, layout.entries[column + first .. column + end], plane[(column + first) * lanes .. (column + end) * lanes]);
    }
}

/// `limitedLanes` by looking at every instance of every limiting batch.
fn walkedLanes(circuit: *const Circuit, layout: Layout, stage: *const Stage, limited: []bool) void {
    @memset(limited, false);
    for (circuit.batches, layout.offsets) |batch, offsets| {
        const record = device.layoutOf(device.kindOf(batch));
        if (!record.limits) continue;
        const count = @as(usize, offsets.instance_count) * stage.lane_count;
        var iterate: [device.contract.unknowns_max][*]const f64 = undefined;
        var point: [device.contract.unknowns_max][*]const f64 = undefined;
        for (iterate[0..record.unknown_count], point[0..record.unknown_count], 0..) |*at, *evaluated, unknown| {
            const first = (offsets.first_unknown + unknown * offsets.instance_count) * stage.lane_count;
            at.* = stage.unknowns[first..].ptr;
            evaluated.* = stage.limited[first..].ptr;
        }
        kernel.moved.mark(.{ .lanes = limited, .offset = 0, .unknown_count = record.unknown_count }, &iterate, &point, 0, count);
    }
}

// ---- tests ----

test {
    _ = planes;
    _ = run;
    _ = bypass;
    _ = step_charges;
    _ = moved_charges;
    _ = replay;
    _ = inner;
    _ = @import("turned.zig");
}
