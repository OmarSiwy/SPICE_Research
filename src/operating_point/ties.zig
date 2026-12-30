//! The ties that gates' own currents make in the order of P4's start: a graph of the circuit and its cells at a probe in; the order without
//! those ties out, where a component is too large to solve and nothing in the circuit is fed back through a gate.
//! A gate that tunnels reads its drain, by a millionth of what the drain reads it by, and a chain of such stages is one component. A start
//! decides nothing that Newton accepts, but in a circuit of two states it can decide which: a component's own Newton finds the middle of a
//! latch as readily as a side, where the climb from zero may come to a side. So the ties go only where, without them, no unknown of a
//! component steers by a gate another of the same: chains, trees and logic without feedback, on meshes and behind wires. Such a circuit has one
//! state. So has one whose every loop goes through a node that the deck names, by a `.nodeset` or an `.ic`: there the question is asked of what is left without
//! those nodes, and the start holds them (`waves.zig`). Every other keeps the order, and so the bits, that it has.
//! Cites: docs/DECISIONS.md ST15, ST16 and C15; research/quick-start; Tarjan 1972 through `wave_order.zig`.
//!
//! Contents:
//! - `pub const Free = struct`: which slots stay without the ties.
//!     - `pub fn has(free: Free, slot: usize) bool`
//! - `pub fn untie(gpa: Allocator, pass: anytype, waves: *Waves, dc: []bool, live: []bool, named: []const bool) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const device = @import("device");
const assembly = @import("assembly");
const block_max = @import("wave_graph.zig").block_max;
const Waves = solver.nonlinear.wave_order.Waves;

/// Which slots of the DC graph stay when the gates' own ties go.
pub const Free = struct {
    dc: []const bool,
    rows: []const core.UnknownId,
    /// The nodes a leaking gate stands on: no other row has an entry of its current alone.
    leaking: []const bool,
    linear: []const f64,
    /// The slot's terms are `terms[starts[segment_of[slot]]..]`; one of linear elements alone has none.
    segment_of: []const u32,
    starts: []const u32,
    terms: []const device.staging.Term,
    /// Per staged cell, whether it is a gate's own current or a slope of it.
    leaks: []const bool,

    /// Whether `slot` carries a DC entry of more than a gate's own current.
    pub fn has(free: Free, slot: usize) bool {
        if (!free.dc[slot]) return false;
        if (!free.leaking[free.rows[slot].index()] or free.linear[slot] != 0) return true;
        for (free.of(slot)) |term| if (!free.leaks[term.cell]) return true;
        return false;
    }

    /// The device terms of `slot`.
    fn of(free: Free, slot: usize) []const device.staging.Term {
        const segment = free.segment_of[slot];
        return if (segment == std.math.maxInt(u32)) &.{} else free.terms[free.starts[segment]..free.starts[segment + 1]];
    }
};

/// The gate of a batch's transistors: its terminal, and whether it draws a current.
const Gate = struct { terminal: u8, leaks: bool };

/// A gate draws at most this share of its transistor's current: 1e-7 for ASAP7's FinFETs, 4e-4 for a planar transistor under 1.8 nm of oxide.
const leak_max = 2e-3;

/// The waves without the ties that a gate's own current makes, in place of `waves` where the largest component is then at most half and none is
/// fed back through a gate but by way of a node that is `named` (one flag per unknown, or none). `dc` and `live` lose those entries, and the stage's cells the currents of the last probe, so that a start is off by
/// the leak alone. Nothing where no gate leaks. Allocates its scratch and frees it.
pub fn untie(gpa: Allocator, pass: anytype, waves: *Waves, dc: []bool, live: []bool, named: []const bool) Allocator.Error!void {
    const system = pass.system;
    const pattern = system.conductance.pattern;
    const n: usize = pattern.unknownCount();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const memory = arena.allocator();
    const leaks = try memory.alloc(bool, pass.stage.cells.len);
    @memset(leaks, false);
    const leaking = try memory.alloc(bool, n + 1);
    @memset(leaking, false);
    const gates = try memory.alloc(?Gate, pass.circuit.batches.len);
    var any = false;
    for (pass.circuit.batches, pass.layout.offsets, pass.layout.staged, gates) |batch, offsets, staged, *found| {
        found.* = gateOf(batch, offsets, staged.outputs, pass.stage);
        const gate = found.* orelse continue;
        if (!gate.leaks) continue;
        any = true;
        for (staged.outputs, 0..) |output, at| {
            if (output.plane != .f and output.plane != .g) break;
            if (output.row == gate.terminal) @memset(device.staging.column(bool, leaks, offsets.first_cell, offsets.instance_count, @intCast(at), 1), true);
        }
        for (nodesOf(pass.layout, offsets, gate.terminal)) |node| leaking[node] = true;
    }
    if (!any) return;
    const segment_of = try memory.alloc(u32, pattern.slotCount());
    @memset(segment_of, std.math.maxInt(u32));
    for (system.jacobian.slots, 0..) |slot, segment| segment_of[slot] = @intCast(segment);
    const map = system.jacobian.conductance;
    const free: Free = .{ .dc = dc, .rows = pattern.row_of, .leaking = leaking, .linear = pass.planes.conductance_step, .segment_of = segment_of, .starts = map.segment_starts, .terms = map.terms, .leaks = leaks };
    if (try waves.holdsTogether(gpa, pattern, free)) return;
    const kept = try memory.alloc(bool, dc.len);
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        // Its own volt always: a gate that nothing drives has no other entry, and is left to Newton.
        kept[slot] = dc[slot] and (pattern.row_of[slot].index() == column or free.has(slot));
    };
    var freed = Waves.init(gpa, pattern, kept) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => return,
    };
    defer freed.deinit(gpa);
    if (2 * @as(u64, freed.largest) > waves.largest) return;
    if (named.len == 0) {
        if (try isFedBack(memory, pass, freed, gates)) return;
    } else {
        // Newton has the names again where the start leaves a component to it, and then all of it was in vain.
        if (freed.largest > block_max) return;
        // The deck decides what a named node ties: a loop is one that is left without them.
        const cut = try memory.dupe(bool, kept);
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const row = pattern.row_of[slot].index();
            cut[slot] = cut[slot] and (row == column or !named[row] and !named[column]);
        };
        var open = Waves.init(gpa, pattern, cut) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            error.StructurallySingular => return,
        };
        defer open.deinit(gpa);
        if (try isFedBack(memory, pass, open, gates)) return;
    }
    std.mem.swap(Waves, waves, &freed);
    @memcpy(dc, kept);
    for (system.currents.iteration.terms, live) |term, *flag| flag.* = flag.* and !leaks[term.cell];
    for (pass.stage.cells, leaks) |*cell, leak| cell.* = if (leak) 0 else cell.*;
}

// ---- private ----

/// The nodes that terminal `terminal` of each instance of a batch stands on.
fn nodesOf(layout: assembly.Layout, offsets: assembly.Offsets, terminal: usize) []const u32 {
    return layout.entries[offsets.first_unknown + terminal * offsets.instance_count ..][0..offsets.instance_count];
}

/// Whether some transistor's gate stands on an unknown of the component of `waves` that another of its terminals is in: what it steers comes
/// back to it. Terminals on one node, a diode, are no loop. Of a device of three terminals or more without a gate any may steer any.
fn isFedBack(memory: Allocator, pass: anytype, waves: Waves, gates: []const ?Gate) Allocator.Error!bool {
    // Ground is in no component.
    const block_of = try memory.alloc(u32, waves.unknowns.len + 1);
    block_of[waves.unknowns.len] = std.math.maxInt(u32);
    for (0..waves.read.len) |block| for (waves.unknownsOf(@intCast(block))) |unknown| {
        block_of[unknown] = @intCast(block);
    };
    for (pass.circuit.batches, pass.layout.offsets, gates) |batch, offsets, gate| {
        if (batch.terminal_count < 3) continue;
        const steering = if (gate) |known| [2]usize{ known.terminal, known.terminal + 1 } else [2]usize{ 0, batch.terminal_count };
        for (steering[0]..steering[1]) |from| for (0..batch.terminal_count) |to| {
            for (nodesOf(pass.layout, offsets, from), nodesOf(pass.layout, offsets, to)) |one, other| {
                if (one != other and block_of[one] == block_of[other]) return true;
            }
        };
    }
    return false;
}

/// The terminal of `batch`'s transistors that is a gate, and whether it draws a current: of those whose current is in no transistor over
/// `leak_max` of the batch's greatest, the one whose volt moves the others' currents most (a bulk's moves them less). Null where the batch has
/// none. By the cells of the last probe, one lane.
fn gateOf(batch: core.circuit.Batch, offsets: assembly.Offsets, outputs: []const device.abi.Output, stage: *const assembly.Stage) ?Gate {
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
    return if (steers[gate] == 0) null else .{ .terminal = @intCast(gate), .leaks = currents[gate] > 0 };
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
