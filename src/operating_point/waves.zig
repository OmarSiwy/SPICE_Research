//! P4's pass over one lane batch (registered item 7): a graph of the
//! circuit (`wave_graph.zig`) and the iterate in; out, the point ordinary
//! Newton starts from. A node a supply net holds takes the voltage of its
//! nearest source (`supplies.zig`). Then each wave's components are solved
//! in order, every earlier wave final: Newton on a component's own unknowns,
//! its rows' residual and Jacobian read from the instances on those rows
//! alone (`assembly.linearizeInstances`) and the linear elements' step-size
//! plane, a dense solve per lane, each node's step clamped as round 3's
//! `wave_init` clamps it.
//! A memo of solved components spares most of them their evaluations: of
//! two components of one class, a later one whose boundary lies within
//! Newton's floors (`vntol`, `abstol`) of an earlier one's in every lane
//! copies its solution, and any other starts from the solution of the one
//! whose boundary is nearest. An earlier component's boundary and solution
//! are read where they stand, in the iterate. The memo only starts Newton:
//! it copies nothing Newton does not test.
//! A component larger than `block_max` unknowns, or one of currents alone
//! that nothing reads (a rail's branch current), keeps its start values:
//! ordinary Newton solves it. The pass decides nothing Newton accepts; its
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
//! acceptance through `solver.nonlinear.newton`.
//!
//! Contents:
//! - `pub const Pass`, `pub const Graph`: what the pass reads and writes, and what it knows of the circuit.
//! - `pub const Census = struct`: what the pass did.
//! - `pub fn start(comptime T: type, gpa: Allocator, graph: *const Graph, pass: Pass(T)) Allocator.Error!Census`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const probe = @import("probe");
const solver = @import("solver");
const device = @import("device");
const assembly = @import("assembly");
const describing = @import("wave_graph.zig");
const laneIndex = core.lanes.laneIndex;
const rowWithin = solver.nonlinear.newton.rowWithin;
const block_max = describing.block_max;
const none = describing.none;

/// What the pass reads and writes of one lane batch.
pub const Pass = describing.Pass;

/// What the pass knows of the circuit, built once and shared by every start on it.
pub const Graph = describing.Graph;

/// What the pass did, for its report.
pub const Census = struct {
    /// Waves of the DC graph; 0 when the start was refused, the iterate untouched.
    waves: u32 = 0,
    /// Unknowns in the largest component.
    largest: u32 = 0,
    /// Nodes held at their nearest source through a resistive net.
    torn: u32 = 0,
    /// Components that copied an earlier one's solution, with no evaluation.
    copied: u32 = 0,
    /// Components left to ordinary Newton: larger than `block_max`, sinks
    /// of currents alone, or still moving after `iterations_max`.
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
    /// Per class, its remembered blocks: the last one, how many, and per block the one before it.
    last_of: []u32,
    count_of: []u32,
    earlier: []u32,
    /// Per block, the block whose solution it copies, or `none`.
    copies: []u32,
    /// One wave's blocks to solve.
    leaders: []u32,
    /// One wave's instances, then its ranges.
    keys: []u64,
    ranges: []Range,
    /// One block's Jacobian, then its residual.
    dense: [block_max * block_max + block_max]f64,

    fn init(gpa: Allocator, graph: *const Graph) Allocator.Error!Scratch {
        const blocks = graph.solved.len;
        const instances = graph.first_instance[graph.first_instance.len - 1];
        const memory = try gpa.alloc(u32, graph.waves.unknowns.len + instances + 2 * @as(usize, graph.class_count) + 3 * blocks);
        errdefer gpa.free(memory);
        @memset(memory, none);
        const keys = try gpa.alloc(u64, instances);
        errdefer gpa.free(keys);
        const ranges = try gpa.alloc(Range, instances);
        var rest = memory;
        var scratch: Scratch = undefined;
        scratch.memory = memory;
        scratch.local = take(&rest, graph.waves.unknowns.len);
        scratch.listed = take(&rest, instances);
        scratch.last_of = take(&rest, graph.class_count);
        scratch.count_of = take(&rest, graph.class_count);
        @memset(scratch.count_of, 0);
        scratch.earlier = take(&rest, blocks);
        scratch.copies = take(&rest, blocks);
        scratch.leaders = take(&rest, blocks);
        scratch.keys = keys;
        scratch.ranges = ranges;
        assert(rest.len == 0);
        return scratch;
    }

    fn deinit(scratch: *Scratch, gpa: Allocator) void {
        gpa.free(scratch.memory);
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

/// Where one component stands after a step.
const Step = enum {
    /// Some lane's step was outside ngspice's bound, or clamped.
    moving,
    /// Every lane's step was within it.
    settled,
    /// Some lane's Jacobian had a zero pivot: no step there, left to Newton.
    singular,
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
    assembly.seedLimits(pass.circuit, pass.layout, pass.stage, pass.x, pass.pool);
    var scratch: Scratch = try .init(gpa, graph);
    defer scratch.deinit(gpa);
    const site = pass.site;
    var census: Census = .{ .waves = waves.waveCount(), .largest = waves.largest, .torn = graph.torn, .left = graph.left };
    for (0..waves.waveCount()) |wave| {
        const blocks = waves.blocksOf(@intCast(wave));
        const recalled = probe.begin(site.io);
        const leaders = recall(T, graph, pass, &scratch, blocks);
        const ranges = scratch.instancesOf(graph, leaders, @intCast(wave));
        probe.end(recalled, site.io, site.ledger, site.worker, site.query, .solve, 0);
        var moving = leaders.len;
        var iteration: u32 = 0;
        while (moving > 0 and iteration < iterations_max) : (iteration += 1) {
            for (ranges) |range| assembly.linearizeInstances(pass.circuit, pass.layout, pass.stage, pass.x, range.batch, range.first, range.end, pass.pool, pass.width, site);
            const stepped = probe.begin(site.io);
            moving = 0;
            for (leaders) |block| {
                moving += @intFromBool(newtonStep(T, pass, graph, &scratch, waves.unknownsOf(block), waves.rowsOf(block)) == .moving);
            }
            probe.end(stepped, site.io, site.ledger, site.worker, site.query, .solve, @as(u64, leaders.len) * lanes);
        }
        census.left += @intCast(moving);
        // The wave's copies, now that what they copy is solved.
        for (blocks[0]..blocks[1]) |block| {
            const from = scratch.copies[block];
            if (from == none) continue;
            for (waves.unknownsOf(@intCast(block)), waves.unknownsOf(from)) |to, source| {
                @memcpy(pass.x[to * lanes ..][0..lanes], pass.x[source * lanes ..][0..lanes]);
            }
            census.copied += 1;
        }
    }
    assert(census.left + census.copied <= graph.solved.len);
    return census;
}

// ---- private ----

/// The blocks of one wave (`blocks[0] .. blocks[1]`) that must be solved,
/// each of the others set to copy a remembered block of its class
/// (`scratch.copies`). A block to solve starts from the solution of the
/// nearest remembered block of an earlier wave, and is remembered itself.
fn recall(comptime T: type, graph: *const Graph, pass: Pass(T), scratch: *Scratch, blocks: [2]u32) []const u32 {
    const lanes = pass.stage.lane_count;
    var count: usize = 0;
    for (blocks[0]..blocks[1]) |index| {
        if (!graph.solved[index]) continue;
        const block: u32 = @intCast(index);
        const class = graph.classes[block];
        var nearest: u32 = none;
        var least = std.math.inf(f64);
        var other = if (pass.own_fields) none else scratch.last_of[class];
        while (other != none) : (other = scratch.earlier[other]) {
            // Distances in floors: at most 1 is as near as Newton can tell.
            const distance = boundaryDistance(T, graph, pass, block, other);
            if (distance <= 1) break;
            // A block of this wave is not solved yet: near is no use of it.
            if (distance >= least or other >= blocks[0]) continue;
            least = distance;
            nearest = other;
        }
        if (other != none) {
            scratch.copies[block] = other;
            continue;
        }
        if (nearest != none) for (graph.waves.unknownsOf(block), graph.waves.unknownsOf(nearest)) |to, source| {
            @memcpy(pass.x[to * lanes ..][0..lanes], pass.x[source * lanes ..][0..lanes]);
        };
        if (scratch.count_of[class] < remembered_max) {
            scratch.earlier[block] = scratch.last_of[class];
            scratch.last_of[class] = block;
            scratch.count_of[class] += 1;
        }
        scratch.leaders[count] = block;
        count += 1;
    }
    return scratch.leaders[0..count];
}

/// How far apart the boundaries of `a` and `b`, two blocks of one class,
/// stand: the largest difference of any entry in any lane, over Newton's
/// floor of its kind.
fn boundaryDistance(comptime T: type, graph: *const Graph, pass: Pass(T), a: u32, b: u32) f64 {
    const lanes = pass.stage.lane_count;
    const n = pass.system.unknown_count;
    var widest: f64 = 0;
    for (graph.boundaryOf(a), graph.boundaryOf(b)) |of_a, of_b| {
        assert(of_a < n and of_b < n);
        const floor = if (pass.system.voltage[of_a]) pass.accuracy.vntol else pass.accuracy.abstol;
        for (pass.x[of_a * lanes ..][0..lanes], pass.x[of_b * lanes ..][0..lanes]) |x_a, x_b| widest = @max(widest, @abs(x_a - x_b) / floor);
    }
    return widest;
}

/// One Newton step of one component in every lane, from the staged cells
/// of its instances: its rows' residual and Jacobian, a dense solve, the
/// node steps clamped.
fn newtonStep(comptime T: type, pass: Pass(T), graph: *const Graph, scratch: *Scratch, unknowns: []const u32, rows: []const u32) Step {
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
    var converged = true;
    var singular = false;
    for (0..lanes) |lane| {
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
        solver.linear.dense_lu.solveDense(s, jacobian, step) catch {
            singular = true;
            continue;
        };
        for (unknowns, step) |unknown, change| {
            const at = laneIndex(unknown, lane, lanes);
            const voltage = system.voltage[unknown];
            const bounded = if (voltage) std.math.clamp(-change, -clamp_volts, clamp_volts) else -change;
            const old = pass.x[at];
            const new = old + bounded;
            const floor = if (voltage) pass.accuracy.vntol else pass.accuracy.abstol;
            converged = converged and bounded == -change and rowWithin(core.lanes.Lanes(f64, 1), old, new, floor, pass.accuracy.reltol);
            pass.x[at] = new;
        }
    }
    if (singular) return .singular;
    return if (converged) .settled else .moving;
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
