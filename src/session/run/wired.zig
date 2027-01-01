//! Which rows of a session want the sums of wires that are too weakly held (`technique.Wires`, DECISIONS C27), and of which: a row and what it starts from in;
//! the wires, or none, out. A small signal is as good as the matrix it is solved on, so where its operating point needed the sums it does, at that point.
//! A step in time has the wire's charge over its length beside the wire's resistors: what rounding leaves of a step's currents, 2^-53 of the strongest, moves
//! the level by that many siemens times seconds over farads, every step, and nothing that is as weak brings it back. A run is asked before it begins, by its
//! longest step; what its transistors or switches do on the way is none of it, for the wires are those of its resistors.
//!
//! Contents:
//! - `pub fn wanted(comptime A: type) bool`
//! - `pub const Started = struct`: the operating point a row starts from.
//! - `pub fn topologyOf(comptime A: type, gpa: Allocator, arena: Allocator, circuit: *const Circuit, layout: assembly.Layout, pool: *exec.Pool, site: assembly.Site, row: A.Params, started: ?Started) Allocator.Error!?Topology`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const assembly = @import("assembly");
const technique = @import("technique");
const Record = @import("nonlinear").continuation.Record;
const Topology = @import("topology.zig").Topology;
const Circuit = core.circuit.Circuit;

/// The operating point that a row starts from, and how it was reached.
pub const Started = struct { record: *const Record, point: []const f64 };

/// What a step may leave of a wire's level, over all of it.
const step_share = 1e-7;
/// The last digit of a sum of a volt's currents.
const last_digit = 0x1p-53;
/// What a node has at the least, and one at a device's terminal: a gate of 10 nm by 10 nm, or a junction.
const farads_least = 1e-18;
const farads_at_device = 1e-17;

/// Whether rows of analysis `A` are asked: a transient's, and those of one whose file says so (`sums_wires`), for its own rows and solves must agree with such a matrix.
pub fn wanted(comptime A: type) bool {
    return A.family == .transient or @hasDecl(A, "sums_wires");
}

/// The topology of `row` of analysis `A` with the sums of its wires in the matrix, which it has in `arena`, or null where it wants none: of a transient by its
/// steps, of any other by where it `started`. `layout` is that of the circuit's own, which must outlive it. Caller must `deinitSummed` it with `gpa`. Errors: `OutOfMemory`.
pub fn topologyOf(comptime A: type, gpa: Allocator, arena: Allocator, circuit: *const Circuit, layout: assembly.Layout, pool: *exec.Pool, site: assembly.Site, row: A.Params, started: ?Started) Allocator.Error!?Topology {
    var asked: technique.Asked = .{};
    if (A.family == .transient) {
        const longest = assembly.longestStep(circuit, row)[0];
        if (!try mayLeave(arena, circuit, longest)) return null;
        asked.per_second = 1 / longest;
    } else {
        if (!started.?.record.summed) return null;
        // ponytail: a sensitivity at a frequency stands on the circuit's own rows still; it weighs differences of whole matrices by them.
        if (@hasField(A.Params, "alternating") and row.alternating != null) return null;
        const at = try arena.alloc(f64, started.?.point.len + 1);
        @memcpy(at[0..started.?.point.len], started.?.point);
        at[started.?.point.len] = 0;
        asked.at = at;
    }
    var open = layout.opened();
    open.dropBlocks();
    const wires = try arena.create(technique.Wires);
    wires.* = try .of(arena, gpa, circuit, open, pool, .w4, site, asked);
    if (wires.list.len == 0) return null;
    return Topology.initSummed(gpa, pool, circuit, layout, wires) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => null, // as its own rows have it
    };
}

// ---- private ----

/// Whether some resistor of `circuit` is so strong beside the linear capacitors at its ends that steps of up to `longest` could move the level of its wire:
/// what most circuits are asked, and no more.
fn mayLeave(arena: Allocator, circuit: *const Circuit, longest: f64) Allocator.Error!bool {
    const resistors = circuit.resistors;
    var strongest: f64 = 0;
    for (resistors.siemens) |siemens| strongest = @max(strongest, @abs(siemens));
    const per_siemens = last_digit / step_share * longest;
    if (strongest * per_siemens < farads_least) return false;
    const farads = try arena.alloc(f64, circuit.nodeCount());
    @memset(farads, farads_least);
    for (circuit.batches) |batch| for (batch.terminals) |node| {
        if (node != core.circuit.ground) farads[node.index()] = farads_at_device;
    };
    for (circuit.grounded_capacitors.node, circuit.grounded_capacitors.farads) |node, own| {
        if (node != core.circuit.ground) farads[node.index()] += @abs(own);
    }
    const coupling = circuit.coupling_capacitors;
    for (coupling.a, coupling.b, coupling.farads) |a, b, own| for ([_]core.circuit.NodeId{ a, b }) |node| {
        if (node != core.circuit.ground) farads[node.index()] += @abs(own);
    };
    return for (resistors.a, resistors.b, resistors.siemens) |a, b, siemens| {
        if (a == core.circuit.ground or b == core.circuit.ground) continue;
        if (@abs(siemens) * per_siemens > farads[a.index()] + farads[b.index()]) break true;
    } else false;
}
