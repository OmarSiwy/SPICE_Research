//! N2, the torn-Krylov solver: registered item 5 of build brief 2.5,
//! tolerance class, never a default. The Newton matrix of a lane batch on
//! its pattern, its step-size plane and each lane's step weight in;
//! solutions within a stop test derived from the user's tolerances out,
//! with per lane the Krylov steps it took and whether it was solved
//! directly instead. The preconditioner is block lower triangular over a
//! tearing of the unknowns (`tear.zig`): the cell block (every unknown
//! outside the mesh blocks, each coupling capacitor that joins two of them
//! and nothing else lumped to ground at both ends) is refactored in `f64`
//! every call, as sparse LU with replay; the mesh blocks (the supply
//! meshes, `core.classes.meshBlocks`) are factored from the step-size plane
//! in the plan's float (`mesh.zig`; `f32` only under the scaled-condition
//! guard, decision 6.12) and refactored only when a lane's step weight
//! moves (the factor cache); the bridge (mesh rows, cell columns) is kept
//! and the entries of cell rows in mesh columns are dropped. Flexible
//! GMRES (`gmres.zig`) then runs in `f64` on the exact Jacobian.
//!
//! The stop test (decision 6.1: no number of the core's own): each row's
//! residual within `reltol` times that row's right-hand side plus the
//! floor of the row's unit, `abstol` on a current row (the row of a node
//! voltage) and `vntol` on a voltage row (the row of a branch current),
//! measured as the 2-norm of the residual over those tolerances at most 1,
//! which holds every row to its own. A lane is accepted only on the
//! residual recomputed from the exact Jacobian; any other lane is solved
//! directly, on the incumbent's factor of the same matrix, and counted
//! (`Outcome`, `Totals.fallbacks`): one whose preconditioner was refused
//! (its cell factor singular, its mesh factor failing its pivots or the
//! guard), or that did not converge within `Symbolic.iterations_max`
//! steps, the bound the 2g + 4 rule sets (`iterationsMax`). Each lane's
//! numbers are its own: a lane's bytes do not depend on the width, the
//! workers or the other lanes, a shared mesh factor included.
//!
//! Admitted (`plan.Item.torn_krylov`): linear parasitics, a known g, and
//! refactor pairs over nnz(L+U) above 2g + 4 (ESpice's rule, `TODO.md`
//! Part B). Fallback: the direct solve. Oracle (brief 4.10): the direct
//! solve of the same system, and the residual recomputed from the exact
//! Jacobian. Kill test (decision 6.12): a gain in time against the direct
//! solve with nested dissection; docs/BENCH.md section 16.
//! Cites: build brief 2.5 item 5, 4.6 and decisions 6.1, 6.6 and 6.12;
//! round 4 `bigdesigns/lib.py` (`suite`, N2; `fgmres`) and `REPORT.md`
//! section 4.3; ESpice `main` `src/solver/gmres.zig` and `bbd.zig` at
//! 9578555 (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const provides`, `pub const lever`: the operator's declarations.
//! - `pub const depth_max`: the longest Krylov basis.
//! - `pub const lumpedSlots`: the slots a tearing leaves out (`tear.zig`).
//! - `pub const Outcome = enum(u8)`: how one lane's last solve ended.
//! - `pub const Totals`: what a batch's solves did.
//! - `pub const Values`: what a factor reads.
//! - `pub const Symbolic = struct`: the tearing and its blocks' symbolic steps, once per topology.
//!     - `pub fn init(gpa: Allocator, whole: Pattern, reduction: ?*const Reduction, voltage: []const bool, mesh_of: []const bool, lumped: []const bool, full: *const sparse_lu.Symbolic, iterations_max: u16) sparse_lu.Error!Symbolic`
//!     - `pub fn deinit(symbolic: *Symbolic, gpa: Allocator) void`
//! - `pub const Numeric = struct`: one lane batch's factors, Krylov space and fallbacks.
//!     - `pub fn init(gpa: Allocator, symbolic: *const Symbolic, precision: Precision, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//!     - `pub fn condition(numeric: *const Numeric, lane: u32) ?f64`
//!     - `pub fn smallEver(numeric: *const Numeric, lane: usize) u32`
//! - `pub fn iterationsMax(counts: sparse_lu.Counts) u16`
//! - `pub fn factor(symbolic: *const Symbolic, numeric: *Numeric, values: Values, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//! - `pub fn solve(symbolic: *const Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const exec = @import("exec");
const sparse_lu = @import("../sparse_lu/root.zig");
const apply = @import("../apply.zig");
const cache = @import("../cache.zig");
const digits = @import("../digits.zig");
const gmres = @import("../gmres.zig");
const system = @import("../system.zig");
const Reduction = @import("../reduction.zig").Reduction;
const tear = @import("tear.zig");
const mesh_factor = @import("mesh.zig");
const Pattern = core.pattern.Pattern;
const Precision = core.precision.Precision;

/// The planner's tag for this item (`plan.Item`).
pub const item = .torn_krylov;
/// Its class (`plan.Class`): the solution moves within the stop test.
pub const class = .tolerance;
/// R10: the circuit split into blocks (the mesh, the cells).
pub const requires: core.requirements.Set = .initOne(.partitioning);
/// None of R5, R6 or R9: no transposed or complex solve, and it reads the assembled matrix.
pub const provides: core.requirements.Set = .empty;
/// Against frozen-pattern replay.
pub const lever: core.LeverClass = .tolerance;

/// The longest Krylov basis: round 4's budget of 45 vectors, each stored
/// twice (the basis and the directions; `bigdesigns/DELTA.md`).
pub const depth_max: u16 = 45;

/// The slots of a circuit's pattern that hold coupling capacitors alone.
pub const lumpedSlots = tear.lumpedSlots;

/// How one lane's last solve ended. Every outcome but `converged` was
/// solved directly.
pub const Outcome = enum(u8) {
    /// The residual recomputed from the exact Jacobian met the stop test.
    converged,
    /// The iteration's own estimate met it and that residual did not, yet fell by `reltol`: what is left is rounding.
    rounded,
    /// It did not within the iteration bound, or its Krylov space broke down.
    exhausted,
    /// Its preconditioner was refused: the cell factor was singular, or the
    /// mesh factor failed its pivots or the scaled-condition guard.
    refused,
};

/// What every solve of a batch did since `Numeric.init`, summed over lanes.
pub const Totals = system.Totals;

/// What `factor` reads, each on the full pattern.
pub const Values = system.Values;

/// The symbolic part of N2 on one topology: the tearing, the cell block's
/// and the mesh block's symbolic steps, the incumbent's (borrowed, for the
/// fallback) and the bound on the Krylov steps.
pub const Symbolic = struct {
    tearing: tear.Tearing,
    cell: sparse_lu.Symbolic,
    /// Null when no unknown is in a mesh block.
    mesh: ?sparse_lu.Symbolic,
    /// The pattern that is solved on, the whole system's or a reduction's; borrowed.
    pattern: Pattern,
    /// The incumbent's symbolic step on it; borrowed.
    full: *const sparse_lu.Symbolic,
    /// Per unknown of it, whether it is a node voltage, so its row counts current.
    voltage: []const bool,
    iterations_max: u16,

    /// Tears the pattern `whole`, or where `reduction` took nodes out of it what
    /// is left, into the mesh blocks `mesh_of` marks and the cells, the slots
    /// `lumped` marks left out of the cells' block, and runs both blocks'
    /// symbolic steps under minimum degree; every flag is the whole system's. The
    /// pattern and `full` must outlive the result. Caller owns it and must `deinit` it
    /// with `gpa`. Errors: memory, and a block with no zero-free diagonal
    /// (`StructurallySingular`).
    /// Asserts one flag per unknown and that `iterations_max` lies in 1 to `depth_max`.
    pub fn init(gpa: Allocator, whole: Pattern, reduction: ?*const Reduction, voltage: []const bool, mesh_of: []const bool, lumped: []const bool, full: *const sparse_lu.Symbolic, iterations_max: u16) sparse_lu.Error!Symbolic {
        assert(voltage.len == whole.unknownCount() and mesh_of.len == voltage.len);
        assert(lumped.len == whole.slotCount());
        assert(iterations_max >= 1);
        assert(iterations_max <= depth_max);
        const pattern = if (reduction) |split| split.pattern else whole;
        const unknowns: ?[]const u32 = if (reduction) |split| split.unknowns else null;
        const slots: ?[]const u32 = if (reduction) |split| split.from[0..pattern.slotCount()] else null;
        const own = try flagsOf(gpa, voltage, unknowns);
        errdefer gpa.free(own);
        const in_mesh = try flagsOf(gpa, mesh_of, unknowns);
        defer gpa.free(in_mesh);
        const left_out = try flagsOf(gpa, lumped, slots);
        defer gpa.free(left_out);
        var tearing: tear.Tearing = try .init(gpa, pattern, in_mesh, left_out);
        errdefer tearing.deinit();
        // The mesh's factor reads the step-size plane, which lies on the whole pattern's slots.
        if (slots) |from| {
            const behind = try tearing.arena.allocator().alloc(u32, tearing.mesh.slots.len);
            for (behind, tearing.mesh.slots) |*slot, entry| slot.* = from[entry];
            tearing.mesh.slots = behind;
        }
        var cell: sparse_lu.Symbolic = try .init(gpa, tearing.cell.pattern(), .minimum_degree);
        errdefer cell.deinit(gpa);
        const mesh: ?sparse_lu.Symbolic = if (tearing.mesh.unknowns.len == 0) null else try .init(gpa, tearing.mesh.pattern(), .minimum_degree);
        return .{ .tearing = tearing, .cell = cell, .mesh = mesh, .pattern = pattern, .full = full, .voltage = own, .iterations_max = iterations_max };
    }

    /// Frees what `init` built; the borrowed parts are not read.
    pub fn deinit(symbolic: *Symbolic, gpa: Allocator) void {
        if (symbolic.mesh) |*mesh| mesh.deinit(gpa);
        symbolic.cell.deinit(gpa);
        symbolic.tearing.deinit();
        gpa.free(symbolic.voltage);
        symbolic.* = undefined;
    }
};

/// One lane batch's state: the cell factors, the mesh factors in the
/// plan's float and their cache, the Krylov space, per lane a direct
/// factor taken on its first fallback, and what the solves did.
pub const Numeric = struct {
    lane_count: u32,
    cell: sparse_lu.Numeric,
    mesh: Mesh,
    mesh_cache: cache.Cache,
    space: gmres.Space,
    /// The one allocation of the planes below.
    memory: []f64,
    cell_values: []f64,
    tolerance: []f64,
    image: []f64,
    solution: []f64,
    /// The first direction, which is taken as it is.
    first: []f64,
    cell_rhs: []f64,
    mesh_rhs: []f64,
    /// One zero weight per lane: an operating point's key.
    zeros: []f64,
    /// The last factor's Jacobian, borrowed until the next.
    matrix: []const f64 = &.{},
    accuracy: core.Accuracy = .{},
    /// Whether a lane that misses is solved directly. False for a trial, which reads the steps and no solution: such a lane's stays as it is.
    falls_back: bool = true,
    /// Factors since `init`; a fallback factor of the same epoch stands.
    epoch: u32 = 0,
    /// Per lane: whether the last factor refused its preconditioner.
    refused: []bool,
    /// Per lane: whether its direct factor, where it took one, is singular.
    singular: []bool,
    outcomes: []Outcome,
    /// Per lane: the Krylov steps of its last solve.
    iterations: []u16,
    fallbacks: []Fallback,
    totals: Totals = .{},

    /// Allocates the state of `lane_count` lanes on `symbolic`, the mesh
    /// factor in `precision`. Caller owns the result and must `deinit` it with `gpa`.
    /// Asserts that `lane_count >= 1`.
    pub fn init(gpa: Allocator, symbolic: *const Symbolic, precision: Precision, lane_count: u32) Allocator.Error!Numeric {
        assert(lane_count >= 1);
        const lanes: usize = lane_count;
        const n: usize = symbolic.pattern.unknownCount();
        const tearing = &symbolic.tearing;
        var cell: sparse_lu.Numeric = try .init(gpa, lane_count);
        errdefer cell.deinit(gpa);
        var mesh: Mesh = if (symbolic.mesh) |*structure| switch (precision) {
            inline else => |float| @unionInit(Mesh, @tagName(float), try .init(gpa, structure, @intCast(tearing.mesh.slots.len), lane_count)),
        } else .none;
        errdefer mesh.deinit(gpa);
        var mesh_cache: cache.Cache = try .init(gpa, lane_count);
        errdefer mesh_cache.deinit(gpa);
        var space: gmres.Space = try .init(gpa, @intCast(n), symbolic.iterations_max, lane_count);
        errdefer space.deinit(gpa);
        const sizes = [_]usize{ tearing.cell.slots.len, n, n, n, tearing.cell.unknowns.len, tearing.mesh.unknowns.len, 1, n };
        var total: usize = 0;
        for (sizes) |size| total += size * lanes;
        const memory = try gpa.alloc(f64, total);
        errdefer gpa.free(memory);
        const flags = try gpa.alloc(bool, 2 * lanes);
        errdefer gpa.free(flags);
        const outcomes = try gpa.alloc(Outcome, lanes);
        errdefer gpa.free(outcomes);
        const iterations = try gpa.alloc(u16, lanes);
        errdefer gpa.free(iterations);
        const fallbacks = try gpa.alloc(Fallback, lanes);
        @memset(fallbacks, .{});
        @memset(flags, false);
        @memset(outcomes, .converged);
        @memset(iterations, 0);
        var parts: [sizes.len][]f64 = undefined;
        var at: usize = 0;
        for (&parts, sizes) |*part, size| {
            part.* = memory[at..][0 .. size * lanes];
            at += size * lanes;
        }
        @memset(parts[6], 0);
        return .{
            .lane_count = lane_count,
            .cell = cell,
            .mesh = mesh,
            .mesh_cache = mesh_cache,
            .space = space,
            .memory = memory,
            .cell_values = parts[0],
            .tolerance = parts[1],
            .image = parts[2],
            .solution = parts[3],
            .cell_rhs = parts[4],
            .mesh_rhs = parts[5],
            .zeros = parts[6],
            .first = parts[7],
            .refused = flags[0..lanes],
            .singular = flags[lanes..],
            .outcomes = outcomes,
            .iterations = iterations,
            .fallbacks = fallbacks,
        };
    }

    /// Frees everything `init` and the fallbacks allocated, with the same `gpa`.
    pub fn deinit(numeric: *Numeric, gpa: Allocator) void {
        for (numeric.fallbacks) |*fallback| fallback.deinit(gpa);
        gpa.free(numeric.fallbacks);
        gpa.free(numeric.iterations);
        gpa.free(numeric.outcomes);
        gpa.free(numeric.refused.ptr[0 .. 2 * @as(usize, numeric.lane_count)]);
        gpa.free(numeric.memory);
        numeric.space.deinit(gpa);
        numeric.mesh_cache.deinit(gpa);
        numeric.mesh.deinit(gpa);
        numeric.cell.deinit(gpa);
        numeric.* = undefined;
    }

    /// Lane `lane`'s scaled-condition estimate of its last mesh factor (the
    /// largest over the smallest pivot of the row-scaled block), which the
    /// guard of a single-precision preconditioner reads; null without a mesh
    /// block. Asserts a lane of the batch.
    pub fn condition(numeric: *const Numeric, lane: u32) ?f64 {
        assert(lane < numeric.lane_count);
        return switch (numeric.mesh) {
            .none => null,
            inline else => |factor_of| factor_of.condition[lane],
        };
    }

    /// The last unknown of lane `lane` that its direct factor took under `pivtol`, or `digits.none`.
    pub fn smallEver(numeric: *const Numeric, lane: usize) u32 {
        return if (numeric.fallbacks[lane].numeric) |*direct| direct.small_ever[0] else digits.none;
    }
};

/// The mesh factors in the plan's float, or none without a mesh block.
const Mesh = union(enum) {
    none,
    single: mesh_factor.Factor(f32),
    double: mesh_factor.Factor(f64),

    fn deinit(mesh: *Mesh, gpa: Allocator) void {
        switch (mesh.*) {
            .none => {},
            inline else => |*factor_of| factor_of.deinit(gpa),
        }
    }

    /// Whether lane `lane`'s mesh factor may precondition; true without a mesh.
    fn admitted(mesh: Mesh, lane: usize) bool {
        return switch (mesh) {
            .none => true,
            inline else => |factor_of| factor_of.admitted[lane],
        };
    }
};

/// The factor cache's block number of the mesh block.
const mesh_block: u32 = 1;

/// A lane's direct solve: its own one-lane factor of the full matrix on
/// the incumbent's symbolic step, taken on its first fallback and refreshed
/// once per epoch. A lane alone would take the same factors at the same
/// iterations, so its bytes stay its own.
const Fallback = struct {
    numeric: ?sparse_lu.Numeric = null,
    values: []f64 = &.{},
    rhs: []f64 = &.{},
    /// The epoch of the factor it holds; 0 for none.
    epoch: u32 = 0,

    fn deinit(fallback: *Fallback, gpa: Allocator) void {
        const numeric = &(fallback.numeric orelse return);
        numeric.deinit(gpa);
        gpa.free(fallback.values);
        gpa.free(fallback.rhs);
    }
};

/// The Krylov steps past which N2 cannot pay on a factor of these counts:
/// ESpice's rule says an iterative path pays while refactor pairs over
/// nnz(L+U) exceed 2g + 4, so g stops at half of that ratio less 4, within
/// 1 to `depth_max`.
pub fn iterationsMax(counts: sparse_lu.Counts) u16 {
    assert(counts.nonzeros >= 1);
    const ratio = @as(f64, @floatFromInt(counts.pairs)) / @as(f64, @floatFromInt(counts.nonzeros));
    const bound = @floor((ratio - 4) / 2);
    return if (bound < 1) 1 else if (bound >= depth_max) depth_max else @intFromFloat(bound);
}

/// Factors the preconditioner of every lane: the cell block from
/// `values.jacobian` every call, the mesh block from `values.jacobian_step`
/// when a lane's weight moved, and a lane whose preconditioner is refused
/// takes its direct factor now. `values.jacobian` is borrowed until the
/// next call, which `solve` reads. Returns the multiply-add pairs done.
/// Allocates for a lane's first direct factor and for a fresh cell factor.
/// Errors: `OutOfMemory`, after which no lane is to be solved.
/// Asserts the planes' sizes.
pub fn factor(symbolic: *const Symbolic, numeric: *Numeric, values: Values, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
    const lanes: usize = numeric.lane_count;
    const slots: usize = symbolic.pattern.slotCount();
    assert(values.jacobian.len == slots * lanes);
    assert(values.jacobian_step.len >= slots * lanes);
    numeric.matrix = values.jacobian;
    numeric.accuracy = accuracy;
    numeric.epoch += 1;
    const pivoting: sparse_lu.Pivoting = .of(accuracy);
    for (symbolic.tearing.cell.slots, 0..) |full_slot, slot| {
        @memcpy(numeric.cell_values[slot * lanes ..][0..lanes], values.jacobian[full_slot * lanes ..][0..lanes]);
    }
    var pairs = try sparse_lu.factor(&symbolic.cell, &numeric.cell, numeric.cell_values, pivoting, gpa, pool, width);
    const weights = values.weights orelse numeric.zeros;
    assert(weights.len == lanes);
    switch (numeric.mesh) {
        .none => {},
        inline .single, .double => |*mesh| if (numeric.mesh_cache.stale(.{ .epoch = 0, .block = mesh_block, .steps = weights })) {
            pairs += mesh.refresh(&symbolic.mesh.?, symbolic.tearing.mesh, values.jacobian_step, pivoting, pool, width);
        },
    }
    for (0..lanes) |lane| {
        // A cell block with a pivot under `pivtol` is no preconditioner to trust: K26.
        numeric.refused[lane] = numeric.cell.singular[lane] or numeric.cell.small_unknown[lane] != digits.none or !numeric.mesh.admitted(lane);
        numeric.singular[lane] = false;
        if (numeric.refused[lane] and numeric.falls_back) pairs += try fallbackFactor(symbolic, numeric, gpa, pool, lane);
    }
    return pairs;
}

/// Solves `A x = rhs` in place for every lane with the last factor's
/// Jacobian: flexible GMRES on the preconditioner to the stop test, the
/// residual recomputed from the Jacobian, and the direct solve for every
/// lane that does not meet it or whose preconditioner was refused.
/// Records each lane's outcome and steps and adds to `totals`. A lane whose
/// direct factor is singular gets NaN. Allocates for a lane's first direct
/// factor. Errors: `OutOfMemory`, after which the lanes' results are not to be used.
/// Asserts that `rhs` holds one entry per unknown and lane, and that a factor came first.
pub fn solve(symbolic: *const Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void {
    const lanes: usize = numeric.lane_count;
    const n: usize = symbolic.pattern.unknownCount();
    assert(rhs.len == n * lanes);
    assert(numeric.epoch >= 1);
    const accuracy = numeric.accuracy;
    // Each row's tolerance in its own unit.
    for (0..n) |row| {
        const floor = if (symbolic.voltage[row]) accuracy.abstol else accuracy.vntol;
        for (row * lanes..(row + 1) * lanes) |at| {
            numeric.tolerance[at] = accuracy.reltol * @abs(rhs[at]) + floor;
        }
    }
    // The first direction is taken as it is, and the Krylov space begins at what it leaves. Beside a picoampere a row, a mesh in single precision
    // leaves as much of a supply's step as there was, and every later vector of the space would have a share of that step, and its rounding, again.
    @memcpy(numeric.first, rhs);
    precondition(symbolic, numeric, numeric.first, pool, width);
    apply.apply(symbolic.pattern, numeric.matrix, numeric.first, numeric.image, numeric.lane_count, pool, width);
    for (numeric.image, rhs, numeric.tolerance) |*entry, value, tolerance| entry.* = (value - entry.*) / tolerance;
    const space = &numeric.space;
    space.start(numeric.image, pool, width);
    for (space.active, numeric.refused) |*active, refused| active.* = active.* and !refused;
    var step: u16 = 0;
    while (space.running()) : (step += 1) {
        assert(step < symbolic.iterations_max);
        const direction = space.direction(step);
        for (direction, space.vector(step), numeric.tolerance) |*entry, v, tolerance| entry.* = v * tolerance;
        precondition(symbolic, numeric, direction, pool, width);
        apply.apply(symbolic.pattern, numeric.matrix, direction, numeric.image, numeric.lane_count, pool, width);
        for (numeric.image, numeric.tolerance) |*entry, tolerance| entry.* /= tolerance;
        space.arnoldi(step, numeric.image, pool, width);
    }
    space.combine(numeric.solution, pool, width);
    for (numeric.solution, numeric.first) |*value, first| value.* += first;

    // The certificate: each lane's residual from the exact Jacobian, over its tolerances.
    apply.apply(symbolic.pattern, numeric.matrix, numeric.solution, numeric.image, numeric.lane_count, pool, width);
    const per_step = symbolic.pattern.slotCount() + symbolic.cell.counts.nonzeros + symbolic.tearing.bridge_slots.len + if (symbolic.mesh) |mesh| mesh.counts.nonzeros else 0;
    for (0..lanes) |lane| {
        var sum: f64 = 0;
        for (0..n) |row| {
            const at = laneIndex(row, lane, lanes);
            const scaled = (rhs[at] - numeric.image[at]) / numeric.tolerance[at];
            sum += scaled * scaled;
        }
        const steps = space.steps[lane] + 1;
        numeric.iterations[lane] = steps;
        numeric.totals.solves += 1;
        numeric.totals.iterations += steps;
        numeric.totals.pairs += steps * per_step + gmres.orthogonalisationPairs(space.steps[lane], n) + symbolic.pattern.slotCount();
        if (sum <= 1) {
            numeric.outcomes[lane] = .converged;
            for (0..n) |row| rhs[laneIndex(row, lane, lanes)] = numeric.solution[laneIndex(row, lane, lanes)];
            continue;
        }
        var start: f64 = 0;
        for (0..n) |row| {
            const scaled = rhs[laneIndex(row, lane, lanes)] / numeric.tolerance[laneIndex(row, lane, lanes)];
            start += scaled * scaled;
        }
        const fell = space.converged[lane] and @sqrt(sum) <= accuracy.reltol * @sqrt(start);
        numeric.outcomes[lane] = if (numeric.refused[lane]) .refused else if (fell) .rounded else .exhausted;
        if (!numeric.falls_back) continue;
        numeric.totals.fallbacks += 1;
        numeric.totals.refused += @intFromBool(numeric.refused[lane]);
        numeric.totals.pairs += try fallbackSolve(symbolic, numeric, rhs, gpa, pool, lane);
    }
}

// ---- private ----

/// The flags of the entries `at`, or a copy of all of them. Caller owns them.
fn flagsOf(gpa: Allocator, flags: []const bool, at: ?[]const u32) Allocator.Error![]bool {
    const entries = at orelse return gpa.dupe(bool, flags);
    const own = try gpa.alloc(bool, entries.len);
    for (own, entries) |*flag, entry| flag.* = flags[entry];
    return own;
}

/// `z = M^-1 z` for every lane: the cell block solved on its rows of `z`,
/// the bridge's products with that subtracted from the mesh rows, the mesh
/// block solved on them, both written back into `z`.
fn precondition(symbolic: *const Symbolic, numeric: *Numeric, z: []f64, pool: *exec.Pool, width: exec.Width) void {
    const lanes: usize = numeric.lane_count;
    const tearing = &symbolic.tearing;
    for (tearing.cell.unknowns, 0..) |unknown, local| {
        @memcpy(numeric.cell_rhs[local * lanes ..][0..lanes], z[unknown * lanes ..][0..lanes]);
    }
    sparse_lu.solve(&numeric.cell, numeric.cell_rhs, pool, width);
    for (tearing.cell.unknowns, 0..) |unknown, local| {
        @memcpy(z[unknown * lanes ..][0..lanes], numeric.cell_rhs[local * lanes ..][0..lanes]);
    }
    switch (numeric.mesh) {
        .none => {},
        inline .single, .double => |*mesh| {
            for (tearing.mesh.unknowns, 0..) |unknown, local| {
                @memcpy(numeric.mesh_rhs[local * lanes ..][0..lanes], z[unknown * lanes ..][0..lanes]);
            }
            for (tearing.bridge_slots, tearing.bridge_rows, tearing.bridge_columns) |slot, row, column| {
                for (0..lanes) |lane| numeric.mesh_rhs[laneIndex(row, lane, lanes)] -= numeric.matrix[laneIndex(slot, lane, lanes)] * numeric.cell_rhs[laneIndex(column, lane, lanes)];
            }
            mesh.solve(&symbolic.mesh.?, numeric.mesh_rhs, pool, width);
            for (tearing.mesh.unknowns, 0..) |unknown, local| {
                @memcpy(z[unknown * lanes ..][0..lanes], numeric.mesh_rhs[local * lanes ..][0..lanes]);
            }
        },
    }
}

/// Lane `lane`'s direct factor of the last factor's Jacobian, allocating
/// its one-lane batch the first time. Returns its multiply-add pairs.
fn fallbackFactor(symbolic: *const Symbolic, numeric: *Numeric, gpa: Allocator, pool: *exec.Pool, lane: usize) Allocator.Error!u64 {
    const lanes: usize = numeric.lane_count;
    const fallback = &numeric.fallbacks[lane];
    if (fallback.numeric == null) {
        const slots = symbolic.pattern.slotCount();
        const values = try gpa.alloc(f64, slots);
        errdefer gpa.free(values);
        const rhs = try gpa.alloc(f64, symbolic.pattern.unknownCount());
        errdefer gpa.free(rhs);
        fallback.numeric = try .init(gpa, 1);
        fallback.values = values;
        fallback.rhs = rhs;
    }
    for (fallback.values, 0..) |*value, slot| value.* = numeric.matrix[laneIndex(slot, lane, lanes)];
    const pairs = try sparse_lu.factor(symbolic.full, &fallback.numeric.?, fallback.values, .of(numeric.accuracy), gpa, pool, .w1);
    fallback.epoch = numeric.epoch;
    numeric.singular[lane] = fallback.numeric.?.singular[0];
    assert(fallback.epoch != 0);
    return pairs;
}

/// Lane `lane` of `rhs` solved directly, factoring first unless this
/// epoch's factor stands; NaN when it is singular. Returns the multiply-add pairs.
fn fallbackSolve(symbolic: *const Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, lane: usize) Allocator.Error!u64 {
    const lanes: usize = numeric.lane_count;
    var pairs: u64 = 0;
    if (numeric.fallbacks[lane].epoch != numeric.epoch) pairs += try fallbackFactor(symbolic, numeric, gpa, pool, lane);
    const fallback = &numeric.fallbacks[lane];
    for (fallback.rhs, 0..) |*value, row| value.* = rhs[laneIndex(row, lane, lanes)];
    sparse_lu.solve(&fallback.numeric.?, fallback.rhs, pool, .w1);
    const singular = numeric.singular[lane];
    for (fallback.rhs, 0..) |value, row| rhs[laneIndex(row, lane, lanes)] = if (singular) std.math.nan(f64) else value;
    assert(fallback.epoch == numeric.epoch);
    return pairs + symbolic.full.counts.nonzeros;
}

// ---- tests ----

test {
    _ = tear;
    _ = mesh_factor;
    _ = @import("tests.zig");
}
