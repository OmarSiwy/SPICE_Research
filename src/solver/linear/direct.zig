//! The members of the linear purpose a lane batch factors with, behind one
//! closed enum: which member and its symbolic part in; its factors,
//! per-lane failures and estimates, and solves out. Sparse LU with replay
//! is the reference, applied in the solve form the plan names, or, for
//! thin circuits under the plan's independent-set order, the lane plan
//! (`thin.zig`) with the sparse factor behind it; dense LU is
//! the pinned rounding-class stand-in for tiny systems; the torn-Krylov
//! solver (N2) is the registered tolerance-class member, which falls back
//! to the sparse factor lane by lane; the held factor is one kept for many
//! matrices, with an iteration on the assembled one. A caller switches nothing: the one
//! switch per call is here, once per lane batch.
//! Cites: build brief 4.6 (the operator: apply `A`, apply `M^-1`, and a
//! condition and growth estimate; solve form a property of a factor);
//! docs/ARCHITECTURE.md section 6.6; docs/DECISIONS.md L1, K7, K16 and TK4.
//!
//! Contents:
//! - `pub const Kind = enum(u8)`: the members.
//! - `pub const Torn = struct`: N2's symbolic part and its mesh factor's float.
//! - `pub const Member = union(Kind)`: a member's symbolic part, borrowed.
//! - `pub const Symbolic = struct`: a member and the split of the system it is solved under.
//! - `pub const Values`: what a factor reads (`system.zig`).
//! - `pub const Numeric = struct`: a member's factors of one lane batch.
//!     - `pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//!     - `pub fn singular(numeric: *const Numeric) []const bool`
//!     - `pub fn isRounded(numeric: *const Numeric, lane: usize) bool`
//!     - `pub fn growth(numeric: *const Numeric) []const f64`
//!     - `pub fn smallPivot(numeric: *const Numeric, symbolic: Symbolic, lane: usize) ?u32`
//!     - `pub fn totals(numeric: *const Numeric) system.Totals`
//! - `pub fn factor(symbolic: Symbolic, numeric: *Numeric, values: Values, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//! - `pub fn step(symbolic: Symbolic, numeric: *Numeric, residual: []const f64, x: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void`
//! - `pub fn solve(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const dense_lu = @import("dense_lu.zig");
const digits = @import("digits.zig");
const sparse_lu = @import("sparse_lu/root.zig");
const exact = @import("exact.zig");
const held = @import("held/root.zig");
const system = @import("system.zig");
const torn_krylov = @import("torn_krylov/root.zig");
const Exact = exact.Exact;
const solve_forms = sparse_lu.solve_forms;
const Reduction = @import("reduction.zig").Reduction;
const taken = @import("held/taken.zig");

/// The members, named as `plan.Linear` names them.
pub const Kind = enum(u8) { sparse_lu, dense_lu, torn_krylov, held_factor };

/// N2's symbolic part and the float of its mesh factor (the plan's
/// `preconditioner`).
pub const Torn = struct {
    symbolic: *const torn_krylov.Symbolic,
    precision: core.precision.Precision,
};

/// A member's symbolic part.
pub const Member = union(Kind) {
    sparse_lu: Exact,
    dense_lu: *const dense_lu.Symbolic,
    torn_krylov: Torn,
    held_factor: held.Symbolic,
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
    /// The sources between two nodes, taken out of what the split leaves, or of the whole matrix; null where none was.
    tied: ?*const taken.Taken = null,
};

/// What a factor reads. Under a split `jacobian` lies as the split says:
/// the remaining pattern's slots first.
pub const Values = system.Values;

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
    /// Where sources between nodes were taken out: the matrix and vectors without them.
    tied: ?taken.Space = null,
    devices: []const f64 = &.{},
    iterate: []const f64 = &.{},

    /// Allocates the factors of `lane_count` lanes on `symbolic`. Caller
    /// owns the result and must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric {
        assert(lane_count >= 1);
        assert(symbolic.split == null or symbolic.member != .torn_krylov);
        const inner: []f64 = if (symbolic.split) |split| try gpa.alloc(f64, split.unknowns.len * lane_count) else &.{};
        errdefer gpa.free(inner);
        var tied: ?taken.Space = if (symbolic.tied) |sources| try .init(gpa, sources, lane_count) else null;
        errdefer if (tied) |*space| space.deinit(gpa);
        const member: Factors = switch (symbolic.member) {
            .sparse_lu => |part| .{ .sparse_lu = try .init(gpa, part, lane_count) },
            .dense_lu => |part| .{ .dense_lu = try .init(gpa, part.*, lane_count) },
            .torn_krylov => |part| .{ .torn_krylov = try .init(gpa, part.symbolic, part.precision, lane_count) },
            .held_factor => |part| .{ .held_factor = try .init(gpa, part, lane_count) },
        };
        return .{ .member = member, .lane_count = lane_count, .inner = inner, .tied = tied };
    }

    /// Frees the factors with the `gpa` that `init` allocated them from.
    pub fn deinit(numeric: *Numeric, gpa: Allocator) void {
        gpa.free(numeric.inner);
        if (numeric.tied) |*space| space.deinit(gpa);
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
            .held_factor => |member| member.singular,
        };
    }

    /// Whether rounding alone can have made a pivot of lane `lane`'s last factor, taken or left for another row; true where the member does not say.
    pub fn isRounded(numeric: *const Numeric, lane: usize) bool {
        return switch (numeric.member) {
            // The thin plan refuses such a pivot, and the general factor has the lane.
            .sparse_lu => |*member| if (member.lanes) |*thin| thin.refused[lane] and thin.own[lane].?.isRounded(0) else member.factor.isRounded(lane),
            .torn_krylov => |*member| member.cell.isRounded(lane),
            .dense_lu, .held_factor => true,
        };
    }

    /// Per lane: the last factor's largest magnitude in U over the largest
    /// in A; N2's is its cell block's.
    pub fn growth(numeric: *const Numeric) []const f64 {
        return switch (numeric.member) {
            .sparse_lu => |member| member.factor.growth,
            .dense_lu => |member| member.growth,
            .torn_krylov => |member| member.cell.growth,
            .held_factor => |member| member.growth,
        };
    }

    /// The last unknown whose pivot some factor of lane `lane` took under
    /// `pivtol`, in the whole system's numbers, or null (DECISIONS K26).
    pub fn smallPivot(numeric: *const Numeric, symbolic: Symbolic, lane: usize) ?u32 {
        const unknown = switch (numeric.member) {
            .sparse_lu => |*member| member.smallEver(lane),
            .dense_lu => |*member| member.small_ever[lane],
            .torn_krylov => |*member| member.smallEver(lane),
            .held_factor => |*member| member.smallEver(lane),
        };
        if (unknown == digits.none) return null;
        return if (symbolic.tied) |sources| sources.unknowns[unknown] else if (symbolic.split) |split| split.unknowns[unknown] else unknown;
    }

    /// What the solves of a member that iterates did; zero for the others.
    pub fn totals(numeric: *const Numeric) system.Totals {
        return switch (numeric.member) {
            .sparse_lu, .dense_lu => .{},
            .torn_krylov => |*member| member.totals,
            .held_factor => |*member| member.totals(),
        };
    }
};

/// A member's factors.
const Factors = union(Kind) {
    sparse_lu: exact.Numeric,
    dense_lu: dense_lu.Numeric,
    torn_krylov: torn_krylov.Numeric,
    held_factor: held.Numeric,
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
        numeric.devices = values.devices;
        numeric.iterate = values.iterate;
        read.jacobian = values.jacobian[0 .. @as(usize, split.pattern.slotCount()) * numeric.lane_count];
        read.unknowns = split.unknowns;
    }
    if (numeric.tied) |*space| {
        numeric.entries = values.jacobian;
        read = space.enter(read);
    }
    switch (numeric.member) {
        .sparse_lu => |*member| return member.refactor(symbolic.member.sparse_lu, read.jacobian, accuracy, gpa, pool, width),
        .dense_lu => |*member| {
            const part = symbolic.member.dense_lu;
            dense_lu.factor(part.*, member, read.jacobian, accuracy.pivtol, pool, width);
            return part.factorPairs() * member.lane_count;
        },
        .torn_krylov => |*member| return torn_krylov.factor(symbolic.member.torn_krylov.symbolic, member, read, accuracy, gpa, pool, width),
        .held_factor => |*member| return held.factor(symbolic.member.held_factor, member, read, accuracy, gpa, pool, width),
    }
}

/// Newton's step: solves `A x = -residual` for every lane into `x`, as `solve` does of the negated
/// residual and with its bits. The workers who share one lane's thin factor read the residual where it lies
/// while no source moves, each its own rows: nothing is copied (SO9).
pub fn step(symbolic: Symbolic, numeric: *Numeric, residual: []const f64, x: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void {
    assert(residual.len == x.len);
    if (symbolic.split) |split| if (symbolic.tied == null and numeric.member == .sparse_lu and numeric.lane_count == 1 and !split.anyMoves(residual)) {
        if (numeric.member.sparse_lu.solveStep(symbolic.member.sparse_lu, residual, split.unknowns, x, pool)) {
            split.leaveStep(numeric.entries, residual, x);
            return split.giveOwn(numeric.devices, numeric.iterate, x, pool);
        }
    };
    if (symbolic.split) |split| split.negated(residual, x) else for (x, residual) |*entry, right| entry.* = -right;
    return solve(symbolic, numeric, x, gpa, pool, width);
}

/// Solves `A x = rhs` in place for every lane with the factors of the last
/// `factor`. Allocates only for N2's direct fallbacks. Errors:
/// `OutOfMemory`, after which the lanes' results are not to be used.
/// Asserts that `numeric` belongs to the member `symbolic` names.
pub fn solve(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void {
    assert(std.meta.activeTag(symbolic.member) == std.meta.activeTag(numeric.member));
    const right = if (symbolic.split != null) numeric.inner else rhs;
    if (symbolic.split) |split| split.enter(numeric.entries, rhs, right, pool, width);
    // The remaining pattern's slots are the first of the plane either way.
    const side = if (numeric.tied) |*space| space.enterSide(numeric.entries, right) else right;
    switch (numeric.member) {
        .sparse_lu => |*member| member.solve(symbolic.member.sparse_lu, side, pool, width),
        .dense_lu => |*member| dense_lu.solve(member, side, pool, width),
        .torn_krylov => |*member| try torn_krylov.solve(symbolic.member.torn_krylov.symbolic, member, side, gpa, pool, width),
        .held_factor => |*member| try held.solve(symbolic.member.held_factor, member, side, gpa, pool, width),
    }
    if (numeric.tied) |*space| for (0..numeric.lane_count) |lane| space.leave(numeric.entries, lane, right);
    if (symbolic.split) |split| {
        split.leave(numeric.entries, right, rhs, pool, width);
        split.giveOwn(numeric.devices, numeric.iterate, rhs, pool);
    }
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

test "a step solved where it lies has the bits of the negated residual entered, solved and given back" {
    // Oracle: `solve` of the negated residual, which `reduction.zig` holds to dense elimination.
    // Rings of 4 to 23 nodes with two chords a node and two held ones, one lane: once no source moves, and
    // once one does, which the short way refuses. The random values change the pivots the factor keeps.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x57e9);
    const random = prng.random();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    for (4..24) |nodes| {
        const n = nodes + 2;
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (0..nodes) |row| for ([_]usize{ row, (row + 1) % nodes, (row * 5 + 2) % nodes, (row * 3 + 1) % nodes }) |column| {
            try rows.append(gpa, .from(row));
            try columns.append(gpa, .from(column));
        };
        // Source `k` holds node `k`.
        for (0..2) |k| for ([_][2]usize{ .{ k, nodes + k }, .{ nodes + k, k } }) |entry| {
            try rows.append(gpa, .from(entry[0]));
            try columns.append(gpa, .from(entry[1]));
        };
        var whole = try core.pattern.build(gpa, @intCast(n), rows.items, columns.items);
        defer whole.deinit(gpa);
        var split: Reduction = try .init(gpa, whole.pattern, &.{ .{ .node = 0, .branch = @intCast(nodes), .negative = false }, .{ .node = 1, .branch = @intCast(nodes + 1), .negative = true } }, &.{});
        defer split.deinit();
        var symbolic: sparse_lu.Symbolic = try .init(gpa, split.pattern, .minimum_degree);
        defer symbolic.deinit(gpa);
        const part: Symbolic = .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic } }, .split = &split };
        var numeric: Numeric = try .init(gpa, part, 1);
        defer numeric.deinit(gpa);
        const plane = try gpa.alloc(f64, split.entryCount());
        defer gpa.free(plane);
        for (plane) |*value| value.* = random.float(f64) - 0.5;
        const vectors = try gpa.alloc(f64, 3 * n);
        defer gpa.free(vectors);
        const residual, const step_taken, const want = .{ vectors[0..n], vectors[n..][0..n], vectors[2 * n ..][0..n] };
        _ = try factor(part, &numeric, .{ .jacobian = plane, .jacobian_step = &.{} }, .{}, gpa, &pool, .w4);
        try testing.expect(!numeric.singular()[0]);
        for ([_]bool{ false, true }) |moves| {
            for (residual) |*value| value.* = random.float(f64) - 0.5;
            @memset(residual[nodes..], 0);
            if (moves) residual[nodes] = 0.25;
            for (want, residual) |*entry, right| entry.* = -right;
            try solve(part, &numeric, want, gpa, &pool, .w4);
            try testing.expectEqual(moves, split.anyMoves(residual));
            if (!moves) try testing.expect(numeric.member.sparse_lu.solveStep(part.member.sparse_lu, residual, split.unknowns, step_taken, &pool));
            try step(part, &numeric, residual, step_taken, gpa, &pool, .w4);
            try testing.expectEqualSlices(u64, @ptrCast(want), @ptrCast(step_taken));
        }
    }
}
