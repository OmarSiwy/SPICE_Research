//! The sparse factor of a matrix itself, in whichever way the plan has it
//! factored and solved: by columns and tiles, or on the lane plan of a thin
//! matrix. A symbolic step in; one lane batch's factors and its solves out.
//! The sparse member is this and nothing else, and the held member falls back on it.
//! Cites: docs/DECISIONS.md SO5 (the lane plan) and HF1.
//!
//! Contents:
//! - `pub const Exact = struct`: the symbolic step and the lane plan, if any.
//! - `pub const Numeric = struct`: the factors of one lane batch.
//!     - `pub fn init(gpa: Allocator, part: Exact, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//!     - `pub fn refactor(numeric: *Numeric, part: Exact, plane: []const f64, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//!     - `pub fn smallEver(numeric: *const Numeric, lane: usize) u32`
//!     - `pub fn solve(numeric: *Numeric, part: Exact, rhs: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn solveStep(numeric: *Numeric, part: Exact, residual: []const f64, places: []const u32, x: []f64, pool: *exec.Pool) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const sparse_lu = @import("sparse_lu/root.zig");
const thin = @import("thin.zig");

/// The sparse factor's symbolic step and how a thin one is laid out.
pub const Exact = struct {
    symbolic: *const sparse_lu.Symbolic,
    /// The thin factor's rows laid out in lanes: how a batch is then
    /// factored and solved, `symbolic` the fallback of a lane whose pivot
    /// fails there.
    lanes: ?*const thin.Plan = null,
};

/// The factors of one lane batch.
pub const Numeric = struct {
    factor: sparse_lu.Numeric,
    /// The factors on the lane plan, which then replace `factor`'s; its
    /// verdicts and growths are still told in `factor`'s arrays.
    lanes: ?thin.Numeric = null,

    /// Allocates the factors of `lane_count` lanes on `part`. Caller owns
    /// the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, part: Exact, lane_count: u32) Allocator.Error!Numeric {
        var numeric: sparse_lu.Numeric = try .init(gpa, lane_count);
        errdefer numeric.deinit(gpa);
        return .{ .factor = numeric, .lanes = if (part.lanes) |plan| try .init(gpa, plan, lane_count) else null };
    }

    /// Frees the factors with the `gpa` that `init` allocated them from.
    pub fn deinit(numeric: *Numeric, gpa: Allocator) void {
        if (numeric.lanes) |*made| made.deinit(gpa);
        numeric.factor.deinit(gpa);
        numeric.* = undefined;
    }

    /// Factors every lane of `plane` and returns the multiply-add pairs done,
    /// on the lane plan its operations. Allocates only for a lane that falls back.
    pub fn refactor(numeric: *Numeric, part: Exact, plane: []const f64, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
        if (numeric.lanes) |*own| return own.factor(part.lanes.?, part.symbolic, plane, accuracy, numeric.factor.singular, numeric.factor.growth, gpa, pool, width);
        return sparse_lu.factor(part.symbolic, &numeric.factor, plane, .of(accuracy), gpa, pool, width);
    }

    /// The last unknown of lane `lane` that a factor took under `pivtol`, or `digits.none`.
    pub fn smallEver(numeric: *const Numeric, lane: usize) u32 {
        return if (numeric.lanes) |*own| own.smallEver(lane) else numeric.factor.small_ever[lane];
    }

    /// Solves `A x = rhs` in place for every lane with the last factors. Allocates nothing.
    pub fn solve(numeric: *Numeric, part: Exact, rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
        if (numeric.lanes) |*own| own.solve(part.lanes.?, rhs, pool, width) else sparse_lu.solve(&numeric.factor, rhs, pool, width);
    }

    /// Solves the step of a larger system where it lies (`thin.Numeric.solveStep`, `sparse_lu.solveStep`), or says that
    /// the last factor cannot and does nothing. Allocates nothing.
    pub fn solveStep(numeric: *Numeric, part: Exact, residual: []const f64, places: []const u32, x: []f64, pool: *exec.Pool) bool {
        if (numeric.lanes) |*own| return own.solveStep(part.lanes.?, residual, places, x, pool);
        return sparse_lu.solveStep(&numeric.factor, residual, places, x);
    }
};
