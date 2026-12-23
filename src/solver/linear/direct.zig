//! The members of the linear purpose a lane batch factors with, behind one
//! closed enum: which member and its symbolic part in; its factors,
//! per-lane failures and estimates, and solves out. Sparse LU with replay
//! is the reference, applied in the solve form the plan names, or, for
//! thin circuits under the plan's independent-set order, the lane plan
//! (`thin.zig`) with the sparse factor behind it; dense LU is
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
//! - `pub const Member = union(Kind)`: a member's symbolic part, borrowed.
//! - `pub const Symbolic = struct`: a member and the split of the system it is solved under.
//! - `pub const Values`: what a factor reads (`torn_krylov.Values`).
//! - `pub const Numeric = struct`: a member's factors of one lane batch.
//!     - `pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//!     - `pub fn singular(numeric: *const Numeric) []const bool`
//!     - `pub fn growth(numeric: *const Numeric) []const f64`
//! - `pub fn factor(symbolic: Symbolic, numeric: *Numeric, values: Values, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//! - `pub fn solve(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const dense_lu = @import("dense_lu.zig");
const sparse_lu = @import("sparse_lu/root.zig");
const thin = @import("thin.zig");
const torn_krylov = @import("torn_krylov/root.zig");
const solve_forms = sparse_lu.solve_forms;
const Reduction = @import("reduction.zig").Reduction;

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
    /// The thin factor's rows laid out in lanes: how a batch is then
    /// factored and solved, `symbolic` the fallback of a lane whose pivot
    /// fails there. Only under replay.
    lanes: ?*const thin.Plan = null,
};

/// N2's symbolic part and the float of its mesh factor (the plan's
/// `preconditioner`).
pub const Torn = struct {
    symbolic: *const torn_krylov.Symbolic,
    precision: core.precision.Precision,
};

/// A member's symbolic part.
pub const Member = union(Kind) {
    sparse_lu: Sparse,
    dense_lu: *const dense_lu.Symbolic,
    torn_krylov: Torn,
};

/// What a system is solved with: a member and its symbolic part, which
/// lives as long as the topology, and the split of the system that it is the
/// remaining pattern's of. Under a split the member never sees the whole
/// system: a factor reads the first entries of the assembled plane, and a
/// solve takes and gives the whole system's vectors. N2 splits the whole
/// matrix itself and takes none.
pub const Symbolic = struct {
    member: Member,
    /// Null where nothing was taken out.
    split: ?*const Reduction = null,
};

/// What a factor reads. Under a split `jacobian` lies as the split says:
/// the remaining pattern's slots first.
pub const Values = torn_krylov.Values;

/// A member's factors of one lane batch, and what a split adds to them.
pub const Numeric = struct {
    member: Factors,
    lane_count: u32,
    /// Under a split: the remaining unknowns' vector, and the plane of the
    /// last factor, whose held rows and columns a solve reads; borrowed
    /// until the next. So `factor` is called for every matrix solved with,
    /// also where the member keeps an older one's factor.
    inner: []f64 = &.{},
    entries: []const f64 = &.{},

    /// Allocates the factors of `lane_count` lanes on `symbolic`. Caller
    /// owns the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric {
        assert(lane_count >= 1);
        assert(symbolic.split == null or symbolic.member != .torn_krylov);
        const inner: []f64 = if (symbolic.split) |split| try gpa.alloc(f64, split.unknowns.len * lane_count) else &.{};
        errdefer gpa.free(inner);
        const member: Factors = switch (symbolic.member) {
            .sparse_lu => |part| .{ .sparse_lu = try .init(gpa, part, lane_count) },
            .dense_lu => |part| .{ .dense_lu = try .init(gpa, part.*, lane_count) },
            .torn_krylov => |part| .{ .torn_krylov = try .init(gpa, part.symbolic, part.precision, lane_count) },
        };
        return .{ .member = member, .lane_count = lane_count, .inner = inner };
    }

    /// Frees the factors with the `gpa` that `init` allocated them from.
    pub fn deinit(numeric: *Numeric, gpa: Allocator) void {
        gpa.free(numeric.inner);
        switch (numeric.member) {
            inline else => |*member| member.deinit(gpa),
        }
        numeric.* = undefined;
    }

    /// Per lane: whether the last `factor` left the lane no usable factor.
    pub fn singular(numeric: *const Numeric) []const bool {
        return switch (numeric.member) {
            .sparse_lu => |member| member.factor.singular,
            .dense_lu => |member| member.singular,
            .torn_krylov => |member| member.singular,
        };
    }

    /// Per lane: the last factor's largest magnitude in U over the largest
    /// in A; N2's is its cell block's.
    pub fn growth(numeric: *const Numeric) []const f64 {
        return switch (numeric.member) {
            .sparse_lu => |member| member.factor.growth,
            .dense_lu => |member| member.growth,
            .torn_krylov => |member| member.cell.growth,
        };
    }
};

/// A member's factors.
const Factors = union(Kind) {
    sparse_lu: SparseNumeric,
    dense_lu: dense_lu.Numeric,
    torn_krylov: torn_krylov.Numeric,
};

/// The sparse member's factors and, under a rounding-class form, the
/// inverted planes of every lane.
const SparseNumeric = struct {
    factor: sparse_lu.Numeric,
    /// The form the plan names, with its planes; `.replay` holds none.
    form: sparse_lu.Applied,
    /// The one allocation of the form's planes.
    memory: []f64 = &.{},
    /// The factors on the lane plan, which then replace `factor`'s; its
    /// verdicts and growths are still told in `factor`'s arrays.
    lanes: ?thin.Numeric = null,

    fn init(gpa: Allocator, part: Sparse, lane_count: u32) Allocator.Error!SparseNumeric {
        var numeric: sparse_lu.Numeric = try .init(gpa, lane_count);
        errdefer numeric.deinit(gpa);
        if (part.form == .replay) {
            return .{ .factor = numeric, .form = .replay, .lanes = if (part.lanes) |plan| try .init(gpa, plan, lane_count) else null };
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

    fn deinit(numeric: *SparseNumeric, gpa: Allocator) void {
        if (numeric.lanes) |*made| made.deinit(gpa);
        gpa.free(numeric.memory);
        numeric.factor.deinit(gpa);
        numeric.* = undefined;
    }
};

/// Factors the lane batch whose Newton matrix `values.jacobian` holds with
/// the member `symbolic` names, its pivot thresholds from `accuracy`, and
/// returns the multiply-add pairs done (on the lane plan its operations); under
/// a rounding-class form the sparse factor is then inverted into the form's planes. Allocates only
/// for a sparse lane that falls back and for N2's direct fallbacks.
/// Errors: `OutOfMemory`, after which no lane's factor is to be used.
/// Asserts that `numeric` belongs to the member `symbolic` names.
pub fn factor(symbolic: Symbolic, numeric: *Numeric, values: Values, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
    assert(std.meta.activeTag(symbolic.member) == std.meta.activeTag(numeric.member));
    var read = values;
    if (symbolic.split) |split| {
        assert(values.jacobian.len >= split.from.len * @as(usize, numeric.lane_count));
        numeric.entries = values.jacobian;
        read.jacobian = values.jacobian[0 .. @as(usize, split.pattern.slotCount()) * numeric.lane_count];
    }
    switch (numeric.member) {
        .sparse_lu => |*member| {
            const part = symbolic.member.sparse_lu;
            if (member.lanes) |*own| return own.factor(part.lanes.?, part.symbolic, read.jacobian, accuracy, member.factor.singular, member.factor.growth, gpa, pool, width);
            const pairs = try sparse_lu.factor(part.symbolic, &member.factor, read.jacobian, .of(accuracy), gpa, pool, width);
            // The planes keep the structure the form's schedule was built for (`reseats`).
            assert(member.form == .replay or member.factor.structure() == part.symbolic);
            sparse_lu.invert(&member.factor, part.symbolic, member.form, pool, width);
            return pairs;
        },
        .dense_lu => |*member| {
            const part = symbolic.member.dense_lu;
            dense_lu.factor(part.*, member, read.jacobian, accuracy.pivtol, pool, width);
            return part.factorPairs() * member.lane_count;
        },
        .torn_krylov => |*member| return torn_krylov.factor(symbolic.member.torn_krylov.symbolic, member, read, accuracy, gpa, pool, width),
    }
}

/// Solves `A x = rhs` in place for every lane with the factors of the last
/// `factor`. Allocates only for N2's direct fallbacks. Errors:
/// `OutOfMemory`, after which the lanes' results are not to be used.
/// Asserts that `numeric` belongs to the member `symbolic` names.
pub fn solve(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void {
    assert(std.meta.activeTag(symbolic.member) == std.meta.activeTag(numeric.member));
    const right = if (symbolic.split != null) numeric.inner else rhs;
    if (symbolic.split) |split| split.enter(numeric.entries, rhs, right, pool, width);
    switch (numeric.member) {
        .sparse_lu => |*member| {
            const part = symbolic.member.sparse_lu;
            if (member.lanes) |*own| own.solve(part.lanes.?, right, pool, width) else sparse_lu.solveApplied(&member.factor, member.form, right, pool, width);
        },
        .dense_lu => |*member| dense_lu.solve(member, right, pool, width),
        .torn_krylov => |*member| try torn_krylov.solve(symbolic.member.torn_krylov.symbolic, member, right, gpa, pool, width),
    }
    if (symbolic.split) |split| split.leave(numeric.entries, right, rhs, pool, width);
}

// ---- tests ----

const testing = std.testing;

test "a lane under a rounding-class form has the bits of its run alone whatever the other lanes pivoted on" {
    // Oracle: each lane through the same factors as a batch of one, bit for bit. In round one
    // lane 0 cannot keep the order's first pivot and no other lane has a factor, so its
    // sequence is the only one there; in round two lane 1 is regular and its own fresh
    // sequence is the order's, whose planes alone run the inverted form. A grid of 30
    // conductances and a chord a node, values drawn at random.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xf0a);
    const random = prng.random();
    const n = 30;
    var rows: [5 * n]core.UnknownId = undefined;
    var columns: [5 * n]core.UnknownId = undefined;
    for (0..n) |node| {
        const next = (node + 1) % n;
        const over = (node * 7 + 3) % n;
        for ([_][2]usize{ .{ node, node }, .{ node, next }, .{ next, node }, .{ node, over }, .{ over, node } }, 0..) |entry, at| {
            rows[5 * node + at] = .from(entry[0]);
            columns[5 * node + at] = .from(entry[1]);
        }
    }
    var built = try core.pattern.build(gpa, n, &rows, &columns);
    defer built.deinit(gpa);
    const pattern = built.pattern;
    const slots = pattern.slotCount();
    var symbolic: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    var schedule: solve_forms.Schedule = try .init(gpa, &symbolic);
    defer schedule.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const lanes = 3;
    const memory = try gpa.alloc(f64, (slots + n) * (lanes + 1));
    defer gpa.free(memory);
    var rest = memory;
    const values = core.take(&rest, slots * lanes);
    const x = core.take(&rest, n * lanes);
    const own = core.take(&rest, slots);
    const y = core.take(&rest, n);
    for ([_]solve_forms.Form{ .inverted_blocks, .inverse_products }) |form| {
        const member: Symbolic = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic, .form = form, .schedule = &schedule } } };
        var batch: Numeric = try .init(gpa, member, lanes);
        defer batch.deinit(gpa);
        var alone: [lanes]Numeric = undefined;
        for (&alone) |*one| one.* = try .init(gpa, member, 1);
        defer for (&alone) |*one| one.deinit(gpa);
        const first = symbolic.column_of_step[0];
        for (0..2) |round| {
            for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                for (0..lanes) |lane| {
                    var value = if (row == column) 6 + random.float(f64) else -random.float(f64) - 0.1;
                    if (round == 0 and lane == 0 and row == first and column == first) value *= 1e-7;
                    if (round == 0 and lane > 0 and column == first) value = 0;
                    values[core.lanes.laneIndex(slot, lane, lanes)] = value;
                }
            };
            for (x) |*value| value.* = random.float(f64);
            for (&alone, 0..) |*one, lane| {
                for (own, 0..) |*value, slot| value.* = values[core.lanes.laneIndex(slot, lane, lanes)];
                _ = try factor(member, one, .{ .jacobian = own, .jacobian_step = &.{} }, .{}, gpa, &pool, .w1);
            }
            const sides = try gpa.dupe(f64, x);
            defer gpa.free(sides);
            _ = try factor(member, &batch, .{ .jacobian = values, .jacobian_step = &.{} }, .{}, gpa, &pool, .w2);
            try solve(member, &batch, x, gpa, &pool, .w2);
            for (&alone, 0..) |*one, lane| {
                try testing.expectEqual(round == 0 and lane > 0, one.singular()[0]);
                try testing.expectEqual(one.singular()[0], batch.singular()[lane]);
                if (one.singular()[0]) continue;
                for (y, 0..) |*value, row| value.* = sides[core.lanes.laneIndex(row, lane, lanes)];
                try solve(member, one, y, gpa, &pool, .w1);
                for (y, 0..) |want, row| try testing.expectEqual(@as(u64, @bitCast(want)), @as(u64, @bitCast(x[core.lanes.laneIndex(row, lane, lanes)])));
            }
        }
    }
}
