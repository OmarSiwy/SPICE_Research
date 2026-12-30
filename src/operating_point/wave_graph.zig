//! What P4's pass knows of a circuit before it solves one (registered item
//! 7): the circuit as built, one lane at two probe points, in; out, the DC graph's waves
//! (`wave_order.Waves`) with the supply nets torn (`supplies.zig`), which of
//! their components the pass solves, and per component the rows, slots and
//! instances its Newton steps read, what it reads from outside itself (its
//! boundary) and its class: two components of one class are the same
//! equations, so that where their boundaries agree so do their solutions.
//! It is the circuit's alone, whatever points are solved from it, so that a
//! lane's start does not depend on the lanes beside it; and immutable, so
//! that the lanes of a batch and the segments of a sweep share one.
//! The DC Jacobian's pattern is not declared (request 22): it is the slots
//! nonzero at one of the two probes. A class is a hash of the component's
//! wiring: per row its devices (batch, instance class, where each terminal
//! lands), then its linear entries, unknowns named by the order the rows
//! first read them. A collision would copy a wrong start, which Newton
//! judges like any other.
//! Reads the technique's planes and pulls as charge/flux MNA writes them
//! (`technique/charge_flux_mna.zig`). The probes' evaluations and
//! assemblies count in their own regions, the rest in `symbolic` (items:
//! slots). Only `waves.zig` imports this file.
//! Cites: build brief 2.5 item 7; round 5 `timeloop/REPORT.md` R2 and R3,
//! `small/REPORT.md` S4 (the memo's key).
//!
//! Contents:
//! - `pub const Graph = struct`: the waves and what their components read.
//!     - `pub fn init(comptime T: type, gpa: Allocator, pass: Pass(T)) Allocator.Error!?Graph`
//!     - `pub fn deinit(graph: *Graph, gpa: Allocator) void`
//!     - `pub fn boundaryOf(graph: Graph, block: u32) []const u32`
//! - `pub const block_max`: the largest component the pass solves.
//! - `pub const none`: a row, slot, position or component that names nothing.
//! - `pub fn Pass(comptime T: type) type`: what the pass reads and writes.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const solver = @import("solver");
const device = @import("device");
const assembly = @import("assembly");
const Supplies = @import("supplies.zig").Supplies;
const Waves = solver.nonlinear.wave_order.Waves;
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;

/// The largest component the pass solves densely.
pub const block_max = 64;

/// A row, slot, position or component that names nothing.
pub const none = std.math.maxInt(u32);

/// The waves of one circuit and what their components read, both by block
/// (a component, `Waves`' numbering) and by row. Owned by the caller of `init`.
pub const Graph = struct {
    waves: Waves,
    supplies: Supplies,
    /// Per block, whether the pass solves it.
    solved: []bool,
    /// Nodes a supply net holds, and blocks left to ordinary Newton.
    torn: u32,
    left: u32,
    /// Row `r` of a solved block is touched by instances `touching[row_starts[r] .. row_starts[r + 1]]`
    /// (those with a current term there live at a probe), each `batch << 32 | instance`,
    /// and reads slots `row_slots[slot_starts[r] .. slot_starts[r + 1]]`, each at column
    /// `row_columns[...]`, its DC slots. Every other row's are empty.
    row_starts: []u32,
    touching: []u64,
    slot_starts: []u32,
    row_slots: []u32,
    row_columns: []u32,
    /// Per slot, its segment of the Jacobian's iteration pull, or `none`.
    pulled: []u32,
    /// The instances of every batch before each, and of all after the last.
    first_instance: []u32,
    /// Block `b` reads the unknowns `boundary[boundary_starts[b] .. boundary_starts[b + 1]]`
    /// from outside itself, in the order its rows first read them.
    boundary_starts: []u32,
    boundary: []u32,
    /// Per block, its class, dense from zero.
    classes: []u32,
    class_count: u32,

    /// The graph of `pass`'s circuit as built: `pass` is one lane with no
    /// instance field of its own, and its source values are not read. Evaluates every
    /// iteration instance twice and leaves the devices' previous points at
    /// the last probe; the iterate `pass.x` is not touched. Where a component is past
    /// `block_max`, what the gates let through ties no more, if that halves it. Null when P4 has
    /// nothing to offer: no zero-free diagonal (a node with no DC path), or
    /// one component past `block_max` that holds over half the unknowns
    /// (its registered kill line). Caller owns the result and must `deinit`
    /// it with `gpa`, which scratch comes from too.
    /// Asserts one lane and the sizes of the planes.
    pub fn init(comptime T: type, gpa: Allocator, pass: Pass(T)) Allocator.Error!?Graph {
        const n: usize = pass.system.unknown_count;
        const pattern = pass.system.conductance.pattern;
        assert(pass.stage.lane_count == 1);
        assert(pass.x.len == n + 1);
        assert(!pass.own_fields[0]);
        // One flag per slot, then one per term of the iteration devices'
        // currents: nonzero at some probe. An instance whose
        // terms on a row are all zero carries no DC current there (a gate).
        const terms = pass.system.currents.iteration.terms.len;
        const flags = try gpa.alloc(bool, pattern.slotCount() + terms);
        defer gpa.free(flags);
        const dc = flags[0..pattern.slotCount()];
        const live = flags[pattern.slotCount()..];
        var supplies: Supplies = try .init(gpa, pass.circuit);
        errdefer supplies.deinit(gpa);
        try probed(T, gpa, pass, &supplies, dc, live);

        const site = pass.site;
        const built = probe.begin(site.io, site.ledger);
        defer probe.end(built, site.io, site.ledger, site.worker, site.query, .symbolic, pattern.slotCount());
        // A severed node's row reads nothing but the node.
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            dc[slot] = dc[slot] and (row == column or !supplies.severed(row));
        };
        // A coil that joins held nodes gives the farther one's voltage, whatever its resistance: its row does not read
        // its current, nor does the row of the node that stands for them.
        for (supplies.coils) |coil| if (coil.node != none and supplies.origin[coil.node] != none) {
            for (pattern.column_starts[coil.current]..pattern.column_starts[coil.current + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                dc[slot] = dc[slot] and row != coil.current and row != coil.node;
            }
        };
        var waves = Waves.init(gpa, pattern, dc) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            error.StructurallySingular => {
                supplies.deinit(gpa);
                return null;
            },
        };
        errdefer waves.deinit(gpa);
        if (waves.largest > block_max) try untie(T, gpa, pass, &waves, dc, live);
        if (waves.largest > block_max and 2 * @as(usize, waves.largest) > n) {
            waves.deinit(gpa);
            supplies.deinit(gpa);
            return null;
        }
        var graph: Graph = undefined;
        graph.waves = waves;
        graph.supplies = supplies;
        graph.torn = 0;
        graph.left = 0;
        graph.solved = try gpa.alloc(bool, waves.read.len);
        errdefer gpa.free(graph.solved);
        for (graph.solved, 0..) |*flag, block| {
            const unknowns = waves.unknownsOf(@intCast(block));
            const given = unknowns.len == 1 and supplies.holds(unknowns[0]);
            flag.* = !given and solves(waves, @intCast(block), pass.system.voltage);
            graph.torn += @intFromBool(given and supplies.torn(unknowns[0]));
            graph.left += @intFromBool(!given and !flag.*);
        }
        try graph.gatherRows(gpa, pass.circuit, pass.layout, pattern, pass.system.jacobian.slots, pass.system.currents.iteration, dc, live);
        errdefer graph.freeRows(gpa);
        try graph.classify(gpa, pass.circuit, pass.layout, pass.planes.conductance_step, pass.planes.offset);
        return graph;
    }

    /// Frees the graph with the `gpa` that made it.
    pub fn deinit(graph: *Graph, gpa: Allocator) void {
        assert(graph.solved.len == graph.classes.len);
        graph.waves.deinit(gpa);
        graph.supplies.deinit(gpa);
        gpa.free(graph.solved);
        graph.freeRows(gpa);
        gpa.free(graph.boundary_starts);
        gpa.free(graph.boundary);
        gpa.free(graph.classes);
        graph.* = undefined;
    }

    /// The unknowns `block` reads from outside itself; blocks of one class
    /// list theirs in the same order.
    /// Asserts that `block` is a block.
    pub fn boundaryOf(graph: Graph, block: u32) []const u32 {
        assert(block + 1 < graph.boundary_starts.len);
        return graph.boundary[graph.boundary_starts[block]..graph.boundary_starts[block + 1]];
    }

    fn freeRows(graph: *Graph, gpa: Allocator) void {
        inline for (.{ "row_starts", "touching", "slot_starts", "row_slots", "row_columns", "pulled", "first_instance" }) |name| gpa.free(@field(graph, name));
    }

    /// The rows' instances (whose terms there are `live`) and `dc` slots.
    fn gatherRows(
        graph: *Graph,
        gpa: Allocator,
        circuit: *const Circuit,
        layout: assembly.Layout,
        pattern: Pattern,
        pulled_slots: []const u32,
        currents: device.staging.PullMap,
        dc: []const bool,
        live: []const bool,
    ) Allocator.Error!void {
        const n = pattern.unknownCount();
        assert(currents.slotCount() == n);
        assert(live.len == currents.terms.len);
        // Only the solved blocks' rows are read: a rail's holds every device on it.
        const wanted = try gpa.alloc(bool, n);
        defer gpa.free(wanted);
        for (graph.solved, 0..) |flag, block| {
            for (graph.waves.rowsOf(@intCast(block))) |row| wanted[row] = flag;
        }
        graph.row_starts = try gpa.alloc(u32, n + 1);
        errdefer gpa.free(graph.row_starts);
        var touching: std.ArrayList(u64) = try .initCapacity(gpa, @as(usize, 2) * n);
        errdefer touching.deinit(gpa);
        for (0..n) |row| {
            const first = touching.items.len;
            graph.row_starts[row] = @intCast(first);
            const terms = [2]u32{ currents.segment_starts[row], currents.segment_starts[row + 1] };
            for (currents.terms[terms[0]..terms[1]], live[terms[0]..terms[1]]) |term, flag| {
                if (!flag or !wanted[row]) continue;
                const by = layout.stagedBy(term.cell);
                const key = @as(u64, by.batch) << 32 | by.instance;
                // One instance reaches a row through several outputs (its merged unknowns).
                if (std.mem.findScalar(u64, touching.items[first..], key) == null) try touching.append(gpa, key);
            }
        }
        graph.row_starts[n] = @intCast(touching.items.len);
        graph.touching = try touching.toOwnedSlice(gpa);
        errdefer gpa.free(graph.touching);
        graph.first_instance = try gpa.alloc(u32, circuit.batches.len + 1);
        errdefer gpa.free(graph.first_instance);
        graph.first_instance[0] = 0;
        for (circuit.batches, 0..) |batch, index| graph.first_instance[index + 1] = graph.first_instance[index] + batch.instance_count;
        // Rows to slots: the DC pattern by rows, a counting sort.
        graph.slot_starts = try gpa.alloc(u32, n + 2);
        errdefer gpa.free(graph.slot_starts);
        @memset(graph.slot_starts, 0);
        for (pattern.row_of, dc) |row, flag| graph.slot_starts[row.index() + 2] += @intFromBool(flag and wanted[row.index()]);
        for (2..n + 2) |row| graph.slot_starts[row] += graph.slot_starts[row - 1];
        const kept = graph.slot_starts[n + 1];
        graph.row_slots = try gpa.alloc(u32, kept);
        errdefer gpa.free(graph.row_slots);
        graph.row_columns = try gpa.alloc(u32, kept);
        errdefer gpa.free(graph.row_columns);
        // `slot_starts[row + 1]` runs from the row's first slot to its end.
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            if (!dc[slot] or !wanted[pattern.row_of[slot].index()]) continue;
            const next = &graph.slot_starts[pattern.row_of[slot].index() + 1];
            graph.row_slots[next.*] = @intCast(slot);
            graph.row_columns[next.*] = @intCast(column);
            next.* += 1;
        };
        assert(graph.slot_starts[n] == kept);
        graph.pulled = try gpa.alloc(u32, pattern.slotCount());
        @memset(graph.pulled, none);
        for (pulled_slots, 0..) |slot, segment| graph.pulled[slot] = @intCast(segment);
    }

    /// Every solved block's boundary and class. A source's row is of no
    /// class but its own, since its constant is the lane's, not the circuit's.
    fn classify(graph: *Graph, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, conductance_step: []const f64, offset: []const f64) Allocator.Error!void {
        const block_count = graph.solved.len;
        const n = graph.waves.unknowns.len;
        graph.boundary_starts = try gpa.alloc(u32, block_count + 1);
        errdefer gpa.free(graph.boundary_starts);
        graph.classes = try gpa.alloc(u32, block_count);
        errdefer gpa.free(graph.classes);
        var boundary: std.ArrayList(u32) = try .initCapacity(gpa, n);
        errdefer boundary.deinit(gpa);
        // The name of each unknown in the block being read, or `none`: ground is 0,
        // the block's own from 1 in its order, then its boundary.
        const names = try gpa.alloc(u32, n + 1);
        defer gpa.free(names);
        @memset(names, none);
        names[n] = 0;
        const sources = circuit.voltage_sources;
        const branches = if (sources.volts.len == 0) [2]usize{ 0, 0 } else [2]usize{ sources.first_branch.index(), sources.first_branch.index() + sources.volts.len };
        var known: std.AutoHashMapUnmanaged(u64, u32) = .empty;
        defer known.deinit(gpa);
        for (0..block_count) |index| {
            const block: u32 = @intCast(index);
            const first = boundary.items.len;
            graph.boundary_starts[index] = @intCast(first);
            graph.classes[index] = none;
            if (!graph.solved[index]) continue;
            const unknowns = graph.waves.unknownsOf(block);
            for (unknowns, 1..) |unknown, name| names[unknown] = @intCast(name);
            var hash: std.hash.Wyhash = .init(unknowns.len);
            for (graph.waves.rowsOf(block)) |row| {
                const constant: u64 = if (row >= branches[0] and row < branches[1]) row else @bitCast(offset[row]);
                hash.update(std.mem.asBytes(&[2]u64{ row_mark, constant }));
                for (graph.touching[graph.row_starts[row]..graph.row_starts[row + 1]]) |key| {
                    const batch: u32 = @intCast(key >> 32);
                    const instance: u32 = @truncate(key);
                    const offsets = layout.offsets[batch];
                    hash.update(std.mem.asBytes(&[2]u32{ batch, circuit.batches[batch].class_of[instance] }));
                    for (0..device.layoutOf(device.kindOf(circuit.batches[batch])).unknown_count) |unknown| {
                        const entry = layout.entries[offsets.first_unknown + unknown * offsets.instance_count + instance];
                        hash.update(std.mem.asBytes(&try nameOf(gpa, names, &boundary, entry, first, unknowns.len)));
                    }
                }
                for (graph.row_slots[graph.slot_starts[row]..graph.slot_starts[row + 1]], graph.row_columns[graph.slot_starts[row]..graph.slot_starts[row + 1]]) |slot, column| {
                    const name: u64 = try nameOf(gpa, names, &boundary, column, first, unknowns.len);
                    hash.update(std.mem.asBytes(&[2]u64{ name, @bitCast(conductance_step[slot]) }));
                }
            }
            for (unknowns) |unknown| names[unknown] = none;
            for (boundary.items[first..]) |unknown| names[unknown] = none;
            const found = try known.getOrPutValue(gpa, hash.final(), @intCast(known.count()));
            graph.classes[index] = found.value_ptr.*;
        }
        graph.boundary_starts[block_count] = @intCast(boundary.items.len);
        graph.class_count = @intCast(known.count());
        graph.boundary = try boundary.toOwnedSlice(gpa);
    }
};

/// What `classify` hashes before each row: no batch index looks like it.
const row_mark: u64 = std.math.maxInt(u64);

/// A gate draws at most this share of its transistor's current: 1e-7 for ASAP7's FinFETs, 4e-4 for a planar transistor under 1.8 nm of oxide.
const leak_max = 2e-3;

/// What the pass reads and writes of one lane batch on technique `T`: the
/// stage and planes are the batch's own, `volts` every source's value per
/// lane, `x` its iterate (one entry per unknown, then ground), and the
/// planes hold the step-size plane stamped.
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
        volts: []const f64,
        x: []f64,
        /// Per lane, whether it holds an instance field apart from the
        /// circuit's, so that the graph's classes do not speak for it.
        own_fields: []const bool,
    };
}

// ---- private ----

/// Evaluates the iteration devices at two probe points, each free unknown
/// spread over the sources' range and then mirrored in it, each held node
/// at its source's value: at the start point every node sits at zero, where
/// a MOS has no drain voltage and so no transconductance either, and a
/// probe there would cut every gate's edge. Flags in `dc` and `live` what
/// was nonzero, and frees from `supplies` the nodes their nets do not hold;
/// one freed at the first probe is spread at the second.
fn probed(comptime T: type, gpa: Allocator, pass: Pass(T), supplies: *Supplies, dc: []bool, live: []bool) Allocator.Error!void {
    const n: usize = pass.system.unknown_count;
    const volts = pass.circuit.voltage_sources.volts;
    @memset(dc, false);
    @memset(live, false);
    const point = try gpa.alloc(f64, n + 1);
    defer gpa.free(point);
    var span: f64 = 0;
    for (volts) |value| span = @max(span, @abs(value));
    if (span == 0) span = 1;
    for ([_]bool{ false, true }) |mirrored| {
        for (point[0..n], 0..) |*value, unknown| {
            const spread = probeFraction(unknown);
            value.* = span * if (mirrored) 1 - spread else spread;
        }
        point[n] = 0;
        supplies.write(pass.circuit, volts, 1, point);
        assembly.seedLimits(pass.circuit, pass.layout, pass.stage, point, pass.pool);
        assembly.linearize(.iteration, pass.circuit, pass.layout, pass.stage, point, pass.pool, pass.width, pass.site);
        // Read whole, the held nodes' rows and columns too.
        const pulled = probe.begin(pass.site.io, pass.site.ledger);
        T.restingJacobian(pass.system, pass.stage.*, pass.planes);
        probe.end(pulled, pass.site.io, pass.site.ledger, pass.site.worker, pass.site.query, .assemble, pass.planes.jacobian.len);
        for (dc, pass.planes.jacobian) |*flag, value| flag.* = flag.* or value != 0;
        for (pass.system.currents.iteration.terms, live) |term, *flag| flag.* = flag.* or pass.stage.cells[term.cell] != 0;
        supplies.release(pass.system.conductance.pattern, pass.planes.jacobian);
    }
}

/// The waves without the ties that a gate's own current makes, in place of `waves` where the largest component is then at most half: a gate that
/// tunnels reads its drain, by a millionth of what the drain reads it, and a chain of such stages is one component. `dc` and `live` lose those
/// entries, and the stage's cells the currents of the last probe, so that a start is off by the leak alone. Nothing where no gate leaks.
/// Allocates its scratch and frees it.
fn untie(comptime T: type, gpa: Allocator, pass: Pass(T), waves: *Waves, dc: []bool, live: []bool) Allocator.Error!void {
    const system = pass.system;
    const leaks = try gpa.alloc(bool, pass.stage.cells.len);
    defer gpa.free(leaks);
    @memset(leaks, false);
    var any = false;
    for (pass.circuit.batches, pass.layout.offsets, pass.layout.staged) |batch, offsets, staged| {
        const gate = leakingGate(batch, offsets, staged.outputs, pass.stage) orelse continue;
        for (staged.outputs, 0..) |output, at| if ((output.plane == .f or output.plane == .g) and output.row == gate) {
            @memset(device.staging.column(bool, leaks, offsets.first_cell, offsets.instance_count, @intCast(at), 1), true);
            any = true;
        };
    }
    if (!any) return;
    const free = try gpa.dupe(bool, dc);
    defer gpa.free(free);
    for (system.jacobian.slots, 0..) |slot, segment| {
        if (!dc[slot] or pass.planes.conductance_step[slot] != 0) continue;
        const map = system.jacobian.conductance;
        free[slot] = for (map.terms[map.segment_starts[segment]..map.segment_starts[segment + 1]]) |term| {
            if (!leaks[term.cell]) break true;
        } else false;
    }
    // Its own volt always: a gate that nothing drives has no other entry, and is left to Newton.
    const pattern = system.conductance.pattern;
    for (0..pattern.unknownCount()) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        if (pattern.row_of[slot].index() == column) free[slot] = dc[slot];
    };
    if (2 * @as(u64, try waves.largestOf(gpa, pattern, free)) > waves.largest) return;
    var freed = Waves.init(gpa, pattern, free) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => return,
    };
    std.mem.swap(Waves, waves, &freed);
    freed.deinit(gpa);
    @memcpy(dc, free);
    for (system.currents.iteration.terms, live) |term, *flag| flag.* = flag.* and !leaks[term.cell];
    for (pass.stage.cells, leaks) |*cell, leaking| cell.* = if (leaking) 0 else cell.*;
}

/// The terminal of `batch`'s transistors that is a gate and draws a current: of those whose current is in no transistor over `leak_max` of the
/// batch's greatest, the one whose volt moves the others' currents most (a bulk's moves them less). By the cells of the last probe, one lane.
fn leakingGate(batch: core.circuit.Batch, offsets: assembly.Offsets, outputs: []const device.abi.Output, stage: *const assembly.Stage) ?u8 {
    if (!device.gated(batch)) return null;
    const count = batch.terminal_count;
    var currents: [device.contract.unknowns_max]f64 = @splat(0);
    for (outputs, 0..) |output, at| {
        if (output.plane == .f and output.row < count) currents[output.row] = greatestOf(stage, offsets, at);
    }
    const leak = leak_max * std.mem.max(f64, currents[0..count]);
    var steers: [device.contract.unknowns_max]f64 = @splat(0);
    for (outputs, 0..) |output, at| {
        if (output.plane != .g or output.row >= count or output.column >= count or output.row == output.column or currents[output.column] > leak) continue;
        steers[output.column] = @max(steers[output.column], greatestOf(stage, offsets, at));
    }
    const gate = std.mem.findMax(f64, steers[0..count]);
    return if (steers[gate] > 0 and currents[gate] > 0) @intCast(gate) else null;
}

/// The greatest magnitude of output `at` in any instance of a batch.
fn greatestOf(stage: *const assembly.Stage, offsets: assembly.Offsets, at: usize) f64 {
    const values = device.staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, @intCast(at), 1);
    const Wide = @Vector(8, f64);
    var wide: Wide = @splat(0);
    const whole = values.len / 8 * 8;
    var first: usize = 0;
    while (first < whole) : (first += 8) wide = @max(wide, @abs(@as(Wide, values[first..][0..8].*)));
    var greatest = @reduce(.Max, wide);
    for (values[whole..]) |value| greatest = @max(greatest, @abs(value));
    return greatest;
}

/// `entry`'s name in the block whose boundary starts at `first`; an unknown
/// it has not read yet joins that boundary under the next name.
fn nameOf(gpa: Allocator, names: []u32, boundary: *std.ArrayList(u32), entry: u32, first: usize, own: usize) Allocator.Error!u32 {
    if (names[entry] == none) {
        names[entry] = @intCast(1 + own + boundary.items.len - first);
        try boundary.append(gpa, entry);
    }
    return names[entry];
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
