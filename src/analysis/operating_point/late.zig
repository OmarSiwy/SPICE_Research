//! The last rungs of an operating point's ladder, climbed by one lane alone:
//! a batch and a lane its climb left (`continuation.Ladder.waits`) or gave up
//! in; that lane's verdict, iterate and record as a batch of its own reaches
//! them out. Two rungs need more than a batch shares. ngspice's `new_gmin`
//! steps the `gmin` inside the devices, which is in their cards, one a batch:
//! here a copy of the circuit takes each step's (`DeviceGmin`). And its
//! `OPtran` lets the circuit settle in time, which needs the charges an
//! operating point's own matrix has not: here in its own system, by backward
//! Euler from the last point source stepping reached, the sources at once at
//! their values. The step doubles on every one Newton solves and falls to an
//! eighth where it does not, up to where the charges weigh nothing: a rest
//! point, reached whatever the circuit's own times are, where `OPtran` stops
//! at 10 us and gives the voltages it has then. No answer is taken from the
//! run itself: plain Newton on `f(x) = 0` starts there, under the acceptance
//! every rung has, or the lane fails.
//! Cites: ngspice 45.2 `cktop.c` (`new_gmin`) and `optran.c`; Kelley and
//! Keyes 1998 (pseudo-transient continuation, the growing step);
//! docs/DECISIONS.md C11.
//!
//! Contents:
//! - `pub const Begins = enum`: how a circuit begins to settle.
//! - `pub const Islands = struct`: the nodes that stand by their charge.
//! - `pub const DeviceGmin = struct`: a circuit whose devices read another `gmin`.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!DeviceGmin`
//!     - `pub fn deinit(devices: *DeviceGmin, gpa: Allocator) void`
//!     - `pub fn set(devices: *DeviceGmin, siemens: f64) void`
//! - `pub fn climb(comptime T: type, gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!void`
//! - `pub fn goRound(comptime T: type, gpa: Allocator, context: anytype, batch: anytype, lane: usize) Allocator.Error!void`
//! - `pub fn settle(comptime T: type, gpa: Allocator, context: anytype, own: *assembly.Stage, volts: []const f64, x: []f64, islands: Islands, begins: Begins) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const nonlinear = @import("nonlinear");
const device = @import("device");
const exec = @import("exec");
const adrift = @import("adrift.zig");
const charged = @import("charged.zig");
const heeded = @import("heeded.zig");
const loops = @import("loops.zig");
const unwired = @import("unwired.zig");
const wires = @import("wires.zig");
const assembly = @import("assembly");
const linear = @import("linear");
const newton = @import("nonlinear").newton;
const Anchor = @import("root.zig").Anchor;
const sparse_lu = @import("sparse_lu");
const Batch = core.circuit.Batch;
const Circuit = core.circuit.Circuit;
const laneIndex = core.lanes.laneIndex;

/// How a circuit begins to settle: from the volts it is given, its sources as they are or raised by shares, or at rest already but for the level of its islands,
/// which is then found without time or not at all; or as it is for a start alone, which gives up sooner.
pub const Begins = enum { as_it_is, raised, at_rest, as_a_start };

/// The nodes that stand by their charge (`adrift.of`), per unknown the island it is in (`adrift.islandsOf`), and whether they are that whatever the volts or
/// only at the point they were asked at, where a current may have reached them on the way; the loops whose current stands by its flux (`loops.zig`), and the
/// conductances that hold a node from outside.
pub const Islands = struct { nodes: []const core.UnknownId = &.{}, of: []const u32 = &.{}, always: bool = false, loops: []const charged.Kept = &.{}, held: []const Anchor = &.{} };

/// A circuit that shares everything with another but its production models'
/// cards, which read a `gmin` of its own.
pub const DeviceGmin = struct {
    circuit: Circuit,
    original: *const Circuit,
    batches: []Batch,
    /// Their parts, batch by batch.
    parts: []core.circuit.Part,
    /// Every production card, one after the other.
    words: []f64,

    /// The circuit as it is. Caller must `deinit` it with `gpa`, and never
    /// the circuit inside it.
    pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!DeviceGmin {
        var count: usize = 0;
        for (circuit.batches) |batch| if (isProduction(batch)) for (batch.parts) |part| {
            count += part.card.len;
        };
        const words = try gpa.alloc(f64, count);
        errdefer gpa.free(words);
        const parts = try gpa.alloc(core.circuit.Part, circuit.parts.len);
        errdefer gpa.free(parts);
        const batches = try gpa.dupe(Batch, circuit.batches);
        var first: usize = 0;
        for (batches) |*batch| {
            const own = parts[first..][0..batch.parts.len];
            @memcpy(own, batch.parts);
            batch.parts = own;
            first += own.len;
        }
        var devices: DeviceGmin = .{ .circuit = circuit.*, .original = circuit, .batches = batches, .parts = parts, .words = words };
        devices.circuit.batches = batches;
        return devices;
    }

    /// Frees what `init` allocated, with the same `gpa`.
    pub fn deinit(devices: *DeviceGmin, gpa: Allocator) void {
        gpa.free(devices.batches);
        gpa.free(devices.parts);
        gpa.free(devices.words);
        devices.* = undefined;
    }

    /// Has every production device read `siemens`; a card that cannot, for
    /// its model then has another shape, stays as it was given.
    pub fn set(devices: *DeviceGmin, siemens: f64) void {
        var room: [core.circuit.held_words_max]f64 = undefined;
        var first: usize = 0;
        var next: usize = 0;
        for (devices.original.batches, devices.batches) |given, *batch| {
            const own = devices.parts[next..][0..given.parts.len];
            next += own.len;
            if (isProduction(given)) for (given.parts, own) |part, *into| {
                const card = devices.words[first..][0..part.card.len];
                first += card.len;
                @memcpy(card, part.words(&room));
                // Where the model refuses, the card is the given one, word for word.
                device.setGmin(given, card, siemens) catch @memcpy(card, part.words(&room));
                into.card = card;
                into.moved = .{};
            };
            batch.card = own[0].card;
        }
    }
};

/// The first step, in seconds: ngspice's, a tenth of its 100 ns.
const step_first = 1e-8;
/// The step at which a circuit is at rest: any charge a circuit of volts and
/// farads holds then drives under a millionth of a gmin's current a volt.
const step_last = 1e6;
/// And where no rounding grows with the step: a leak that is nothing at 0 V, as a thin oxide's is, has then come to its end too.
const step_last_summed = 1e30;
/// The most a step raises the sources by, of their value: what the path of a gate charge is resolved to.
const rise_max = 1.0 / 16.0;
/// The parts such a step's path is walked in once it is solved: a sum along the path is a trapezoid's in each, and that costs no solve.
const rise_parts = 10;
/// The steps tried, taken or not, before the run gives up.
const steps_max = 400;
/// Those of a start: `layout_rw`, 162,890 transistors, takes 184. A circuit that swings has no rest either way, and its steps with at most two thirds of the nodes come on top of twice
/// `steps_max` of its own: 256 of them are under 22% of those, 8% on `digital_pll_use`.
const start_steps_max = 256;

/// Climbs on with every lane of `batch` (`operating_point.Batch`) that its
/// climb left waiting or failed, each as a batch of one: the devices' own
/// `gmin` where it waits, source stepping if that fails, Newton from
/// where the circuit comes to rest in time if every rung before did, and
/// plain Newton once more that may stop at rounding. Its
/// verdict, iterate and record are then the batch's. A batch without such a
/// lane is untouched, and nothing is allocated for it.
/// Errors: `OutOfMemory`. Asserts that no lane runs.
pub fn climb(comptime T: type, gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!void {
    assert(!batch.state.running());
    const lanes = batch.lane_count;
    const stand = for (batch.state.verdicts, 0..) |verdict, lane| {
        if (verdict != .converged or isRounded(batch, lane)) break false;
    } else true;
    if (stand and batch.loops.len == 0) return;
    // A climb around islands that are held for it is one step of finding them: it looks for no more, or it would begin itself again.
    const is_step = for (batch.anchors.items) |anchor| {
        if (!anchor.isHeld()) break true;
    } else false;
    // One with the sums of its wires in it has no node that its rows do not know.
    const is_summed = context.system.summed != null;
    const nodes = if (stand or is_step or is_summed) &.{} else try adrift.of(gpa, context.circuit, context.pool, context.site, null);
    defer gpa.free(nodes);
    for (0..lanes) |lane| {
        const converged = batch.state.verdicts[lane] == .converged;
        // Beside a loop of coils and sources the matrix is singular on every rung: nothing is tried without the loop's flux.
        if (!converged and !is_step and !is_summed and try climbRound(gpa, context, batch, lane, false)) continue;
        if (converged and (nodes.len == 0 or !isRounded(batch, lane))) {
            if (batch.loops.len > 0) try goRound(T, gpa, context, batch, lane) else if (!is_step and !is_summed and batch.numeric.isRounded(lane)) try wires.solve(T, gpa, context, batch, lane, nodes);
            continue;
        }
        var alone: @TypeOf(batch.*) = try .init(gpa, context, 1);
        defer alone.deinit(gpa);
        alone.own_fields[0] = batch.own_fields[lane];
        inline for (.{ .{ alone.volts, batch.volts }, .{ alone.stage.fields, batch.stage.fields } }) |pair| {
            for (pair[0], 0..) |*value, entry| value.* = pair[1][laneIndex(entry, lane, lanes)];
        }
        for (batch.anchors.items) |anchor| if (anchor.isHeld() and anchor.lane == lane) {
            try alone.anchors.append(gpa, .{ .node = anchor.node, .volts = anchor.volts, .siemens = anchor.siemens });
        };
        const held = try gpa.dupe(Anchor, alone.anchors.items);
        defer gpa.free(held);
        alone.loops = try gpa.dupe(charged.Kept, batch.loops);
        alone.ladder.copyLane(0, &batch.ladder, lane);
        alone.state.verdicts[0] = .failed;
        @memset(alone.x, 0);
        alone.stampStepSize(context);
        if (alone.ladder.waits(0)) {
            var devices: DeviceGmin = try .init(gpa, context.circuit);
            defer devices.deinit(gpa);
            var stepped = context;
            stepped.circuit = &devices.circuit;
            alone.state.restart(0, alone.ladder.startDeviceGmin(0));
            assembly.seedLimits(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
            var read: f64 = 0;
            while (alone.state.running()) {
                const asked = alone.ladder.device_gmin[0];
                if (asked != 0 and asked != read) {
                    devices.set(asked);
                    // A batch may have gone from its own card to the given one or back, on the same circuit.
                    alone.stage.shared.asked = null;
                }
                read = asked;
                try alone.iterate(gpa, if (asked != 0) stepped else context);
            }
        }
        var strays: []core.UnknownId = &.{};
        defer gpa.free(strays);
        // Whose currents sum to nothing with whose, where some node stands by its charge.
        var island_of: []u32 = if (nodes.len > 0) try adrift.islandsOf(gpa, context.circuit, context.system.voltage, context.pool, context.site, null) else &.{};
        defer gpa.free(island_of);
        // One with a node that is held stands by that node.
        const afloat_nodes = try gpa.alloc(core.UnknownId, nodes.len);
        defer gpa.free(afloat_nodes);
        for (held) |anchor| if (nodes.len > 0 and island_of[anchor.node.index()] != adrift.no_island) std.mem.replaceScalar(u32, island_of, island_of[anchor.node.index()], adrift.no_island);
        var left: usize = 0;
        for (nodes) |node| if (island_of[node.index()] != adrift.no_island) {
            afloat_nodes[left] = node;
            left += 1;
        };
        const fixed = afloat_nodes[0..left];
        var felt = fixed.len > 0 and (try adrift.atDevice(gpa, context.circuit, fixed, .curve) != null or try adrift.areFelt(gpa, context.circuit, island_of, context.pool, context.site, null));
        // Nothing comes to rest in time around a node that is held (DECISIONS C16).
        if (alone.state.verdicts[0] != .converged and held.len == 0 and nodes.len == 0) {
            // What the devices remember before any time has passed.
            const unknowing = try gpa.dupe(f64, alone.stage.state.committed);
            defer gpa.free(unknowing);
            // From the last share of the sources that was solved, or from zero.
            @memcpy(alone.x[0..alone.ladder.saved.len], alone.ladder.saved);
            if (try settle(T, gpa, context, &alone.stage, alone.volts, alone.x, .{}, .as_it_is)) {
                const settled = try gpa.dupe(f64, alone.x);
                defer gpa.free(settled);
                // First with the positions it came to rest with, if those are not what its controls alone would give; a point is one only if none of them turns there.
                const kept = !std.mem.eql(f64, alone.stage.state.committed, unknowing);
                for ([_]bool{ true, false }) |keeps| {
                    if (keeps and !kept) continue;
                    if (!keeps) @memcpy(alone.stage.state.committed, unknowing);
                    @memcpy(alone.x, settled);
                    alone.state.restart(0, alone.ladder.startSettled(0));
                    assembly.seedLimits(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
                    while (alone.state.running()) try alone.iterate(gpa, context);
                    if (alone.state.verdicts[0] == .converged and !(keeps and turns(context.circuit, context.layout, &alone.stage, alone.x, context.pool, context.width, context.site))) break;
                    alone.state.verdicts[0] = .failed;
                    alone.ladder.refuseSettled(0);
                }
            }
            // What holds a node elsewhere may be nothing here, and then its charge says where it stands (DECISIONS C18).
            if (alone.state.verdicts[0] != .converged and !is_step and !is_summed) {
                strays = try adrift.of(gpa, context.circuit, context.pool, context.site, alone.x);
                if (strays.len > 0) island_of = try adrift.islandsOf(gpa, context.circuit, context.system.voltage, context.pool, context.site, alone.x);
                felt = strays.len > 0 and try adrift.areFelt(gpa, context.circuit, island_of, context.pool, context.site, alone.x);
            }
        }
        const islands = if (fixed.len > 0) fixed else strays;
        if (alone.state.verdicts[0] != .converged and islands.len > 0) {
            // From zero, so that the nodes without a DC path start without charge; where a gate's
            // charge is summed along the path the sources are raised, for the slow rise is that
            // path (DECISIONS C14). No solve of the resting circuit can confirm the point.
            const raised = try adrift.atDevice(gpa, context.circuit, islands, .memory) != null;
            const afloat: Islands = .{ .nodes = islands, .of = island_of, .always = fixed.len > 0, .loops = alone.loops, .held = held };
            var climbed = false;
            // A point that rounding alone gave them is the rest's: its state stays, and they are let go from there (DECISIONS C17).
            if (converged) for (alone.x, 0..) |*value, unknown| {
                value.* = batch.x[laneIndex(unknown, lane, lanes)];
            };
            // Where nobody feels them the rest of the circuit stands as it would without them, and only their level is left to be found (DECISIONS C19): not by a
            // charge that has a path, which one leap from the held point would be.
            var rests = !raised and !context.circuit.isLinear() and (converged or !felt and try climbHolding(gpa, context, &alone, islands)) and
                try settle(T, gpa, context, &alone.stage, alone.volts, alone.x, afloat, .at_rest);
            climbed = rests;
            // The settling of a layout is its wires': where it is mostly those, the circuit without them settles, and this one ends where that one stands (DECISIONS C21).
            if (!rests and !raised and afloat.always and held.len == 0 and !context.circuit.isLinear() and try unwired.start(T, gpa, context, &alone.stage, alone.volts, alone.x)) {
                alone.ladder.refuseSettled(0);
                alone.anchors.shrinkRetainingCapacity(held.len);
                rests = try settle(T, gpa, context, &alone.stage, alone.volts, alone.x, afloat, .at_rest) and try isDecided(T, gpa, context, &alone);
            }
            if (!rests) {
                alone.ladder.refuseSettled(0);
                alone.anchors.shrinkRetainingCapacity(held.len);
                @memset(alone.x, 0);
                rests = try settle(T, gpa, context, &alone.stage, alone.volts, alone.x, afloat, if (raised) .raised else .as_it_is);
            }
            if (!rests and !context.circuit.isLinear()) {
                // The rest of the circuit climbs with them held at 0 V, and they are let go from there.
                climbed = try climbHolding(gpa, context, &alone, islands);
                rests = climbed and try settle(T, gpa, context, &alone.stage, alone.volts, alone.x, afloat, .as_it_is);
            }
            alone.ladder.records[0].adrift = fixed.len > 0;
            if (rests and strays.len > 0) alone.ladder.records[0].stray = strays[0].index();
            alone.state.verdicts[0] = if (rests) .converged else .failed;
            if (rests and !climbed) alone.ladder.acceptSettled(0);
            if (!rests) alone.ladder.records[0].converged_on = null else noteLoops(context, &alone, 0);
            alone.anchors.shrinkRetainingCapacity(held.len);
        }
        if (alone.state.verdicts[0] == .failed and held.len == 0 and islands.len == 0) {
            // Nothing found it. What is told of a failure is told of the climb's end.
            const ended = try gpa.dupe(f64, alone.x);
            defer gpa.free(ended);
            if (!try startLast(gpa, context, &alone)) @memcpy(alone.x, ended);
        }
        if (alone.state.verdicts[0] == .converged and alone.loops.len > 0 and islands.len == 0) try goRound(T, gpa, context, &alone, 0);
        // No Newton step ended at a settled point, nor where a climb gave up: its matrix is assembled there.
        assembleAt(T, context, &alone);
        if (alone.state.verdicts[0] == .converged) try alone.judge(gpa, context, 0) else alone.ladder.records[0].unbalanced = try alone.missing(gpa, context, 0);
        alone.nameSmallPivots(context);
        batch.ladder.copyLane(lane, &alone.ladder, 0);
        batch.state.verdicts[lane] = alone.state.verdicts[0];
        for (alone.x, 0..) |value, unknown| batch.x[laneIndex(unknown, lane, lanes)] = value;
        for (alone.stage.state.committed, 0..) |value, entry| batch.stage.state.committed[laneIndex(entry, lane, lanes)] = value;
        // A source that something steers may leave the matrix of a loop regular: asked last, so no circuit that has its point without this gets another.
        if (batch.state.verdicts[lane] != .converged and !is_step and !is_summed) _ = try climbRound(gpa, context, batch, lane, true);
        if (!is_step and !is_summed and batch.loops.len == 0) try wires.solve(T, gpa, context, batch, lane, islands);
    }
}

/// Lets the one lane at `x` (its unknowns, then ground) settle in time with
/// its sources at `volts` and the instance fields of `own`, every one from
/// now on as it is: `x` then holds the last point reached. Returns whether
/// it came to rest, and then the positions that devices hold there, unless one turns at the last, are `own`'s: a switch inside its band stands where it came from, which
/// no solve of the resting circuit can tell. False leaves `x` where the steps gave up and `own` as it was. With the nodes
/// of `islands` (`adrift.zig`), whose charge every step keeps, rest is the
/// first point that balances its resting currents by SPICE's own tolerances
/// and lies within Newton's of the one before. Where it `begins` `raised` the sources come
/// on by shares of their value, no more than `rise_max` a step. Builds the
/// technique's system with its charges, and frees it.
/// Errors: `OutOfMemory`. Asserts one lane's planes.
pub fn settle(comptime T: type, gpa: Allocator, context: anytype, own: *assembly.Stage, volts: []const f64, x: []f64, islands: Islands, begins: Begins) Allocator.Error!bool {
    const circuit = context.circuit;
    const layout = context.layout.opened();
    const pool = context.pool;
    const width = context.width;
    const site = context.site;
    const island_of = islands.of;
    const n: usize = circuit.unknown_count;
    assert(x.len == n + 1 and x[n] == 0);
    // That of the climb where it has the sums of wires, which keep their charges whatever the step.
    const summed: ?*const T.System = if (@hasField(@TypeOf(context), "system") and context.system.summed != null) context.system else null;
    var own_system: ?T.System = if (summed == null) try T.unknowns(gpa, circuit, layout) else null;
    defer if (own_system) |*made| made.deinit();
    const system = summed orelse &own_system.?;
    const pattern = system.conductance.pattern;
    var symbolic = sparse_lu.Symbolic.init(gpa, pattern, .minimum_degree) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => return false, // not at rest with its charges either
    };
    defer symbolic.deinit(gpa);
    var numeric: sparse_lu.Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    assert(stage.fields.len == own.fields.len and stage.state.committed.len == own.state.committed.len);
    @memcpy(stage.fields, own.fields);
    var planes: T.Planes = try .init(gpa, system, 1);
    defer planes.deinit(gpa);
    var state: newton.State = try .init(gpa, 1, context.accuracy.itl4);
    defer state.deinit(gpa);
    const room = try gpa.alloc(f64, 7 * n + 3 + pattern.slotCount());
    defer gpa.free(room);
    const charge = room[0..n];
    const history = room[n..][0..n];
    const step = room[2 * n ..][0..n];
    const next = room[3 * n ..][0 .. n + 1];
    const jacobian_step = room[4 * n + 1 ..][0..pattern.slotCount()];
    const magnitude = room[4 * n + 1 + pattern.slotCount() ..][0..n];
    const stood = room[5 * n + 1 + pattern.slotCount() ..][0 .. n + 1];
    const came = room[6 * n + 2 + pattern.slotCount() ..];

    // The step-size planes at zero; then the charges at the start.
    @memset(next, 0);
    assembly.linearize(.step_size, circuit, layout, &stage, next, pool, width, site);
    T.stampLinear(system, circuit, stage, &planes, volts, pool, width, site);
    // Nodes without a DC path keep the charge they have with everything at 0 V.
    for ([_][]f64{ next, x }, [_][]f64{ step, charge }) |at, held| {
        assembly.seedLimits(circuit, layout, &stage, at, pool);
        assembly.acceptStep(circuit, layout, &stage, at, &.{true}, pool, width, site);
        assembly.linearize(.iteration, circuit, layout, &stage, at, pool, width, site);
        T.charges(system, &stage, &planes, at[0..n], held, pool, width);
    }
    for (island_of, 0..) |island, row| if (island != adrift.no_island) {
        charge[row] = step[row];
    };
    const began = try gpa.dupe(f64, charge);
    defer gpa.free(began);

    // Without time where it can be: a linear circuit has one point with these charges and fluxes, or none.
    const resting: charged.Own(T) = .{ .layout = layout, .system = system, .stage = &stage, .planes = &planes };
    if (islands.nodes.len + islands.loops.len > 0 and (circuit.isLinear() or begins == .at_rest)) {
        return try charged.rest(T, gpa, context, resting, islands, charge, x) == .rests and !turns(circuit, layout, &stage, x, pool, width, site) and remembered(circuit, layout, own, stage);
    }

    var options: newton.Options = .of(context.accuracy);
    options.keeps_last_step = false;
    const lifted = try gpa.alloc(f64, volts.len);
    defer gpa.free(lifted);
    var share: f64 = if (begins == .raised) 0 else 1;
    var rise: f64 = rise_max;
    var h: f64 = step_first;
    var asked_from: f64 = 0;
    for (0..if (begins == .as_a_start) start_steps_max else steps_max) |_| {
        const weight = [1]f64{1 / h};
        const height = @min(1, share + rise);
        if (height != share) {
            for (lifted, volts) |*now, full| now.* = height * full;
            T.stampLinear(system, circuit, stage, &planes, lifted, pool, width, site);
        }
        T.stampCompanion(system, &planes, &weight, jacobian_step, pool, width);
        for (history, charge) |*past, q| past.* = -weight[0] * q;
        @memcpy(next, x);
        assembly.seedLimits(circuit, layout, &stage, next, pool);
        if (state.verdicts[0] != .active) state.restart(0, context.accuracy.itl4);
        while (state.running()) {
            assembly.linearize(.iteration, circuit, layout, &stage, next, pool, width, site);
            T.assembleTransient(system, &stage, &planes, next[0..n], .{ .weights = &weight, .jacobian_step = jacobian_step, .history = history }, pool, width, site);
            for (islands.held) |anchor| anchor.load(pattern, null, .{ .lane_count = 1, .jacobian = planes.jacobian, .residual = planes.residual, .x = next[0..n], .volts = &.{} }, height);
            const factored = probe.begin(site.io, site.ledger);
            const pairs = try sparse_lu.factor(&symbolic, &numeric, planes.jacobian, .of(context.accuracy), gpa, pool, width);
            state.fail(numeric.singular);
            probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
            const solved = probe.begin(site.io, site.ledger);
            for (step, planes.residual) |*entry, residual| entry.* = -residual;
            sparse_lu.solve(&numeric, step, pool, width);
            assembly.limitedLanes(circuit, layout, &stage, state.limited);
            // What it is left with may be rounding alone, as in a transient's step: cut short, a step beside a large capacitor is only that.
            try charged.endAtRounding(T, gpa, context, resting, &state, next, .{ .weights = &weight, .jacobian_step = jacobian_step, .history = history }, magnitude);
            newton.accept(&state, next[0..n], step, system.voltage, options, pool, width);
            probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 1);
        }
        if (state.verdicts[0] != .converged) {
            h /= 8;
            rise /= 2;
            // ngspice gives up at 1e-9 of its largest step; so does this, of its first.
            if (h < step_first * 1e-9) return false;
            continue;
        }
        const rose = height != share;
        share = height;
        rise = @min(rise_max, 2 * rise);
        var still = islands.nodes.len > 0 and share == 1;
        for (x[0..n], next[0..n], system.voltage) |old, new, is_voltage| {
            still = still and newton.rowWithin(core.lanes.Lanes(f64, 1), old, new, if (is_voltage) context.accuracy.vntol else context.accuracy.abstol, context.accuracy.reltol);
        }
        @memcpy(came, x);
        @memcpy(x, next);
        T.charges(system, &stage, &planes, x[0..n], charge, pool, width);
        // Where a position turns nothing rests, however still the volts are.
        const turned = turns(circuit, layout, &stage, x, pool, width, site);
        const balances = still and !turned and h >= asked_from and balances: {
            // The resting currents alone: the step's residual without what its charges moved.
            for (step, planes.residual, history, charge) |*rest, residual, past, q| rest.* = residual - (weight[0] * q + past);
            const point = .{ .circuit = circuit, .layout = layout, .system = system, .accuracy = context.accuracy };
            const scratch = try gpa.alloc(f64, nonlinear.balance.roomOf(point));
            defer gpa.free(scratch);
            break :balances nonlinear.balance.missing(scratch, point, .{ .lanes = 1, .x = x, .planes = &planes, .cells = stage.cells, .residual = step, .strict = true, .anchors = islands.held }, 0) == null;
        };
        if (islands.always) {
            // No current reaches it, so its charge is for good what it began with. What a step makes of it is off by the rounding of its currents times the step's length, soon more than all it has.
            @memset(step, 0);
            for (island_of, began, charge) |island, had, q| if (island != adrift.no_island) {
                step[island] += had - q;
            };
            for (island_of, step, charge, 0..) |island, lost, *q, row| if (island == row) {
                q.* += lost;
            };
        } else for (island_of, 0..) |island, row| if (island != adrift.no_island) {
            // What Newton left of the step is made up by the next one, or an island would lose it for good: at a device's inner node as well.
            charge[row] -= h * planes.residual[row];
        };
        // In so short a time a slow node has not moved either: what rests is found without time from here, or the steps go on.
        if (balances) @memcpy(stood, x);
        if (balances) switch (try charged.rest(T, gpa, context, resting, islands, charge, x)) {
            // Nothing confirms it, so it is believed when no node can still be on its way.
            .unsure => if (h >= step_last) return remembered(circuit, layout, own, stage) else {
                asked_from = step_last;
            },
            // Only where the settling stands: farther off, a slow node was still on its way, or this is another state than time leads to.
            .rests => {
                const stays = for (stood[0..n], x[0..n], system.voltage, island_of) |old, new, is_voltage, island| {
                    if (is_voltage and island == adrift.no_island and !newton.rowWithin(core.lanes.Lanes(f64, 1), old, new, 10 * context.accuracy.vntol, 10 * context.accuracy.reltol)) break false;
                } else true;
                if (stays and !turns(circuit, layout, &stage, x, pool, width, site)) return remembered(circuit, layout, own, stage);
                @memcpy(x, stood);
                asked_from = 8 * h;
            },
            .nowhere => asked_from = 8 * h,
        };
        if (rose) for (1..rise_parts) |part| {
            const way = @as(f64, @floatFromInt(part)) / rise_parts;
            for (next, came, x) |*between, from, to| between.* = from + way * (to - from);
            assembly.acceptStep(circuit, layout, &stage, next, &.{true}, pool, width, site);
        };
        assembly.acceptStep(circuit, layout, &stage, x, &.{true}, pool, width, site);
        if (rose) {
            // The parts sum to another charge than the step did. The next step starts from it, or their difference would be a current; an island makes it up in volts.
            assembly.linearize(.iteration, circuit, layout, &stage, x, pool, width, site);
            T.charges(system, &stage, &planes, x[0..n], step, pool, width);
            for (charge, step, island_of) |*q, now, island| if (island == adrift.no_island) {
                q.* = now;
            };
        }
        if (h >= if (summed == null) @as(f64, step_last) else step_last_summed) return islands.nodes.len == 0 and (turned or remembered(circuit, layout, own, stage));
        h *= 2;
    }
    return false;
}

/// Gives every loop of `batch` the current that leaves it without a flux, at the point of `lane`, where the coil that closes it has none (DECISIONS C23). The
/// lane fails where volts are left across such a coil, or its loops' fluxes do not say what flows. Errors: `OutOfMemory`.
pub fn goRound(comptime T: type, gpa: Allocator, context: anytype, batch: anytype, lane: usize) Allocator.Error!void {
    const lanes = batch.lane_count;
    var alone = try heeded.loneOf(gpa, context, batch, lane);
    defer alone.deinit(gpa);
    for (alone.x, 0..) |*value, unknown| value.* = batch.x[laneIndex(unknown, lane, lanes)];
    const of = try gpa.alloc(u32, context.circuit.unknown_count);
    defer gpa.free(of);
    @memset(of, adrift.no_island);
    if (!try settle(T, gpa, context, &alone.stage, alone.volts, alone.x, .{ .of = of, .loops = batch.loops, .held = alone.anchors.items }, .at_rest)) {
        batch.state.verdicts[lane] = .failed;
        batch.ladder.refuseSettled(lane);
        // Through the ohm before a closing coil flow as many amperes as volts are left across it.
        var most = context.accuracy.vntol;
        for (batch.loops) |one| if (one.row == one.into and @abs(alone.x[one.row]) > most) {
            most = @abs(alone.x[one.row]);
            batch.ladder.records[lane].unbalanced = .{ .unknown = one.row, .amount = @floatCast(alone.x[one.row]) };
            batch.ladder.records[lane].loop = one.row;
        };
        return;
    }
    for (alone.x, 0..) |value, unknown| batch.x[laneIndex(unknown, lane, lanes)] = value;
    for (alone.stage.state.committed, 0..) |value, entry| batch.stage.state.committed[laneIndex(entry, lane, lanes)] = value;
    noteLoops(context, batch, lane);
}

// ---- private ----

/// Whether lane `lane` of `batch` stands on a pivot, taken or left for another row, that rounding alone can have made. Where some node has no DC path that is no
/// point, for its last pivot is nothing (DECISIONS C17). Of a climb around nodes that are held for it nobody asks.
fn isRounded(batch: anytype, lane: usize) bool {
    return for (batch.anchors.items) |anchor| {
        if (!anchor.isHeld()) break false;
    } else batch.numeric.isRounded(lane);
}

/// The matrix of the one lane of `alone` where it stands.
fn assembleAt(comptime T: type, context: anytype, alone: anytype) void {
    assembly.seedLimits(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
    assembly.linearize(.iteration, context.circuit, context.layout, &alone.stage, alone.x, context.pool, context.width, context.site);
    T.assemble(context.system, alone.stage, &alone.planes, alone.x[0..context.system.unknown_count], context.pool, context.width, context.site);
    T.hold(context.system, &alone.stage, &alone.planes, alone.x[0..context.system.unknown_count], context.accuracy);
}

/// Whether no cell stands between two states where the one lane of `alone` came to rest. Without its wires a circuit may not have had what chooses one.
fn isDecided(comptime T: type, gpa: Allocator, context: anytype, alone: anytype) Allocator.Error!bool {
    assembleAt(T, context, alone);
    try alone.judge(gpa, context, 0);
    // The point that is told is judged by itself.
    defer alone.ladder.records[0].undecided = .{};
    return alone.ladder.records[0].undecided.cells == 0;
}

/// Climbs once more from zero, with the one lane of `alone`, with 1 S from each of `nodes` to ground: no direct current reaches them, so that holds them at
/// 0 V and moves nothing else (DECISIONS C14). Returns whether it converged; the caller lets them go. Asserts a lane that failed.
fn climbHolding(gpa: Allocator, context: anytype, alone: anytype, nodes: []const core.UnknownId) Allocator.Error!bool {
    assert(alone.lane_count == 1);
    for (nodes) |node| try alone.anchors.append(gpa, .{ .node = node });
    alone.stands = false;
    @memset(alone.x, 0);
    alone.state.restart(0, alone.ladder.coldStart(0));
    assembly.seedJunctions(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
    try alone.solve(gpa, context);
    return alone.state.verdicts[0] == .converged or (!alone.ladder.waits(0) and try startLast(gpa, context, alone));
}

/// Climbs from the beginning with `lane`, which failed, and the loops of the circuit, also those that a steered source closes where `steered` (`loops.of`): each
/// closing coil has 1 ohm in series there (`Batch.loops`). A loop in which plain sources leave volts ends the lane without a climb. False, and nothing done, where
/// those are no more than the batch had.
fn climbRound(gpa: Allocator, context: anytype, batch: anytype, lane: usize, steered: bool) Allocator.Error!bool {
    const found = try loops.of(gpa, context.circuit, steered);
    defer gpa.free(found);
    if (loops.howMany(found) <= loops.howMany(batch.loops)) return false;
    if (!steered) if (loops.leftBy(found, context, batch.volts, lane, batch.lane_count)) |left| {
        batch.ladder.refuseSettled(lane);
        batch.ladder.records[lane].unbalanced = left;
        batch.ladder.records[lane].loop = left.unknown;
        return true;
    };
    for (0..batch.x.len / batch.lane_count) |unknown| batch.x[laneIndex(unknown, lane, batch.lane_count)] = 0;
    try heeded.solveAlone(gpa, context, batch, lane, found);
    // A sweep's next point has them from its first iteration.
    if (batch.lane_count == 1) {
        gpa.free(batch.loops);
        batch.loops = &.{};
        batch.loops = try gpa.dupe(charged.Kept, found);
    }
    return true;
}

/// Notes in the record of `lane` which coil closes the loop with the most current anywhere in it at its point, and whether it has any: nothing goes round a
/// transformer that rests on its source.
fn noteLoops(context: anytype, batch: anytype, lane: usize) void {
    const record = &batch.ladder.records[lane];
    var most: f64 = -1;
    for (batch.loops) |one| {
        const amperes = @abs(batch.x[laneIndex(one.row, lane, batch.lane_count)]);
        if (amperes > most) most, record.loop = .{ amperes, one.into };
    }
    record.goes_round = most > context.accuracy.abstol / context.accuracy.reltol;
}

/// Plain Newton once more from zero with the one lane of `alone`, which failed on every rung; it may now stop where rounding alone is left (DECISIONS SC18): last,
/// so that no lane that has a point gets another. Returns whether it converged.
fn startLast(gpa: Allocator, context: anytype, alone: anytype) Allocator.Error!bool {
    @memset(alone.x, 0);
    alone.state.restart(0, alone.ladder.lastStart(0));
    assembly.seedJunctions(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
    while (alone.state.running()) try alone.iterate(gpa, context);
    return alone.state.verdicts[0] == .converged;
}

/// Whether a device of `stage` that holds a position takes another one at `x`, by its own rule: the point that a solve found with the old one is then none.
/// Leaves the new ones in the pending plane.
fn turns(circuit: *const Circuit, layout: assembly.Layout, stage: *assembly.Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) bool {
    if (layout.state_count == 0) return false;
    assembly.accept(circuit, layout, stage, x, pool, width, site);
    return for (circuit.batches, layout.offsets) |batch, offsets| {
        if (!device.holdsPosition(batch)) continue;
        const by_sign = isProduction(batch); // a switch, closed where its state is positive
        for (0..assembly.stateCount(batch)) |index| {
            for (stage.stateColumn(stage.state.committed, offsets, @intCast(index)), stage.stateColumn(stage.state.pending, offsets, @intCast(index))) |old, new| {
                if (if (by_sign) (old > 0) != (new > 0) else old != new) return true;
            }
        }
    } else false;
}

/// Gives `own` the positions that the devices of `stage` hold; its pending plane keeps what it had. What another device sums along
/// its path, a charge, is of the path here and not of the point. Returns true.
fn remembered(circuit: *const Circuit, layout: assembly.Layout, own: *assembly.Stage, stage: assembly.Stage) bool {
    for (circuit.batches, layout.offsets) |batch, offsets| if (device.holdsPosition(batch)) for (0..assembly.stateCount(batch)) |index| {
        @memcpy(own.stateColumn(own.state.committed, offsets, @intCast(index)), stage.stateColumn(stage.state.committed, offsets, @intCast(index)));
    };
    return true;
}

fn isProduction(batch: Batch) bool {
    return device.productionOf(device.kindOf(batch)) != null;
}
