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
//!     - `pub fn main(reduced: *const Reduced) Order`
//!     - `pub fn columnOf(reduced: *const Reduced, k: usize) Order`
//! - `pub fn of(memory: Allocator, gpa: Allocator, circuit: *const Circuit, whole: Pattern, pull: Jacobian, rows: Table, zero: u32, laying: Laying) Allocator.Error!?Reduced`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const kernel = @import("kernel");
const solver = @import("solver");
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;
const grouping = kernel.grouping;
const Table = grouping.Table;
const Order = grouping.Order;
const Laying = grouping.Laying;
const pulled = @import("pulled.zig");
const Jacobian = pulled.Jacobian;
const Reduction = solver.linear.reduction.Reduction;
const Held = solver.linear.reduction.Held;

/// A reduction and what each entry of its plane is pulled from.
pub const Reduced = struct {
    split: Reduction,
    /// Entry by entry of `split`: cut where the held columns begin, then
    /// after each. Lives with the system, as `order` does.
    table: Table,
    /// An assembly's chunks, then the held columns'.
    order: Order,
    /// The chunks of `order` every assembly pulls.
    always: u32,

    /// Frees the reduction.
    pub fn deinit(reduced: *Reduced) void {
        reduced.split.deinit();
        reduced.* = undefined;
    }

    /// The order of the chunks that hold no column of a source.
    pub fn main(reduced: *const Reduced) Order {
        return reduced.order.stretch(0, reduced.always);
    }

    /// The order of the chunks of source `k`'s column alone.
    pub fn columnOf(reduced: *const Reduced, k: usize) Order {
        const ends = reduced.table.chunk_ends;
        const past = reduced.always - ends[0];
        return reduced.order.stretch(past + ends[k], past + ends[k + 1]);
    }
};

/// The reduction of `whole`, the pattern of `circuit`'s Newton matrix whose
/// iteration devices `pull` gives and whose residual's rows are `rows`, or
/// null where no source qualifies or nothing would remain. `zero` is a staged
/// cell that holds zero. The table lives in `memory`, scratch in `gpa`; caller owns the result and must `deinit` it.
pub fn of(memory: Allocator, gpa: Allocator, circuit: *const Circuit, whole: Pattern, pull: Jacobian, rows: Table, zero: u32, laying: Laying) Allocator.Error!?Reduced {
    const sources = try heldBy(gpa, circuit);
    defer gpa.free(sources);
    if (sources.len == 0 or 2 * sources.len >= whole.unknownCount()) return null;
    var split: Reduction = try .init(gpa, whole, sources);
    errdefer split.deinit();
    const cuts = try gpa.alloc(u32, sources.len + 1);
    defer gpa.free(cuts);
    cuts[0] = split.columnOf(0)[0];
    for (cuts[1..], 0..) |*cut, k| cut.* = split.columnOf(k)[1];
    const table = try pulled.matrixTable(memory, gpa, pull, whole.slotCount(), split.from, cuts, zero, laying);
    return .{
        .split = split,
        .table = table,
        .order = try grouping.inOrder(memory, table, rows),
        .always = @intCast(table.chunk_ends[0] + rows.chunks.len),
    };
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
