//! What the symbolic step measures for the planner before any plan is
//! made, once per topology and never per query. The circuit's pattern, the
//! incumbent's symbolic step and the session's queries in; whether nested
//! dissection's factor structure is worth building out: both orders are
//! counted on the matched pattern (each row renamed by the column that
//! pivots on it, as the symbolic step orders it), made symmetric, without
//! either factor, and the planner's rule (`plan.ordering`) weighs the pairs
//! saved over the session against the ordering and its walk. And, where a
//! supply mesh could make N2 pay, N2's trial: the first Newton system of a
//! cold operating point (every unknown at zero, as Newton starts), factored
//! by N2's preconditioner and solved once by its Krylov solve, out come g
//! (the Krylov steps) and the mesh factor's scaled-condition estimate, the
//! two features N2's registered rule reads.
//! Cites: build brief 2.5 items 1 and 5, 4.9; docs/DECISIONS.md OR3, OR4 and TK8.
//!
//! Contents:
//! - `pub const LanePlan`: the thin factor's rows laid out in lanes for this host.
//! - `pub const Laid = struct`: that plan, and those that workers share.
//!     - `pub fn deinit(laid: *Laid, gpa: Allocator) void`
//! - `pub fn lanesOf(gpa: Allocator, pattern: Pattern, incumbent: sparse_lu.Counts, overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query, workers: u32) sparse_lu.Error!?Laid`
//! - `pub fn lanesMayPay(unknowns: u32, incumbent: sparse_lu.Counts) bool`, `pub fn lanesPay(unknowns: u32, incumbent: sparse_lu.Counts, lanes: sparse_lu.row_lanes.Counts) bool`
//! - `pub fn fixedNodes(gpa: Allocator, circuit: *const Circuit, overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query) Allocator.Error!plan.FixedNodes`
//! - `pub fn readsNoCharge(queries: []const core.Query) bool`
//! - `pub fn dissectedOf(gpa: Allocator, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query) sparse_lu.Error!?sparse_lu.Symbolic`
//! - `pub fn expectedRefactors(queries: []const core.Query) u64`
//! - `pub fn layingOf(queries: []const core.Query) Technique.Laying`
//! - `pub fn blocksOf(overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query) Technique.Blocks`
//! - `pub fn dissectionThatPays(gpa: Allocator, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, refactors: u64) sparse_lu.Error!?sparse_lu.Pivots`
//! - `pub fn tearingMayPay(blocks: core.classes.Blocks, incumbent: sparse_lu.Counts) bool`
//! - `pub fn mayHold(circuit: *const Circuit, overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query) bool`
//! - `pub fn holdingMayPay(pattern: Pattern, incumbent: sparse_lu.Counts, dissected: ?sparse_lu.Counts, lanes: ?sparse_lu.row_lanes.Counts) bool`
//! - `pub fn heldEntries(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const Technique.System, structure: *solver.linear.held.Structure, pool: *exec.Pool, site: assembly.Site) Allocator.Error!?u64`
//! - `pub const Trial = struct`: what N2's trial solve measured.
//! - `pub fn trial(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const Technique.System, torn: *const torn_krylov.Symbolic, accuracy: core.Accuracy, pool: *exec.Pool, site: assembly.Site) Allocator.Error!?Trial`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const solver = @import("solver");
const assembly = @import("assembly");
const techniques = @import("techniques");
const analyses = @import("analyses");
const plan = @import("plan");
const sparse_lu = solver.linear.sparse_lu;
const torn_krylov = solver.linear.torn_krylov;
const nested_dissection = sparse_lu.nested_dissection;
const Pattern = core.pattern.Pattern;
const Circuit = core.circuit.Circuit;

/// The thin factor's rows laid out in lanes for this host.
pub const LanePlan = sparse_lu.row_lanes.Plan(sparse_lu.row_lanes.host_width);

/// The thin factor's plan, and the same rows laid out for two workers and
/// more, up to the session's, where one lane's transient may have them.
pub const Laid = struct {
    whole: LanePlan,
    /// By ascending count of workers, each with a shorter longest way than the one before.
    shared: []const LanePlan = &.{},

    /// Frees all with the `gpa` that built them.
    pub fn deinit(laid: *Laid, gpa: Allocator) void {
        for (laid.shared) |plan_of| {
            var shared = plan_of;
            shared.deinit(gpa);
        }
        gpa.free(laid.shared);
        laid.whole.deinit(gpa);
        laid.* = undefined;
    }
};

/// What N2's trial solve measured on one topology.
pub const Trial = struct {
    /// g: the Krylov steps of the one preconditioned solve.
    iterations: u32,
    /// The mesh factor's scaled-condition estimate; null without a mesh block.
    condition: ?f64,
};

/// The iterations from which the assembly's tables are grouped. They repay
/// what they cost after 6 to 15, by circuit (BENCH, the assembly by groups);
/// an operating point is expected to take 11, a transient 300.
const grouped_iterations_min = 40;

/// The fewest unknowns for the lane factor to be tried. At 54 a factor and
/// solve saves 0.54 us and the plan costs 77 to 121 (BENCH 27.2); under
/// about 32 the saving shrinks with the circuit and the plan's fixed cost
/// does not. Argued, not measured.
const lane_unknowns_min = 32;

/// The most multiply-add pairs a row of the incumbent's factor may average
/// for the lane factor to be tried: independent sets quadruple a chain's.
const lane_pairs_max = 8;

/// What a column of the incumbent's factor and solve costs beside its
/// entries, in the unit of `lanes.Counts.operations`. With it the
/// incumbent takes 1.5 ns a unit at 54 unknowns and at 1,094 (BENCH 27.2),
/// and the lanes 1.3 and 1.9.
const lane_column_operations = 8;

/// The weight of `C` in a trapezoidal step of 1 ps.
const trial_weight = 2e12;

/// The technique the trial assembles, the operating point's.
const Technique = techniques.Module(.charge_flux_mna);

/// Whether the session may solve on the matrix without the nodes that ideal
/// sources fix: `.taken_out`, or the first reason against it. One matrix
/// serves the whole session, so every query's analysis must factor through
/// `linear.direct` and nothing else, as its file declares (`reduces`); the
/// contract must allow rounding class; and N2, which splits the whole
/// matrix itself, or a supply mesh one may tear out of it, keeps it whole.
pub fn fixedNodes(gpa: Allocator, circuit: *const Circuit, overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query) Allocator.Error!plan.FixedNodes {
    if (overrides.unknowns == .whole) return .none;
    if (!contract.allows(.rounding)) return .contract_forbids;
    if (overrides.linear) |pin| if (pin == .torn_krylov) return .other_solver;
    if ((overrides.factor orelse .cpu) != .cpu) return .other_solver;
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| if (!@hasDecl(analyses.Module(tag), "reduces")) return .read_whole,
    };
    // N2 may tear a mesh out of the whole matrix; a session whose transient may hold a factor has the better of it without.
    if (overrides.linear == null and contract.allows(plan.Item.torn_krylov.class()) and !mayHold(circuit, overrides, contract, queries)) {
        var blocks = try core.classes.meshBlocks(gpa, circuit, plan.mesh_block_unknowns_min);
        defer blocks.deinit(gpa);
        if (blocks.count() != 0) return .mesh_may_tear;
    }
    return .taken_out;
}

/// Whether every query reads no charge, as its analysis's file declares
/// (`static`), so that the session's topology may leave the capacitors out.
pub fn readsNoCharge(queries: []const core.Query) bool {
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| if (!@hasDecl(analyses.Module(tag), "static")) return false,
    };
    return true;
}

/// Nested dissection's symbolic step, which the caller owns, where the
/// session builds it beside the incumbent's, else null: a pin names the
/// ordering, or the factor is pinned to a card (where its depth binds), or,
/// with no ordering pinned and the item proven under `contract`, its counts
/// repay it over a lane's expected refactors (`dissectionThatPays`).
pub fn dissectedOf(gpa: Allocator, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query) sparse_lu.Error!?sparse_lu.Symbolic {
    const pinned = overrides.ordering == .nested_dissection or (overrides.factor orelse .cpu) != .cpu;
    if (pinned) return try .init(gpa, pattern, .nested_dissection);
    if (overrides.ordering != null or !contract.proven.contains(.nested_dissection)) return null;
    var pivots = try dissectionThatPays(gpa, pattern, incumbent, expectedRefactors(queries)) orelse return null;
    errdefer pivots.deinit(gpa);
    return try .initOn(gpa, pattern, pivots);
}

/// The refactors one lane of the session is expected to take: the most any
/// kind of analysis among `queries` estimates of a row's Newton iterations
/// (a transient's 300, an operating point's 11; a frequency analysis's
/// factors are complex and counted elsewhere). A maximum and not a sum: rows
/// of one kind are lanes of a batch, and an order that followed their number
/// would give a lane other bits than its run alone (DECISIONS SO7).
pub fn expectedRefactors(queries: []const core.Query) u64 {
    var refactors: u64 = 0;
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| refactors = @max(refactors, analyses.Module(tag).iterations_estimate),
    };
    return refactors;
}

/// How the assembly's tables are laid for the session of `queries`:
/// grouped where a row is expected to take the iterations that repay the
/// sorting (docs/DECISIONS.md GA3). The bytes are the same either way.
pub fn layingOf(queries: []const core.Query) Technique.Laying {
    return if (expectedRefactors(queries) >= grouped_iterations_min) .grouped else .listed;
}

/// Whether the session's system may hold the tables that a step of a stage
/// that replays reads (docs/DECISIONS.md GA4): where a pin asks for replay, or the planner may choose it.
pub fn blocksOf(overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query) Technique.Blocks {
    const may = if (overrides.bypass) |pin| pin == .budget else contract.allows(.tolerance) and contract.proven.contains(.replay_budget);
    return if (may and layingOf(queries) == .grouped) .where_less else .never;
}

/// Nested dissection's pivot sequence for `pattern`, which the caller owns,
/// where a symbolic step on it is worth building, else null; `incumbent` is
/// the symbolic step under minimum degree. Ordered at all only where the
/// ordering could pay (`plan.ordering.worthOrdering`), then decided on both
/// orders' symmetric counts (`plan.ordering.pays`), the order counted being
/// the one the factor would run on. Scratch from `gpa`, freed before it
/// returns. Asserts that `incumbent` is `pattern`'s.
pub fn dissectionThatPays(gpa: Allocator, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, refactors: u64) sparse_lu.Error!?sparse_lu.Pivots {
    const n = pattern.unknownCount();
    const entries = pattern.slotCount();
    assert(incumbent.n == n);
    assert(incumbent.column_of_step.len == n);
    if (!plan.ordering.worthOrdering(refactors, incumbent.counts.pairs, entries)) return null;

    // The matched pattern: row r becomes the column that pivots on it.
    const matched = try gpa.alloc(u32, entries);
    defer gpa.free(matched);
    for (matched, pattern.row_of) |*row, original| row.* = incumbent.column_of_step[incumbent.step_of_row[original.index()]];
    var pivots: sparse_lu.Pivots = try .init(gpa, pattern, .nested_dissection);
    errdefer pivots.deinit(gpa);
    const minimum = try nested_dissection.countsOf(gpa, pattern.column_starts, matched, incumbent.column_of_step);
    const nested = try nested_dissection.countsOf(gpa, pattern.column_starts, matched, pivots.column_of_step);
    if (plan.ordering.pays(.{
        .refactors = refactors,
        .pairs = incumbent.counts.pairs,
        .entries = entries,
        .symmetric_pairs = .{ minimum.pairs, nested.pairs },
    })) return pivots;
    pivots.deinit(gpa);
    return null;
}

/// The thin factor of `pattern` laid out in lanes (`sparse_lu.row_lanes`),
/// which the caller owns, or null where it would not repay itself: under a
/// contract without rounding class, on a factor too thick for the order
/// (`incumbent`, minimum degree's counts), where no query refactors often, or
/// where too few rows are alike. A pin of the order builds it on any pattern.
/// Beside it the layouts for up to `workers` workers, where they may share it. Allocates
/// from `gpa`. Errors: `OutOfMemory`, `StructurallySingular`.
pub fn lanesOf(gpa: Allocator, pattern: Pattern, incumbent: sparse_lu.Counts, overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query, workers: u32) sparse_lu.Error!?Laid {
    const pinned = overrides.ordering == .independent_sets;
    if (!pinned) {
        if (overrides.ordering != null or !contract.allows(.rounding)) return null;
        if (!lanesMayPay(pattern.unknownCount(), incumbent)) return null;
        for (queries) |query| {
            if (refactorsOften(query)) break;
        } else return null;
    }
    var order: sparse_lu.row_lanes.Order = try .init(gpa, pattern);
    defer order.deinit();
    var made: Laid = .{ .whole = try .of(gpa, &order, 1) };
    errdefer made.deinit(gpa);
    if (!pinned and !lanesPay(pattern.unknownCount(), incumbent, made.whole.counts)) {
        made.deinit(gpa);
        return null;
    }
    const most = sparse_lu.lane_cut.unitsOf(workers, pattern.unknownCount());
    if (most > 1 and mayShare(made.whole.counts.operations, most, overrides, queries)) made.shared = try sharedOf(gpa, &order, made.whole.counts.operations, most, overrides.thin_factor == .shared);
    return made;
}

/// Whether laying the rows out in lanes could repay itself, before it is
/// done: not a handful of unknowns, a thin factor by the incumbent's counts (`lane_pairs_max` a row, or
/// independent sets fill it in).
pub fn lanesMayPay(unknowns: u32, incumbent: sparse_lu.Counts) bool {
    assert(unknowns >= 1);
    return unknowns >= lane_unknowns_min and incumbent.pairs <= lane_pairs_max * unknowns;
}

/// Whether the plan made is the cheaper: its vector operations against the
/// incumbent's scalar ones, a pair, an entry and a column each at its cost.
pub fn lanesPay(unknowns: u32, incumbent: sparse_lu.Counts, lanes: sparse_lu.row_lanes.Counts) bool {
    const columns = lane_column_operations * @as(u64, unknowns);
    return lanes.operations < incumbent.pairs + 2 * incumbent.nonzeros + columns;
}

/// Whether N2 could pay on this topology at the fewest Krylov steps: a
/// supply mesh to tear out (`blocks`), and the incumbent's refactor pairs
/// over nnz(L+U) above 2 g + 4 with g = 1.
pub fn tearingMayPay(blocks: core.classes.Blocks, incumbent: sparse_lu.Counts) bool {
    assert(incumbent.nonzeros >= 1);
    if (blocks.count() == 0) return false;
    return incumbent.pairs > 6 * incumbent.nonzeros;
}

/// N2's trial on `torn`: the devices linearised at zero with every source
/// at its value (the first iterate of a cold operating point), the step-size
/// plane and the Jacobian assembled as the operating point assembles them,
/// N2's factor and one solve of the first Newton step. Null when N2 could
/// not solve it (its preconditioner refused or the Krylov bound reached), so
/// g stays unknown and the planner does not admit N2. Records its evaluation
/// and assembly as the spine's regions of query `site.query`. Scratch from
/// `gpa`, freed before it returns.
pub fn trial(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const Technique.System, torn: *const torn_krylov.Symbolic, accuracy: core.Accuracy, pool: *exec.Pool, site: assembly.Site) Allocator.Error!?Trial {
    const n: usize = system.unknown_count;
    assert(torn.pattern.unknownCount() == n);
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var planes: Technique.Planes = try .init(gpa, system, 1);
    defer planes.deinit(gpa);
    const x = try gpa.alloc(f64, n + 1);
    defer gpa.free(x);
    @memset(x, 0);
    const width: exec.Width = .w1;
    assembly.seedLimits(circuit, layout, &stage, x, pool);
    assembly.linearize(.step_size, circuit, layout, &stage, x, pool, width, site);
    Technique.stampLinear(system, circuit, stage, &planes, circuit.voltage_sources.volts, pool, width, site);
    assembly.linearize(.iteration, circuit, layout, &stage, x, pool, width, site);
    Technique.assemble(system, stage, &planes, x[0..n], pool, width, site);

    var numeric: torn_krylov.Numeric = try .init(gpa, torn, .double, 1);
    defer numeric.deinit(gpa);
    _ = try torn_krylov.factor(torn, &numeric, .{ .jacobian = planes.jacobian, .jacobian_step = planes.conductance_step }, accuracy, gpa, pool, width);
    const step = try gpa.alloc(f64, n);
    defer gpa.free(step);
    for (step, planes.residual[0..n]) |*entry, residual| entry.* = -residual;
    try torn_krylov.solve(torn, &numeric, step, gpa, pool, width);
    if (numeric.outcomes[0] != .converged) return null;
    assert(numeric.iterations[0] <= torn.iterations_max);
    return .{ .iterations = numeric.iterations[0], .condition = numeric.condition(0) };
}

/// Whether a session may solve a transient behind a held factor: one it
/// pins, or one its contract may choose; never without a transient, on a
/// card, or on a circuit with no device, whose exact factor stands anyway.
pub fn mayHold(circuit: *const Circuit, overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query) bool {
    if ((overrides.factor orelse .cpu) != .cpu or circuit.batches.len == 0) return false;
    if (!contract.allows(plan.Item.held_factor.class())) return false;
    if (overrides.linear) |pin| {
        if (pin != .held_factor) return false;
    } else if (!contract.proven.contains(.held_factor)) return false;
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| if (analyses.Module(tag).family == .transient) return true,
    };
    return false;
}

/// Whether the exact factors counted leave a held one a chance at no entries of its own.
pub fn holdingMayPay(pattern: Pattern, incumbent: sparse_lu.Counts, dissected: ?sparse_lu.Counts, lanes: ?sparse_lu.row_lanes.Counts) bool {
    return plan.holding.mayPay(&.{
        .family = .transient,
        .unknowns = pattern.unknownCount(),
        .devices = 0,
        .jacobian_nonzeros = pattern.slotCount(),
        .newton_iterations = 1,
        .factor_pairs = incumbent.pairs,
        .factor_nonzeros = incumbent.nonzeros,
        .critical_path_depth = incumbent.depth,
        .widest_front = incumbent.widest_front,
        .dissected = if (dissected) |other| .{ .nonzeros = other.nonzeros, .pairs = other.pairs, .depth = other.depth, .widest_front = other.widest_front, .wide_front_share = 0 } else null,
        .rows_in_lanes = lanes != null,
        .lane_operations = if (lanes) |laid| laid.operations else 0,
    });
}

/// The entries of a held factor of this circuit: the devices linearised at
/// zero, their capacitances at the weight of a step of a picosecond, one
/// weight for every session so that no lane's solver depends on the rows
/// beside it. The structure is cut into parts by that factor. Null where the matrix has none. Records the
/// evaluation as query `site.query`'s. Scratch from `gpa`, freed before it returns.
pub fn heldEntries(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const Technique.System, structure: *solver.linear.held.Structure, pool: *exec.Pool, site: assembly.Site) Allocator.Error!?u64 {
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var planes: Technique.Planes = try .init(gpa, system, 1);
    defer planes.deinit(gpa);
    const x = try gpa.alloc(f64, @as(usize, system.unknown_count) + 1);
    defer gpa.free(x);
    @memset(x, 0);
    assembly.seedLimits(circuit, layout, &stage, x, pool);
    assembly.linearize(.step_size, circuit, layout, &stage, x, pool, .w1, site);
    Technique.stampLinear(system, circuit, stage, &planes, circuit.voltage_sources.volts, pool, .w1, site);
    assembly.linearize(.iteration, circuit, layout, &stage, x, pool, .w1, site);
    const linearised: Technique.Linearised = .{ .circuit = circuit, .layout = layout, .system = system, .stage = &stage, .planes = &planes };
    const passive = linearised.passive();
    const values = try gpa.alloc(f64, structure.slot_count);
    defer gpa.free(values);
    try passive.fill(passive.context, gpa, pool, 0, trial_weight, values);
    const pattern = if (system.reduced) |*reduced| reduced.split.pattern else system.conductance.pattern;
    return solver.linear.held.fit(gpa, pattern, structure, values);
}

// ---- private ----

/// Whether the workers may come to share a thin factor of `operations`: one
/// transient alone, solved a step at a time, and work enough for `units` of
/// them were it even. The count of transients may decide here, for the
/// bits are the same shared or not (docs/DECISIONS.md SO9).
fn mayShare(operations: u64, units: u32, overrides: plan.Overrides, queries: []const core.Query) bool {
    var transients: usize = 0;
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| transients += @intFromBool(analyses.Module(tag).family == .transient),
    };
    if (transients != 1 or (overrides.window orelse 1) != 1) return false;
    if (overrides.thin_factor) |pin| return pin == .shared;
    return plan.sharingPays(operations, operations / units);
}

/// The rows of `order` laid out for 2, 4, 8 ... and `most` workers: those
/// that repay their meetings against all `operations` on one worker, and are shorter than
/// the ones for fewer; under a pin the shorter ones whatever they repay. Caller owns the list and each of it.
fn sharedOf(gpa: Allocator, order: *const sparse_lu.row_lanes.Order, operations: u64, most: u32, pinned: bool) Allocator.Error![]const LanePlan {
    assert(most >= 2);
    var list: std.ArrayList(LanePlan) = .empty;
    errdefer {
        for (list.items) |*made| made.deinit(gpa);
        list.deinit(gpa);
    }
    var units: u32 = 2;
    while (true) : (units = @min(most, 2 * units)) {
        try list.ensureUnusedCapacity(gpa, 1);
        var made: LanePlan = try .of(gpa, order, units);
        const shorter = if (list.getLastOrNull()) |before| made.counts.longest < before.counts.longest else true;
        if (shorter and (pinned or plan.sharingPays(operations, made.counts.longest))) list.appendAssumeCapacity(made) else made.deinit(gpa);
        if (units == most) return list.toOwnedSlice(gpa);
    }
}

/// Whether `query`'s analysis refactors often enough to repay a plan, which
/// costs what the lanes save in 31 factors and solves at 1,094 unknowns and
/// in 140 to 220 at 54 (docs/BENCH.md 27.2): a transient or a sweep, never
/// one operating point. The kind decides and not the row's own length, so
/// that no lane's order depends on the rows it runs beside.
fn refactorsOften(query: core.Query) bool {
    switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| {
            const A = analyses.Module(tag);
            return A.family == .transient or @hasDecl(A, "sweeps");
        },
    }
}

// ---- tests ----

const testing = std.testing;

test "the lane order is chosen alike at every vector width" {
    // Oracle: the decision at width 1, where no row has a fellow beside it, against widths 2,
    // 4 and 8: a host's vectors must not choose the order, or its bytes would be its own
    // (DECISIONS SO7). Paths of 32 to 200 nodes, whose rows are alike and which must be
    // admitted, and stars of paths of unequal lengths, whose rows are not all.
    const gpa = testing.allocator;
    for (0..24) |draw| {
        const n: u32 = @intCast(32 + 7 * draw);
        const arm: u32 = if (draw % 2 == 0) n else @intCast(3 + draw % 5);
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (0..n) |node| {
            // The node before it on its path; the first of a path hangs on the hub.
            const before = if (node % arm <= 1) 0 else node - 1;
            for ([_][2]usize{ .{ node, node }, .{ node, before }, .{ before, node } }) |entry| {
                try rows.append(gpa, .from(@intCast(entry[0])));
                try columns.append(gpa, .from(@intCast(entry[1])));
            }
        }
        var assembly_built = try core.pattern.build(gpa, n, rows.items, columns.items);
        defer assembly_built.deinit(gpa);
        const pattern = assembly_built.pattern;
        var incumbent: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
        defer incumbent.deinit(gpa);
        try testing.expect(lanesMayPay(n, incumbent.counts));
        var chosen: ?bool = null;
        inline for (.{ 1, 2, 4, 8 }) |width| {
            var laid: sparse_lu.row_lanes.Plan(width) = try .init(gpa, pattern);
            defer laid.deinit(gpa);
            const pays = lanesPay(n, incumbent.counts, laid.counts);
            try testing.expectEqual(chosen orelse pays, pays);
            chosen = pays;
        }
        if (arm == n) try testing.expect(chosen.?);
    }
}

fn paysFor(gpa: Allocator, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, refactors: u64) !bool {
    var pivots = try dissectionThatPays(gpa, pattern, incumbent, refactors) orelse return false;
    pivots.deinit(gpa);
    return true;
}

test "nested dissection is admitted by the kinds of analysis asked for, never by how many rows ask" {
    // Oracle: the answer for one row, against thousands of the same kind, which may be the
    // lanes of one batch: an order that followed their number would give a lane other bits
    // than its run alone (DECISIONS SO7). Square grids, the first of them on which the
    // rule itself (`dissectionThatPays`) answers no to one operating point's refactors and yes to
    // all of theirs together, so that a sum over the rows would change the answer.
    const gpa = testing.allocator;
    const many = try gpa.alloc(core.Query, 20_000);
    defer gpa.free(many);
    @memset(many, .{ .analysis = @backingInt(analyses.Tag.op), .params = 0 });
    const alone = analyses.Module(.op).iterations_estimate;
    for ([_]u32{ 40, 64, 96, 128 }) |side| {
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (0..side * side) |node| {
            for ([_]?usize{ node, if (node % side + 1 < side) node + 1 else null, if (node + side < side * side) node + side else null }) |maybe| if (maybe) |other| {
                try rows.appendSlice(gpa, &.{ .from(node), .from(other) });
                try columns.appendSlice(gpa, &.{ .from(other), .from(node) });
            };
        }
        var grid = try core.pattern.build(gpa, side * side, rows.items, columns.items);
        defer grid.deinit(gpa);
        var incumbent: sparse_lu.Symbolic = try .init(gpa, grid.pattern, .minimum_degree);
        defer incumbent.deinit(gpa);
        if (try paysFor(gpa, grid.pattern, &incumbent, alone)) continue;
        if (!try paysFor(gpa, grid.pattern, &incumbent, alone * many.len)) continue;
        try testing.expectEqual(null, try dissectedOf(gpa, grid.pattern, &incumbent, .{}, .{}, many[0..1]));
        try testing.expectEqual(null, try dissectedOf(gpa, grid.pattern, &incumbent, .{}, .{}, many));
        return;
    }
    return error.NoGridTellsThemApart;
}
