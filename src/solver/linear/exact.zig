//! The sparse factor of a matrix itself, in whichever way the plan has it
//! factored and solved: by columns and tiles, on the lane plan of a thin
//! matrix, or with inverted planes. A symbolic step and the form in; one
//! lane batch's factors and its solves out. The sparse member is this and
//! nothing else, and the held member falls back on it.
//! Cites: docs/DECISIONS.md SO5 (the lane plan) and HF1.
//!
//! Contents:
//! - `pub const Right`: where a larger system's right-hand side lies.
//! - `pub const Exact = struct`: the symbolic step and the form its solves take.
//! - `pub const Numeric = struct`: the factors of one lane batch.
//!     - `pub fn init(gpa: Allocator, part: Exact, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//!     - `pub fn refactor(numeric: *Numeric, part: Exact, plane: []const f64, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//!     - `pub fn solve(numeric: *Numeric, part: Exact, rhs: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn solvesAt(numeric: *const Numeric) bool`
//!     - `pub fn solveAt(numeric: *Numeric, part: Exact, right: Right, x: []f64, pool: *exec.Pool) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const sparse_lu = @import("sparse_lu/root.zig");
const thin = @import("thin.zig");
const solve_forms = sparse_lu.solve_forms;

/// Where a larger system's right-hand side lies.
pub const Right = thin.Right;

/// The sparse factor's symbolic step and the form its solves take. A
/// rounding-class form needs its schedule, built once for this symbolic
/// step's structure; a lane whose factor has another structure replays.
pub const Exact = struct {
    symbolic: *const sparse_lu.Symbolic,
    form: solve_forms.Form = .replay,
    /// Null under replay.
    schedule: ?*const solve_forms.Schedule = null,
    /// The thin factor's rows laid out in lanes: how a batch is then
    /// factored and solved, `symbolic` the fallback of a lane whose pivot
    /// fails there. Only under replay.
    lanes: ?thin.Layouts = null,
};

/// The factors of one lane batch and, under a rounding-class form, the
/// inverted planes of every lane.
pub const Numeric = struct {
    factor: sparse_lu.Numeric,
    /// The form the plan names, with its planes; `.replay` holds none.
    form: sparse_lu.Applied,
    /// The one allocation of the form's planes.
    memory: []f64 = &.{},
    /// The factors on the lane plan, which then replace `factor`'s; its
    /// verdicts and growths are still told in `factor`'s arrays.
    lanes: ?thin.Numeric = null,

    /// Allocates the factors of `lane_count` lanes on `part`. Caller owns
    /// the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, part: Exact, lane_count: u32) Allocator.Error!Numeric {
        var numeric: sparse_lu.Numeric = try .init(gpa, lane_count);
        errdefer numeric.deinit(gpa);
        if (part.form == .replay) {
            return .{ .factor = numeric, .form = .replay, .lanes = if (part.lanes) |layouts| try .init(gpa, layouts, lane_count) else null };
        }
        assert(part.lanes == null);
        // The form runs on the order's own structure alone: a lane that has it must find it there.
        numeric.reseats = false;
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

    /// Frees the factors with the `gpa` that `init` allocated them from.
    pub fn deinit(numeric: *Numeric, gpa: Allocator) void {
        if (numeric.lanes) |*made| made.deinit(gpa);
        gpa.free(numeric.memory);
        numeric.factor.deinit(gpa);
        numeric.* = undefined;
    }

    /// Factors every lane of `plane` and returns the multiply-add pairs done,
    /// on the lane plan its operations. Allocates only for a lane that falls back.
    pub fn refactor(numeric: *Numeric, part: Exact, plane: []const f64, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
        if (numeric.lanes) |*own| return own.factor(part.lanes.?, part.symbolic, plane, accuracy, numeric.factor.singular, numeric.factor.growth, gpa, pool, width);
        const pairs = try sparse_lu.factor(part.symbolic, &numeric.factor, plane, .of(accuracy), gpa, pool, width);
        // The planes keep the structure the form's schedule was built for (`reseats`).
        assert(numeric.form == .replay or numeric.factor.structure() == part.symbolic);
        sparse_lu.invert(&numeric.factor, part.symbolic, numeric.form, pool, width);
        return pairs;
    }

    /// Solves `A x = rhs` in place for every lane with the last factors. Allocates nothing.
    pub fn solve(numeric: *Numeric, part: Exact, rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
        if (numeric.lanes) |*own| own.solve(part.lanes.?, rhs, pool, width) else sparse_lu.solveApplied(&numeric.factor, numeric.form, rhs, pool, width);
    }

    /// Whether the last factor's system may be solved where it lies in a longer vector (`thin.Numeric.solvesAt`).
    pub fn solvesAt(numeric: *const Numeric) bool {
        return if (numeric.lanes) |*own| own.solvesAt() else false;
    }

    /// Solves the system as part of a larger one: its right-hand side as
    /// `right` says, unknown `k` into `x[right.places[k]]`. Allocates nothing. Asserts `solvesAt`.
    pub fn solveAt(numeric: *Numeric, part: Exact, right: Right, x: []f64, pool: *exec.Pool) void {
        numeric.lanes.?.solveAt(part.lanes.?, right, x, pool);
    }
};
