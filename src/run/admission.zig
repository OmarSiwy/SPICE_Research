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
//! - `pub fn lanesOf(gpa: Allocator, pattern: Pattern, incumbent: sparse_lu.Counts, overrides: plan.Overrides, queries: []const core.Query, workers: u32) sparse_lu.Error!?LanePlan`
//! - `pub fn lanesMayPay(unknowns: u32, incumbent: sparse_lu.Counts) bool`, `pub fn lanesPay(unknowns: u32, incumbent: sparse_lu.Counts, operations: u64) bool`
//! - `pub fn fixedNodes(overrides: plan.Overrides, queries: []const core.Query) plan.FixedNodes`
//! - `pub fn mayClose(overrides: plan.Overrides, queries: []const core.Query, parameters: anytype) bool`
//! - `pub fn mayReplay(circuit: *const Circuit, overrides: plan.Overrides, parameters: anytype) bool`
//! - `pub fn readsNoCharge(queries: []const core.Query) bool`
//! - `pub fn dissectedOf(gpa: Allocator, linear: bool, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, overrides: plan.Overrides, queries: []const core.Query) sparse_lu.Error!?sparse_lu.Symbolic`
//! - `pub fn expectedRefactors(queries: []const core.Query) u64`
//! - `pub fn layingOf(session: Session) technique.Laying`
//! - `pub fn blocksOf(overrides: plan.Overrides, queries: []const core.Query) technique.Blocks`
//! - `pub fn dissectionThatPays(gpa: Allocator, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, refactors: u64) sparse_lu.Error!?sparse_lu.Pivots`
//! - `pub fn mayTear(circuit: *const Circuit, overrides: plan.Overrides, queries: []const core.Query) bool`
//! - `pub fn tearingMayPay(blocks: core.classes.Blocks, incumbent: sparse_lu.Counts) bool`
//! - `pub fn mayHold(circuit: *const Circuit, overrides: plan.Overrides, queries: []const core.Query) bool`
//! - `pub fn holdingMayPay(linear: bool, pattern: Pattern, incumbent: sparse_lu.Counts, lanes: ?sparse_lu.row_lanes.Counts) bool`
//! - `pub fn holdsWhateverOrder(linear: bool, pattern: Pattern, incumbent: sparse_lu.Counts, lanes: ?sparse_lu.row_lanes.Counts, entries: u64, overrides: plan.Overrides, queries: []const core.Query) bool`
//! - `pub fn heldPrice(problem: *const plan.Features) solver.linear.held.Price`
//! - `pub fn heldEntries(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const technique.System, structure: *solver.linear.held.Structure, currents: ?*const solver.linear.held.taken.Taken, pool: *exec.Pool, site: assembly.Site) Allocator.Error!?u64`
//! - `pub const Trial = struct`: what N2's trial solve measured.
//! - `pub fn trial(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const technique.System, torn: *const torn_krylov.Symbolic, accuracy: core.Accuracy, pool: *exec.Pool, site: assembly.Site) Allocator.Error!?Trial`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const solver = @import("solver");
const assembly = @import("assembly");
const analyses = @import("analyses");
const plan = @import("plan");
const features = @import("features.zig");
const Session = @import("root.zig").Session;
const technique = @import("technique");
const sparse_lu = solver.linear.sparse_lu;
const torn_krylov = solver.linear.torn_krylov;
const nested_dissection = sparse_lu.nested_dissection;
const Pattern = core.pattern.Pattern;
const Circuit = core.circuit.Circuit;

/// The thin factor's rows laid out in lanes for this host.
pub const LanePlan = sparse_lu.row_lanes.Plan(sparse_lu.row_lanes.host_width);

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
/// for the lane factor to be tried. Whole runs on Zen 2: 0.96 of the time at
/// 18 pairs a row (`sram_1k`), even at 72 (`sram_10k`); past some hundred the
/// independent sets fill the factor and take longer to find than they save.
const lane_pairs_max = 32;

/// What a column of the incumbent's factor and solve costs beside its
/// entries, in the unit of `lanes.Counts.operations`. With it the
/// incumbent takes 1.5 ns a unit at 54 unknowns and at 1,094 (BENCH 27.2),
/// and the lanes 1.3 and 1.9.
const lane_column_operations = 8;

/// The most workers a thin factor is shared by: cores with one L3.
const crew_max = 4;

/// What sharing costs an iteration beside the longest way, in
/// `Counts.operations`: two runs of the pool and the waits at the sets above.
const crew_operations = 4_000;

/// The weight of `C` in a trapezoidal step of 1 ps.
const trial_weight = 2e12;

/// Whether the session may solve on the matrix without the nodes that ideal
/// sources fix: `.taken_out`, or the first reason against it. One matrix
/// serves the whole session, so every query's analysis must factor through
/// `linear.direct` and nothing else, as its file declares (`reduces`).
pub fn fixedNodes(overrides: plan.Overrides, queries: []const core.Query) plan.FixedNodes {
    if (overrides.unknowns == .whole) return .none;
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| if (!@hasDecl(analyses.Module(tag), "reduces")) return .read_whole,
    };
    return .taken_out;
}

/// Whether every assembly of the session may read the devices closed over
/// their inner nodes (DECISIONS DN1): operating points and
/// transients, but not a sweep, whose points each may start from a system with those nodes, nor a window of steps, here or on a card,
/// whose matrix stands before a step's past is known, nor a transient that checks a crossing, by the
/// residual of every node.
pub fn mayClose(overrides: plan.Overrides, queries: []const core.Query, parameters: anytype) bool {
    if ((overrides.window orelse 1) != 1 or (overrides.evaluate orelse .cpu) != .cpu or overrides.linear == .torn_krylov) return false;
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        .op => {},
        .tran => if (parameters.tran[query.params].crossings.len != 0) return false,
        else => return false,
    };
    return true;
}

/// Whether the session's transients will replay their transistors, as the
/// plan decides it (`plan.place`, `bypassOf`) once the matrix stands: one with inner nodes
/// replays only closed, so that a lone one is closed there too.
pub fn mayReplay(circuit: *const Circuit, overrides: plan.Overrides, parameters: anytype) bool {
    if (overrides.bypass) |pin| return pin == .budget;
    if (parameters.tran.len == 0) return false;
    for (parameters.tran) |row| if (features.replayBarOf(row) != .none) return false;
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += if (assembly.canReplay(batch)) batch.instance_count else 0;
    return instances >= plan.replay_instances_min;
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
/// ordering, or,
/// with no ordering pinned, its counts
/// repay it over a lane's expected refactors (`dissectionThatPays`): one in a
/// `linear` circuit where neither a device nor a step size moves the matrix.
pub fn dissectedOf(gpa: Allocator, linear: bool, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, overrides: plan.Overrides, queries: []const core.Query) sparse_lu.Error!?sparse_lu.Symbolic {
    const pinned = overrides.ordering == .nested_dissection;
    if (pinned) return try .init(gpa, pattern, .nested_dissection);
    if (overrides.ordering != null) return null;
    var pivots = try dissectionThatPays(gpa, pattern, incumbent, if (linear and readsNoCharge(queries)) 1 else expectedRefactors(queries)) orelse return null;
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
/// sorting (docs/DECISIONS.md GA3), a sweep's over all its points. The bytes are the same either way.
pub fn layingOf(session: Session) technique.Laying {
    var iterations = expectedRefactors(session.queries);
    for (session.parameters.dc) |sweep| iterations = @max(iterations, @as(u64, sweep.count()) * analyses.Module(.dc).iterations_estimate);
    return if (iterations >= grouped_iterations_min) .grouped else .listed;
}

/// Whether the session's system may hold the tables that a step of a stage
/// that replays reads (docs/DECISIONS.md GA4): where a pin asks for replay, or the planner may choose it.
pub fn blocksOf(overrides: plan.Overrides, queries: []const core.Query) technique.Blocks {
    const may = if (overrides.bypass) |pin| pin == .budget else true;
    return if (may and expectedRefactors(queries) >= grouped_iterations_min) .where_less else .never;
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
/// which the caller owns, or null where it would not repay itself: on a factor too thick for the order
/// (`incumbent`, minimum degree's counts), where no query refactors often, or
/// where too few rows are alike. A pin of the order builds it on any pattern.
/// One transient alone has its rows shared out to as many of `workers` as repay their meetings by the counts;
/// the workers at hand may decide that, for the bits are the same for any number (docs/DECISIONS.md SO9).
/// Allocates the plan from `gpa`. Errors: `OutOfMemory`, `StructurallySingular`.
pub fn lanesOf(gpa: Allocator, pattern: Pattern, incumbent: sparse_lu.Counts, overrides: plan.Overrides, queries: []const core.Query, workers: u32) sparse_lu.Error!?LanePlan {
    const pinned = overrides.ordering == .independent_sets;
    if (!pinned) {
        if (overrides.ordering != null) return null;
        if (!lanesMayPay(pattern.unknownCount(), incumbent)) return null;
        for (queries) |query| {
            if (refactorsOften(query)) break;
        } else return null;
    }
    var order: sparse_lu.row_lanes.Order = try .init(gpa, pattern);
    defer order.deinit();
    const operations = order.operations;
    if (!pinned and !lanesPay(pattern.unknownCount(), incumbent, operations)) return null;
    var transients: usize = 0;
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| transients += @intFromBool(analyses.Module(tag).family == .transient),
    };
    var units = if (transients == 1) std.math.floorPowerOfTwo(u32, @min(workers, crew_max)) else 1;
    while (units > 1) : (units /= 2) {
        if (operations / units + crew_operations >= operations) continue;
        var shared: LanePlan = try .of(gpa, &order, units);
        if (shared.counts.longest + crew_operations < operations) return shared;
        shared.deinit();
    }
    return try .of(gpa, &order, 1);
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
pub fn lanesPay(unknowns: u32, incumbent: sparse_lu.Counts, operations: u64) bool {
    const columns = lane_column_operations * @as(u64, unknowns);
    return operations < incumbent.pairs + 2 * incumbent.nonzeros + columns;
}

/// Whether a supply mesh may be torn out for this session, whatever its counts: N2 is pinned, or the planner
/// chooses, the circuit is no linear one, which factors once, and no transient may hold a factor, which has the better of it.
pub fn mayTear(circuit: *const Circuit, overrides: plan.Overrides, queries: []const core.Query) bool {
    if (overrides.linear) |pin| return pin == .torn_krylov;
    return !circuit.isLinear() and !mayHold(circuit, overrides, queries);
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
/// N2's factor and one solve of the first Newton step, without a direct one where it misses. Null when N2 could
/// not solve it (its preconditioner refused or the Krylov bound reached), so
/// g stays unknown and the planner does not admit N2. Records its evaluation
/// and assembly as the spine's regions of query `site.query`. Scratch from
/// `gpa`, freed before it returns.
pub fn trial(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const technique.System, torn: *const torn_krylov.Symbolic, accuracy: core.Accuracy, pool: *exec.Pool, site: assembly.Site) Allocator.Error!?Trial {
    const n: usize = system.unknown_count;
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var planes: technique.Planes = try .init(gpa, system, 1);
    defer planes.deinit(gpa);
    const x = try gpa.alloc(f64, n + 1);
    defer gpa.free(x);
    @memset(x, 0);
    const width: exec.Width = .w1;
    assembly.seedLimits(circuit, layout, &stage, x, pool);
    assembly.linearize(.step_size, circuit, layout, &stage, x, pool, width, site);
    technique.stampLinear(system, circuit, stage, &planes, circuit.voltage_sources.volts, pool, width, site);
    assembly.linearize(.iteration, circuit, layout, &stage, x, pool, width, site);
    technique.assemble(system, stage, &planes, x[0..n], pool, width, site);

    var made: torn_krylov.Numeric = try .init(gpa, torn, .double, 1);
    defer made.deinit(gpa);
    made.falls_back = false;
    // Not through `direct`: with one more caller of its functions the compiler builds them no longer into a transient's loop, 0.7% of a small one.
    _ = try torn_krylov.factor(torn, &made, .{ .jacobian = planes.jacobian[0..torn.pattern.slotCount()], .jacobian_step = planes.conductance_step }, accuracy, gpa, pool, width);
    const step = try gpa.alloc(f64, n);
    defer gpa.free(step);
    for (step, planes.residual[0..n]) |*entry, residual| entry.* = -residual;
    const inner = try gpa.alloc(f64, if (system.reduced == null) 0 else torn.pattern.unknownCount());
    defer gpa.free(inner);
    if (system.reduced) |*reduced| reduced.split.enter(planes.jacobian, step, inner, pool, width);
    try torn_krylov.solve(torn, &made, if (system.reduced == null) step else inner, gpa, pool, width);
    switch (made.outcomes[0]) {
        // Rounding is left of a step from zero to every supply's volts, which the run's own steps are not: g is what was asked.
        .converged, .rounded => {},
        .refused, .exhausted => return null,
    }
    return .{ .iterations = made.iterations[0], .condition = made.condition(0) };
}

/// Whether a session may solve a transient behind a held factor: one it
/// pins, or one the planner may choose; never without a transient, or
/// on a circuit with no device, whose exact factor stands anyway.
pub fn mayHold(circuit: *const Circuit, overrides: plan.Overrides, queries: []const core.Query) bool {
    if (circuit.batches.len == 0) return false;
    if (overrides.linear) |pin| if (pin != .held_factor) return false;
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| if (analyses.Module(tag).family == .transient) return true,
    };
    return false;
}

/// Whether the exact factor counted leaves a held one a chance at no entries
/// of its own. No other order's counts enter: one that would close the case is not made yet.
pub fn holdingMayPay(linear: bool, pattern: Pattern, incumbent: sparse_lu.Counts, lanes: ?sparse_lu.row_lanes.Counts) bool {
    return plan.holding.mayPay(&holdingFeatures(linear, pattern, incumbent, lanes, null));
}

/// Whether every query of the session is a transient that will run behind
/// the held factor of `entries` entries, whatever nested dissection would
/// save the exact one. That one is then a fallback and keeps minimum
/// degree's order, and no other is made. Asserts what `mayHold` says of the session.
pub fn holdsWhateverOrder(linear: bool, pattern: Pattern, incumbent: sparse_lu.Counts, lanes: ?sparse_lu.row_lanes.Counts, entries: u64, overrides: plan.Overrides, queries: []const core.Query) bool {
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| if (analyses.Module(tag).family != .transient) return false,
    };
    return overrides.linear == .held_factor or plan.holding.paysWhateverOrder(&holdingFeatures(linear, pattern, incumbent, lanes, entries));
}

/// The held factor's prices of the matrix `problem` counts, as the solver takes them to choose for a length of step.
pub fn heldPrice(problem: *const plan.Features) solver.linear.held.Price {
    const price = plan.holding.price(problem);
    return .{ .exact = price.exact, .sweep_entry = price.sweep_entry, .matrix_entry = price.matrix_entry, .vector_entry = plan.holding.vector_entry_alone };
}

/// The entries of a held factor of this circuit: the devices linearised at
/// zero, their capacitances at the weight of a step of a picosecond, one
/// weight for every session so that no lane's solver depends on the rows
/// beside it. The structure is cut into parts by that factor. Null where the matrix has none. Records the
/// evaluation as query `site.query`'s. Scratch from `gpa`, freed before it returns.
pub fn heldEntries(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, system: *const technique.System, structure: *solver.linear.held.Structure, currents: ?*const solver.linear.held.taken.Taken, pool: *exec.Pool, site: assembly.Site) Allocator.Error!?u64 {
    var stage: assembly.Stage = try .init(gpa, circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var planes: technique.Planes = try .init(gpa, system, 1);
    defer planes.deinit(gpa);
    const x = try gpa.alloc(f64, @as(usize, system.unknown_count) + 1);
    defer gpa.free(x);
    @memset(x, 0);
    assembly.seedLimits(circuit, layout, &stage, x, pool);
    assembly.setMoving(circuit, layout, &stage);
    assembly.linearize(.step_size, circuit, layout, &stage, x, pool, .w1, site);
    technique.stampLinear(system, circuit, stage, &planes, circuit.voltage_sources.volts, pool, .w1, site);
    assembly.linearize(.iteration, circuit, layout, &stage, x, pool, .w1, site);
    const linearised: technique.Linearised = .{ .circuit = circuit, .layout = layout, .system = system, .stage = &stage, .planes = &planes };
    const nodes: ?solver.linear.held.taken.Passive = if (currents) |taken| .{ .taken = taken, .inner = linearised.passive() } else null;
    const passive = if (nodes) |*own| own.of() else linearised.passive();
    const values = try gpa.alloc(f64, structure.slot_count);
    defer gpa.free(values);
    try passive.fill(passive.context, gpa, pool, 0, trial_weight, values);
    const pattern = if (currents) |taken| taken.pattern else if (system.reduced) |*reduced| reduced.split.pattern else system.conductance.pattern;
    return solver.linear.held.fit(gpa, pattern, structure, values);
}

// ---- private ----

/// What the choice of a held factor reads of a transient's features, `entries` its own where they are known.
fn holdingFeatures(linear: bool, pattern: Pattern, incumbent: sparse_lu.Counts, lanes: ?sparse_lu.row_lanes.Counts, entries: ?u64) plan.Features {
    return .{
        .family = .transient,
        .unknowns = pattern.unknownCount(),
        .linear = linear,
        .jacobian_nonzeros = pattern.slotCount(),
        .factor_pairs = incumbent.pairs,
        .factor_nonzeros = incumbent.nonzeros,
        .rows_in_lanes = lanes != null,
        .lane_operations = if (lanes) |laid| laid.operations else 0,
        .held_entries = entries,
    };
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
            defer laid.deinit();
            const pays = lanesPay(n, incumbent.counts, laid.counts.operations);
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
        try testing.expectEqual(null, try dissectedOf(gpa, false, grid.pattern, &incumbent, .{}, many[0..1]));
        try testing.expectEqual(null, try dissectedOf(gpa, false, grid.pattern, &incumbent, .{}, many));
        return;
    }
    return error.NoGridTellsThemApart;
}
