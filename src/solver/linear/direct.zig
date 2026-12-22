//! The members of the linear purpose a lane batch factors with, behind one
//! closed enum: which member and its symbolic part in; its factors,
//! per-lane failures and estimates, and solves out. Sparse LU with replay
//! is the reference, applied in the solve form the plan names, or, for one
//! thin circuit under the plan's independent-set order, its rows in lanes
//! (`sparse_lu.row_lanes`) with the sparse factor behind it; dense LU is
//! the pinned rounding-class stand-in for tiny systems; the torn-Krylov
//! solver (N2) is the registered tolerance-class member, which falls back
//! to the sparse factor lane by lane. A caller switches nothing: the one
//! switch per call is here, once per lane batch.
//! Cites: build brief 4.6 (the operator: apply `A`, apply `M^-1`, and a
//! condition and growth estimate; solve form a property of a factor);
//! docs/ARCHITECTURE.md section 6.6; docs/DECISIONS.md L1, K7, K16 and TK4.
//!
//! Contents:
//! - `pub const Kind = enum(u8)`: the members.
//! - `pub const Sparse = struct`: the sparse factor's symbolic step and its solve form.
//! - `pub const Torn = struct`: N2's symbolic part and its mesh factor's float.
//! - `pub const Symbolic = union(Kind)`: a member and its symbolic part, borrowed.
//! - `pub const Values`: what a factor reads (`torn_krylov.Values`).
//! - `pub const Numeric = union(Kind)`: a member's factors of one lane batch.
//!     - `pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//!     - `pub fn singular(numeric: *const Numeric) []const bool`
//!     - `pub fn growth(numeric: *const Numeric) []const f64`
//! - `pub fn factor(symbolic: Symbolic, numeric: *Numeric, values: Values, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//! - `pub fn solve(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void`
//! - `pub fn solveMany(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, work: []f64, count: u32, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const laneIndex = core.lanes.laneIndex;
const dense_lu = @import("dense_lu.zig");
const sparse_lu = @import("sparse_lu/root.zig");
const torn_krylov = @import("torn_krylov/root.zig");
const solve_forms = sparse_lu.solve_forms;

/// The members, named as `plan.Linear` names them.
pub const Kind = enum(u8) { sparse_lu, dense_lu, torn_krylov };

/// The sparse factor's symbolic step and the form its solves take. A
/// rounding-class form needs its schedule, built once for this symbolic
/// step's structure; a lane whose factor has another structure replays.
pub const Sparse = struct {
    symbolic: *const sparse_lu.Symbolic,
    form: solve_forms.Form = .replay,
    /// Null under replay.
    schedule: ?*const solve_forms.Schedule = null,
    /// The thin factor's rows laid out in lanes: how a batch of one lane is
    /// then factored and solved, `symbolic` its fallback where a pivot
    /// fails there. A batch of more lanes ignores it. Only under replay.
    lanes: ?*const sparse_lu.row_lanes.Plan(sparse_lu.row_lanes.host_width) = null,
};

/// N2's symbolic part and the float of its mesh factor (the plan's
/// `preconditioner`).
pub const Torn = struct {
    symbolic: *const torn_krylov.Symbolic,
    precision: core.precision.Precision,
};

/// A member and its symbolic part, which lives as long as the topology.
pub const Symbolic = union(Kind) {
    sparse_lu: Sparse,
    dense_lu: *const dense_lu.Symbolic,
    torn_krylov: Torn,
};

/// What a factor reads: the Newton matrix and, for N2, its step-size plane
/// and the lanes' step weights. The direct members read `jacobian` alone.
pub const Values = torn_krylov.Values;

/// A member's factors of one lane batch.
pub const Numeric = union(Kind) {
    sparse_lu: SparseNumeric,
    dense_lu: dense_lu.Numeric,
    torn_krylov: torn_krylov.Numeric,

    /// Allocates the factors of `lane_count` lanes on `symbolic`. Caller
    /// owns the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric {
        assert(lane_count >= 1);
        return switch (symbolic) {
            .sparse_lu => |part| .{ .sparse_lu = try .init(gpa, part, lane_count) },
            .dense_lu => |part| .{ .dense_lu = try .init(gpa, part.*, lane_count) },
            .torn_krylov => |part| .{ .torn_krylov = try .init(gpa, part.symbolic, part.precision, lane_count) },
        };
    }

    /// Frees the factors with the `gpa` that `init` allocated them from.
    pub fn deinit(numeric: *Numeric, gpa: Allocator) void {
        switch (numeric.*) {
            inline else => |*member| member.deinit(gpa),
        }
    }

    /// Per lane: whether the last `factor` left the lane no usable factor.
    pub fn singular(numeric: *const Numeric) []const bool {
        return switch (numeric.*) {
            .sparse_lu => |member| member.factor.singular,
            .dense_lu => |member| member.singular,
            .torn_krylov => |member| member.singular,
        };
    }

    /// Per lane: the last factor's largest magnitude in U over the largest
    /// in A; N2's is its cell block's.
    pub fn growth(numeric: *const Numeric) []const f64 {
        return switch (numeric.*) {
            .sparse_lu => |member| member.factor.growth,
            .dense_lu => |member| member.growth,
            .torn_krylov => |member| member.cell.growth,
        };
    }
};

/// The sparse member's factors and, under a rounding-class form, the
/// inverted planes of every lane, and how the last factor is applied.
const SparseNumeric = struct {
    factor: sparse_lu.Numeric,
    /// The form the plan names, with its planes; `.replay` holds none.
    form: sparse_lu.Applied,
    /// The form the last factor's lanes on the planes are solved in.
    applied: sparse_lu.Applied = .replay,
    /// The one allocation of the form's planes.
    memory: []f64 = &.{},
    /// The lane factor of a batch of one, and whether the last factor is it.
    lanes: ?sparse_lu.row_lanes.Numeric(sparse_lu.row_lanes.host_width) = null,
    on_lanes: bool = false,

    fn init(gpa: Allocator, part: Sparse, lane_count: u32) Allocator.Error!SparseNumeric {
        var numeric: sparse_lu.Numeric = try .init(gpa, lane_count);
        errdefer numeric.deinit(gpa);
        if (part.form == .replay) {
            const alone = if (lane_count == 1) part.lanes else null;
            return .{ .factor = numeric, .form = .replay, .lanes = if (alone) |plan| try .init(gpa, plan) else null };
        }
        assert(part.lanes == null);
        const schedule = part.schedule.?;
        const structure = part.symbolic;
        const lanes: usize = lane_count;
        const sizes: [3]usize = switch (part.form) {
            .replay => unreachable,
            .inverted_blocks => .{ schedule.lower_block_starts[schedule.counts.blocks], schedule.upper_block_starts[schedule.counts.blocks], 0 },
            .inverse_products => .{ structure.lower_steps.len, structure.upper_steps.len, structure.n },
        };
        const memory = try gpa.alloc(f64, (sizes[0] + sizes[1] + sizes[2]) * lanes);
        const inverse: sparse_lu.Inverse = .{
            .schedule = schedule,
            .lower = memory[0 .. sizes[0] * lanes],
            .upper = memory[sizes[0] * lanes ..][0 .. sizes[1] * lanes],
            .diagonal = memory[(sizes[0] + sizes[1]) * lanes ..],
        };
        const form: sparse_lu.Applied = switch (part.form) {
            .replay => unreachable,
            .inverted_blocks => .{ .inverted_blocks = inverse },
            .inverse_products => .{ .inverse_products = inverse },
        };
        return .{ .factor = numeric, .form = form, .memory = memory };
    }

    fn deinit(numeric: *SparseNumeric, gpa: Allocator) void {
        if (numeric.lanes) |*made| made.deinit(gpa);
        gpa.free(numeric.memory);
        numeric.factor.deinit(gpa);
        numeric.* = undefined;
    }
};

/// Factors the lane batch whose Newton matrix `values.jacobian` holds with
/// the member `symbolic` names, its pivot thresholds from `accuracy`, and
/// returns the multiply-add pairs done (vector operations in lanes); under a rounding-class form the
/// sparse factor is then inverted into the form's planes. Allocates only
/// for a sparse lane that falls back and for N2's direct fallbacks.
/// Errors: `OutOfMemory`, after which no lane's factor is to be used.
/// Asserts that `numeric` belongs to the member `symbolic` names.
pub fn factor(symbolic: Symbolic, numeric: *Numeric, values: Values, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
    assert(std.meta.activeTag(symbolic) == std.meta.activeTag(numeric.*));
    switch (numeric.*) {
        .sparse_lu => |*member| {
            const part = symbolic.sparse_lu;
            if (member.lanes) |*thin| {
                member.on_lanes = thin.factor(part.lanes.?, values.jacobian, accuracy.pivtol);
                if (member.on_lanes) {
                    member.factor.singular[0] = false;
                    member.factor.growth[0] = thin.growth;
                    return part.lanes.?.counts.operations;
                }
            }
            const pairs = try sparse_lu.factor(part.symbolic, &member.factor, values.jacobian, .of(accuracy), gpa, pool, width);
            // A form applies only to the planes of the structure its schedule was built for.
            member.applied = if (member.factor.structure() == part.symbolic) member.form else .replay;
            sparse_lu.invert(&member.factor, part.symbolic, member.applied, pool, width);
            return pairs;
        },
        .dense_lu => |*member| {
            dense_lu.factor(symbolic.dense_lu.*, member, values.jacobian, accuracy.pivtol, pool, width);
            return symbolic.dense_lu.factorPairs() * member.lane_count;
        },
        .torn_krylov => |*member| return torn_krylov.factor(symbolic.torn_krylov.symbolic, member, values, accuracy, gpa, pool, width),
    }
}

/// Solves `A x = rhs` in place for every lane with the factors of the last
/// `factor`. Allocates only for N2's direct fallbacks. Errors:
/// `OutOfMemory`, after which the lanes' results are not to be used.
/// Asserts that `numeric` belongs to the member `symbolic` names.
pub fn solve(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void {
    assert(std.meta.activeTag(symbolic) == std.meta.activeTag(numeric.*));
    switch (numeric.*) {
        .sparse_lu => |*member| if (member.on_lanes)
            member.lanes.?.solve(symbolic.sparse_lu.lanes.?, rhs)
        else
            sparse_lu.solveApplied(&member.factor, member.applied, rhs, pool, width),
        .dense_lu => |*member| dense_lu.solve(member, rhs, pool, width),
        .torn_krylov => |*member| try torn_krylov.solve(symbolic.torn_krylov.symbolic, member, rhs, gpa, pool, width),
    }
}

/// Solves `A x = rhs` in place for each of `count` right-hand sides on the
/// one factor of a single-lane batch: `rhs[laneIndex(row, side, count)]`.
/// The sparse factor feeds every side at once (`sparse_lu.solveShared`),
/// with the bits of a solve alone; any other, side after side through
/// `solve`. `work` is scratch of the size of `rhs`. Allocates only for
/// N2's direct fallbacks. Errors: `OutOfMemory`.
/// Asserts a single-lane batch and the sizes.
pub fn solveMany(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, work: []f64, count: u32, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void {
    assert(count >= 1);
    assert(rhs.len % count == 0);
    assert(work.len == rhs.len);
    const n = rhs.len / count;
    if (numeric.* == .sparse_lu and !numeric.sparse_lu.on_lanes and sparse_lu.solveShared(&numeric.sparse_lu.factor, rhs, work, count, pool, width)) return;
    const one = work[0..n];
    for (0..count) |side| {
        for (one, 0..) |*value, row| value.* = rhs[laneIndex(row, side, count)];
        try solve(symbolic, numeric, one, gpa, pool, width);
        for (one, 0..) |value, row| rhs[laneIndex(row, side, count)] = value;
    }
}
