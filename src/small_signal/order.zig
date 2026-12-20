//! The pivot order of one operating point: `G` at that point and the
//! symbolic step in; the pivot sequence `G`'s own fresh factor chooses
//! out, as the order its frequencies' complex factors prefer. At low
//! frequency `G + jwC` is `G`, so a frequency's own first factor keeps the
//! rows `G`'s factor kept, its sequence is the planes' and every other
//! frequency of the sweep replays on trial, lanes adjacent; the symbolic
//! step's order alone (a zero-free diagonal under minimum degree) loses a
//! row to `pivrel` on circuits whose `G` pivots off it, and then every
//! frequency takes a fresh factor of its own (measured: 101 of 101 on the
//! `ac_sweep` case, 228 times the host's pair rate; DECISIONS SS3). The
//! order depends on that operating point's values alone, so a frequency's
//! bytes still depend on its own point and frequency only.
//! Cites: docs/DECISIONS.md K10 (a lane replays on trial when the planes
//! hold the order's own sequence) and SS3.
//!
//! Contents:
//! - `pub const Order = struct`: the pivot order of one operating point.
//!     - `pub fn init(gpa: Allocator, ordered: *const Symbolic, conductance: []const f64, point: usize, point_count: usize, accuracy: core.Accuracy, pool: *exec.Pool) Allocator.Error!Order`
//!     - `pub fn deinit(order: *Order, gpa: Allocator) void`
//!     - `pub fn symbolic(order: *const Order) *const Symbolic`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const solver = @import("solver");
const laneIndex = core.lanes.laneIndex;
const sparse_lu = solver.linear.sparse_lu;
const Symbolic = sparse_lu.Symbolic;

/// The pivot order of one operating point.
pub const Order = struct {
    /// `G`'s factor at the point, one lane: its structure is the order.
    numeric: sparse_lu.Numeric,
    /// The symbolic step's order, for a point whose `G` has no factor.
    ordered: *const Symbolic,

    /// Factors `G` of point `point` (`conductance[slot * point_count +
    /// point]`) on its own with threshold pivoting preferring `ordered`'s
    /// rows. Caller owns the result and must `deinit` it with `gpa`.
    /// Errors: `OutOfMemory`. Asserts that the point exists.
    pub fn init(gpa: Allocator, ordered: *const Symbolic, conductance: []const f64, point: usize, point_count: usize, accuracy: core.Accuracy, pool: *exec.Pool) Allocator.Error!Order {
        assert(point < point_count);
        const slots = ordered.step_of_slot.len;
        assert(conductance.len == slots * point_count);
        const values = try gpa.alloc(f64, slots);
        defer gpa.free(values);
        for (values, 0..) |*value, slot| value.* = conductance[laneIndex(slot, point, point_count)];
        var numeric: sparse_lu.Numeric = try .init(gpa, 1);
        errdefer numeric.deinit(gpa);
        _ = try sparse_lu.factor(ordered, &numeric, values, .of(accuracy), gpa, pool, .w1);
        return .{ .numeric = numeric, .ordered = ordered };
    }

    /// Frees the factor with the `gpa` that `init` used.
    pub fn deinit(order: *Order, gpa: Allocator) void {
        order.numeric.deinit(gpa);
        order.* = undefined;
    }

    /// The sequence the frequencies of the point prefer: `G`'s own, or the
    /// symbolic step's where `G` had no factor.
    pub fn symbolic(order: *const Order) *const Symbolic {
        if (order.numeric.singular[0]) return order.ordered;
        return order.numeric.structure().?;
    }
};
