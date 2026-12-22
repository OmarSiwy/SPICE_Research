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
//! - `pub fn readsNoCharge(queries: []const core.Query) bool`
//! - `pub fn dissects(gpa: Allocator, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query) Allocator.Error!bool`
//! - `pub fn expectedRefactors(queries: []const core.Query) u64`
//! - `pub fn dissectionPays(gpa: Allocator, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, refactors: u64) Allocator.Error!bool`
//! - `pub fn tearingMayPay(blocks: core.classes.Blocks, incumbent: sparse_lu.Counts) bool`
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

/// What N2's trial solve measured on one topology.
pub const Trial = struct {
    /// g: the Krylov steps of the one preconditioned solve.
    iterations: u32,
    /// The mesh factor's scaled-condition estimate; null without a mesh block.
    condition: ?f64,
};

/// The technique the trial assembles, the operating point's.
const Technique = techniques.Module(.charge_flux_mna);

/// Whether every query reads no charge, as its analysis's file declares
/// (`static`), so that the session's topology may leave the capacitors out.
pub fn readsNoCharge(queries: []const core.Query) bool {
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| if (!@hasDecl(analyses.Module(tag), "static")) return false,
    };
    return true;
}

/// Whether the symbolic step builds nested dissection's factor structure
/// beside the incumbent's: a pin names the ordering, or the factor is pinned
/// to a card (where its depth binds), or, with no ordering pinned and the
/// item proven under `contract`, its counts repay it over the session's
/// expected refactors (`dissectionPays`).
pub fn dissects(gpa: Allocator, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, overrides: plan.Overrides, contract: plan.Contract, queries: []const core.Query) Allocator.Error!bool {
    if (overrides.ordering == .nested_dissection) return true;
    if ((overrides.factor orelse .cpu) != .cpu) return true;
    if (overrides.ordering != null or !contract.proven.contains(.nested_dissection)) return false;
    return dissectionPays(gpa, pattern, incumbent, expectedRefactors(queries));
}

/// The refactors one lane of the session is expected to take: each query's
/// analysis's estimate of its Newton iterations (a transient's 300, an
/// operating point's 11; a frequency analysis's factors are complex and
/// counted elsewhere).
pub fn expectedRefactors(queries: []const core.Query) u64 {
    var refactors: u64 = 0;
    for (queries) |query| switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| refactors += analyses.Module(tag).iterations_estimate,
    };
    return refactors;
}

/// Whether nested dissection's symbolic step is worth building for
/// `pattern`, whose incumbent (minimum degree) symbolic step is
/// `incumbent`: ordered at all only where its ordering could pay
/// (`plan.ordering.worthOrdering`), then decided on both orders' symmetric
/// counts (`plan.ordering.pays`). Scratch from `gpa`, freed before it
/// returns. Asserts that `incumbent` is `pattern`'s.
pub fn dissectionPays(gpa: Allocator, pattern: Pattern, incumbent: *const sparse_lu.Symbolic, refactors: u64) Allocator.Error!bool {
    const n = pattern.unknownCount();
    const entries = pattern.slotCount();
    assert(incumbent.n == n);
    assert(incumbent.column_of_step.len == n);
    if (!plan.ordering.worthOrdering(refactors, incumbent.counts.pairs, entries)) return false;

    // The matched pattern: row r becomes the column that pivots on it.
    const matched = try gpa.alloc(u32, entries);
    defer gpa.free(matched);
    for (matched, pattern.row_of) |*row, original| row.* = incumbent.column_of_step[incumbent.step_of_row[original.index()]];
    const dissected = try gpa.alloc(u32, n);
    defer gpa.free(dissected);
    try nested_dissection.order(gpa, pattern.column_starts, matched, dissected);
    const minimum = try nested_dissection.countsOf(gpa, pattern.column_starts, matched, incumbent.column_of_step);
    const nested = try nested_dissection.countsOf(gpa, pattern.column_starts, matched, dissected);
    return plan.ordering.pays(.{
        .refactors = refactors,
        .pairs = incumbent.counts.pairs,
        .entries = entries,
        .symmetric_pairs = .{ minimum.pairs, nested.pairs },
    });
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
