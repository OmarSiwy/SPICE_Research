//! The Newton matrix without the unknowns ideal sources fix: a circuit, its
//! whole pattern, the iteration plane's terms and the residual's table in;
//! which sources qualify, the reduction of the pattern and the table and order
//! of its assembly out.
//! A source qualifies when one of its terminals is ground and no other
//! source against ground holds its node. The others stay in the matrix as
//! they were, so nothing is refused here: a source between two nodes (it
//! may stand on a held one), and every source of a node held twice, which
//! is singular with or without the reduction.
//! Cites: research round 5 `small/REPORT.md` S3; docs/DECISIONS.md AS1.
//!
//! Contents:
//! - `pub const Reduced = struct`: a reduction and the table that fills its plane.
//!     - `pub fn deinit(reduced: *Reduced) void`
//! - `pub fn of(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, whole: Pattern, pull: Jacobian, stepped: Subset, rows: Table, zero: u32, laying: Laying) Allocator.Error!?Reduced`
//! - `pub fn splitOf(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, whole: Pattern) Allocator.Error!?Reduction`
//! - `pub fn tableOf(memory: Allocator, gpa: Allocator, split: *const Reduction, pull: Jacobian, slot_count: u32, stepped: Subset, zero: u32, laying: Laying) Allocator.Error!Table`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const kernel = @import("kernel");
const solver = @import("solver");
const assembly = @import("assembly");
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;
const Subset = core.pattern.Subset;
const grouping = kernel.grouping;
const Table = grouping.Table;
const Laying = grouping.Laying;
const pulled = @import("pulled.zig");
const Jacobian = pulled.Jacobian;
const Tables = pulled.Tables;
const Reduction = solver.linear.reduction.Reduction;
const Held = solver.linear.reduction.Held;
const Own = solver.linear.reduction.Own;

/// A reduction and what its plane and the residual are pulled by.
pub const Reduced = struct {
    split: Reduction,
    /// The matrix's table entry by entry of `split`: cut where the held columns
    /// begin, then after each. Lives with the system, as the order does.
    tables: Tables,

    /// Frees the reduction.
    pub fn deinit(reduced: *Reduced) void {
        reduced.split.deinit();
        reduced.* = undefined;
    }
};

/// The reduction of `whole`, the pattern of `circuit`'s Newton matrix whose
/// iteration devices `pull` gives and whose residual's rows are `rows`, or
/// null where no source qualifies or nothing would remain. `zero` is a staged
/// cell that holds zero. The table lives in `memory`, scratch in `gpa`; caller owns the result and must `deinit` it.
pub fn of(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, whole: Pattern, pull: Jacobian, stepped: Subset, rows: Table, zero: u32, laying: Laying) Allocator.Error!?Reduced {
    var split = try splitOf(gpa, circuit, layout, whole) orelse return null;
    errdefer split.deinit();
    const table = try tableOf(memory, gpa, &split, pull, whole.slotCount(), stepped, zero, laying);
    return .{ .split = split, .tables = try .init(memory, table, rows) };
}

/// The pattern `whole` of `circuit`'s Newton matrix without what the sources
/// that qualify fix and the inner nodes that `layout` has closed, or null as `of` and where that leaves nothing. Caller owns the result and must `deinit` it.
pub fn splitOf(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, whole: Pattern) Allocator.Error!?Reduction {
    const sources = try heldBy(gpa, circuit);
    defer gpa.free(sources);
    if (sources.len == 0 or 2 * sources.len >= whole.unknownCount()) return null;
    var own: std.ArrayList(Own) = .empty;
    defer own.deinit(gpa);
    if (layout.closed) for (layout.blocked) |*blocked| {
        if (blocked.shape.node_count == 0) continue;
        var batch: Own = .{ .first_node = blocked.first_node, .node_count = blocked.shape.node_count, .instance_count = blocked.instance_count, .terminals = undefined, .first_cell = blocked.first_entry + assembly.inner.nodes_at, .cell_step = blocked.column_count };
        for (&batch.terminals, blocked.terminals()) |*reads, terminal| reads.* = layout.entries[blocked.first_unknown + @as(usize, terminal) * blocked.instance_count ..][0..blocked.instance_count];
        try own.append(gpa, batch);
    };
    var solved: usize = 2 * sources.len;
    for (own.items) |batch| solved += batch.node_count * batch.instance_count;
    // A device alone between sources: closed too, it would leave nothing to solve.
    if (solved >= whole.unknownCount()) return null;
    return try .init(gpa, whole, sources, own.items);
}

/// The table of the plane of `split`, a reduction of a pattern of `slot_count`
/// slots, from the terms of `pull`. In `memory`, scratch in `gpa`.
pub fn tableOf(memory: Allocator, gpa: Allocator, split: *const Reduction, pull: Jacobian, slot_count: u32, stepped: Subset, zero: u32, laying: Laying) Allocator.Error!Table {
    const cuts = try gpa.alloc(u32, split.sources.len + 1);
    defer gpa.free(cuts);
    cuts[0] = split.columnOf(0)[0];
    for (cuts[1..], 0..) |*cut, k| cut.* = split.columnOf(k)[1];
    return pulled.matrixTable(memory, gpa, pull, slot_count, split.from, cuts, stepped, zero, laying);
}

// ---- private ----

/// The sources that qualify, in table order, from `gpa`.
fn heldBy(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]Held {
    const sources = circuit.voltage_sources;
    const grounded = try gpa.alloc(u32, circuit.nodeCount());
    defer gpa.free(grounded);
    @memset(grounded, 0);
    for (sources.plus, sources.minus) |plus, minus| {
        if (nodeOf(plus, minus)) |node| grounded[node] += 1;
    }
    var held: std.ArrayList(Held) = .empty;
    errdefer held.deinit(gpa);
    for (sources.plus, sources.minus, 0..) |plus, minus, k| {
        const node = nodeOf(plus, minus) orelse continue;
        if (grounded[node] != 1) continue;
        try held.append(gpa, .{ .node = node, .branch = @intCast(sources.first_branch.index() + k), .negative = plus == core.circuit.ground });
    }
    return held.toOwnedSlice(gpa);
}

/// The unknown of the one terminal that is not ground, or null: both are nodes, or neither is.
fn nodeOf(plus: core.circuit.NodeId, minus: core.circuit.NodeId) ?u32 {
    if ((plus == core.circuit.ground) == (minus == core.circuit.ground)) return null;
    return Circuit.unknownOf(if (plus == core.circuit.ground) minus else plus).index();
}
