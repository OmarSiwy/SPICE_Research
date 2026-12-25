//! Where a transient without `uic` starts: the volts a deck's `.ic` cards give in, the nodes its own operating point holds
//! out. The core lets go of them at the first step (DECISIONS C16).
//! Cites: ngspice 47 `spicelib/analysis/cktload.c` (MODETRANOP holds each named node through 1e10 S), and what it does with
//! a node that a source holds: the source keeps it and carries the difference, 5e9 A for half a volt, without a word.
//!
//! Contents:
//! - `pub const Nodeset`: a node and the volts a card gives it.
//! - `pub fn held(evaluator: *Evaluator, circuit: *const Circuit, given: []const Nodeset, card: Place) Error![]const Nodeset`
//! - `pub fn others(arena: Allocator, nodesets: []const Nodeset, taken: []const Nodeset) Allocator.Error![]const Nodeset`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const run = @import("run");
const Evaluator = @import("expression.zig").Evaluator;
const Error = @import("notes.zig").Notes.Error;
const Place = @import("cursor.zig").Place;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;

/// A node and the volts a card gives it.
pub const Nodeset = @typeInfo(@FieldType(@typeInfo(@FieldType(run.Parameters, "op")).pointer.child, "nodesets")).pointer.child;

/// How far a card's volts may be from a source's and still say the same: ngspice's `vntol`.
const same_volts = 1e-6;

/// Those of `given` that the operating point of a transient has to hold, the last one a node where a card names it twice.
/// One on which the sources stand already, alone or in a chain from ground, says nothing new and is left out; one that
/// would have them elsewhere is refused at `card`. A node that a coil or a controlled source holds is the run's to refuse.
pub fn held(evaluator: *Evaluator, circuit: *const Circuit, given: []const Nodeset, card: Place) Error![]const Nodeset {
    const stands = try volts(evaluator.arena, circuit);
    var kept: std.ArrayList(Nodeset) = .empty;
    for (given, 0..) |one, at| {
        if (indexOf(given[at + 1 ..], one.node) != null) continue;
        const by_sources = stands[one.node.index()];
        if (std.math.isNan(by_sources)) {
            try kept.append(evaluator.arena, one);
        } else if (@abs(by_sources - one.volts) > same_volts) {
            try evaluator.notes.fault(&evaluator.outline.files, .value, card, "the .ic has v({s}) at {d} V, and a source holds it at {d} V when the transient starts", .{ circuit.nodeName(one.node), one.volts, by_sources });
        }
    }
    return kept.items;
}

/// Those of `nodesets` that are of no node of `taken`: an .ic says more than a .nodeset.
pub fn others(arena: Allocator, nodesets: []const Nodeset, taken: []const Nodeset) Allocator.Error![]const Nodeset {
    var kept: std.ArrayList(Nodeset) = .empty;
    for (nodesets) |one| {
        if (indexOf(taken, one.node) == null) try kept.append(arena, one);
    }
    return kept.items;
}

// ---- private ----

fn indexOf(list: []const Nodeset, node: NodeId) ?usize {
    for (list, 0..) |one, at| if (one.node == node) return at;
    return null;
}

/// Per node the volts that voltage sources alone give it at time zero; not a number for one they do not reach from ground.
fn volts(arena: Allocator, circuit: *const Circuit) Allocator.Error![]const f64 {
    const sources = &circuit.voltage_sources;
    const known = try arena.alloc(f64, circuit.nodeCount());
    @memset(known, std.math.nan(f64));
    // Each pass reaches a source further along every chain, and one that reaches nothing is the last.
    for (0..sources.plus.len) |_| {
        var reached = false;
        for (sources.plus, sources.minus, sources.volts) |plus, minus, rise| {
            const above = if (plus == core.circuit.ground) 0 else known[plus.index()];
            const below = if (minus == core.circuit.ground) 0 else known[minus.index()];
            if (std.math.isNan(above) == std.math.isNan(below)) continue;
            if (std.math.isNan(above)) known[plus.index()] = below + rise else known[minus.index()] = above - rise;
            reached = true;
        }
        if (!reached) break;
    }
    return known;
}
