//! The Newton matrix without the unknowns ideal sources fix: a circuit, its
//! whole pattern and the iteration plane's pull in; which sources qualify,
//! the reduction of the pattern and the pull of its plane out.
//! A source qualifies when one of its terminals is ground and no other
//! source against ground holds its node. The others stay in the matrix as
//! they were, so nothing is refused here: a source between two nodes (it
//! may stand on a held one), and every source of a node held twice, which
//! is singular with or without the reduction.
//! Cites: research round 5 `small/REPORT.md` S3; docs/DECISIONS.md AS1.
//!
//! Contents:
//! - `pub const Reduced = struct`: a reduction and the pull that fills its plane.
//!     - `pub fn deinit(reduced: *Reduced) void`
//! - `pub fn of(memory: Allocator, gpa: Allocator, circuit: *const Circuit, whole: Pattern, pull: kernel.pull.Jacobian) Allocator.Error!?Reduced`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const kernel = @import("kernel");
const solver = @import("solver");
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;
const Term = device.staging.Term;
const PullMap = device.staging.PullMap;
const Reduction = solver.linear.reduction.Reduction;
const Held = solver.linear.reduction.Held;
const none = @import("contributions.zig").none;

/// A reduction and what each entry of its plane is pulled from.
pub const Reduced = struct {
    split: Reduction,
    /// Entry by entry of `split`; the terms live with the system.
    pull: kernel.pull.Listed,

    /// Frees the reduction.
    pub fn deinit(reduced: *Reduced) void {
        reduced.split.deinit();
        reduced.* = undefined;
    }
};

/// The reduction of `whole`, the pattern of `circuit`'s Newton matrix whose
/// iteration devices `pull` gives, or null where no source qualifies or
/// nothing would remain. The pull lives in `memory`, scratch in `gpa`; caller
/// owns the result and must `deinit` it.
pub fn of(memory: Allocator, gpa: Allocator, circuit: *const Circuit, whole: Pattern, pull: kernel.pull.Jacobian) Allocator.Error!?Reduced {
    const sources = try heldBy(gpa, circuit);
    defer gpa.free(sources);
    if (sources.len == 0 or 2 * sources.len >= whole.unknownCount()) return null;
    var split: Reduction = try .init(gpa, whole, sources);
    errdefer split.deinit();
    // The segment of `pull` at each slot, `none` where no iteration device stamps it.
    const segment_of = try gpa.alloc(u32, whole.slotCount());
    defer gpa.free(segment_of);
    @memset(segment_of, none);
    for (pull.slots, 0..) |slot, segment| segment_of[slot] = @intCast(segment);
    return .{ .split = split, .pull = .{
        .from = split.from,
        .conductance = try listed(memory, pull.conductance, split.from, segment_of),
        .capacitance = try listed(memory, pull.capacitance, split.from, segment_of),
    } };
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

/// `map`'s segments in the order of the entries `from` names, from `memory`.
fn listed(memory: Allocator, map: PullMap, from: []const u32, segment_of: []const u32) Allocator.Error!PullMap {
    const starts = try memory.alloc(u32, from.len + 1);
    starts[0] = 0;
    for (from, starts[0..from.len], starts[1..]) |slot, start, *end| end.* = start + @as(u32, @intCast(termsAt(map, segment_of[slot]).len));
    const terms = try memory.alloc(Term, starts[from.len]);
    for (from, starts[0..from.len], starts[1..]) |slot, start, end| @memcpy(terms[start..end], termsAt(map, segment_of[slot]));
    assert(terms.len <= map.terms.len);
    return .{ .segment_starts = starts, .terms = terms };
}

fn termsAt(map: PullMap, segment: u32) []const Term {
    return if (segment == none) &.{} else map.terms[map.segment_starts[segment]..map.segment_starts[segment + 1]];
}
