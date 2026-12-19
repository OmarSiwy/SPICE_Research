//! The direct members of the linear purpose behind one closed enum: which
//! member a lane batch factors with and that member's symbolic part in;
//! its factors, per-lane failures and estimates, and solves out. Sparse LU
//! with replay is the reference; dense LU is the pinned rounding-class
//! stand-in for tiny systems. A caller switches nothing: the one switch
//! per call is here, once per lane batch.
//! Cites: build brief 4.6 (the operator: apply `M^-1`, and a condition and
//! growth estimate); docs/ARCHITECTURE.md section 6.6; docs/DECISIONS.md L1 and K7.
//!
//! Contents:
//! - `pub const Kind = enum(u8)`: the members.
//! - `pub const Symbolic = union(Kind)`: a member and its symbolic part, borrowed.
//! - `pub const Numeric = union(Kind)`: a member's factors of one lane batch.
//!     - `pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//!     - `pub fn singular(numeric: *const Numeric) []const bool`
//!     - `pub fn growth(numeric: *const Numeric) []const f64`
//! - `pub fn factor(symbolic: Symbolic, numeric: *Numeric, values: []const f64, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//! - `pub fn solve(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const dense_lu = @import("dense_lu.zig");
const sparse_lu = @import("sparse_lu/root.zig");

/// The direct members, named as `plan.Linear` names them.
pub const Kind = enum(u8) { sparse_lu, dense_lu };

/// A member and its symbolic part, which lives as long as the topology.
pub const Symbolic = union(Kind) {
    sparse_lu: *const sparse_lu.Symbolic,
    dense_lu: *const dense_lu.Symbolic,
};

/// A member's factors of one lane batch.
pub const Numeric = union(Kind) {
    sparse_lu: sparse_lu.Numeric,
    dense_lu: dense_lu.Numeric,

    /// Allocates the factors of `lane_count` lanes on `symbolic`. Caller
    /// owns the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric {
        assert(lane_count >= 1);
        return switch (symbolic) {
            .sparse_lu => .{ .sparse_lu = try .init(gpa, lane_count) },
            .dense_lu => |part| .{ .dense_lu = try .init(gpa, part.*, lane_count) },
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
            inline else => |member| member.singular,
        };
    }

    /// Per lane: the last factor's largest magnitude in U over the largest in A.
    pub fn growth(numeric: *const Numeric) []const f64 {
        return switch (numeric.*) {
            inline else => |member| member.growth,
        };
    }
};

/// Factors the lane batch whose slot values `values` holds with the
/// member `symbolic` names, its pivot thresholds from `accuracy`, and
/// returns the multiply-add pairs done. Allocates only for a sparse lane
/// that falls back. Errors: `OutOfMemory`, after which no lane's factor is
/// to be used.
/// Asserts that `numeric` belongs to the member `symbolic` names.
pub fn factor(symbolic: Symbolic, numeric: *Numeric, values: []const f64, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
    assert(std.meta.activeTag(symbolic) == std.meta.activeTag(numeric.*));
    switch (numeric.*) {
        .sparse_lu => |*member| return sparse_lu.factor(symbolic.sparse_lu, member, values, .of(accuracy), gpa, pool, width),
        .dense_lu => |*member| {
            dense_lu.factor(symbolic.dense_lu.*, member, values, accuracy.pivtol, pool, width);
            return symbolic.dense_lu.factorPairs() * member.lane_count;
        },
    }
}

/// Solves `A x = rhs` in place for every lane with the factors of the last
/// `factor`. Allocates nothing.
/// Asserts that `numeric` belongs to the member `symbolic` names.
pub fn solve(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
    assert(std.meta.activeTag(symbolic) == std.meta.activeTag(numeric.*));
    switch (numeric.*) {
        .sparse_lu => |*member| sparse_lu.solve(member, rhs, pool, width),
        .dense_lu => |*member| dense_lu.solve(member, rhs, pool, width),
    }
}
