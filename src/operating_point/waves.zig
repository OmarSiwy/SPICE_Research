//! P4's pass over one lane batch (registered item 7): the iterate at the
//! start point in; out, the point ordinary Newton starts from. The supply
//! nets are torn first (`supplies.zig`): a node its net holds takes the
//! voltage of its nearest source and leaves the graph, so a resistive mesh
//! ties no stage to another. The DC graph comes from the step-size plane
//! and each device's DC pattern under its card, with no evaluation
//! (`wave_order.Waves`); only a circuit with nodes to tear evaluates its
//! devices, at two probe points, to see which its nets hold. Each
//! wave's components are then solved in order, every earlier wave final:
//! Newton on a component's own unknowns, its rows' residual and Jacobian
//! read from the instances on those rows alone (`assembly.linearizeInstances`)
//! and the linear elements' step-size plane, a dense solve per lane, each
//! node's step clamped as round 3's `wave_init` clamps it. A component
//! larger than `block_max` unknowns, or one of currents alone that nothing
//! reads (a rail's branch current), keeps its start values: ordinary Newton
//! solves it. The pass decides nothing Newton accepts; its evaluations
//! count in the `evaluate` region like Newton's own, its graph and tables
//! in `symbolic` (items: slots), each wave iteration's residuals, Jacobians
//! and dense solves in `solve` (items: components times lanes).
//! The start is refused, the iterate left as it was, where the graph has no
//! waves worth the name: no zero-free diagonal, or one component past
//! `block_max` that holds over half the unknowns (P4's registered line).
//! Reads the technique's planes and pulls as charge/flux MNA writes them:
//! `r = G_step x + offset + f_iteration`, `J = G_step + G_iteration`
//! (`technique/charge_flux_mna.zig`), the one technique an operating point
//! runs on. Only `root.zig` imports this file.
//! Cites: build brief 2.5 item 7; round 3 `prelayout/p3_op.py` and
//! `bench.py` (`wave_init`: Newton per level, 30 iterations at most, a step
//! clamp of 0.3 V); ngspice's acceptance through `solver.nonlinear.newton`.
//!
//! Contents:
//! - `pub fn Pass(comptime T: type) type`: what the pass reads and writes.
//! - `pub fn start(comptime T: type, gpa: Allocator, pass: Pass(T)) Allocator.Error!Census`
//! - `pub const Census = struct`: what the pass did.
//! - `pub const block_max`: the largest component the pass solves.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const solver = @import("solver");
const device = @import("device");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const rowWithin = solver.nonlinear.newton.rowWithin;
const Waves = solver.nonlinear.wave_order.Waves;
const Supplies = @import("supplies.zig").Supplies;
const Circuit = core.circuit.Circuit;

/// What the pass did, for its report.
pub const Census = struct {
    /// Waves of the DC graph; 0 when the start was refused, the iterate untouched.
    waves: u32 = 0,
    /// Nodes held at their nearest source through a resistive net.
    torn: u32 = 0,
    /// Unknowns in the largest component.
    largest: u32 = 0,
    /// Components left to ordinary Newton: larger than `block_max`, sinks
    /// of currents alone, or still moving after `iterations_max`.
    left: u32 = 0,
};

/// The largest component the pass solves densely.
pub const block_max = 64;

/// Newton iterations one wave takes at most (round 3's `wave_init`).
const iterations_max = 30;

/// The largest step of a node voltage in one wave iteration, in volts
/// (round 3's `clampv`).
const clamp_volts = 0.3;

/// Instances `first .. end` of batch `batch`.
const Range = struct { batch: u32, first: u32, end: u32 };

/// What the pass looks up per row and per slot, built once per lane batch.
const Tables = struct {
    /// Row `r` is touched by instances `touching[row_starts[r] .. row_starts[r + 1]]`
    /// (those whose current term there is live at DC), each `batch << 32 | instance`.
    row_starts: []u32,
    touching: []u64,
    /// Row `r` holds slots `row_slots[slot_starts[r] .. slot_starts[r + 1]]`,
    /// each at column `row_columns[...]`.
    slot_starts: []u32,
    row_slots: []u32,
    row_columns: []u32,
    /// Per slot, its segment of the Jacobian's iteration pull, or `none`.
    pulled: []u32,
    /// Per unknown, its position in the block being solved, or `none`.
    local: []u32,
    /// Per instance (`first_instance[batch] + instance`), the last wave that listed it.
    listed: []u32,
    first_instance: []u32,
    /// One wave's instances, then its ranges.
    keys: []u64,
    ranges: []Range,

    fn init(
        gpa: Allocator,
        circuit: *const Circuit,
        layout: assembly.Layout,
        pattern: core.pattern.Pattern,
        pulled_slots: []const u32,
        currents: device.staging.PullMap,
        live: []const bool,
    ) Allocator.Error!Tables {
        const n = pattern.unknownCount();
        assert(currents.slotCount() == n);
        assert(live.len == currents.terms.len);
        var tables: Tables = undefined;
        // Rows to instances: the instances whose current terms on a row were live.
        tables.row_starts = try gpa.alloc(u32, n + 1);
        errdefer gpa.free(tables.row_starts);
        tables.row_starts[0] = 0;
        for (0..n) |row| {
            var count: u32 = 0;
            for (live[currents.segment_starts[row]..currents.segment_starts[row + 1]]) |flag| count += @intFromBool(flag);
            tables.row_starts[row + 1] = tables.row_starts[row] + count;
        }
        tables.touching = try gpa.alloc(u64, tables.row_starts[n]);
        errdefer gpa.free(tables.touching);
        var at: usize = 0;
        for (currents.terms, live) |term, flag| {
            if (!flag) continue;
            tables.touching[at] = instanceOf(layout, term.cell);
            at += 1;
        }
        assert(at == tables.touching.len);
        tables.first_instance = try gpa.alloc(u32, circuit.batches.len);
        errdefer gpa.free(tables.first_instance);
        var instance_total: u32 = 0;
        for (circuit.batches, tables.first_instance) |batch, *first| {
            first.* = instance_total;
            instance_total += batch.instance_count;
        }
        // Rows to slots: the pattern by rows.
        tables.slot_starts = try gpa.alloc(u32, n + 1);
        errdefer gpa.free(tables.slot_starts);
        @memset(tables.slot_starts, 0);
        for (pattern.row_of) |row| tables.slot_starts[row.index() + 1] += 1;
        for (1..n + 1) |row| tables.slot_starts[row] += tables.slot_starts[row - 1];
        tables.row_slots = try gpa.alloc(u32, pattern.slotCount());
        errdefer gpa.free(tables.row_slots);
        tables.row_columns = try gpa.alloc(u32, pattern.slotCount());
        errdefer gpa.free(tables.row_columns);
        const fill = try gpa.dupe(u32, tables.slot_starts[0..n]);
        defer gpa.free(fill);
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            tables.row_slots[fill[row]] = @intCast(slot);
            tables.row_columns[fill[row]] = @intCast(column);
            fill[row] += 1;
        };
        tables.pulled = try gpa.alloc(u32, pattern.slotCount());
        errdefer gpa.free(tables.pulled);
        @memset(tables.pulled, none);
        for (pulled_slots, 0..) |slot, segment| tables.pulled[slot] = @intCast(segment);
        tables.local = try gpa.alloc(u32, n);
        errdefer gpa.free(tables.local);
        @memset(tables.local, none);
        tables.listed = try gpa.alloc(u32, instance_total);
        errdefer gpa.free(tables.listed);
        @memset(tables.listed, none);
        tables.keys = try gpa.alloc(u64, @max(1, instance_total));
        errdefer gpa.free(tables.keys);
        tables.ranges = try gpa.alloc(Range, @max(1, instance_total));
        return tables;
    }

    fn deinit(tables: *Tables, gpa: Allocator) void {
        inline for (.{ "row_starts", "touching", "slot_starts", "row_slots", "row_columns", "pulled", "local", "listed", "first_instance", "keys", "ranges" }) |name| {
            gpa.free(@field(tables, name));
        }
        tables.* = undefined;
    }

    /// The instances on the rows of `wave`'s components (`blocks`), as
    /// ranges of consecutive instances, batch by batch.
    fn instancesOf(tables: *Tables, waves: Waves, blocks: [2]u32, wave: u32, solved: []const bool) []const Range {
        var count: usize = 0;
        for (blocks[0]..blocks[1]) |block| {
            if (!solved[block]) continue;
            for (waves.rowsOf(@intCast(block))) |row| {
                for (tables.touching[tables.row_starts[row]..tables.row_starts[row + 1]]) |key| {
                    const global = tables.first_instance[@intCast(key >> 32)] + @as(u32, @truncate(key));
                    if (tables.listed[global] == wave) continue;
                    tables.listed[global] = wave;
                    tables.keys[count] = key;
                    count += 1;
                }
            }
        }
        const keys = tables.keys[0..count];
        std.mem.sort(u64, keys, {}, std.sort.asc(u64));
        var ranges: usize = 0;
        for (keys, 0..) |key, position| {
            const batch: u32 = @intCast(key >> 32);
            const instance: u32 = @truncate(key);
            if (position > 0 and tables.ranges[ranges - 1].batch == batch and tables.ranges[ranges - 1].end == instance) {
                tables.ranges[ranges - 1].end += 1;
                continue;
            }
            tables.ranges[ranges] = .{ .batch = batch, .first = instance, .end = instance + 1 };
            ranges += 1;
        }
        assert(ranges <= count);
        return tables.ranges[0..ranges];
    }
};

/// A row, slot or position that names nothing.
const none = std.math.maxInt(u32);

/// Where one component stands after a step.
const Step = enum {
    /// Some lane's step was outside ngspice's bound, or clamped.
    moving,
    /// Every lane's step was within it.
    settled,
    /// Some lane's Jacobian had a zero pivot: no step there, left to Newton.
    singular,
};

/// What the pass reads and writes of one lane batch on technique `T`: the
/// stage and planes are the batch's own, `x` its iterate (one entry per
/// unknown, then ground), and the planes hold the step-size plane stamped.
pub fn Pass(comptime T: type) type {
    return struct {
        circuit: *const Circuit,
        layout: assembly.Layout,
        system: *const T.System,
        accuracy: core.Accuracy,
        pool: *exec.Pool,
        width: exec.Width,
        site: assembly.Site,
        stage: *assembly.Stage,
        planes: *T.Planes,
        /// Every source's value per lane.
        volts: []const f64,
        x: []f64,
    };
}

/// Writes into `pass.x` the point ordinary Newton starts from, wave by
/// wave from the point it holds; or leaves it, the census's `waves` 0, when
/// the start is refused. The devices' previous points are left where the
/// pass last evaluated them: the caller seeds them. Allocates its tables from `gpa` and frees
/// them before it returns. Errors: `OutOfMemory`, with `pass.x` partly
/// moved, still a start.
/// Asserts the sizes of the planes.
pub fn start(comptime T: type, gpa: Allocator, pass: Pass(T)) Allocator.Error!Census {
    const n: usize = pass.system.unknown_count;
    const lanes = pass.stage.lane_count;
    assert(pass.x.len == (n + 1) * lanes);
    assert(pass.planes.lane_count == lanes);
    const pattern = pass.system.conductance.pattern;

    const currents = pass.system.currents.iteration;
    const dc = try gpa.alloc(bool, pattern.slotCount());
    defer gpa.free(dc);
    const live = try gpa.alloc(bool, currents.terms.len);
    defer gpa.free(live);
    try dcGraph(T, gpa, pass, dc, live);
    const site = pass.site;
    var supplies: Supplies = try .init(gpa, pass.circuit);
    defer supplies.deinit(gpa);
    const tears = for (0..n) |unknown| {
        if (supplies.torn(unknown)) break true;
    } else false;
    if (tears) try probeSupplies(T, gpa, pass, &supplies);
    const built = probe.begin(site.io);
    // A torn node's row reads nothing but the node.
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        dc[slot] = dc[slot] and (row == column or !supplies.torn(row));
    };
    var graph: ?Waves = Waves.init(gpa, pattern, dc) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => null,
    };
    defer if (graph) |*made| made.deinit(gpa);
    if (graph == null or (graph.?.largest > block_max and 2 * @as(usize, graph.?.largest) > n)) {
        probe.end(built, site.io, site.ledger, site.worker, site.query, .symbolic, pattern.slotCount());
        return .{};
    }
    const waves = graph.?;
    supplies.write(pass.circuit, pass.volts, lanes, pass.x);
    assembly.seedLimits(pass.circuit, pass.layout, pass.stage, pass.x, pass.pool);
    var tables: Tables = try .init(gpa, pass.circuit, pass.layout, pattern, pass.system.jacobian.slots, currents, live);
    defer tables.deinit(gpa);
    var census: Census = .{ .waves = waves.waveCount(), .largest = waves.largest };
    // Which blocks the pass solves: not a torn node, whose value is given.
    const solved = try gpa.alloc(bool, waves.read.len);
    defer gpa.free(solved);
    for (solved, 0..) |*flag, block| {
        const torn = supplies.torn(waves.unknownsOf(@intCast(block))[0]);
        flag.* = !torn and solves(waves, @intCast(block), pass.system.voltage);
        census.torn += @intFromBool(torn);
        census.left += @intFromBool(!torn and !flag.*);
    }
    probe.end(built, site.io, site.ledger, site.worker, site.query, .symbolic, pattern.slotCount());
    var scratch: [block_max * block_max + block_max]f64 = undefined;
    for (0..waves.waveCount()) |wave| {
        const blocks = waves.blocksOf(@intCast(wave));
        var moving: usize = std.mem.countScalar(bool, solved[blocks[0]..blocks[1]], true);
        if (moving == 0) continue;
        const ranges = tables.instancesOf(waves, blocks, @intCast(wave), solved);
        var iteration: u32 = 0;
        while (moving > 0 and iteration < iterations_max) : (iteration += 1) {
            for (ranges) |range| assembly.linearizeInstances(pass.circuit, pass.layout, pass.stage, pass.x, range.batch, range.first, range.end, pass.pool, pass.width, site);
            const stepped = probe.begin(site.io);
            moving = 0;
            for (blocks[0]..blocks[1]) |block| {
                if (!solved[block]) continue;
                moving += @intFromBool(newtonStep(T, pass, &tables, waves.unknownsOf(@intCast(block)), waves.rowsOf(@intCast(block)), &scratch) == .moving);
            }
            probe.end(stepped, site.io, site.ledger, site.worker, site.query, .solve, @as(u64, blocks[1] - blocks[0]) * lanes);
        }
        census.left += @intCast(moving);
    }
    assert(census.left <= waves.block_starts.len - 1);
    return census;
}

// ---- private ----

/// The DC graph of `pass`'s circuit, without evaluating it: `dc` holds each
/// Jacobian slot that a linear element's step-size entry fills (nonzero in
/// some lane) or that a device's term reaches through its card's DC
/// pattern (`device.dcPatternOf`: a MOS gate row has none), and `live`
/// each current term whose instance's row carries a DC current, so a gate's
/// instance is not evaluated for the wave that drives it. Allocates the
/// patterns from `gpa` and frees them before it returns. Errors: `OutOfMemory`.
/// Asserts the sizes of `dc` and `live`.
fn dcGraph(comptime T: type, gpa: Allocator, pass: Pass(T), dc: []bool, live: []bool) Allocator.Error!void {
    const lanes = pass.stage.lane_count;
    const jacobian = pass.system.jacobian;
    const currents = pass.system.currents.iteration;
    assert(dc.len == pass.system.conductance.pattern.slotCount());
    assert(live.len == currents.terms.len);
    for (dc, 0..) |*flag, slot| {
        flag.* = false;
        for (pass.planes.conductance_step[slot * lanes ..][0..lanes]) |value| flag.* = flag.* or value != 0;
    }
    // Per batch, its card's DC pattern: one mask per unknown, at `first[batch]`.
    const batches = pass.circuit.batches;
    const first = try gpa.alloc(u32, batches.len + 1);
    defer gpa.free(first);
    first[0] = 0;
    for (batches, 0..) |batch, index| first[index + 1] = first[index] + device.layoutOf(device.kindOf(batch)).unknown_count;
    const rows = try gpa.alloc(u64, first[batches.len]);
    defer gpa.free(rows);
    for (batches, 0..) |batch, index| device.dcPatternOf(batch, rows[first[index]..first[index + 1]]);
    for (jacobian.slots, 0..) |slot, segment| {
        for (jacobian.conductance.terms[jacobian.conductance.segment_starts[segment]..jacobian.conductance.segment_starts[segment + 1]]) |term| {
            const output = outputOf(pass.layout, term.cell);
            assert(output.output.plane == .g);
            const pattern = rows[first[output.batch] + output.output.row];
            dc[slot] = dc[slot] or pattern >> @intCast(output.output.column) & 1 != 0;
        }
    }
    for (currents.terms, live) |term, *flag| {
        const output = outputOf(pass.layout, term.cell);
        assert(output.output.plane == .f);
        flag.* = rows[first[output.batch] + output.output.row] != 0;
    }
}

/// Frees the nodes of `supplies` their nets do not hold at one of two
/// points: each free unknown spread over the sources' range and then
/// mirrored in it. At the start point every node sits at zero, where a MOS
/// has no drain voltage and so no conductance to weigh a net against. A node
/// its net does not hold at the first is free at the second. Two device
/// passes; allocates one iterate from `gpa` and frees it. Errors: `OutOfMemory`.
fn probeSupplies(comptime T: type, gpa: Allocator, pass: Pass(T), supplies: *Supplies) Allocator.Error!void {
    const n = pass.system.unknown_count;
    const lanes = pass.stage.lane_count;
    const point = try gpa.alloc(f64, pass.x.len);
    defer gpa.free(point);
    var span: f64 = 0;
    for (pass.circuit.voltage_sources.volts) |volts| span = @max(span, @abs(volts));
    if (span == 0) span = 1;
    for ([_]bool{ false, true }) |mirrored| {
        for (0..n) |unknown| {
            const spread = probeFraction(unknown);
            @memset(point[unknown * lanes ..][0..lanes], span * if (mirrored) 1 - spread else spread);
        }
        @memset(point[n * lanes ..], 0);
        supplies.write(pass.circuit, pass.volts, lanes, point);
        assembly.seedLimits(pass.circuit, pass.layout, pass.stage, point, pass.pool);
        assembly.linearize(.iteration, pass.circuit, pass.layout, pass.stage, point, pass.pool, pass.width, pass.site);
        T.assemble(pass.system, pass.stage.*, pass.planes, point[0 .. n * lanes], pass.pool, pass.width, pass.site);
        supplies.release(pass.system.conductance.pattern, pass.planes.jacobian, lanes);
    }
}

/// A fraction in [0, 1) that spreads the unknowns of a probe point: a
/// fixed hash of the unknown's index (splitmix64's finaliser).
fn probeFraction(unknown: usize) f64 {
    var bits: u64 = @as(u64, unknown) *% 0x9e37_79b9_7f4a_7c15;
    bits = (bits ^ (bits >> 30)) *% 0xbf58_476d_1ce4_e5b9;
    bits = (bits ^ (bits >> 27)) *% 0x94d0_49bb_1331_11eb;
    bits ^= bits >> 31;
    const fraction = @as(f64, @floatFromInt(bits >> 11)) / (1 << 53);
    assert(fraction >= 0);
    assert(fraction < 1);
    return fraction;
}

/// The batch and the staged output a staging cell holds, as the layout lists it.
fn outputOf(layout: assembly.Layout, cell: u32) struct { batch: u32, output: device.abi.Output } {
    const batch: u32 = @intCast(instanceOf(layout, cell) >> 32);
    const offsets = layout.offsets[batch];
    const position = (cell - offsets.first_cell) / offsets.instance_count;
    return .{ .batch = batch, .output = layout.staged[batch].outputs[position] };
}

/// One Newton step of one component in every lane, from the staged cells
/// of its instances: its rows' residual and Jacobian, a dense solve, the
/// node steps clamped.
fn newtonStep(comptime T: type, pass: Pass(T), tables: *Tables, unknowns: []const u32, rows: []const u32, scratch: *[block_max * block_max + block_max]f64) Step {
    const s = unknowns.len;
    const lanes = pass.stage.lane_count;
    assert(s == rows.len);
    assert(s <= block_max);
    for (unknowns, 0..) |unknown, position| tables.local[unknown] = @intCast(position);
    defer for (unknowns) |unknown| {
        tables.local[unknown] = none;
    };
    const system = pass.system;
    const planes = pass.planes;
    const cells = pass.stage.cells;
    var converged = true;
    var singular = false;
    for (0..lanes) |lane| {
        const jacobian = scratch[0 .. s * s];
        // The residual, then the Newton step in its place.
        const step = scratch[s * s ..][0..s];
        @memset(jacobian, 0);
        for (rows, 0..) |row, i| {
            var sum = planes.offset[laneIndex(row, lane, lanes)];
            for (tables.slot_starts[row]..tables.slot_starts[row + 1]) |at| {
                const slot = tables.row_slots[at];
                const column = tables.row_columns[at];
                const base = planes.conductance_step[laneIndex(slot, lane, lanes)];
                sum += base * pass.x[laneIndex(column, lane, lanes)];
                const j = tables.local[column];
                if (j == none) continue;
                var value = base;
                if (tables.pulled[slot] != none) value += pulledSum(system.jacobian.conductance, tables.pulled[slot], cells, lane, lanes);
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

/// Whether the pass solves `block`: at most `block_max` unknowns, and not a
/// sink of currents alone (a rail's branch current, which no block reads
/// and which ordinary Newton's first step sets exactly, being linear).
fn solves(waves: Waves, block: u32, voltage: []const bool) bool {
    const unknowns = waves.unknownsOf(block);
    assert(unknowns.len >= 1);
    if (unknowns.len > block_max) return false;
    if (waves.read[block]) return true;
    for (unknowns) |unknown| {
        if (voltage[unknown]) return true;
    }
    return false;
}

/// The instance whose staging cell `cell` is, as `batch << 32 | instance`:
/// the batch whose cells hold it (`layout.offsets` ascend in `first_cell`).
fn instanceOf(layout: assembly.Layout, cell: u32) u64 {
    var low: usize = 0;
    var high: usize = layout.offsets.len;
    // The last batch whose first cell is at most `cell`.
    while (high - low > 1) {
        const middle = (low + high) / 2;
        if (layout.offsets[middle].first_cell <= cell) low = middle else high = middle;
    }
    const offsets = layout.offsets[low];
    assert(offsets.first_cell <= cell);
    assert(cell < layout.cell_count);
    return @as(u64, low) << 32 | (cell - offsets.first_cell) % offsets.instance_count;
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
    _ = @import("supplies.zig");
}
