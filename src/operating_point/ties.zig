//! The ties that gates' own currents make in the order of P4's start: a graph of the circuit, its cells at a probe and the nodes that a deck
//! names volts for in; the order without those ties out, where a component is too large to solve; and, behind the solve, the lanes that it
//! brought to a cell between two states, which then go the way they had gone with them.
//! A gate that tunnels reads its drain, by a millionth of what the drain reads it by, and a chain of such stages is one component. A start
//! decides nothing that Newton accepts, but in a circuit of two states it can decide which: a component's own Newton finds the middle of a
//! latch as readily as a side, where the climb from zero may come to a side. So a circuit with two nodes that drive each other's gates
//! keeps its ties unless the deck names volts for one of the two, and what that does not see is seen at the point.
//! Cites: docs/DECISIONS.md ST15 and C15; research/quick-start; Tarjan 1972 through `wave_order.zig`.
//!
//! Contents:
//! - `pub const Order = enum`: what became of the ties.
//! - `pub const Names = struct`: the nodes that the lanes of a batch name volts for.
//! - `pub const Part = enum`: what a staged cell is to a transistor's gate.
//! - `pub const Free = struct`: which slots stay without the ties.
//!     - `pub fn has(free: Free, slot: usize) bool`
//! - `pub fn untie(gpa: Allocator, pass: anytype, waves: *Waves, dc: []bool, live: []bool) Allocator.Error!Order`
//! - `pub fn restore(gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const device = @import("device");
const assembly = @import("assembly");
const Waves = solver.nonlinear.wave_order.Waves;
const laneIndex = core.lanes.laneIndex;

/// What became of the ties that gates' own currents make: all in the order, none, or none for lanes of which some name a side for every
/// cell and some do not, so that each is to be solved by itself.
pub const Order = enum { tied, freed, apart };

/// The nodes that the lanes of a batch name volts for: their nodesets, and what they hold to the end.
pub const Names = struct { holds: *const solver.nonlinear.homotopy.Holds, anchors: []const @import("root.zig").Anchor, lanes: u32 };

/// What a staged cell is to a transistor's gate: its current or that one's slope, a slope of the others' currents by its volt, or neither.
pub const Part = enum(u8) { other, leak, steers };

/// Which slots of the DC graph stay when the gates' own ties go.
pub const Free = struct {
    dc: []const bool,
    rows: []const core.UnknownId,
    leaking: []const bool,
    linear: []const f64,
    segment_of: []const u32,
    starts: []const u32,
    terms: []const device.staging.Term,
    parts: []const Part,

    /// Whether `slot` carries a DC entry of more than a gate's own current.
    pub fn has(free: Free, slot: usize) bool {
        if (!free.dc[slot]) return false;
        if (!free.leaking[free.rows[slot].index()] or free.linear[slot] != 0) return true;
        for (free.of(slot)) |term| if (free.parts[term.cell] != .leak) return true;
        return false;
    }

    /// Whether `slot` carries a transistor's current as its gate steers it.
    fn steers(free: Free, slot: usize) bool {
        for (free.of(slot)) |term| if (free.parts[term.cell] == .steers) return true;
        return false;
    }

    /// The device terms of `slot`, none where it has only linear ones.
    fn of(free: Free, slot: usize) []const device.staging.Term {
        const segment = free.segment_of[slot];
        return if (segment == std.math.maxInt(u32)) &.{} else free.terms[free.starts[segment]..free.starts[segment + 1]];
    }
};

/// The gate of a batch's transistors: its terminal, and whether it draws a current.
const Gate = struct { terminal: u8, leaks: bool };

/// A gate draws at most this share of its transistor's current: 1e-7 for ASAP7's FinFETs, 4e-4 for a planar transistor under 1.8 nm of oxide.
const leak_max = 2e-3;

/// The waves without the ties that a gate's own current makes, in place of `waves` where the largest component is then at most half: a gate that
/// tunnels reads its drain, by a millionth of what the drain reads it, and a chain of such stages is one component. `dc` and `live` lose those
/// entries, and the stage's cells the currents of the last probe, so that a start is off by the leak alone. Nothing where no gate leaks, nor
/// where no lane of the batch names a side for every cell (`Cells`). Allocates its scratch and frees it.
pub fn untie(gpa: Allocator, pass: anytype, waves: *Waves, dc: []bool, live: []bool) Allocator.Error!Order {
    const system = pass.system;
    const pattern = system.conductance.pattern;
    const n: usize = pattern.unknownCount();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const memory = arena.allocator();
    const parts = try memory.alloc(Part, pass.stage.cells.len);
    @memset(parts, .other);
    // The nodes a leaking gate stands on: no other row has an entry of its current alone.
    const leaking = try memory.alloc(bool, n + 1);
    @memset(leaking, false);
    var any = false;
    const gates = try memory.alloc(?Gate, pass.circuit.batches.len);
    for (pass.circuit.batches, pass.layout.offsets, pass.layout.staged, gates) |batch, offsets, staged, *found| {
        found.* = gateOf(batch, offsets, staged.outputs, pass.stage);
        const gate = found.* orelse continue;
        if (!gate.leaks) continue;
        any = true;
        for (staged.outputs, 0..) |output, at| {
            if (output.plane != .f and output.plane != .g) break;
            if (output.row == gate.terminal) @memset(device.staging.column(Part, parts, offsets.first_cell, offsets.instance_count, @intCast(at), 1), .leak);
        }
        for (pass.layout.entries[offsets.first_unknown + @as(usize, gate.terminal) * offsets.instance_count ..][0..offsets.instance_count]) |node| leaking[node] = true;
    }
    if (!any) return .tied;
    const segment_of = try memory.alloc(u32, pattern.slotCount());
    @memset(segment_of, std.math.maxInt(u32));
    for (system.jacobian.slots, 0..) |slot, segment| segment_of[slot] = @intCast(segment);
    const map = system.jacobian.conductance;
    const free: Free = .{ .dc = dc, .rows = pattern.row_of, .leaking = leaking, .linear = pass.planes.conductance_step, .segment_of = segment_of, .starts = map.segment_starts, .terms = map.terms, .parts = parts };
    if (try waves.holdsTogether(gpa, pattern, free)) return .tied;
    const kept = try memory.alloc(bool, dc.len);
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        // Its own volt always: a gate that nothing drives has no other entry, and is left to Newton.
        kept[slot] = dc[slot] and (pattern.row_of[slot].index() == column or free.has(slot));
    };
    var freed = Waves.init(gpa, pattern, kept) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => return .tied,
    };
    // What else a gate does is of use only from here on.
    for (pass.layout.offsets, pass.layout.staged, gates) |offsets, staged, found| for (staged.outputs, 0..) |output, at| {
        if (output.plane != .g or output.column != (found orelse break).terminal or output.row == output.column) continue;
        @memset(device.staging.column(Part, parts, offsets.first_cell, offsets.instance_count, @intCast(at), 1), .steers);
    };
    const order: Order = if (2 * @as(u64, freed.largest) > waves.largest) .tied else try named(memory, pass, freed, kept, free);
    if (order != .tied) {
        std.mem.swap(Waves, waves, &freed);
        @memcpy(dc, kept);
        for (system.currents.iteration.terms, live) |term, *flag| flag.* = flag.* and parts[term.cell] != .leak;
        for (pass.stage.cells, parts) |*cell, part| cell.* = if (part == .leak) 0 else cell.*;
    }
    freed.deinit(gpa);
    return order;
}

/// Solves again, by itself, each lane whose point the start without its ties may not give: with every tie in the order a lane that it brought
/// to a point with a cell between two states, whose point is then the one it has without `untie`, to the bit; and as it would be alone every
/// lane of a batch whose lanes name different cells. A lane whose climb went past the start has its point already.
pub fn restore(gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!void {
    // They were borrowed for this solve.
    defer batch.points = &.{};
    const order = batch.census.order;
    if (order == .tied) return;
    // A sweep's next point has a start of its own, or none.
    batch.census.order = .tied;
    var again = context;
    again.unties = order == .apart;
    again.graph = null;
    for (0..batch.lane_count) |lane| {
        const record = &batch.ladder.records[lane];
        if (order == .freed) {
            if (record.converged_on != .plain) continue;
            // Of a sweep the first point alone has been looked at.
            if (batch.points.len == 0) try batch.judge(gpa, context, lane);
            if (record.undecided.cells == 0) continue;
        }
        var alone: @TypeOf(batch.*) = try .init(gpa, again, 1);
        defer alone.deinit(gpa);
        try alone.prepare(gpa, again, if (batch.points.len > 0) batch.points[lane..][0..1] else &.{.{}});
        // A sweep has moved these.
        alone.own_fields[0] = batch.own_fields[lane];
        inline for (.{ .{ alone.volts, batch.volts }, .{ alone.stage.fields, batch.stage.fields } }) |pair| {
            for (pair[0], 0..) |*value, entry| value.* = pair[1][laneIndex(entry, lane, batch.lane_count)];
        }
        alone.stampStepSize(again);
        try alone.solve(gpa, again);
        const spent = if (order == .freed) record.iterations.get(.plain) else 0;
        batch.ladder.copyLane(lane, &alone.ladder, 0);
        batch.ladder.records[lane].iterations.getPtr(.plain).* += spent;
        batch.state.verdicts[lane] = alone.state.verdicts[0];
        for (alone.x, 0..) |value, unknown| batch.x[laneIndex(unknown, lane, batch.lane_count)] = value;
        for (alone.stage.state.committed, 0..) |value, entry| batch.stage.state.committed[laneIndex(entry, lane, batch.lane_count)] = value;
    }
}

// ---- private ----

/// Whether the lanes of `pass`'s batch name a side for every cell of `waves`: two unknowns of one component that steer each other's current by
/// their gates. `freed` where all do, `tied` where none does, `apart` else. A cell of three nodes or more, a latch closed by a transmission
/// gate, is not seen here; `restore` sees it at the point.
fn named(memory: Allocator, pass: anytype, waves: Waves, kept: []const bool, free: Free) Allocator.Error!Order {
    const pattern = pass.system.conductance.pattern;
    const block_of = try memory.alloc(u32, pattern.unknownCount());
    for (0..waves.read.len) |block| for (waves.unknownsOf(@intCast(block))) |unknown| {
        block_of[unknown] = @intCast(block);
    };
    // Per lane the nodes it names volts for.
    var given: std.AutoHashMapUnmanaged([2]u32, void) = .empty;
    const holds = pass.names.holds;
    for (holds.rows[0..holds.len], holds.lanes[0..holds.len]) |row, lane| try given.put(memory, .{ row, lane }, {});
    for (pass.names.anchors) |anchor| if (anchor.isHeld()) try given.put(memory, .{ anchor.node.index(), anchor.lane }, {});
    const names = try memory.alloc(bool, pass.names.lanes);
    @memset(names, true);
    for (0..pattern.unknownCount()) |one| for (pattern.column_starts[one]..pattern.column_starts[one + 1]) |slot| {
        const other = pattern.row_of[slot].index();
        if (other <= one or block_of[other] != block_of[one] or !kept[slot] or !free.steers(slot)) continue;
        const back = for (pattern.column_starts[other]..pattern.column_starts[other + 1]) |candidate| {
            if (pattern.row_of[candidate].index() == one) break candidate;
        } else continue;
        if (!kept[back] or !free.steers(back)) continue;
        for (names, 0..) |*all, lane| all.* = all.* and (given.contains(.{ @intCast(one), @intCast(lane) }) or given.contains(.{ other, @intCast(lane) }));
    };
    return if (std.mem.allEqual(bool, names, true)) .freed else if (std.mem.allEqual(bool, names, false)) .tied else .apart;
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
