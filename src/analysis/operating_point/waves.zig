//! P4's pass over one lane batch (registered item 7): a graph of the
//! circuit (`wave_graph.zig`) and the iterate in; out, the point ordinary
//! Newton starts from. A node a supply net holds takes the voltage of its
//! nearest source (`supplies.zig`). Then each wave's components are solved
//! in order, every earlier wave final: Newton on a component's own unknowns, a device's inner nodes from the volts of their terminals,
//! its rows' residual and Jacobian read from the instances on those rows
//! alone (`assembly.linearizeInstances`) and the linear elements' step-size
//! plane, a dense solve per lane, each node's step clamped as round 3's
//! `wave_init` clamps it.
//! A memo of solved components spares most of them their evaluations: of
//! two components of one class, a later one whose boundary lies within
//! Newton's floors (`vntol`, `abstol`) of an earlier one's
//! copies its solution, and any other starts from the solution of the one
//! whose boundary is nearest. An earlier component's boundary and solution
//! are read where they stand, in the iterate. The memo only starts Newton:
//! it copies nothing Newton does not test.
//! A component larger than `block_max` unknowns, or one of currents alone
//! that nothing reads (a rail's branch current), keeps its start values:
//! ordinary Newton solves it. Every lane is solved as if alone: its waves
//! end by its own steps, its memo holds its own components, and the
//! devices' limiting starts afresh each wave, so that an evaluation another
//! lane still needs leaves no trace in one that has settled (DECISIONS ST11).
//! Where the order hangs on nodes that the deck names (DECISIONS ST16), of a batch of one lane, the pass holds each at its volts while it solves the node's
//! component, and lets one go where what drives it would move it far: what stands behind then follows the drive and not the name.
//! The pass decides nothing Newton accepts; its
//! evaluations count in the `evaluate` region like Newton's own, each wave
//! iteration's residuals, Jacobians and dense solves in `solve` (items:
//! components times lanes).
//! Reads the technique's planes and pulls as charge/flux MNA writes them:
//! `r = G_step x + offset + f_iteration`, `J = G_step + G_iteration`
//! (`technique/charge_flux_mna.zig`), the one technique an operating point
//! runs on. Only `root.zig` imports this file.
//! Cites: build brief 2.5 item 7; round 3 `prelayout/p3_op.py` and
//! `bench.py` (`wave_init`: Newton per level, 30 iterations at most, a step
//! clamp of 0.3 V); round 5 `small/REPORT.md` S4 (the memo); ngspice's
//! acceptance through `nonlinear.newton`.
//!
//! Contents:
//! - `pub const Pass`, `pub const Graph`: what the pass reads and writes, and what it knows of the circuit.
//! - `pub const Name = struct`: a node that the deck gives volts for.
//! - `pub const Census = struct`: what the pass did.
//! - `pub fn start(comptime T: type, gpa: Allocator, graph: *const Graph, pass: Pass(T)) Allocator.Error!Census`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const probe = @import("probe");
const matrix = @import("matrix");
const device = @import("device");
const assembly = @import("assembly");
const describing = @import("wave_graph.zig");
const Waves = @import("nonlinear").wave_order.Waves;
const laneIndex = core.lanes.laneIndex;
const rowWithin = @import("nonlinear").newton.rowWithin;
const block_max = describing.block_max;
const none = describing.none;

/// What the pass reads and writes of one lane batch.
pub const Pass = describing.Pass;

/// What the pass knows of the circuit, built once and shared by every start on it.
pub const Graph = describing.Graph;

/// A node that the deck gives volts for.
pub const Name = describing.Name;

/// What the pass did, for its report.
pub const Census = struct {
    /// Waves of the DC graph; 0 when the start was refused, the iterate untouched.
    waves: u32 = 0,
    /// Unknowns in the largest component.
    largest: u32 = 0,
    /// Nodes held at their nearest source through a resistive net.
    torn: u32 = 0,
    /// Components, lane by lane, that copied an earlier one's solution.
    copied: u32 = 0,
    /// Components left to ordinary Newton: larger than `block_max`, sinks
    /// of currents alone, or still moving in some lane after `iterations_max`.
    left: u32 = 0,
};

/// Newton iterations one wave takes at most (round 3's `wave_init`).
const iterations_max = 30;

/// The largest step of a node voltage in one wave iteration, in volts
/// (round 3's `clampv`).
const clamp_volts = 0.3;

/// The most solved components of one class the memo compares a new one
/// with; past them a component that matches none is solved and forgotten.
const remembered_max = 32;

/// Instances `first .. end` of batch `batch`.
const Range = struct { batch: u32, first: u32, end: u32 };

/// The pass's scratch: what one start writes, sized once from its graph.
const Scratch = struct {
    /// The one allocation every `u32` array below is a part of.
    memory: []u32,
    /// Per unknown, its position in the block being solved, or `none`.
    local: []u32,
    /// Per instance (`graph.first_instance[batch] + instance`), the last wave that listed it.
    listed: []u32,
    /// Per class and lane, the lane's remembered blocks: the last one, how
    /// many, and per block and lane the one before it.
    last_of: []u32,
    count_of: []u32,
    earlier: []u32,
    /// Per block and lane, the block whose solution the lane copies, or `none`.
    copies: []u32,
    /// One wave's blocks some lane solves.
    leaders: []u32,
    /// Per lane, whether it still steps in this wave, then whether some
    /// block of it moved in this iteration.
    running: []bool,
    moved: []bool,
    /// One wave's instances, then its ranges.
    keys: []u64,
    ranges: []Range,
    /// Per unknown, whether the start still holds it at its nodeset; empty where it holds none.
    held: []bool,
    /// What drives a held node gets it from there where it would move it farther: a quarter of the greatest source.
    driven_volts: f64,
    /// One block's Jacobian, then its residual.
    dense: [block_max * block_max + block_max]f64,

    fn init(gpa: Allocator, graph: *const Graph, lanes: usize) Allocator.Error!Scratch {
        const blocks = graph.solved.len;
        const instances = graph.first_instance[graph.first_instance.len - 1];
        const memory = try gpa.alloc(u32, graph.waves.unknowns.len + instances + 2 * graph.class_count * lanes + (2 * lanes + 1) * blocks);
        errdefer gpa.free(memory);
        @memset(memory, none);
        const keys = try gpa.alloc(u64, instances);
        errdefer gpa.free(keys);
        const ranges = try gpa.alloc(Range, instances);
        errdefer gpa.free(ranges);
        const flags = try gpa.alloc(bool, 2 * lanes);
        var rest = memory;
        var scratch: Scratch = undefined;
        scratch.memory = memory;
        scratch.local = take(&rest, graph.waves.unknowns.len);
        scratch.listed = take(&rest, instances);
        scratch.last_of = take(&rest, graph.class_count * lanes);
        scratch.count_of = take(&rest, graph.class_count * lanes);
        @memset(scratch.count_of, 0);
        scratch.earlier = take(&rest, blocks * lanes);
        scratch.copies = take(&rest, blocks * lanes);
        scratch.leaders = take(&rest, blocks);
        scratch.keys = keys;
        scratch.ranges = ranges;
        scratch.running = flags[0..lanes];
        scratch.moved = flags[lanes..];
        assert(rest.len == 0);
        return scratch;
    }

    fn deinit(scratch: *Scratch, gpa: Allocator) void {
        gpa.free(scratch.memory);
        gpa.free(scratch.running.ptr[0 .. 2 * scratch.running.len]);
        gpa.free(scratch.keys);
        gpa.free(scratch.ranges);
        scratch.* = undefined;
    }

    /// The instances on the rows of `blocks`, as ranges of consecutive
    /// instances, batch by batch. `wave` is the first to ask for them.
    fn instancesOf(scratch: *Scratch, graph: *const Graph, blocks: []const u32, wave: u32) []const Range {
        var count: usize = 0;
        for (blocks) |block| for (graph.waves.rowsOf(block)) |row| {
            for (graph.touching[graph.row_starts[row]..graph.row_starts[row + 1]]) |key| {
                const global = graph.first_instance[@intCast(key >> 32)] + @as(u32, @truncate(key));
                if (scratch.listed[global] == wave) continue;
                scratch.listed[global] = wave;
                scratch.keys[count] = key;
                count += 1;
            }
        };
        const keys = scratch.keys[0..count];
        std.mem.sort(u64, keys, {}, std.sort.asc(u64));
        var ranges: usize = 0;
        for (keys) |key| {
            const batch: u32 = @intCast(key >> 32);
            const instance: u32 = @truncate(key);
            if (ranges > 0 and scratch.ranges[ranges - 1].batch == batch and scratch.ranges[ranges - 1].end == instance) {
                scratch.ranges[ranges - 1].end += 1;
                continue;
            }
            scratch.ranges[ranges] = .{ .batch = batch, .first = instance, .end = instance + 1 };
            ranges += 1;
        }
        assert(ranges <= count);
        return scratch.ranges[0..ranges];
    }
};

/// Writes into `pass.x` the point ordinary Newton starts from, wave by wave
/// from the point it holds. The devices' previous points are left where the
/// pass last evaluated them: the caller seeds them. Allocates its scratch
/// from `gpa` and frees it before it returns. Errors: `OutOfMemory`, with
/// `pass.x` partly moved, still a start.
/// Asserts that `graph` is the circuit's.
pub fn start(comptime T: type, gpa: Allocator, graph: *const Graph, pass: Pass(T)) Allocator.Error!Census {
    const n: usize = pass.system.unknown_count;
    const lanes = pass.stage.lane_count;
    const waves = graph.waves;
    assert(waves.unknowns.len == n);
    assert(pass.x.len == (n + 1) * lanes);
    graph.supplies.write(pass.circuit, pass.volts, lanes, pass.x);
    var scratch: Scratch = try .init(gpa, graph, lanes);
    defer scratch.deinit(gpa);
    const held = try gpa.dupe(bool, graph.named);
    defer gpa.free(held);
    scratch.held = held;
    scratch.driven_volts = 0;
    for (pass.volts) |volts| scratch.driven_volts = @max(scratch.driven_volts, 0.25 * @abs(volts));
    if (held.len > 0) for (pass.names) |name| {
        assert(lanes == 1);
        pass.x[name.row] = name.volts;
    };
    const site = pass.site;
    var census: Census = .{ .waves = waves.waveCount(), .largest = waves.largest, .torn = graph.torn, .left = graph.left };
    for (0..waves.waveCount()) |wave| {
        const blocks = waves.blocksOf(@intCast(wave));
        const recalled = probe.begin(site.io, site.ledger);
        const leaders = recall(T, graph, pass, &scratch, blocks);
        // From 0 V by steps an inner gate would pass the threshold, where a formula of BSIM4's may hold it for good (DECISIONS ST17).
        for (leaders) |block| for (waves.unknownsOf(block)) |unknown| {
            const terminal = graph.behind[unknown];
            if (terminal != none) @memcpy(pass.x[unknown * lanes ..][0..lanes], pass.x[terminal * lanes ..][0..lanes]);
        };
        const ranges = scratch.instancesOf(graph, leaders, @intCast(wave));
        for (ranges) |range| assembly.seedInstances(pass.circuit, pass.layout, pass.stage, pass.x, range.batch, range.first, range.end, pass.pool);
        probe.end(recalled, site.io, site.ledger, site.worker, site.query, .solve, 0);
        var moving: usize = 0;
        var iteration: u32 = 0;
        while (std.mem.findScalar(bool, scratch.running, true) != null and iteration < iterations_max) : (iteration += 1) {
            for (ranges) |range| assembly.linearizeInstances(pass.circuit, pass.layout, pass.stage, pass.x, range.batch, range.first, range.end, pass.pool, pass.width, site);
            const stepped = probe.begin(site.io, site.ledger);
            moving = 0;
            @memset(scratch.moved, false);
            for (leaders) |block| moving += @intFromBool(newtonStep(T, pass, graph, &scratch, block));
            @memcpy(scratch.running, scratch.moved);
            probe.end(stepped, site.io, site.ledger, site.worker, site.query, .solve, @as(u64, leaders.len) * lanes);
        }
        census.left += @intCast(moving);
        // The wave's copies, now that what they copy is solved.
        for (blocks[0]..blocks[1]) |block| for (scratch.copies[block * lanes ..][0..lanes], 0..) |from, lane| {
            if (from == none) continue;
            copySolution(waves, pass.x, lanes, lane, @intCast(block), from);
            census.copied += 1;
        };
    }
    assert(census.left <= graph.solved.len);
    return census;
}

// ---- private ----

/// The blocks of one wave (`blocks[0] .. blocks[1]`) some lane must solve,
/// each other lane of theirs set to copy a block it remembers of the same
/// class (`scratch.copies`); and in `scratch.running` the lanes that solve
/// one. A lane's block to solve starts from the solution of the nearest
/// block it remembers of an earlier wave, and is remembered itself.
fn recall(comptime T: type, graph: *const Graph, pass: Pass(T), scratch: *Scratch, blocks: [2]u32) []const u32 {
    const lanes = pass.stage.lane_count;
    var count: usize = 0;
    @memset(scratch.running, false);
    for (blocks[0]..blocks[1]) |index| {
        if (!graph.solved[index]) continue;
        const block: u32 = @intCast(index);
        var solving = false;
        for (0..lanes) |lane| {
            const class = laneIndex(graph.classes[block], lane, lanes);
            var nearest: u32 = none;
            var least = std.math.inf(f64);
            var other = if (pass.own_fields[lane]) none else scratch.last_of[class];
            while (other != none) : (other = scratch.earlier[laneIndex(other, lane, lanes)]) {
                // Distances in floors: at most 1 is as near as Newton can tell.
                const distance = boundaryDistance(T, graph, pass, lane, block, other);
                if (distance <= 1) break;
                // A block of this wave is not solved yet: near is no use of it.
                if (distance >= least or other >= blocks[0]) continue;
                least = distance;
                nearest = other;
            }
            if (other != none) {
                scratch.copies[laneIndex(block, lane, lanes)] = other;
                continue;
            }
            solving = true;
            scratch.running[lane] = true;
            if (nearest != none) copySolution(graph.waves, pass.x, lanes, lane, block, nearest);
            if (scratch.count_of[class] < remembered_max) {
                scratch.earlier[laneIndex(block, lane, lanes)] = scratch.last_of[class];
                scratch.last_of[class] = block;
                scratch.count_of[class] += 1;
            }
        }
        if (!solving) continue;
        scratch.leaders[count] = block;
        count += 1;
    }
    return scratch.leaders[0..count];
}

/// Copies lane `lane`'s solution of block `from` into block `to`, of the same class.
fn copySolution(waves: Waves, x: []f64, lanes: usize, lane: usize, to: u32, from: u32) void {
    for (waves.unknownsOf(to), waves.unknownsOf(from)) |target, source| x[laneIndex(target, lane, lanes)] = x[laneIndex(source, lane, lanes)];
}

/// How far apart the boundaries of `a` and `b`, two blocks of one class,
/// stand in lane `lane`: the largest difference of any entry over Newton's
/// floor of its kind.
fn boundaryDistance(comptime T: type, graph: *const Graph, pass: Pass(T), lane: usize, a: u32, b: u32) f64 {
    const lanes = pass.stage.lane_count;
    const n = pass.system.unknown_count;
    var widest: f64 = 0;
    for (graph.boundaryOf(a), graph.boundaryOf(b)) |of_a, of_b| {
        assert(of_a < n and of_b < n);
        const floor = if (pass.system.voltage[of_a]) pass.accuracy.vntol else pass.accuracy.abstol;
        widest = @max(widest, @abs(pass.x[laneIndex(of_a, lane, lanes)] - pass.x[laneIndex(of_b, lane, lanes)]) / floor);
    }
    return widest;
}

/// One Newton step of block `block` in every lane that still runs and
/// solves it, from the staged cells of its instances: its rows' residual
/// and Jacobian, a dense solve, the node steps clamped. Flags in
/// `scratch.moved` the lanes whose step was outside ngspice's bound, or
/// clamped, and returns whether there is one. A lane whose Jacobian has a
/// zero pivot takes no step and is left to Newton.
fn newtonStep(comptime T: type, pass: Pass(T), graph: *const Graph, scratch: *Scratch, block: u32) bool {
    const unknowns = graph.waves.unknownsOf(block);
    const rows = graph.waves.rowsOf(block);
    const s = unknowns.len;
    const lanes = pass.stage.lane_count;
    assert(s == rows.len);
    assert(s <= block_max);
    for (unknowns, 0..) |unknown, position| scratch.local[unknown] = @intCast(position);
    defer for (unknowns) |unknown| {
        scratch.local[unknown] = none;
    };
    const system = pass.system;
    const planes = pass.planes;
    const cells = pass.stage.cells;
    var moved = false;
    for (0..lanes) |lane| {
        if (!scratch.running[lane] or scratch.copies[laneIndex(block, lane, lanes)] != none) continue;
        const jacobian = scratch.dense[0 .. s * s];
        // The residual, then the Newton step in its place.
        const step = scratch.dense[s * s ..][0..s];
        @memset(jacobian, 0);
        for (rows, 0..) |row, i| {
            var sum = planes.offset[laneIndex(row, lane, lanes)];
            for (graph.slot_starts[row]..graph.slot_starts[row + 1]) |at| {
                const slot = graph.row_slots[at];
                const column = graph.row_columns[at];
                const base = planes.conductance_step[laneIndex(slot, lane, lanes)];
                sum += base * pass.x[laneIndex(column, lane, lanes)];
                const j = scratch.local[column];
                if (j == none) continue;
                var value = base;
                if (graph.pulled[slot] != none) value += pulledSum(system.jacobian.conductance, graph.pulled[slot], cells, lane, lanes);
                jacobian[i * s + j] += value;
            }
            step[i] = sum + pulledSum(system.currents.iteration, row, cells, lane, lanes);
        }
        // A node that the start holds stands at its volts already: its own row says that it stays.
        var driven: u32 = none;
        if (scratch.held.len > 0) for (rows, 0..) |row, i| if (scratch.held[row]) {
            const own = scratch.local[row];
            if (own == none) continue;
            // What drives it would take it far from there.
            if (@abs(step[i]) > scratch.driven_volts * @abs(jacobian[i * s + own])) driven = row;
            @memset(jacobian[i * s ..][0..s], 0);
            jacobian[i * s + own] = 1;
            step[i] = 0;
        };
        _ = matrix.dense_lu.solveDense(s, jacobian, step) catch continue;
        var settled = true;
        for (unknowns, step) |unknown, change| {
            const at = laneIndex(unknown, lane, lanes);
            const voltage = system.voltage[unknown];
            const bounded = if (voltage) std.math.clamp(-change, -clamp_volts, clamp_volts) else -change;
            const old = pass.x[at];
            const new = old + bounded;
            const floor = if (voltage) pass.accuracy.vntol else pass.accuracy.abstol;
            settled = settled and bounded == -change and rowWithin(core.lanes.Lanes(f64, 1), old, new, floor, pass.accuracy.reltol);
            pass.x[at] = new;
        }
        // Once all around it stands, a nodeset against what drives its node gives way: one at a time, for the next may hang on it.
        if (settled and driven != none) for (pass.names) |name| if (name.row == driven and name.gives_way) {
            scratch.held[driven] = false;
            settled = false;
        };
        scratch.moved[lane] = scratch.moved[lane] or !settled;
        moved = moved or !settled;
    }
    return moved;
}

/// The signed sum of segment `segment` of `map`'s terms at lane `lane`, in term order.
fn pulledSum(map: device.staging.PullMap, segment: u32, cells: []const f64, lane: usize, lanes: u32) f64 {
    var sum: f64 = 0;
    for (map.terms[map.segment_starts[segment]..map.segment_starts[segment + 1]]) |term| {
        const value = cells[laneIndex(term.cell, lane, lanes)];
        sum += if (term.negate) -value else value;
    }
    return sum;
}

// ---- tests ----

test {
    _ = describing;
    _ = @import("supplies.zig");
}
