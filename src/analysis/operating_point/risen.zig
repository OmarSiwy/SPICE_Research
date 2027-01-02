//! Where a supply that comes up from nothing leaves a circuit of bipolars: a batch whose lanes have their points in; a lane whose point lies between two states,
//! or on which two transistors conduct that hold each other on, at the point that source stepping reaches from zero, where that is another and lies between none,
//! out. Newton comes as readily to the point between the two states of a trigger or a latch, which holds for no time, as to one of them. And two bipolars of which
//! each collector feeds the other's base hold each other open once they conduct and stay shut until something makes them: plain Newton may find them on. A supply
//! that rises from nothing leaves a trigger in one state and such a pair off, and so do its sources stepped in Newton's place, for each solve begins at the one before.
//! A pair is told by the point: one transistor with its base over its emitter as an npn's is, one with its base under it, each collector on the other's base or
//! one resistor from it. Not where another transistor lies on such a base with its own base and collector joined: that is a mirror, and the pair the loop of a
//! current reference, which its maker wants on. Nor where the deck names one of their nodes, by a `.nodeset` or an `.ic`. A point between two states stays, and is
//! told, where the stepped sources leave every bipolar shut: a reference that has not started.
//! Cites: ngspice 47 `cktop.c` (`gillespie_src`, through `continuation.zig`); docs/DECISIONS.md C15, C25 and C26.
//!
//! Contents:
//! - `pub fn settle(comptime T: type, gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const adrift = @import("adrift.zig");
const heeded = @import("heeded.zig");
const late = @import("late.zig");
const Circuit = core.circuit.Circuit;
const laneIndex = core.lanes.laneIndex;

/// The volts from emitter to base beyond which a transistor is taken to conduct, a hot one and one of germanium too. One that stands shut by as much is taken for
/// one of the other kind, which costs a second climb and decides nothing: that alone says what is off.
const conducts = 0.2;

/// A bipolar by its nodes, ground last.
const Transistor = struct { collector: u32, base: u32 };

/// No node, edge or transistor.
const none = std.math.maxInt(u32);

/// Solves every lane of `batch` (`operating_point.Batch`) whose point lies between two states, or has such a pair on, once more, from zero by source stepping
/// alone through points that lie between no two states, and gives it the last of them where it is another. Nothing is allocated for a circuit without bipolars.
/// Errors: `OutOfMemory`. Asserts that no lane runs.
pub fn settle(comptime T: type, gpa: Allocator, context: anytype, batch: anytype) Allocator.Error!void {
    assert(!batch.state.running());
    const circuit = context.circuit;
    for (circuit.batches) |given| {
        if (device.propertiesOf(device.kindOf(given)).bipolar) break;
    } else return;
    const lanes = batch.lane_count;
    for (0..lanes) |lane| {
        const record = &batch.ladder.records[lane];
        if (batch.state.verdicts[lane] != .converged) continue;
        const latched = try isLatched(gpa, circuit, batch, lane);
        if (!latched and record.undecided.cells == 0) continue;
        var alone = try heeded.loneOf(gpa, context, batch, lane);
        defer alone.deinit(gpa);
        // A raise that is so large that Newton comes to a point between two states is taken again, smaller.
        alone.follows = true;
        @memset(alone.x, 0);
        alone.stampStepSize(context);
        alone.ladder.copyLane(0, &batch.ladder, lane);
        alone.state.verdicts[0] = .failed;
        alone.state.restart(0, alone.ladder.steppedStart(0) orelse continue);
        assembly.seedLimits(circuit, context.layout, &alone.stage, alone.x, context.pool);
        while (alone.state.running()) try alone.iterate(gpa, context);
        if (alone.state.verdicts[0] == .converged and alone.loops.len > 0) try late.goRound(T, gpa, context, &alone, 0);
        // A node that no direct current reaches has its volts from a rounding there. A pair that is off now has a base that went from where it conducted.
        // And what was no pair has not started where none of its transistors conducts: a reference, which its maker wants on.
        const holds = alone.state.verdicts[0] == .converged and !alone.numeric.isRounded(0);
        const is_other = holds and if (latched) for (0..circuit.nodeCount()) |node| {
            if (@abs(batch.x[laneIndex(node, lane, lanes)] - alone.x[node]) > conducts) break true;
        } else false else isOn(circuit, &alone);
        if (!is_other) {
            record.iterations.getPtr(.source).* += @intCast(alone.ladder.records[0].total());
            continue;
        }
        alone.ladder.records[0].iterations.getPtr(.plain).* += @intCast(record.total());
        batch.ladder.copyLane(lane, &alone.ladder, 0);
        for (alone.x, 0..) |value, unknown| batch.x[laneIndex(unknown, lane, lanes)] = value;
        for (alone.stage.state.committed, 0..) |value, entry| batch.stage.state.committed[laneIndex(entry, lane, lanes)] = value;
    }
}

// ---- private ----

/// Whether a transistor conducts at the point of the one lane of `alone`.
fn isOn(circuit: *const Circuit, alone: anytype) bool {
    return for (circuit.batches) |given| {
        if (!device.propertiesOf(device.kindOf(given)).bipolar) continue;
        for (given.terminal(1), given.terminal(2)) |base, emitter| {
            if (@abs(voltsOf(alone, base, 0) - voltsOf(alone, emitter, 0)) > conducts) return true;
        }
    } else false;
}

/// Whether a pair of transistors conducts at the point of `lane` that holds itself on, by the head of this file.
fn isLatched(gpa: Allocator, circuit: *const Circuit, batch: anytype, lane: usize) Allocator.Error!bool {
    const last = circuit.nodeCount();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // Those whose base stands over their emitter, and under it. What is known, named or on a mirror's base belongs to no pair.
    var sides: [2]std.ArrayList(Transistor) = @splat(.empty);
    const shut = try core.classes.knownOf(arena, circuit);
    for (batch.holds.rows[0..batch.holds.len], batch.holds.lanes[0..batch.holds.len]) |row, of| {
        if (of == lane) shut[row] = true;
    }
    for (batch.anchors.items) |anchor| if (anchor.lane == lane) {
        shut[anchor.node.index()] = true;
    };
    for (circuit.batches) |given| if (device.propertiesOf(device.kindOf(given)).bipolar) for (given.terminal(0), given.terminal(1), given.terminal(2)) |collector, base, emitter| {
        if (collector == base and base != core.circuit.ground) shut[base.index()] = true;
        const volts = voltsOf(batch, base, lane) - voltsOf(batch, emitter, lane);
        if (@abs(volts) < conducts or collector == core.circuit.ground or base == core.circuit.ground) continue;
        try sides[@intFromBool(volts < 0)].append(arena, .{ .collector = collector.index(), .base = base.index() });
    };
    if (sides[0].items.len == 0 or sides[1].items.len == 0) return false;

    // The resistors at each node, listed at both ends: one's next at its first end, then at its second. And the transistors of the lower side by their base.
    const resistors = circuit.resistors;
    const words = try arena.alloc(u32, 2 * last + 2 * resistors.a.len + sides[1].items.len);
    @memset(words, none);
    const first_at, const next_at = .{ words[0..last], words[2 * last ..][0 .. 2 * resistors.a.len] };
    for (resistors.a, resistors.b, 0..) |a, b, at| for ([_]core.circuit.NodeId{ a, b }, 0..) |node, end| if (node != core.circuit.ground) {
        next_at[2 * at + end] = first_at[node.index()];
        first_at[node.index()] = @intCast(2 * at + end);
    };
    const by_base, const next_by = .{ words[last..][0..last], words[2 * last + 2 * resistors.a.len ..] };
    for (sides[1].items, next_by, 0..) |one, *next, at| next.*, by_base[one.base] = .{ by_base[one.base], @intCast(at) };
    const ends = [2][]const core.circuit.NodeId{ resistors.a, resistors.b };
    for (sides[0].items) |one| {
        if (shut[one.base] or shut[one.collector]) continue;
        // From the collector, then from the far end of each resistor there.
        var edge = first_at[one.collector];
        var node = one.collector;
        while (true) {
            var at = if (shut[node]) none else by_base[node];
            while (at != none) : (at = next_by[at]) {
                const other = sides[1].items[at].collector;
                if (!shut[other] and areNear(one.base, other, first_at, next_at, ends)) return true;
            }
            if (edge == none) break;
            const far = ends[1 - edge % 2][edge / 2];
            node = if (far == core.circuit.ground) last else far.index();
            edge = next_at[edge];
            if (node == last) node = one.collector;
        }
    }
    return false;
}

/// Whether `a` and `b` are one node or a resistor lies between them.
fn areNear(a: u32, b: u32, first_at: []const u32, next_at: []const u32, ends: [2][]const core.circuit.NodeId) bool {
    if (a == b) return true;
    var edge = first_at[a];
    return while (edge != none) : (edge = next_at[edge]) {
        const far = ends[1 - edge % 2][edge / 2];
        if (far != core.circuit.ground and far.index() == b) break true;
    } else false;
}

fn voltsOf(batch: anytype, node: core.circuit.NodeId, lane: usize) f64 {
    return if (node == core.circuit.ground) 0 else batch.x[laneIndex(node.index(), lane, batch.lane_count)];
}
