//! Sparse LU with frozen-pattern replay, the reference direct member of
//! the linear purpose: a sparsity pattern in once (`Symbolic.init`, the
//! symbolic step, shared by every lane), then per lane batch the slot
//! values of N matrices in and each lane's factor, estimates and solves
//! out. Every lane replays the frozen structure (`replay.zig`, a
//! supernode's run at a time through the dense-front kernel, bitwise the
//! column walk); a lane
//! whose frozen pivots fail their test falls back to a fresh factor with
//! threshold partial pivoting of its own (`pivot.zig`), counted, and is
//! solved on it, also under `pivtol` where the matrix has digits all the same
//! (`strained.zig`); once no lane holds the planes' structure, they take the
//! next fresh factor's, so lanes that re-pivot alike stay lanes of one
//! SIMD replay. A lane's bytes therefore depend on its own values and the
//! pattern alone: not on the width, the workers or the other lanes. The
//! factor is real (`G` at an operating point) or complex (`G + jwC` at a
//! frequency, replayed on the order the operating point's symbolic step
//! chose), and solves with `A` or with `A^T`.
//! Cites: build brief 3 ("Gilbert-Peierls sparse LU with frozen-pattern
//! replay, symbolic work once per topology") and 4.6; ESpice `main`
//! `src/solver/sparse_lu.zig`, `lu_replay.zig`, `lane/lu.zig` and
//! `direct.zig` (replay, fall back to a full factor) at 9578555;
//! docs/ARCHITECTURE.md section 6.6; docs/DECISIONS.md, entries K1 to K6, K10, K13 and K22.
//!
//! Contents:
//! - `pub const provides`, `pub const lever`: the operator's declarations.
//! - `pub const Symbolic`, `Pivots`, `Ordering`, `Counts`, `wide_front`, `Error`: the symbolic step (`symbolic.zig`).
//! - `pub const Pivoting`: the pivot thresholds (`pivot.zig`).
//! - `pub const nested_dissection`: registered item 1, one of the symbolic step's orderings.
//! - `pub const transversal`: the zero-free diagonal, which P4's waves match equations by (`transversal.zig`).
//! - `pub const front`: the dense-front kernel, its implementations named by `front.Kernel` (`front.zig`).
//! - `pub const tile`: the supernode-panel update, a structure's tiles and the replay by them (`tile.zig`).
//! - `pub const row_lanes`: the thin factor of one circuit, its alike rows in lanes (`lanes.zig`).
//! - `pub const lane_batch`: the thin factor of a batch on the same plan (`lane_batch.zig`).
//! - `pub const relax`: relaxed supernodes, a structure amalgamated with explicit zeros (`relax.zig`).
//! - `pub const solve_forms`: replay, inverted blocks and inverse products, with a factor per lane or one shared (`solve_forms.zig`).
//! - `pub const Element`, `pub const Split`: the element a factor holds, and a complex plane (`element.zig`).
//! - `pub const allocatePlane`, `pub const freePlane`: a value plane of either element, whole.
//! - `pub fn NumericOf(comptime kind: Element) type`: the factors of one lane batch.
//!     - `pub const Plane`, `pub const Values`: its value planes.
//!     - `pub fn init(gpa: Allocator, lane_count: u32) Allocator.Error!Self`
//!     - `pub fn deinit(numeric: *Self, gpa: Allocator) void`
//!     - `pub fn pivotRatio(numeric: *const Self, lane: usize) f64`
//! - `pub const Numeric`, `pub const ComplexNumeric`: the real and the complex one.
//! - `pub const Orientation`: `A x = b` or `A^T y = b`.
//! - `pub fn factor(ordered: *const Symbolic, numeric: anytype, values: @TypeOf(numeric.*).Values, pivoting: Pivoting, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//! - `pub fn solve(numeric: anytype, rhs: @TypeOf(numeric.*).Plane, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn solveStep(numeric: *Numeric, residual: []const f64, places: []const u32, x: []f64) bool`
//! - `pub const Applied`, `pub const Inverse`: a real batch's factors as a rounding-class solve form applies them.
//! - `pub fn solveApplied(numeric: *Numeric, applied: Applied, rhs: []f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn solveShared(numeric: *const Numeric, rhs: []f64, work: []f64, lane_count: u32, pool: *exec.Pool, width: exec.Width) bool`
//! - `pub fn invert(numeric: *Numeric, structure: *const Symbolic, applied: Applied, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn solveTransposed(numeric: anytype, rhs: @TypeOf(numeric.*).Plane, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn solveLane(comptime orientation: Orientation, numeric: anytype, lane: u32, rhs: @TypeOf(numeric.*).Plane) void`
//! - `pub const refactorLanes`, `pub const solveLanes`, `pub const solveTransposedLanes`: the column walks, the oracle of
//! - `pub const refactorSupernodes`: the lane-group body the host runs, a supernode's run at a time.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const exec = @import("exec");
const groups = @import("../../groups.zig");
const symbolic_step = @import("symbolic.zig");
const pivot = @import("pivot.zig");
const resuming = @import("resume.zig");
const replay = @import("replay.zig");
const element = @import("element.zig");
const lengthOf = element.lengthOf;
const digits = @import("../digits.zig");
const strained = @import("strained.zig");
const epoch_states = @import("epoch.zig");
const crew = @import("crew.zig");
const own_factors = @import("own.zig");
const unfactored = epoch_states.unfactored;
const shared = epoch_states.shared;
const trial = epoch_states.trial;
const no_slot = epoch_states.no_slot;
const isOwn = epoch_states.isOwn;
const holdsPlaneLane = epoch_states.holdsPlaneLane;
/// Nested dissection, registered item 1: an ordering of the symbolic step for thick blocks.
pub const nested_dissection = @import("nested_dissection/root.zig");
/// The zero-free diagonal: the symbolic step's, and P4's matching of equations to unknowns.
pub const transversal = @import("transversal.zig");
/// The solve forms of a factor: replay, inverted blocks, inverse products.
pub const solve_forms = @import("solve_forms.zig");
/// The dense-front kernel and its implementations.
pub const front = @import("front.zig");
/// The supernode-panel update: a structure's tiles and the replay by them.
pub const tile = @import("tile.zig");
/// The thin factor of one circuit, its alike rows in lanes.
pub const row_lanes = @import("lanes.zig");
/// The thin factor of a batch on the same plan, circuits side by side.
pub const lane_batch = @import("lane_batch.zig");
/// Relaxed supernodes: a structure amalgamated, with explicit zeros.
pub const relax = @import("relax.zig");
const Lanes = core.lanes.Lanes;

/// R5 (`solveTransposed`, the transpose on the same factors) and R6
/// (`ComplexNumeric`, `G + jwC` on the frozen pattern); not R9: it needs
/// the assembled matrix.
pub const provides: core.requirements.Set = .initMany(&.{ .adjoint_solves, .complex_solves });

/// The reference path of the linear purpose: every other direct solver is
/// classed against it.
pub const lever: core.LeverClass = .exact;

/// The frozen structure every lane replays.
pub const Symbolic = symbolic_step.Symbolic;
/// A pattern's frozen pivot sequence, before any structure is built on it.
pub const Pivots = symbolic_step.Pivots;
/// How the columns are ordered.
pub const Ordering = symbolic_step.Ordering;
/// What one refactor stores and costs.
pub const Counts = symbolic_step.Counts;
/// The order from which a front counts as wide.
pub const wide_front = symbolic_step.wide_front;
/// Why a pattern has no symbolic factor.
pub const Error = symbolic_step.Error;
/// The two pivot thresholds of the accuracy set.
pub const Pivoting = pivot.Pivoting;
/// The replay of one group of lanes on the frozen structure.
pub const refactorLanes = replay.refactorLanes;
/// The solve of one group of lanes on a replay's planes, which the codegen probe pins.
pub const solveLanes = replay.solveLanes;
/// The replay of one group of lanes a supernode's run at a time, bitwise `refactorLanes`: the host's.
pub const refactorSupernodes = replay.refactorSupernodes;
/// The transposed solve of one group of lanes on a replay's planes.
pub const solveTransposedLanes = replay.solveTransposedLanes;
/// What one entry of a factor is: real or complex.
pub const Element = element.Kind;
/// A complex value plane: its real and imaginary parts, each a real plane's layout.
pub const Split = element.Split;
/// A value plane of a factor's element, allocated whole.
pub const allocatePlane = element.allocate;
/// Frees a plane `allocatePlane` made.
pub const freePlane = element.free;

/// How a real batch's factors are applied to right-hand sides: replay, or
/// a rounding-class form (`solve_forms`) with its schedule and inverted planes.
pub const Applied = union(solve_forms.Form) {
    replay,
    inverted_blocks: Inverse,
    inverse_products: Inverse,
};

/// The planes `invert` writes for a rounding-class form, each at the
/// batch's lane count, and the schedule they follow: the blocks' inverted
/// triangles in `lower` and `upper` (`diagonal` unused), or the
/// partitioned inverses on L's and U's patterns and U's inverse diagonal.
pub const Inverse = struct {
    schedule: *const solve_forms.Schedule,
    lower: []f64,
    upper: []f64,
    diagonal: []f64,
};

/// The factors of a lane batch of real matrices: `G` at operating points.
pub const Numeric = NumericOf(.real);
/// The factors of a lane batch of complex matrices: `G + jwC` at frequencies.
pub const ComplexNumeric = NumericOf(.complex);

/// Which system a solve solves: `A x = b` or `A^T y = b`.
pub const Orientation = enum { direct, transposed };

/// The width of a tile on this target, in doubles.
const tile_width = front.tileWidth(f64);
/// A structure's tiles at that width, and the workers that replay them.
const Tiles = crew.Crew(tile_width);

/// Where a fresh factor goes when its sequence is not the planes': its
/// structure seats them (`seat`), or it keeps a slot of `own` (`keep`).
const Placement = enum { seat, keep };

/// The structure a batch's planes hold, and whose it is.
const Seat = union(enum) {
    /// No lane has factored: the planes are not allocated.
    none,
    /// The symbolic step's own order (the caller's), every preferred row kept.
    borrowed: *const Symbolic,
    /// The order the first lane's fresh factor chose, owned by the batch.
    owned: Symbolic,
};

/// The factors of one lane batch and what they report per lane, real or
/// complex as `kind` says. Each lane keeps the pivot sequence its own first
/// factor chose until a replay of it fails; the planes hold one structure
/// (the seat: the symbolic step's own, or the first fresh factor's) for
/// every lane that chose it, and a lane that chose another keeps its own
/// factor in `own`. Where a lane's factor lives changes no bit of it.
pub fn NumericOf(comptime kind: element.Kind) type {
    return struct {
        lane_count: u32,
        /// The structure the planes hold; `.none` until a lane has factored.
        seat: Seat = .none,
        /// L, U, the pivots and the work plane of every lane on the seat's structure.
        lower: Plane = empty,
        upper: Plane = empty,
        diagonal: Plane = empty,
        work: Plane = empty,
        /// Per lane: the largest over the smallest pivot magnitude, a lower
        /// bound of U's 2-norm condition number.
        condition: []f64,
        /// Per lane: the largest magnitude in U over the largest in A. Both are infinite on a singular lane.
        growth: []f64,
        /// Per lane: whether the lane has no usable factor.
        singular: []bool,
        /// Per lane: `unfactored`, `shared` (on the planes), or the slot of `own`
        /// holding its factor; `trial` only inside `factor`.
        epoch_of_lane: []u32,
        /// Per lane: the slot of `own` it was first given, or `no_slot`. It
        /// keeps the slot wherever its factor lives, and takes no second.
        slot_of_lane: []u32,
        /// The factors of lanes whose pivot sequence is not the planes'.
        own: std.ArrayList(pivot.Factor(kind)) = .empty,
        /// Whether a fresh factor's structure may seat the planes when no
        /// lane holds them. Off where the caller runs lanes on the order's
        /// own structure differently (a solve form, `direct.zig`): a lane's
        /// arithmetic would then follow what the other lanes pivoted on.
        reseats: bool = true,
        /// Where the planes' sequence left the rows its columns wanted: none
        /// for the order's own, else those of the fresh factor seated (K23).
        deviations: []pivot.Deviation = &.{},
        /// Fresh pivoted factors taken because a lane's replay failed its pivot check.
        fallback_count: u64 = 0,
        /// The seat's tiles, for a batch of one real lane on a thick
        /// structure (`tile.zig`, K24): its replays go tile by tile, on several workers where the pool has them.
        tiles: ?Tiles = null,
        /// Per lane: the unknown whose pivot was at or under `pivtol` in the
        /// last factor, which then has digits all the same (`strained.zig`,
        /// K26); `digits.none` for every other lane.
        small_unknown: []u32,
        /// Per lane: the last such unknown of any factor since `init`.
        small_ever: []u32,

        const Self = @This();
        /// A value plane of this factor's element.
        pub const Plane = element.Plane(kind);
        /// The matrix values it factors, `values[laneIndex(slot, lane, lane_count)]`.
        pub const Values = element.ConstPlane(kind);
        const empty: Plane = switch (kind) {
            .real => &.{},
            .complex => .{ .re = &.{}, .im = &.{} },
        };

        /// Allocates the per-lane arrays of `lane_count` lanes; the planes
        /// come with the first `factor`. Caller owns the result and must
        /// `deinit` it with `gpa`.
        /// Asserts that `lane_count >= 1`.
        pub fn init(gpa: Allocator, lane_count: u32) Allocator.Error!Self {
            assert(lane_count >= 1);
            const estimates = try gpa.alloc(f64, 2 * @as(usize, lane_count));
            errdefer gpa.free(estimates);
            const singular = try gpa.alloc(bool, lane_count);
            errdefer gpa.free(singular);
            const lanes: usize = lane_count;
            const words = try gpa.alloc(u32, 4 * lanes);
            @memset(singular, true);
            @memset(words[0..lanes], unfactored);
            @memset(words[lanes..][0..lanes], no_slot);
            @memset(words[2 * lanes ..], digits.none);
            return .{
                .lane_count = lane_count,
                .condition = estimates[0..lane_count],
                .growth = estimates[lane_count..],
                .singular = singular,
                .epoch_of_lane = words[0..lanes],
                .slot_of_lane = words[lanes..][0..lanes],
                .small_unknown = words[2 * lanes ..][0..lanes],
                .small_ever = words[3 * lanes ..],
            };
        }

        /// Frees the planes, an owned structure and every own factor with
        /// the `gpa` that allocated them. A borrowed structure is not read.
        pub fn deinit(numeric: *Self, gpa: Allocator) void {
            for (numeric.own.items) |*fresh| fresh.deinit(gpa);
            numeric.own.deinit(gpa);
            freePlanes(numeric, gpa);
            gpa.free(numeric.condition.ptr[0 .. 2 * @as(usize, numeric.lane_count)]);
            gpa.free(numeric.singular);
            gpa.free(numeric.epoch_of_lane.ptr[0 .. 4 * @as(usize, numeric.lane_count)]);
            numeric.* = undefined;
        }

        /// The structure the planes hold, or null before any lane has
        /// factored. A borrowed one is the `ordered` of the last `factor`,
        /// valid while that symbolic step lives.
        pub fn structure(numeric: *const Self) ?*const Symbolic {
            return switch (numeric.seat) {
                .none => null,
                .borrowed => |borrowed| borrowed,
                .owned => |*owned| owned,
            };
        }

        /// Lane `lane`'s largest pivot over its smallest in its last factor, one that was left for another row among them (`resuming.Replayed.pivotRatio`).
        pub fn pivotRatio(numeric: *const Self, lane: usize) f64 {
            // Outside of `factor` that is its last, which held.
            const replayed = failedReplay(numeric, @intCast(lane), true) orelse return std.math.inf(f64);
            return if (replayed.deviations.len == 0) numeric.condition[lane] else replayed.pivotRatio();
        }
    };
}

/// Factors the `lane_count` matrices whose slot values `values` holds
/// (`values[laneIndex(slot, lane, lane_count)]`, real or complex as `numeric` is),
/// on the pattern and order of `ordered` (the symbolic step's), which must
/// be the same for every `factor` of `numeric` and outlive its every later
/// `factor` and `solve` (the planes may borrow its structure). A batch
/// whose planes hold no structure yet seats `ordered`'s. The lanes on the
/// planes replay there on the pool at `width`, every other lane its own;
/// a lane with no factor yet replays on the planes on trial (K10, K13,
/// K23), where a pass makes it the lane's own fresh factor bit for bit. A
/// lane whose replay of its own sequence fails falls back, which
/// `fallback_count` counts. When no lane holds the planes after that, the
/// first lane in lane order that needs a factor seats its fresh factor's
/// structure and the others replay there on trial (K22, K23); a lane
/// still without one takes a fresh pivoted factor of its own, on the
/// planes when its sequence is theirs. A lane with no factor is
/// `singular`. Returns the multiply-add pairs done, the planes' counted for
/// the lanes on them. Allocates for a fresh factor and for the planes of
/// each structure seated. Errors: `OutOfMemory`, after which no lane's
/// factor is to be used.
/// Asserts that `values` holds every slot at the batch's lane count.
pub fn factor(ordered: *const Symbolic, numeric: anytype, values: @TypeOf(numeric.*).Values, pivoting: Pivoting, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
    const lanes = numeric.lane_count;
    assert(lengthOf(values) == ordered.step_of_slot.len * lanes);
    if (numeric.seat == .none) {
        try allocatePlanes(numeric, gpa, ordered);
        numeric.seat = .{ .borrowed = ordered };
    }
    if (numeric.seat == .borrowed) assert(numeric.seat.borrowed == ordered);
    // A lane left on trial by an error has no factor.
    errdefer for (numeric.epoch_of_lane) |*epoch| {
        if (epoch.* == trial) epoch.* = unfactored;
    };
    if (admitsTrials(numeric)) {
        for (numeric.epoch_of_lane) |*epoch| {
            if (epoch.* == unfactored) epoch.* = trial;
        }
    }
    var pairs = replayPlanes(numeric, values, pivoting, pool, width) + own_factors.replayEach(numeric, values, pivoting);
    for (numeric.epoch_of_lane, numeric.singular) |epoch, singular| {
        numeric.fallback_count += @intFromBool(singular and epoch != unfactored and epoch != trial);
    }
    // Lanes below `rest` need nothing more.
    var rest: usize = 0;
    // Whether the planes still hold the replay of every lane that ran on them.
    var replayed = true;
    if (numeric.reseats and !holdsPlanes(numeric)) {
        rest = lanes;
        for (0..lanes) |lane| {
            if (!numeric.singular[lane]) continue;
            pairs += try freshFactor(ordered, numeric, values, pivoting, gpa, @intCast(lane), .seat, true);
            // Nor does a lane under `pivtol` seat the planes: it stands in its own slot.
            if (numeric.singular[lane] or isOwn(numeric.epoch_of_lane[lane])) continue;
            rest = lane + 1;
            break;
        }
        replayed = rest == lanes or admitsTrials(numeric);
        if (rest < lanes and admitsTrials(numeric)) {
            for (numeric.epoch_of_lane[rest..], numeric.singular[rest..]) |*epoch, singular| {
                if (singular) epoch.* = trial;
            }
            pairs += replayPlanes(numeric, values, pivoting, pool, width);
        }
    }
    for (rest..lanes) |lane| {
        if (numeric.singular[lane]) pairs += try freshFactor(ordered, numeric, values, pivoting, gpa, @intCast(lane), .keep, replayed);
    }
    for (numeric.epoch_of_lane) |*epoch| {
        if (epoch.* == trial) epoch.* = shared;
    }
    return pairs;
}

/// Solves `A x = rhs` in place for every lane with the factors of the last
/// `factor`: `rhs[laneIndex(row, lane, lane_count)]` becomes `x`, real or complex as
/// `numeric` is. A singular lane's result is meaningless. Allocates nothing.
/// Asserts that `rhs` holds `n` entries at the batch's lane count.
pub fn solve(numeric: anytype, rhs: @TypeOf(numeric.*).Plane, pool: *exec.Pool, width: exec.Width) void {
    solveWith(.direct, numeric, .replay, rhs, pool, width);
}

/// `solve` of the right-hand side `-residual` for a batch of one real lane, its vectors read and written in place
/// (`replay.solveStep`), or false, and nothing is done: its factor does not lie on the planes. Allocates nothing.
pub fn solveStep(numeric: *Numeric, residual: []const f64, places: []const u32, x: []f64) bool {
    if (numeric.lane_count != 1 or !holdsPlaneLane(numeric.epoch_of_lane)) return false;
    replay.solveStep(numeric.structure().?.*, .{ .lower = numeric.lower, .upper = numeric.upper, .diagonal = numeric.diagonal, .work = numeric.work }, residual, places, x);
    return true;
}

/// Solves `A x = rhs` in place for every lane of a real batch as `applied`
/// says: the lanes on the planes by its form (`invert` must have run on
/// this factor), every lane on its own factor by replay. Under `.replay`
/// it is `solve`. Allocates nothing.
/// Asserts that `rhs` holds `n` entries at the batch's lane count.
pub fn solveApplied(numeric: *Numeric, applied: Applied, rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
    solveWith(.direct, numeric, applied, rhs, pool, width);
}

/// Solves `A x = rhs` in place for each of `lane_count` right-hand sides
/// with the one factor of the single-lane batch `numeric`: B4's shared
/// nominal factor (request 19), the replay's sums with one factor value
/// feeding every lane (`solve_forms.Ownership.shared`), so each lane's
/// bits are a single-lane solve's of its own right-hand side. `work` is
/// scratch of `n` entries per lane. Returns false, `rhs` untouched, when
/// the lane is singular or holds a factor of its own, off the planes.
/// Allocates nothing.
/// Asserts a single-lane batch and the sizes of `rhs` and `work`.
pub fn solveShared(numeric: *const Numeric, rhs: []f64, work: []f64, lane_count: u32, pool: *exec.Pool, width: exec.Width) bool {
    assert(numeric.lane_count == 1);
    assert(rhs.len == work.len);
    if (numeric.singular[0] or numeric.epoch_of_lane[0] != shared) return false;
    const structure = numeric.structure().?;
    assert(rhs.len == @as(usize, structure.n) * lane_count);
    const Context = struct { structure: *const Symbolic, numeric: *const Numeric, rhs: []f64, work: []f64, lane_count: u32 };
    const context: Context = .{ .structure = structure, .numeric = numeric, .rhs = rhs, .work = work, .lane_count = lane_count };
    groups.run(pool, width, lane_count, &context, struct {
        fn group(comptime F: type, shared_context: *const Context, first: usize) void {
            const one = shared_context.numeric;
            const planes = .{ .lower = one.lower, .upper = one.upper, .diagonal = one.diagonal, .work = shared_context.work };
            solve_forms.solveReplay(F, .shared, shared_context.structure, planes, shared_context.rhs, shared_context.lane_count, first);
        }
    }.group);
    return true;
}

/// Writes the inverted planes of `applied`'s form for every lane on the
/// planes of a real batch (`solve_forms.invertBlocks` or
/// `invertProducts`): what `solveApplied` reads, once per factor. A lane on
/// its own factor gets garbage there and is never read from it. Nothing
/// to do under `.replay`. Allocates nothing.
/// Asserts that the planes hold the structure the schedule was built for.
pub fn invert(numeric: *Numeric, structure: *const Symbolic, applied: Applied, pool: *exec.Pool, width: exec.Width) void {
    if (applied == .replay) return;
    assert(numeric.structure() == structure);
    const Context = struct { numeric: *Numeric, structure: *const Symbolic, applied: Applied };
    groups.run(pool, width, numeric.lane_count, &Context{ .numeric = numeric, .structure = structure, .applied = applied }, struct {
        fn group(comptime F: type, context: *const Context, first: usize) void {
            const batch = context.numeric;
            switch (context.applied) {
                .replay => unreachable,
                .inverted_blocks => |inverse| solve_forms.invertBlocks(F, inverse.schedule, context.structure, batch, inverse, batch.lane_count, first),
                .inverse_products => |inverse| solve_forms.invertProducts(F, inverse.schedule, context.structure, batch, inverse, batch.lane_count, first),
            }
        }
    }.group);
}

/// Solves `A^T y = rhs` in place for every lane with the factors of the
/// last `factor` (R5): the plain transpose of a complex `A`, never its
/// conjugate. `rhs[laneIndex(row, lane, lane_count)]` becomes `y`. A singular
/// lane's result is meaningless. Allocates nothing.
/// Asserts that `rhs` holds `n` entries at the batch's lane count.
pub fn solveTransposed(numeric: anytype, rhs: @TypeOf(numeric.*).Plane, pool: *exec.Pool, width: exec.Width) void {
    solveWith(.transposed, numeric, .replay, rhs, pool, width);
}

/// `solve` or `solveTransposed` of lane `lane` alone, the others' entries of `rhs` untouched: for a march, whose next
/// lane's right-hand side holds this one's answer. The lane's bytes are those of the whole batch's solve. Allocates nothing.
/// A lane without a factor (`numeric.singular`) keeps its right-hand side: a preconditioner may live with that, nobody else.
/// Asserts that `rhs` holds `n` entries at the batch's lane count.
pub fn solveLane(comptime orientation: Orientation, numeric: anytype, lane: u32, rhs: @TypeOf(numeric.*).Plane) void {
    const F = Lanes(f64, 1);
    const One = element.Of(F, @TypeOf(numeric.*).Plane);
    const lanes: usize = numeric.lane_count;
    assert(lane < lanes);
    assert(lengthOf(rhs) % lanes == 0);
    const n = lengthOf(rhs) / lanes;
    const epoch = numeric.epoch_of_lane[lane];
    if (epoch == unfactored) return;
    if (epoch == shared) {
        const planes = .{ .lower = numeric.lower, .upper = numeric.upper, .diagonal = numeric.diagonal, .work = numeric.work };
        return orientedLanes(orientation, F, numeric.structure().?, planes, rhs, n, lanes, lane);
    }
    const own = &numeric.own.items[epoch];
    const right_hand_side = element.range(own.work, n, 2 * n);
    for (0..n) |row| One.store(right_hand_side, row, One.load(rhs, laneIndex(row, lane, lanes)));
    const planes = .{ .lower = own.lower, .upper = own.upper, .diagonal = own.diagonal, .work = element.range(own.work, 0, n) };
    orientedLanes(orientation, F, &own.symbolic, planes, right_hand_side, n, 1, 0);
    for (0..n) |row| One.store(rhs, laneIndex(row, lane, lanes), One.load(right_hand_side, row));
}

comptime {
    assert(shared != unfactored);
}

// ---- private ----

inline fn orientedLanes(comptime orientation: Orientation, comptime F: type, structure: *const Symbolic, planes: anytype, right_hand_sides: anytype, count: usize, lane_count: usize, first: usize) void {
    switch (orientation) {
        .direct => @call(.always_inline, replay.solveLanes, .{ F, structure.*, planes, right_hand_sides, count, lane_count, first }),
        .transposed => replay.solveTransposedLanes(F, structure, planes, right_hand_sides, count, lane_count, first),
    }
}

/// The solve of `orientation` for every lane: the lanes on the planes as
/// groups at `width`, a group with none of them skipped, then each lane on
/// its own factor at width 1.
fn solveWith(comptime orientation: Orientation, numeric: anytype, applied: Applied, rhs: @TypeOf(numeric.*).Plane, pool: *exec.Pool, width: exec.Width) void {
    const Batch = @TypeOf(numeric.*);
    const One = element.Of(Lanes(f64, 1), Batch.Plane);
    const lanes: usize = numeric.lane_count;
    assert(lengthOf(rhs) % lanes == 0);
    const n = lengthOf(rhs) / lanes;
    // The planes' solve overwrites every lane, so a lane on its own factor
    // keeps its right-hand side first.
    for (numeric.epoch_of_lane, 0..) |epoch, lane| {
        if (epoch == unfactored or epoch == shared) continue;
        const copy = element.range(numeric.own.items[epoch].work, n, 2 * n);
        for (0..n) |row| One.store(copy, row, One.load(rhs, laneIndex(row, lane, lanes)));
    }
    if (numeric.structure()) |structure| {
        assert(structure.n == n);
        const Context = struct { structure: *const Symbolic, numeric: *const Batch, rhs: Batch.Plane, applied: Applied };
        const context: Context = .{ .structure = structure, .numeric = numeric, .rhs = rhs, .applied = applied };
        groups.run(pool, width, numeric.lane_count, &context, struct {
            fn group(comptime F: type, shared_context: *const Context, first: usize) void {
                const batch = shared_context.numeric;
                const count = batch.lane_count;
                if (!holdsPlaneLane(batch.epoch_of_lane[first..][0..F.width])) return;
                // A rounding-class form only on a real batch's direct solve (`solveApplied`).
                // A copy's slices stay in registers, and a circuit alone needs no lane arithmetic: 0.7 of the time.
                const planes = .{ .lower = batch.lower, .upper = batch.upper, .diagonal = batch.diagonal, .work = batch.work };
                switch (shared_context.applied) {
                    .replay => if (F.width == 1 and count == 1)
                        orientedLanes(orientation, F, shared_context.structure, planes, shared_context.rhs, shared_context.structure.n, 1, 0)
                    else
                        orientedLanes(orientation, F, shared_context.structure, planes, shared_context.rhs, shared_context.structure.n, count, first),
                    .inverted_blocks => |inverse| if (comptime Batch == Numeric and orientation == .direct)
                        solve_forms.solveBlocks(F, .per_lane, inverse.schedule, shared_context.structure, batch, inverse, shared_context.rhs, count, first)
                    else
                        unreachable,
                    .inverse_products => |inverse| if (comptime Batch == Numeric and orientation == .direct)
                        solve_forms.solveProducts(F, .per_lane, inverse.schedule, shared_context.structure, batch, inverse, shared_context.rhs, count, first)
                    else
                        unreachable,
                }
            }
        }.group);
    }
    for (numeric.epoch_of_lane, 0..) |epoch, lane| {
        if (epoch == unfactored or epoch == shared) continue;
        const own = &numeric.own.items[epoch];
        const right_hand_side = element.range(own.work, n, 2 * n);
        const planes = .{ .lower = own.lower, .upper = own.upper, .diagonal = own.diagonal, .work = element.range(own.work, 0, n) };
        orientedLanes(orientation, Lanes(f64, 1), &own.symbolic, planes, right_hand_side, n, 1, 0);
        for (0..n) |row| One.store(rhs, laneIndex(row, lane, lanes), One.load(right_hand_side, row));
    }
}

/// The lanes on the planes (and on trial) replayed there as groups at
/// `width`, a group with none of them skipped; each such lane's singular
/// flag set by its replay, and a real lane on trial also by `trialHolds`.
/// Returns the pairs done, the planes' for each lane on them.
fn replayPlanes(numeric: anytype, values: @TypeOf(numeric.*).Values, pivoting: Pivoting, pool: *exec.Pool, width: exec.Width) u64 {
    const Batch = @TypeOf(numeric.*);
    const structure = numeric.structure().?;
    const Context = struct { structure: *const Symbolic, numeric: *Batch, values: Batch.Values, pivoting: Pivoting, pool: *exec.Pool };
    const context: Context = .{ .structure = structure, .numeric = numeric, .values = values, .pivoting = pivoting, .pool = pool };
    groups.run(pool, width, numeric.lane_count, &context, struct {
        fn group(comptime F: type, shared_context: *const Context, first: usize) void {
            const batch = shared_context.numeric;
            if (!holdsPlaneLane(batch.epoch_of_lane[first..][0..F.width])) return;
            const tables = shared_context.structure;
            const thresholds = shared_context.pivoting;
            const planes = .{ .lower = batch.lower, .upper = batch.upper, .diagonal = batch.diagonal, .work = batch.work };
            // The replay writes every lane's estimates; a lane off the planes keeps its own.
            const condition = batch.condition[first..][0..F.width].*;
            const growth = batch.growth[first..][0..F.width].*;
            const failed: F.Mask = failed: {
                // One real lane with tiles replays tile by tile (K24). It is one chunk, which the pool's caller runs itself: the workers are free.
                if (comptime F.width == 1 and element.kindOf(Batch.Plane) == .real) if (batch.tiles) |*tiles| {
                    assert(batch.lane_count == 1);
                    break :failed tiles.refactor(tables, shared_context.values, planes, batch.condition, batch.growth, thresholds.relative, thresholds.absolute, shared_context.pool);
                };
                break :failed if (own_factors.bySupernodes(tables))
                    replay.refactorSupernodes(F, tables, shared_context.values, batch, batch.condition, batch.growth, tables.n, batch.lane_count, first, thresholds.relative, thresholds.absolute)
                else if (F.width == 1 and batch.lane_count == 1)
                    @call(.always_inline, replay.refactorLanes, .{ F, tables.*, shared_context.values, planes, batch.condition, batch.growth, tables.n, 1, 0, thresholds.relative, thresholds.absolute })
                else
                    replay.refactorLanes(F, tables, shared_context.values, batch, batch.condition, batch.growth, tables.n, batch.lane_count, first, thresholds.relative, thresholds.absolute);
            };
            var lanes_failed: [F.width]bool = @splat(false);
            var mask = F.each(failed);
            while (mask.next()) |lane| lanes_failed[lane] = true;
            for (batch.epoch_of_lane[first..][0..F.width], batch.singular[first..][0..F.width], lanes_failed, condition, growth, first..) |epoch, *flag, lane_failed, kept_condition, kept_growth, lane| {
                if (epoch != shared and epoch != trial) {
                    batch.condition[lane] = kept_condition;
                    batch.growth[lane] = kept_growth;
                    continue;
                }
                flag.* = lane_failed;
                if (comptime element.kindOf(Batch.Plane) == .real) {
                    if (epoch == trial and !lane_failed) flag.* = !trialHolds(batch, thresholds.relative, lane);
                }
            }
        }
    }.group);
    return structure.counts.pairs * epoch_states.planeLaneCount(numeric.epoch_of_lane);
}

/// Whether lane `lane`'s replay on the planes, which passed its pivot
/// check, is also the fresh factor of its values (K23). Where the planes'
/// sequence keeps the row a column wanted, the check is the fresh factor's
/// own keep test (K10); a step that left it must hold as
/// `resuming.Replayed.deviationHolds` reads it off L. A refusal only costs
/// the lane a fresh factor.
fn trialHolds(numeric: *const Numeric, relative: f64, lane: usize) bool {
    const replayed = planesReplay(numeric, lane);
    for (numeric.deviations) |deviation| if (!replayed.deviationHolds(deviation, relative)) return false;
    return true;
}

/// Lane `lane`'s replay on the planes, as the last `replayPlanes` left it.
fn planesReplay(numeric: anytype, lane: usize) resuming.Replayed(element.kindOf(@TypeOf(numeric.*).Plane)) {
    assert(lane < numeric.lane_count);
    return .{
        .structure = numeric.structure().?,
        .lower = numeric.lower,
        .upper = numeric.upper,
        .diagonal = numeric.diagonal,
        .lane = @intCast(lane),
        .lane_count = numeric.lane_count,
        .deviations = numeric.deviations,
    };
}

/// Lane `lane`'s failed replay of the values being factored: in its own
/// slot, or on the planes while they still hold it (`on_planes`). Null for
/// a lane that had no sequence to replay.
fn failedReplay(numeric: anytype, lane: u32, on_planes: bool) ?resuming.Replayed(element.kindOf(@TypeOf(numeric.*).Plane)) {
    const epoch = numeric.epoch_of_lane[lane];
    if (epoch == unfactored) return null;
    if (epoch == shared or epoch == trial) return if (on_planes) planesReplay(numeric, lane) else null;
    const own = &numeric.own.items[epoch];
    return .{
        .structure = &own.symbolic,
        .lower = own.lower,
        .upper = own.upper,
        .diagonal = own.diagonal,
        .lane = 0,
        .lane_count = 1,
        .deviations = own.deviations,
    };
}

/// A fresh pivoted factor of lane `lane`, and where it now lives. A lane
/// whose pivots are the planes' goes on the planes with its values, which
/// are bitwise what a replay of its sequence writes (K10). Otherwise, as
/// `placement` says, its structure seats the planes and the lane goes on
/// them, or the lane keeps the factor in its slot of `own`. A singular
/// lane is marked, its estimates are infinite, and it keeps no factor and no
/// sequence; its slot, if it has one, waits for its next factor. The steps its failed replay shares
/// with it are taken from there; `on_planes` says whether the planes still
/// hold it. Returns the multiply-add pairs done.
fn freshFactor(ordered: *const Symbolic, numeric: anytype, values: @TypeOf(numeric.*).Values, pivoting: Pivoting, gpa: Allocator, lane: u32, placement: Placement, on_planes: bool) Allocator.Error!u64 {
    const lanes = numeric.lane_count;
    numeric.small_unknown[lane] = digits.none;
    var fresh = pivot.factor(gpa, ordered, values, lane, lanes, pivoting, failedReplay(numeric, lane, on_planes)) catch |err| switch (err) {
        error.Singular => {
            if (try strained.factor(gpa, ordered, values, lane, lanes, pivoting)) |under| {
                numeric.singular[lane] = false;
                numeric.condition[lane] = under.condition;
                numeric.growth[lane] = under.growth;
                numeric.small_unknown[lane] = strained.unknownUnder(&under, pivoting.absolute);
                numeric.small_ever[lane] = numeric.small_unknown[lane];
                const pairs = under.pairs;
                try own_factors.keep(numeric, gpa, lane, under);
                return pairs;
            }
            // It starts afresh next time wherever its last factor lay: the planes may be
            // seated anew before then, so no lane could keep a sequence it had there.
            numeric.singular[lane] = true;
            numeric.epoch_of_lane[lane] = unfactored;
            numeric.condition[lane] = std.math.inf(f64);
            numeric.growth[lane] = std.math.inf(f64);
            return 0;
        },
        error.OutOfMemory => return error.OutOfMemory,
    };
    const pairs = fresh.pairs;
    numeric.singular[lane] = false;
    numeric.condition[lane] = fresh.condition;
    numeric.growth[lane] = fresh.growth;
    if (std.mem.eql(u32, numeric.structure().?.step_of_row, fresh.symbolic.step_of_row)) {
        placeOnPlanes(numeric, &fresh, lane);
        fresh.deinit(gpa);
        numeric.epoch_of_lane[lane] = shared;
        return pairs;
    }
    switch (placement) {
        .seat => {
            errdefer fresh.deinit(gpa);
            freePlanes(numeric, gpa);
            try allocatePlanes(numeric, gpa, &fresh.symbolic);
            placeOnPlanes(numeric, &fresh, lane);
            numeric.deviations = fresh.deviations;
            fresh.deviations = &.{};
            numeric.seat = .{ .owned = fresh.intoSymbolic(gpa) };
            numeric.epoch_of_lane[lane] = shared;
        },
        .keep => try own_factors.keep(numeric, gpa, lane, fresh),
    }
    return pairs;
}

/// Writes `fresh`'s L, U and pivots into lane `lane` of the planes, whose
/// structure must be `fresh`'s own.
fn placeOnPlanes(numeric: anytype, fresh: anytype, lane: u32) void {
    const One = element.Of(Lanes(f64, 1), @TypeOf(numeric.*).Plane);
    const lanes = numeric.lane_count;
    assert(lengthOf(numeric.lower) == lengthOf(fresh.lower) * lanes);
    assert(lengthOf(numeric.upper) == lengthOf(fresh.upper) * lanes);
    inline for (.{ "lower", "upper", "diagonal" }) |name| {
        const from = @field(fresh, name);
        const to = @field(numeric, name);
        for (0..lengthOf(from)) |entry| One.store(to, laneIndex(entry, lane, lanes), One.load(from, entry));
    }
}

/// Whether a lane on the planes or on trial passed its replay there.
fn holdsPlanes(numeric: anytype) bool {
    for (numeric.epoch_of_lane, numeric.singular) |epoch, singular| {
        if ((epoch == shared or epoch == trial) and !singular) return true;
    }
    return false;
}

/// Whether a lane with no factor may replay on the planes on trial: always
/// on the order's own sequence; on a sequence that left a wanted row, only
/// where `trialHolds` reads the choice off a real factor.
fn admitsTrials(numeric: anytype) bool {
    return numeric.deviations.len == 0 or comptime element.kindOf(@TypeOf(numeric.*).Plane) == .real;
}

/// Allocates the planes of every lane on `structure`, and for one real
/// lane on a structure where tiles pay (`tile.pays`) its tiles.
fn allocatePlanes(numeric: anytype, gpa: Allocator, structure: *const Symbolic) Allocator.Error!void {
    const kind = comptime element.kindOf(@TypeOf(numeric.*).Plane);
    assert(numeric.seat == .none);
    assert(numeric.tiles == null);
    const lanes: usize = numeric.lane_count;
    const n: usize = structure.n;
    const lower = try element.allocate(gpa, kind, structure.lower_steps.len * lanes);
    errdefer element.free(gpa, lower);
    const upper = try element.allocate(gpa, kind, structure.upper_steps.len * lanes);
    errdefer element.free(gpa, upper);
    const diagonal = try element.allocate(gpa, kind, n * lanes);
    errdefer element.free(gpa, diagonal);
    const work = try element.allocate(gpa, kind, n * lanes);
    errdefer element.free(gpa, work);
    if (kind == .real and lanes == 1) numeric.tiles = try .init(gpa, structure);
    numeric.lower = lower;
    numeric.upper = upper;
    numeric.diagonal = diagonal;
    numeric.work = work;
}

/// Frees the planes and an owned structure; the seat is `.none` after.
fn freePlanes(numeric: anytype, gpa: Allocator) void {
    switch (numeric.seat) {
        .none => return,
        .borrowed => {},
        .owned => |*owned| owned.deinit(gpa),
    }
    inline for (.{ numeric.lower, numeric.upper, numeric.diagonal, numeric.work }) |plane| element.free(gpa, plane);
    if (numeric.tiles) |*tiles| tiles.deinit(gpa);
    numeric.tiles = null;
    gpa.free(numeric.deviations);
    numeric.deviations = &.{};
    numeric.seat = .none;
    assert(numeric.structure() == null);
}


// ---- tests ----

test {
    _ = symbolic_step;
    _ = pivot;
    _ = replay;
    _ = element;
    _ = @import("minimum_degree.zig");
    _ = crew;
    _ = @import("numbering.zig");
    _ = @import("independent_sets.zig");
    _ = @import("resume.zig");
    _ = @import("transversal.zig");
    _ = @import("pairs.zig");
    _ = nested_dissection;
    _ = solve_forms;
    _ = tile;
    _ = relax;
    _ = @import("etree.zig");
    _ = epoch_states;
    _ = row_lanes;
    _ = lane_batch;
}

const testing = std.testing;
const dense_lu = @import("../dense_lu.zig");
const UnknownId = core.UnknownId;

/// A random system shaped as modified nodal analysis, with a dense copy
/// for the oracles: `nodes` node unknowns joined by conductances over six
/// decades (each diagonal their sum plus a shunt to ground), a
/// transconductance off the symmetric pattern now and then, structural
/// entries whose value is zero, and `branches` voltage-source branches,
/// branch `k` with a unit incidence on node `k` and maybe on one node past
/// the branches, and no diagonal of its own. The sources form a forest, so
/// the system is nonsingular.
const System = struct {
    n: u32,
    /// `dense[row * n + column]`, zero off the pattern.
    dense: []f64,
    assembly: core.pattern.Assembly,

    fn init(gpa: Allocator, random: std.Random, nodes: u32, branches: u32) !System {
        assert(branches < nodes);
        const n = nodes + branches;
        const dense = try gpa.alloc(f64, n * n);
        errdefer gpa.free(dense);
        const present = try gpa.alloc(bool, n * n);
        defer gpa.free(present);
        @memset(dense, 0);
        @memset(present, false);
        for (0..nodes) |a| for (a + 1..nodes) |b| {
            if (random.float(f64) > 0.2) continue;
            const g = std.math.pow(f64, 10, random.float(f64) * 6 - 3);
            dense[a * n + a] += g;
            dense[b * n + b] += g;
            dense[a * n + b] -= g;
            dense[b * n + a] -= g;
            for ([_]usize{ a * n + a, b * n + b, a * n + b, b * n + a }) |at| present[at] = true;
        };
        for (0..nodes) |a| {
            dense[a * n + a] += 1e-3;
            present[a * n + a] = true;
            const other = random.uintLessThan(u32, nodes);
            if (other != a and random.float(f64) < 0.2) {
                dense[a * n + other] += (random.float(f64) - 0.5) * 1e-3;
                present[a * n + other] = true;
            }
            if (random.float(f64) < 0.1) present[a * n + random.uintLessThan(u32, nodes)] = true;
        }
        for (0..branches) |k| {
            const branch = nodes + k;
            for ([_]usize{ k * n + branch, branch * n + k }) |at| {
                dense[at] = 1;
                present[at] = true;
            }
            if (random.boolean()) {
                const other = branches + random.uintLessThan(u32, nodes - branches);
                for ([_]usize{ other * n + branch, branch * n + other }) |at| {
                    dense[at] = -1;
                    present[at] = true;
                }
            }
        }
        var count: usize = 0;
        for (present) |here| count += @intFromBool(here);
        const rows = try gpa.alloc(UnknownId, count);
        defer gpa.free(rows);
        const columns = try gpa.alloc(UnknownId, count);
        defer gpa.free(columns);
        count = 0;
        for (present, 0..) |here, at| if (here) {
            rows[count] = .from(at / n);
            columns[count] = .from(at % n);
            count += 1;
        };
        return .{ .n = n, .dense = dense, .assembly = try core.pattern.build(gpa, n, rows, columns) };
    }

    fn deinit(system: *System, gpa: Allocator) void {
        system.assembly.deinit(gpa);
        gpa.free(system.dense);
    }

    /// The slot values of `lane_count` lanes, lane `l` the dense matrix with
    /// every entry scaled by its own factor in [0.9, 1.1].
    fn values(system: System, gpa: Allocator, random: std.Random, lane_count: u32) ![]f64 {
        const pattern = system.assembly.pattern;
        const plane = try gpa.alloc(f64, @as(usize, pattern.slotCount()) * lane_count);
        for (0..system.n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const entry = system.dense[@as(usize, pattern.row_of[slot].index()) * system.n + column];
            for (0..lane_count) |lane| plane[laneIndex(slot, lane, lane_count)] = entry * (0.9 + 0.2 * random.float(f64));
        };
        return plane;
    }
};

/// The normwise backward error of `x` for lane `lane` of `values`,
/// ||b - A x|| / (||A|| ||x||) in the infinity norm, recomputed from the
/// slots with a plain loop that uses no factor; and ||A||.
fn backwardError(pattern: core.pattern.Pattern, values: []const f64, lane: usize, lane_count: usize, x: []const f64, b: []const f64) struct { error_ratio: f64, matrix_norm: f64 } {
    const n = pattern.unknownCount();
    assert(n <= 512);
    var residual: [512]f64 = undefined;
    var row_sums: [512]f64 = @splat(0);
    for (0..n) |row| residual[row] = b[laneIndex(row, lane, lane_count)];
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        const a = values[laneIndex(slot, lane, lane_count)];
        residual[row] -= a * x[laneIndex(column, lane, lane_count)];
        row_sums[row] += @abs(a);
    };
    var residual_norm: f64 = 0;
    var matrix_norm: f64 = 0;
    var x_norm: f64 = 0;
    for (0..n) |row| {
        residual_norm = @max(residual_norm, @abs(residual[row]));
        matrix_norm = @max(matrix_norm, row_sums[row]);
        x_norm = @max(x_norm, @abs(x[laneIndex(row, lane, lane_count)]));
    }
    return .{ .error_ratio = residual_norm / (matrix_norm * x_norm), .matrix_norm = matrix_norm };
}

fn expectSameBits(expected: []const f64, actual: []const f64) !void {
    try testing.expectEqualSlices(u64, @ptrCast(expected), @ptrCast(actual));
}

test "factor and solve agree with dense LU on random systems, and the residual recomputed from A is within the bound" {
    // Oracles. (1) The scaled residual b - A x recomputed from the slots, against the
    // backward-error bound of Gaussian elimination (Higham, Accuracy and Stability,
    // theorem 9.3: |dA| <= gamma_3n |L||U|) with threshold pivoting's |l| <= 1/pivrel:
    // ||b - A x|| <= 3 n eps (1 + (n - 1)/pivrel) n growth max|A| ||x||. (2) Dense LU's
    // solution: both are backward stable, so they differ by at most the condition number
    // (||A|| ||A^-1||, the inverse from dense LU's unit solves) times the sum of their
    // measured backward errors (Higham theorem 7.2), doubled. Each system is factored
    // twice: the first factor chooses every lane's pivots, the second replays them.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5a2e);
    const random = prng.random();
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    const pivoting: Pivoting = .of(.{});
    const lanes = 3;
    var checked: u32 = 0;
    for (0..60) |draw| {
        const nodes: u32 = 2 + @as(u32, @intCast(draw % 28));
        var system: System = try .init(gpa, random, nodes, random.uintLessThan(u32, @min(nodes - 1, 6) + 1));
        defer system.deinit(gpa);
        const pattern = system.assembly.pattern;
        const n = system.n;
        const values = try system.values(gpa, random, lanes);
        defer gpa.free(values);
        var symbolic: Symbolic = try .init(gpa, pattern, .minimum_degree);
        defer symbolic.deinit(gpa);
        var numeric: Numeric = try .init(gpa, lanes);
        defer numeric.deinit(gpa);
        _ = try factor(&symbolic, &numeric, values, pivoting, gpa, &pool, .w4);
        _ = try factor(&symbolic, &numeric, values, pivoting, gpa, &pool, .w4);
        try testing.expectEqual(@as(u64, 0), numeric.fallback_count);
        const b = try gpa.alloc(f64, 3 * n * lanes);
        defer gpa.free(b);
        for (b[0 .. n * lanes]) |*value| value.* = random.float(f64) * 2 - 1;
        const x = b[n * lanes ..][0 .. n * lanes];
        @memcpy(x, b[0 .. n * lanes]);
        solve(&numeric, x, &pool, .w4);

        var dense_symbolic: dense_lu.Symbolic = try .init(gpa, pattern);
        defer dense_symbolic.deinit(gpa);
        var dense: dense_lu.Numeric = try .init(gpa, dense_symbolic, lanes);
        defer dense.deinit(gpa);
        dense_lu.factor(dense_symbolic, &dense, values, 0, &pool, .w4);
        const reference = b[2 * n * lanes ..][0 .. n * lanes];
        @memcpy(reference, b[0 .. n * lanes]);
        dense_lu.solve(&dense, reference, &pool, .w4);

        for (0..lanes) |lane| {
            try testing.expect(!numeric.singular[lane]);
            try testing.expect(!dense.singular[lane]);
            const size: f64 = @floatFromInt(n);
            const eps = std.math.floatEps(f64);
            const sparse_error = backwardError(pattern, values, lane, lanes, x, b);
            var largest: f64 = 0;
            for (0..pattern.slotCount()) |slot| largest = @max(largest, @abs(values[laneIndex(slot, lane, lanes)]));
            const growth = @max(numeric.growth[lane], 1);
            const bound = 3 * size * eps * (1 + (size - 1) / pivoting.relative) * size * growth * largest / sparse_error.matrix_norm;
            try testing.expect(sparse_error.error_ratio <= bound);

            // ||A^-1|| from the dense factor's unit solves, one lane at a time.
            var dense_one: dense_lu.Numeric = try .init(gpa, dense_symbolic, 1);
            defer dense_one.deinit(gpa);
            const lane_values = try gpa.alloc(f64, pattern.slotCount());
            defer gpa.free(lane_values);
            for (lane_values, 0..) |*value, slot| value.* = values[laneIndex(slot, lane, lanes)];
            dense_lu.factor(dense_symbolic, &dense_one, lane_values, 0, &pool, .w1);
            var row_sums: [64]f64 = @splat(0);
            var unit: [64]f64 = undefined;
            for (0..n) |column| {
                @memset(unit[0..n], 0);
                unit[column] = 1;
                dense_lu.solve(&dense_one, unit[0..n], &pool, .w1);
                for (0..n) |row| row_sums[row] += @abs(unit[row]);
            }
            var inverse_norm: f64 = 0;
            for (row_sums[0..n]) |sum| inverse_norm = @max(inverse_norm, sum);
            const condition = sparse_error.matrix_norm * inverse_norm;
            const dense_error = backwardError(pattern, values, lane, lanes, reference, b);
            var difference: f64 = 0;
            var reference_norm: f64 = 0;
            for (0..n) |row| {
                difference = @max(difference, @abs(x[laneIndex(row, lane, lanes)] - reference[laneIndex(row, lane, lanes)]));
                reference_norm = @max(reference_norm, @abs(reference[laneIndex(row, lane, lanes)]));
            }
            try testing.expect(difference <= 2 * condition * (sparse_error.error_ratio + dense_error.error_ratio) * reference_norm + 4 * eps * reference_norm);
            checked += 1;
        }
    }
    try testing.expect(checked == 60 * lanes);
}

test "a replay of new values is bitwise the fresh pivoted factor of them where its pivot sequence is the frozen one" {
    // Oracle: `pivot.factor`, which computes L, U and the pivots in its own elimination
    // (its own loops over rows, its own pivot search), on new values of the same
    // pattern. A lane whose first factor froze its pivots replays the new values on
    // them; where the fresh factor of the new values picks the same pivots, every entry
    // and both estimates must match bit for bit: the same operations in the same order.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x2e91a7);
    const random = prng.random();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const pivoting: Pivoting = .of(.{});
    var compared: u32 = 0;
    for (0..40) |draw| {
        const nodes: u32 = 2 + @as(u32, @intCast(draw % 30));
        var system: System = try .init(gpa, random, nodes, random.uintLessThan(u32, @min(nodes - 1, 5) + 1));
        defer system.deinit(gpa);
        var ordered: Symbolic = try .init(gpa, system.assembly.pattern, .minimum_degree);
        defer ordered.deinit(gpa);
        const first = try system.values(gpa, random, 1);
        defer gpa.free(first);
        const next = try system.values(gpa, random, 1);
        defer gpa.free(next);
        var numeric: Numeric = try .init(gpa, 1);
        defer numeric.deinit(gpa);
        _ = try factor(&ordered, &numeric, first, pivoting, gpa, &pool, .w1);
        try testing.expectEqual(shared, numeric.epoch_of_lane[0]);
        const frozen = try gpa.dupe(u32, numeric.structure().?.step_of_row);
        defer gpa.free(frozen);
        _ = try factor(&ordered, &numeric, next, pivoting, gpa, &pool, .w1);
        var fresh = try pivot.factor(gpa, &ordered, next, 0, 1, pivoting, null);
        defer fresh.deinit(gpa);
        if (!std.mem.eql(u32, frozen, fresh.symbolic.step_of_row)) continue;
        try testing.expectEqual(@as(u64, 0), numeric.fallback_count);
        try expectSameBits(fresh.lower, numeric.lower);
        try expectSameBits(fresh.upper, numeric.upper);
        try expectSameBits(fresh.diagonal, numeric.diagonal);
        try expectSameBits(&.{ fresh.condition, fresh.growth }, &.{ numeric.condition[0], numeric.growth[0] });
        compared += 1;
    }
    // The pivots stay put on most of these systems; the comparison must not be vacuous.
    try testing.expect(compared >= 30);
}

/// Lane `lane`'s factor values wherever they live: on the planes, or in its own slot.
fn laneFactor(gpa: Allocator, numeric: *const Numeric, lane: usize) ![3][]f64 {
    const epoch = numeric.epoch_of_lane[lane];
    if (epoch != shared) {
        const own = numeric.own.items[epoch];
        return .{ try gpa.dupe(f64, own.lower), try gpa.dupe(f64, own.upper), try gpa.dupe(f64, own.diagonal) };
    }
    const lanes = numeric.lane_count;
    var result: [3][]f64 = undefined;
    for (&result, [_][]const f64{ numeric.lower, numeric.upper, numeric.diagonal }) |*copy, plane| {
        copy.* = try gpa.alloc(f64, plane.len / lanes);
        for (copy.*, 0..) |*value, entry| value.* = plane[laneIndex(entry, lane, lanes)];
    }
    return result;
}

test "each lane equals its own run alone at width 1, for every width and worker count, NaN, singular and fallen-back lanes included" {
    // Oracle: each lane factored twice and solved as a batch of one lane at width 1 on
    // one worker. The batch at every width on one worker and on three must give every
    // lane the same singular flag, factor, estimates and solution, bit for bit. Lane 7
    // has an all-zero column (singular throughout); lane 3 holds a NaN in the first values
    // only (singular, then a first factor of its own); in the second values lane 5 has
    // node row 6 scaled down by 1e-7, so the pivot its first factor froze fails and it
    // falls back.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x1a4e5);
    const random = prng.random();
    var system: System = try .init(gpa, random, 24, 4);
    defer system.deinit(gpa);
    const pattern = system.assembly.pattern;
    const n = system.n;
    const lane_count = 11;
    const first = try system.values(gpa, random, lane_count);
    defer gpa.free(first);
    const next = try system.values(gpa, random, lane_count);
    defer gpa.free(next);
    first[9 * lane_count + 3] = std.math.nan(f64);
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        if (pattern.row_of[slot].index() == 6) next[slot * lane_count + 5] *= 1e-7;
        if (column == 2) first[slot * lane_count + 7] = 0;
        if (column == 2) next[slot * lane_count + 7] = 0;
    };
    const rhs = try gpa.alloc(f64, n * lane_count);
    defer gpa.free(rhs);
    for (rhs) |*value| value.* = random.float(f64) * 10 - 5;
    var ordered: Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer ordered.deinit(gpa);
    const pivoting: Pivoting = .of(.{});

    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var alone: [lane_count]Numeric = undefined;
    var alone_x: [lane_count][32]f64 = undefined;
    for (&alone, &alone_x, 0..) |*one, *x, lane| {
        one.* = try .init(gpa, 1);
        for ([_][]const f64{ first, next }) |values| {
            const own = try gpa.alloc(f64, pattern.slotCount());
            defer gpa.free(own);
            for (own, 0..) |*value, slot| value.* = values[laneIndex(slot, lane, lane_count)];
            _ = try factor(&ordered, one, own, pivoting, gpa, &single, .w1);
        }
        for (x[0..n], 0..) |*value, row| value.* = rhs[laneIndex(row, lane, lane_count)];
        solve(one, x[0..n], &single, .w1);
    }
    defer for (&alone) |*one| one.deinit(gpa);
    try testing.expect(alone[7].singular[0]);
    try testing.expect(!alone[3].singular[0]);
    try testing.expectEqual(@as(u64, 1), alone[5].fallback_count);
    try testing.expectEqual(@as(u64, 0), alone[0].fallback_count);

    for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        var numeric: Numeric = try .init(gpa, lane_count);
        defer numeric.deinit(gpa);
        _ = try factor(&ordered, &numeric, first, pivoting, gpa, &pool, width);
        _ = try factor(&ordered, &numeric, next, pivoting, gpa, &pool, width);
        const x = try gpa.dupe(f64, rhs);
        defer gpa.free(x);
        solve(&numeric, x, &pool, width);
        var fallbacks: u64 = 0;
        for (&alone, alone_x, 0..) |*one, want, lane| {
            fallbacks += one.fallback_count;
            try testing.expectEqual(one.singular[0], numeric.singular[lane]);
            if (one.singular[0]) continue;
            try expectSameBits(&.{ one.condition[0], one.growth[0] }, &.{ numeric.condition[lane], numeric.growth[lane] });
            for (0..n) |row| try expectSameBits(want[row .. row + 1], x[laneIndex(row, lane, lane_count)..][0..1]);
            const got = try laneFactor(gpa, &numeric, lane);
            defer for (got) |plane| gpa.free(plane);
            const expected = try laneFactor(gpa, one, 0);
            defer for (expected) |plane| gpa.free(plane);
            for (expected, got) |e, g| try expectSameBits(e, g);
        }
        try testing.expectEqual(fallbacks, numeric.fallback_count);
    };
}

test "a fallback that takes the steps its failed replay repeats is bitwise the factor from the first step" {
    // Oracle: `pivot.factor` with no replay to take steps from, on the same values. Each
    // system is factored, then given values that make one late row's pivots fail (scaled
    // down by 1e-7), so the lane falls back from the order's own sequence; then a third set
    // with another row scaled, so it falls back from a sequence that already left some
    // wanted rows. L, U, the pivots, the sequence and both estimates must match bit for
    // bit, real and complex; most fallbacks must have taken steps over, or nothing is checked.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x2e5a3e);
    const random = prng.random();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const pivoting: Pivoting = .of(.{});
    var fallbacks: u32 = 0;
    var spared: u32 = 0;
    inline for (.{ element.Kind.real, element.Kind.complex }) |kind| for (0..60) |draw| {
        const side: u32 = 3 + @as(u32, @intCast(draw % 9));
        const shape = try gridValues(gpa, random, side, 1, .real);
        gpa.free(shape.values);
        var assembly = shape.assembly;
        defer assembly.deinit(gpa);
        const pattern = assembly.pattern;
        var ordered: Symbolic = try .init(gpa, pattern, .minimum_degree);
        defer ordered.deinit(gpa);
        var numeric: NumericOf(kind) = try .init(gpa, 1);
        defer numeric.deinit(gpa);
        for (0..3) |round| {
            var made = try gridValues(gpa, random, side, 1, kind);
            made.assembly.deinit(gpa);
            defer element.free(gpa, made.values);
            const weak = random.uintLessThan(usize, pattern.unknownCount());
            const E = element.Of(Lanes(f64, 1), element.Plane(kind));
            const tiny: E.V = if (kind == .real) 1e-7 else .{ .re = 1e-7, .im = 0 };
            if (round > 0) for (pattern.row_of, 0..) |row, slot| if (row.index() == weak) {
                E.store(made.values, slot, E.mul(E.load(made.values, slot), tiny));
            };
            const values: element.ConstPlane(kind) = if (kind == .real) made.values else .{ .re = made.values.re, .im = made.values.im };
            const replay_pairs = if (numeric.structure()) |seated| seated.counts.pairs else ordered.counts.pairs;
            const before = numeric.fallback_count;
            const pairs = try factor(&ordered, &numeric, values, pivoting, gpa, &pool, .w1);
            try testing.expect(!numeric.singular[0]);
            if (numeric.fallback_count == before) continue;
            var whole = try pivot.factor(gpa, &ordered, values, 0, 1, pivoting, null);
            defer whole.deinit(gpa);
            try testing.expectEqualSlices(u32, whole.symbolic.step_of_row, numeric.structure().?.step_of_row);
            try testing.expectEqual(whole.symbolic.counts.pairs, whole.pairs);
            try expectSamePlane(kind, whole.lower, numeric.lower);
            try expectSamePlane(kind, whole.upper, numeric.upper);
            try expectSamePlane(kind, whole.diagonal, numeric.diagonal);
            try expectSameBits(&.{ whole.condition, whole.growth }, &.{ numeric.condition[0], numeric.growth[0] });
            fallbacks += 1;
            spared += @intFromBool(pairs < replay_pairs + whole.pairs);
        }
    };
    try testing.expect(fallbacks >= 60);
    try testing.expect(2 * spared > fallbacks);
}

test "the pivot check fires on a matrix built to need a pivot change, and the lane falls back, is counted and solves right" {
    // Oracle: worked by hand. Both lanes first factor A = [4 1 0; 1 1 1; 0 1 2] in
    // natural order, whose diagonal pivots hold (4, then 1 - 1/4, then 2 - 4/3), so that
    // sequence is frozen for both. Lane 0 then gets 1e-6 in place of the 4: its frozen
    // step-0 pivot is 1e-6 against 1 below it, under pivrel = 1e-3 it fails, and its fresh
    // factor must take row 1 for column 0. Lane 1 keeps the 4 and replays. One fallback in
    // all. For b = A [1 2 3] the solution is [1 2 3] within the backward-error bound.
    const gpa = testing.allocator;
    const r = [_]u32{ 0, 1, 0, 1, 2, 1, 2 };
    const c = [_]u32{ 0, 0, 1, 1, 1, 2, 2 };
    var rows: [7]UnknownId = undefined;
    var columns: [7]UnknownId = undefined;
    for (&rows, &columns, r, c) |*row, *column, at_row, at_column| {
        row.* = .from(at_row);
        column.* = .from(at_column);
    }
    var assembled = try core.pattern.build(gpa, 3, &rows, &columns);
    defer assembled.deinit(gpa);
    var ordered: Symbolic = try .init(gpa, assembled.pattern, .natural);
    defer ordered.deinit(gpa);
    // Slots in column order: (0,0) (1,0) | (0,1) (1,1) (2,1) | (1,2) (2,2); two lanes each.
    var values = [_]f64{ 4, 4, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2 };
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var numeric: Numeric = try .init(gpa, 2);
    defer numeric.deinit(gpa);
    _ = try factor(&ordered, &numeric, &values, .of(.{}), gpa, &pool, .w2);
    try testing.expectEqualSlices(u32, &.{ shared, shared }, numeric.epoch_of_lane);
    try testing.expectEqualSlices(u32, &.{ 0, 1, 2 }, numeric.structure().?.step_of_row);
    values[0] = 1e-6;
    _ = try factor(&ordered, &numeric, &values, .of(.{}), gpa, &pool, .w2);
    try testing.expectEqual(@as(u64, 1), numeric.fallback_count);
    try testing.expectEqual(shared, numeric.epoch_of_lane[1]);
    try testing.expect(numeric.epoch_of_lane[0] != shared);
    try testing.expect(!numeric.singular[0]);
    try testing.expectEqual(@as(u32, 0), numeric.own.items[numeric.epoch_of_lane[0]].symbolic.step_of_row[1]);
    var x = [_]f64{ 2.000001, 6, 6, 6, 8, 8 };
    solve(&numeric, &x, &pool, .w2);
    for ([_]f64{ 1, 1, 2, 2, 3, 3 }, x) |want, got| try testing.expectApproxEqAbs(want, got, 1e-12);
}

test "one lane's factor shared by many right-hand sides gives each the bits of its own single-lane solve" {
    // Oracle: the single-lane batch's own `solve` of each right-hand side, one at a time,
    // compared bitwise with the shared solve of all of them at once, at every width and
    // on one and three workers; a singular factor refuses and leaves them as they were.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5ba4ed);
    const random = prng.random();
    var system: System = try .init(gpa, random, 20, 4);
    defer system.deinit(gpa);
    const n = system.n;
    const lane_count = 9;
    const values = try system.values(gpa, random, 1);
    defer gpa.free(values);
    var ordered: Symbolic = try .init(gpa, system.assembly.pattern, .minimum_degree);
    defer ordered.deinit(gpa);
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var nominal: Numeric = try .init(gpa, 1);
    defer nominal.deinit(gpa);
    _ = try factor(&ordered, &nominal, values, .of(.{}), gpa, &single, .w1);
    const rhs = try gpa.alloc(f64, n * lane_count);
    defer gpa.free(rhs);
    for (rhs) |*value| value.* = random.float(f64) * 10 - 5;
    const expected = try gpa.alloc(f64, n * lane_count);
    defer gpa.free(expected);
    var one: [32]f64 = undefined;
    for (0..lane_count) |lane| {
        for (one[0..n], 0..) |*value, row| value.* = rhs[laneIndex(row, lane, lane_count)];
        solve(&nominal, one[0..n], &single, .w1);
        for (one[0..n], 0..) |value, row| expected[laneIndex(row, lane, lane_count)] = value;
    }
    const shared_rhs = try gpa.alloc(f64, n * lane_count);
    defer gpa.free(shared_rhs);
    const work = try gpa.alloc(f64, n * lane_count);
    defer gpa.free(work);
    for ([_]u32{ 1, 3 }) |worker_count| {
        var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
        defer pool.deinit(gpa);
        for ([_]exec.Width{ .w1, .w2, .w4, .w8 }) |width| {
            @memcpy(shared_rhs, rhs);
            try testing.expect(solveShared(&nominal, shared_rhs, work, lane_count, &pool, width));
            try expectSameBits(expected, shared_rhs);
        }
    }
    // A zero column makes the one factor singular: refused, right-hand sides untouched.
    var broken: Numeric = try .init(gpa, 1);
    defer broken.deinit(gpa);
    const pattern = system.assembly.pattern;
    for (pattern.column_starts[2]..pattern.column_starts[3]) |slot| values[slot] = 0;
    _ = try factor(&ordered, &broken, values, .of(.{}), gpa, &single, .w1);
    @memcpy(shared_rhs, rhs);
    try testing.expect(!solveShared(&broken, shared_rhs, work, lane_count, &single, .w1));
    try expectSameBits(rhs, shared_rhs);
}

test "a lane on trial whose first replay fails its check takes its own first factor, which is no fallback" {
    // Oracle: worked by hand, on the matrix of the test above. Lane 0 first factors
    // A = [4 1 0; 1 1 1; 0 1 2] and keeps every preferred row, so lane 1 replays on
    // trial; lane 1 holds 1e-6 in place of the 4, its step-0 pivot fails pivrel against
    // the 1 below it, and its own first factor takes row 1 for column 0, as a batch of
    // one lane takes it. No replay of a frozen sequence failed: no fallback. For
    // b = A [1 2 3] both lanes solve to [1 2 3].
    const gpa = testing.allocator;
    const r = [_]u32{ 0, 1, 0, 1, 2, 1, 2 };
    const c = [_]u32{ 0, 0, 1, 1, 1, 2, 2 };
    var rows: [7]UnknownId = undefined;
    var columns: [7]UnknownId = undefined;
    for (&rows, &columns, r, c) |*row, *column, at_row, at_column| {
        row.* = .from(at_row);
        column.* = .from(at_column);
    }
    var assembled = try core.pattern.build(gpa, 3, &rows, &columns);
    defer assembled.deinit(gpa);
    var ordered: Symbolic = try .init(gpa, assembled.pattern, .natural);
    defer ordered.deinit(gpa);
    var values = [_]f64{ 4, 1e-6, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2 };
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var numeric: Numeric = try .init(gpa, 2);
    defer numeric.deinit(gpa);
    _ = try factor(&ordered, &numeric, &values, .of(.{}), gpa, &pool, .w2);
    try testing.expectEqual(@as(u64, 0), numeric.fallback_count);
    try testing.expectEqual(shared, numeric.epoch_of_lane[0]);
    try testing.expect(numeric.epoch_of_lane[1] != shared);
    try testing.expect(!numeric.singular[1]);
    try testing.expectEqual(@as(u32, 0), numeric.own.items[numeric.epoch_of_lane[1]].symbolic.step_of_row[1]);
    var x = [_]f64{ 6, 2.000001, 6, 6, 8, 8 };
    solve(&numeric, &x, &pool, .w2);
    for ([_]f64{ 1, 1, 2, 2, 3, 3 }, x) |want, got| try testing.expectApproxEqAbs(want, got, 1e-12);

    // Lane 1 alone: the same factor, bit for bit.
    var alone: Numeric = try .init(gpa, 1);
    defer alone.deinit(gpa);
    var lane_values: [7]f64 = undefined;
    for (&lane_values, 0..) |*value, slot| value.* = values[slot * 2 + 1];
    _ = try factor(&ordered, &alone, &lane_values, .of(.{}), gpa, &pool, .w1);
    const got = try laneFactor(gpa, &numeric, 1);
    defer for (got) |plane| gpa.free(plane);
    const expected = try laneFactor(gpa, &alone, 0);
    defer for (expected) |plane| gpa.free(plane);
    for (expected, got) |e, g| try expectSameBits(e, g);
}

test "a chain of gain-2 stages on a shared supply factors, and its solve has a small residual" {
    // Oracle: the backward-error bound of the first test, on the Jacobian of 300
    // resistor-load stages biased at a gain of 2 (gm = 2e-3 S into a 1 kOhm load), each
    // load on one supply node driven by a grounded source, and the input by another. The
    // supply's row touches every stage: eliminated late, it gathers the chain's gain as
    // fill, 2^k by stage k, and a pivot order that leaves it a candidate fails as singular.
    const gpa = testing.allocator;
    const stages = 300;
    const n = stages + 4;
    var rows: std.ArrayList(UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(UnknownId) = .empty;
    defer columns.deinit(gpa);
    const dense = try gpa.alloc(f64, n * n);
    defer gpa.free(dense);
    @memset(dense, 0);
    // Unknowns: the supply 0, the input 1, stage k's output 1 + k, then the two branches.
    const Stamp = struct {
        fn add(list_rows: *std.ArrayList(UnknownId), list_columns: *std.ArrayList(UnknownId), matrix: []f64, allocator: Allocator, row: usize, column: usize, value: f64) !void {
            if (matrix[row * n + column] == 0) {
                try list_rows.append(allocator, .from(row));
                try list_columns.append(allocator, .from(column));
            }
            matrix[row * n + column] += value;
        }
    };
    for (1..stages + 1) |stage| {
        const out = 1 + stage;
        for ([_][3]f64{ .{ 0, 0, 1e-3 }, .{ @floatFromInt(out), @floatFromInt(out), 1e-3 + 1e-5 }, .{ 0, @floatFromInt(out), -1e-3 }, .{ @floatFromInt(out), 0, -1e-3 }, .{ @floatFromInt(out), @floatFromInt(out - 1), 2e-3 } }) |entry| {
            try Stamp.add(&rows, &columns, dense, gpa, @intFromFloat(entry[0]), @intFromFloat(entry[1]), entry[2]);
        }
    }
    for ([_][3]usize{ .{ 0, n - 2, 1 }, .{ n - 2, 0, 1 }, .{ 1, n - 1, 1 }, .{ n - 1, 1, 1 } }) |entry| try Stamp.add(&rows, &columns, dense, gpa, entry[0], entry[1], @floatFromInt(entry[2]));
    var assembled = try core.pattern.build(gpa, n, rows.items, columns.items);
    defer assembled.deinit(gpa);
    const pattern = assembled.pattern;
    const values = try gpa.alloc(f64, pattern.slotCount());
    defer gpa.free(values);
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        values[slot] = dense[@as(usize, pattern.row_of[slot].index()) * n + column];
    };
    var ordered: Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer ordered.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var numeric: Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    _ = try factor(&ordered, &numeric, values, .of(.{}), gpa, &pool, .w1);
    try testing.expect(!numeric.singular[0]);
    var b: [n]f64 = undefined;
    for (&b, 0..) |*value, row| value.* = @as(f64, @floatFromInt(row % 7)) - 3;
    var x = b;
    solve(&numeric, &x, &pool, .w1);
    const measured = backwardError(pattern, values, 0, 1, &x, &b);
    const size: f64 = n;
    try testing.expect(measured.error_ratio <= 3 * size * std.math.floatEps(f64) * (1 + (size - 1) / 1e-3) * size * @max(numeric.growth[0], 1));
}

test "a chain whose stages read their supply's voltage factors with no growth" {
    // Oracle: the matrix is block triangular with 1 by 1 blocks (the supply and the input
    // fixed by their sources, then each stage by the one before), so elimination in that
    // order pivots on the matrix's own entries and grows nothing; a growth near 1 and the
    // backward-error bound of the first test say the factor is that one. The values are
    // a BSIM4 inverter chain's at plain Newton's second iterate from zero (50 stages,
    // gm / gds = 22.6): every stage's current reads the supply's voltage and the supply's
    // row reads every stage. Left to minimum degree the supply's column comes last,
    // gathers 22.6^k of growth, and the threshold rule leaves the source's unit pivot
    // for it, so the last pivot cancels below pivtol (docs/DECISIONS.md PA3).
    const gpa = testing.allocator;
    const stages = 50;
    const n = stages + 4;
    var rows: std.ArrayList(UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(UnknownId) = .empty;
    defer columns.deinit(gpa);
    const dense = try gpa.alloc(f64, n * n);
    defer gpa.free(dense);
    @memset(dense, 0);
    const Stamp = struct {
        fn add(list_rows: *std.ArrayList(UnknownId), list_columns: *std.ArrayList(UnknownId), matrix: []f64, allocator: Allocator, row: usize, column: usize, value: f64) !void {
            if (matrix[row * n + column] == 0) {
                try list_rows.append(allocator, .from(row));
                try list_columns.append(allocator, .from(column));
            }
            matrix[row * n + column] += value;
        }
    };
    // Unknowns: the supply 0, the input 1, stage k's output 1 + k, then the two branches.
    try Stamp.add(&rows, &columns, dense, gpa, 0, 0, 6.8e-4);
    for (1..stages + 1) |stage| {
        const out = 1 + stage;
        const gate = if (stage == 1) 1 else out - 1;
        // The gate's row holds the output too, at zero: the gate-drain capacitance's slot.
        for ([_][3]f64{ .{ @floatFromInt(out), @floatFromInt(out), 1.79e-6 }, .{ @floatFromInt(out), @floatFromInt(gate), 4.05e-5 }, .{ @floatFromInt(gate), @floatFromInt(out), 0 }, .{ @floatFromInt(out), 0, -1.02e-5 }, .{ 0, @floatFromInt(out), -1.02e-5 } }) |entry| {
            try Stamp.add(&rows, &columns, dense, gpa, @intFromFloat(entry[0]), @intFromFloat(entry[1]), entry[2]);
        }
    }
    for ([_][3]usize{ .{ 0, n - 2, 1 }, .{ n - 2, 0, 1 }, .{ 1, n - 1, 1 }, .{ n - 1, 1, 1 } }) |entry| try Stamp.add(&rows, &columns, dense, gpa, entry[0], entry[1], @floatFromInt(entry[2]));
    var assembled = try core.pattern.build(gpa, n, rows.items, columns.items);
    defer assembled.deinit(gpa);
    const pattern = assembled.pattern;
    const values = try gpa.alloc(f64, pattern.slotCount());
    defer gpa.free(values);
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        values[slot] = dense[@as(usize, pattern.row_of[slot].index()) * n + column];
    };
    var ordered: Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer ordered.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var numeric: Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    _ = try factor(&ordered, &numeric, values, .of(.{}), gpa, &pool, .w1);
    try testing.expect(!numeric.singular[0]);
    try testing.expect(numeric.growth[0] <= 2);
    var b: [n]f64 = undefined;
    for (&b, 0..) |*value, row| value.* = @as(f64, @floatFromInt(row % 7)) - 3;
    var x = b;
    solve(&numeric, &x, &pool, .w1);
    const measured = backwardError(pattern, values, 0, 1, &x, &b);
    const size: f64 = n;
    try testing.expect(measured.error_ratio <= 3 * size * std.math.floatEps(f64) * (1 + (size - 1) / 1e-3) * size * @max(numeric.growth[0], 1));
}

/// The complex slot values of `lane_count` lanes on `system`'s pattern:
/// each entry's real part the dense matrix scaled as `System.values` does,
/// its imaginary part the entry times a draw in [-1, 1], as `jwC` adds a
/// reactive part of the conductance's order; and the dense copy of each
/// lane, `dense[(lane * n + row) * n + column]`, zero off the pattern.
fn complexValues(system: System, gpa: Allocator, random: std.Random, lane_count: u32) !struct { values: Split([]f64), dense: []std.math.Complex(f64) } {
    const pattern = system.assembly.pattern;
    const n = system.n;
    const slots: usize = pattern.slotCount();
    const re = try gpa.alloc(f64, slots * lane_count);
    errdefer gpa.free(re);
    const im = try gpa.alloc(f64, slots * lane_count);
    errdefer gpa.free(im);
    const dense = try gpa.alloc(std.math.Complex(f64), @as(usize, lane_count) * n * n);
    @memset(dense, .init(0, 0));
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        const entry = system.dense[@as(usize, row) * n + column];
        for (0..lane_count) |lane| {
            re[laneIndex(slot, lane, lane_count)] = entry * (0.9 + 0.2 * random.float(f64));
            im[laneIndex(slot, lane, lane_count)] = entry * (random.float(f64) * 2 - 1);
            dense[(lane * n + row) * n + column] = .init(re[laneIndex(slot, lane, lane_count)], im[laneIndex(slot, lane, lane_count)]);
        }
    };
    return .{ .values = .{ .re = re, .im = im }, .dense = dense };
}

/// Solves the dense complex system `a x = b` (row-major, n by n) by
/// Gaussian elimination with partial pivoting on the modulus, in place:
/// a reference that shares no code with the sparse factor.
fn denseComplexSolve(a: []std.math.Complex(f64), b: []std.math.Complex(f64), n: usize) void {
    for (0..n) |k| {
        var best = k;
        for (k + 1..n) |row| if (a[row * n + k].magnitude() > a[best * n + k].magnitude()) {
            best = row;
        };
        for (0..n) |column| std.mem.swap(std.math.Complex(f64), &a[k * n + column], &a[best * n + column]);
        std.mem.swap(std.math.Complex(f64), &b[k], &b[best]);
        for (k + 1..n) |row| {
            const multiplier = a[row * n + k].div(a[k * n + k]);
            for (k..n) |column| a[row * n + column] = a[row * n + column].sub(multiplier.mul(a[k * n + column]));
            b[row] = b[row].sub(multiplier.mul(b[k]));
        }
    }
    var k = n;
    while (k > 0) {
        k -= 1;
        var sum = b[k];
        for (k + 1..n) |column| sum = sum.sub(a[k * n + column].mul(b[column]));
        b[k] = sum.div(a[k * n + k]);
    }
}

test "complex factors and solves of A and of A^T agree with dense elimination, and their residuals recomputed from A are within the bound" {
    // Oracles. (1) The residual of each solve recomputed from the dense copy of each
    // lane's matrix with a plain loop (rows of A for A x, columns for A^T y), against the
    // backward-error bound of the real test with the complex magnitude: an n-fold sum of
    // products each within 4 eps of exact (Higham 3.6), so 8 n eps (1 + (n - 1)/pivrel)
    // n growth max|A| ||x||, magnitudes `|re| + |im|`. (2) Dense Gaussian elimination
    // with partial pivoting on the modulus (`denseComplexSolve`), on A and on A^T built
    // from the copy; the systems are well conditioned, so the two agree to 1e-9 of the
    // solution's size. Each system is factored twice: the second factor replays.
    const gpa = testing.allocator;
    const Complex = std.math.Complex(f64);
    var prng: std.Random.DefaultPrng = .init(0xc0a1e);
    const random = prng.random();
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    const pivoting: Pivoting = .of(.{});
    const lanes = 3;
    for (0..40) |draw| {
        const nodes: u32 = 2 + @as(u32, @intCast(draw % 24));
        var system: System = try .init(gpa, random, nodes, random.uintLessThan(u32, @min(nodes - 1, 5) + 1));
        defer system.deinit(gpa);
        const n = system.n;
        const made = try complexValues(system, gpa, random, lanes);
        defer element.free(gpa, made.values);
        defer gpa.free(made.dense);
        const values: Split([]const f64) = .{ .re = made.values.re, .im = made.values.im };
        var symbolic: Symbolic = try .init(gpa, system.assembly.pattern, .minimum_degree);
        defer symbolic.deinit(gpa);
        var numeric: ComplexNumeric = try .init(gpa, lanes);
        defer numeric.deinit(gpa);
        _ = try factor(&symbolic, &numeric, values, pivoting, gpa, &pool, .w4);
        _ = try factor(&symbolic, &numeric, values, pivoting, gpa, &pool, .w4);
        const b = try element.allocate(gpa, .complex, n * lanes);
        defer element.free(gpa, b);
        for (b.re, b.im) |*re, *im| {
            re.* = random.float(f64) * 2 - 1;
            im.* = random.float(f64) * 2 - 1;
        }
        inline for (.{ false, true }) |transposed| {
            const x = try element.allocate(gpa, .complex, n * lanes);
            defer element.free(gpa, x);
            @memcpy(x.re, b.re);
            @memcpy(x.im, b.im);
            if (transposed) solveTransposed(&numeric, x, &pool, .w4) else solve(&numeric, x, &pool, .w4);
            for (0..lanes) |lane| {
                try testing.expect(!numeric.singular[lane]);
                const matrix = made.dense[lane * n * n ..][0 .. n * n];
                var dense = try gpa.alloc(Complex, n * n + n);
                defer gpa.free(dense);
                var residual_norm: f64 = 0;
                var matrix_norm: f64 = 0;
                var largest: f64 = 0;
                var x_norm: f64 = 0;
                for (0..n) |row| {
                    var residual = Complex.init(b.re[laneIndex(row, lane, lanes)], b.im[laneIndex(row, lane, lanes)]);
                    var row_sum: f64 = 0;
                    for (0..n) |column| {
                        const entry = if (transposed) matrix[column * n + row] else matrix[row * n + column];
                        dense[row * n + column] = entry;
                        residual = residual.sub(entry.mul(.init(x.re[laneIndex(column, lane, lanes)], x.im[laneIndex(column, lane, lanes)])));
                        row_sum += @abs(entry.re) + @abs(entry.im);
                        largest = @max(largest, @abs(entry.re) + @abs(entry.im));
                    }
                    dense[n * n + row] = .init(b.re[laneIndex(row, lane, lanes)], b.im[laneIndex(row, lane, lanes)]);
                    residual_norm = @max(residual_norm, @abs(residual.re) + @abs(residual.im));
                    matrix_norm = @max(matrix_norm, row_sum);
                    x_norm = @max(x_norm, @abs(x.re[laneIndex(row, lane, lanes)]) + @abs(x.im[laneIndex(row, lane, lanes)]));
                }
                const size: f64 = @floatFromInt(n);
                const eps = std.math.floatEps(f64);
                const growth = @max(numeric.growth[lane], 1);
                try testing.expect(residual_norm <= 8 * size * eps * (1 + (size - 1) / pivoting.relative) * size * growth * largest * x_norm);
                denseComplexSolve(dense[0 .. n * n], dense[n * n ..], n);
                for (0..n) |row| {
                    const want = dense[n * n + row];
                    try testing.expect(@abs(want.re - x.re[laneIndex(row, lane, lanes)]) <= 1e-9 * x_norm);
                    try testing.expect(@abs(want.im - x.im[laneIndex(row, lane, lanes)]) <= 1e-9 * x_norm);
                }
            }
        }
    }
}

test "a real transposed solve satisfies A^T y = c to the backward-error bound, recomputed from A's columns" {
    // Oracle: (A^T y)[j] is column j of A against y, summed from the slots with a plain
    // loop that uses no factor, against the bound of the first test.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x7a25);
    const random = prng.random();
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    const pivoting: Pivoting = .of(.{});
    const lanes = 5;
    for (0..40) |draw| {
        const nodes: u32 = 2 + @as(u32, @intCast(draw % 30));
        var system: System = try .init(gpa, random, nodes, random.uintLessThan(u32, @min(nodes - 1, 6) + 1));
        defer system.deinit(gpa);
        const pattern = system.assembly.pattern;
        const n = system.n;
        const values = try system.values(gpa, random, lanes);
        defer gpa.free(values);
        var symbolic: Symbolic = try .init(gpa, pattern, .minimum_degree);
        defer symbolic.deinit(gpa);
        var numeric: Numeric = try .init(gpa, lanes);
        defer numeric.deinit(gpa);
        _ = try factor(&symbolic, &numeric, values, pivoting, gpa, &pool, .w2);
        const c = try gpa.alloc(f64, 2 * n * lanes);
        defer gpa.free(c);
        for (c[0 .. n * lanes]) |*value| value.* = random.float(f64) * 2 - 1;
        const y = c[n * lanes ..];
        @memcpy(y, c[0 .. n * lanes]);
        solveTransposed(&numeric, y, &pool, .w2);
        for (0..lanes) |lane| {
            var residual_norm: f64 = 0;
            var matrix_norm: f64 = 0;
            var largest: f64 = 0;
            var y_norm: f64 = 0;
            for (0..n) |column| {
                var residual = c[laneIndex(column, lane, lanes)];
                var column_sum: f64 = 0;
                for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                    const a = values[laneIndex(slot, lane, lanes)];
                    residual -= a * y[laneIndex(pattern.row_of[slot].index(), lane, lanes)];
                    column_sum += @abs(a);
                    largest = @max(largest, @abs(a));
                }
                residual_norm = @max(residual_norm, @abs(residual));
                matrix_norm = @max(matrix_norm, column_sum);
                y_norm = @max(y_norm, @abs(y[laneIndex(column, lane, lanes)]));
            }
            const size: f64 = @floatFromInt(n);
            const bound = 3 * size * std.math.floatEps(f64) * (1 + (size - 1) / pivoting.relative) * size * @max(numeric.growth[lane], 1) * largest * y_norm;
            try testing.expect(residual_norm <= bound);
        }
    }
}

test "each complex lane equals its own run alone at width 1, factor, solve and transposed solve, a fallen-back lane included" {
    // Oracle: each lane factored twice and solved as a batch of one lane at width 1 on
    // one worker; the batch at every width on one worker and on three gives every lane
    // the same flags, estimates and solutions bit for bit. In the second values lane 2
    // has node row 3 scaled down by 1e-7, so its frozen pivot fails and it falls back.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xa11e);
    const random = prng.random();
    var system: System = try .init(gpa, random, 18, 3);
    defer system.deinit(gpa);
    const pattern = system.assembly.pattern;
    const n = system.n;
    const lane_count = 7;
    const first = try complexValues(system, gpa, random, lane_count);
    defer element.free(gpa, first.values);
    defer gpa.free(first.dense);
    const next = try complexValues(system, gpa, random, lane_count);
    defer element.free(gpa, next.values);
    defer gpa.free(next.dense);
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        if (pattern.row_of[slot].index() != 3) continue;
        next.values.re[slot * lane_count + 2] *= 1e-7;
        next.values.im[slot * lane_count + 2] *= 1e-7;
    };
    const rhs = try element.allocate(gpa, .complex, n * lane_count);
    defer element.free(gpa, rhs);
    for (rhs.re, rhs.im) |*re, *im| {
        re.* = random.float(f64) * 10 - 5;
        im.* = random.float(f64) * 10 - 5;
    }
    var ordered: Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer ordered.deinit(gpa);
    const pivoting: Pivoting = .of(.{});
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);

    // Lane by lane alone: the solutions of A and of A^T, parts adjacent.
    var alone_fallbacks: u64 = 0;
    const want = try gpa.alloc(f64, 4 * n * lane_count);
    defer gpa.free(want);
    for (0..lane_count) |lane| {
        var one: ComplexNumeric = try .init(gpa, 1);
        defer one.deinit(gpa);
        for ([_]Split([]f64){ first.values, next.values }) |values| {
            const own = try element.allocate(gpa, .complex, pattern.slotCount());
            defer element.free(gpa, own);
            for (0..pattern.slotCount()) |slot| {
                own.re[slot] = values.re[laneIndex(slot, lane, lane_count)];
                own.im[slot] = values.im[laneIndex(slot, lane, lane_count)];
            }
            _ = try factor(&ordered, &one, .{ .re = own.re, .im = own.im }, pivoting, gpa, &single, .w1);
        }
        alone_fallbacks += one.fallback_count;
        if (lane == 2) try testing.expectEqual(@as(u64, 1), one.fallback_count);
        try testing.expect(!one.singular[0]);
        for (0..2) |orientation| {
            const x = try element.allocate(gpa, .complex, n);
            defer element.free(gpa, x);
            for (0..n) |row| {
                x.re[row] = rhs.re[laneIndex(row, lane, lane_count)];
                x.im[row] = rhs.im[laneIndex(row, lane, lane_count)];
            }
            if (orientation == 0) solve(&one, x, &single, .w1) else solveTransposed(&one, x, &single, .w1);
            for (0..n) |row| {
                want[laneIndex((orientation * 2) * n + row, lane, lane_count)] = x.re[row];
                want[laneIndex((orientation * 2 + 1) * n + row, lane, lane_count)] = x.im[row];
            }
        }
    }

    for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        var numeric: ComplexNumeric = try .init(gpa, lane_count);
        defer numeric.deinit(gpa);
        _ = try factor(&ordered, &numeric, .{ .re = first.values.re, .im = first.values.im }, pivoting, gpa, &pool, width);
        _ = try factor(&ordered, &numeric, .{ .re = next.values.re, .im = next.values.im }, pivoting, gpa, &pool, width);
        try testing.expectEqual(alone_fallbacks, numeric.fallback_count);
        for (0..2) |orientation| {
            const x = try element.allocate(gpa, .complex, n * lane_count);
            defer element.free(gpa, x);
            @memcpy(x.re, rhs.re);
            @memcpy(x.im, rhs.im);
            if (orientation == 0) solve(&numeric, x, &pool, width) else solveTransposed(&numeric, x, &pool, width);
            try expectSameBits(want[(orientation * 2) * n * lane_count ..][0 .. n * lane_count], x.re);
            try expectSameBits(want[(orientation * 2 + 1) * n * lane_count ..][0 .. n * lane_count], x.im);
            // One lane at a time, the last first.
            @memcpy(x.re, rhs.re);
            @memcpy(x.im, rhs.im);
            for (0..lane_count) |from_last| {
                const lane: u32 = @intCast(lane_count - 1 - from_last);
                if (orientation == 0) solveLane(.direct, &numeric, lane, x) else solveLane(.transposed, &numeric, lane, x);
            }
            try expectSameBits(want[(orientation * 2) * n * lane_count ..][0 .. n * lane_count], x.re);
            try expectSameBits(want[(orientation * 2 + 1) * n * lane_count ..][0 .. n * lane_count], x.im);
        }
    };
}

/// The slot values of `lane_count` lanes of a `side` by `side` grid of
/// conductances: each edge a draw over three decades, each node a shunt to
/// ground; real, or complex with a reactive part of the edge's order.
fn gridValues(gpa: Allocator, random: std.Random, side: u32, lane_count: u32, comptime kind: element.Kind) !struct { assembly: core.pattern.Assembly, values: element.Plane(kind) } {
    const n = side * side;
    var rows: std.ArrayList(UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(UnknownId) = .empty;
    defer columns.deinit(gpa);
    for (0..n) |at| {
        const neighbours = [_]?usize{ at, if (at % side + 1 < side) at + 1 else null, if (at + side < n) at + side else null };
        for (neighbours) |maybe| if (maybe) |other| {
            try rows.appendSlice(gpa, &.{ .from(at), .from(other) });
            try columns.appendSlice(gpa, &.{ .from(other), .from(at) });
        };
    }
    var assembly = try core.pattern.build(gpa, n, rows.items, columns.items);
    errdefer assembly.deinit(gpa);
    const pattern = assembly.pattern;
    const values = try element.allocate(gpa, kind, @as(usize, pattern.slotCount()) * lane_count);
    const E = element.Of(Lanes(f64, 1), element.Plane(kind));
    for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        for (0..lane_count) |lane| {
            const g = std.math.pow(f64, 10, random.float(f64) * 3 - 3);
            const re = if (row == column) 4 * g + 1e-3 else -g;
            const v: E.V = switch (kind) {
                .real => re,
                .complex => .{ .re = re, .im = re * (random.float(f64) * 2 - 1) },
            };
            E.store(values, laneIndex(slot, lane, lane_count), v);
        }
    };
    return .{ .assembly = assembly, .values = values };
}

test "the supernodal replay is bitwise the column walk's, real and complex, on random systems and grids, at every width" {
    // Oracle: the column walk, `replay.refactorLanes` and `replay.solveLanes` (the GPU
    // entries' bodies), each lane at width 1. The supernodal body and the solve at widths 1,
    // 2, 4 and 8 must give every L, U and pivot entry, both estimates, the failure mask and
    // the solution bit for bit. The grids under nested dissection and minimum degree have
    // supernodes as wide as their separators; the random modified nodal systems have
    // few, and voltage-source branches.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5be2);
    const random = prng.random();
    const lanes = 9;
    const pivoting: Pivoting = .of(.{});
    var widest: u32 = 0;
    inline for (.{ element.Kind.real, element.Kind.complex }) |kind| {
        const One = element.Of(Lanes(f64, 1), element.Plane(kind));
        for (0..14) |draw| {
            var assembly: core.pattern.Assembly = undefined;
            var values: element.Plane(kind) = undefined;
            if (draw % 2 == 0) {
                const grid = try gridValues(gpa, random, 6 + @as(u32, @intCast(draw)), lanes, kind);
                assembly = grid.assembly;
                values = grid.values;
            } else {
                var system: System = try .init(gpa, random, 4 + @as(u32, @intCast(draw * 2)), random.uintLessThan(u32, 4) + 1);
                defer gpa.free(system.dense);
                assembly = system.assembly;
                switch (kind) {
                    .real => values = try system.values(gpa, random, lanes),
                    .complex => {
                        const made = try complexValues(system, gpa, random, lanes);
                        gpa.free(made.dense);
                        values = made.values;
                    },
                }
            }
            defer assembly.deinit(gpa);
            defer element.free(gpa, values);
            const const_values = switch (kind) {
                .real => @as([]const f64, values),
                .complex => Split([]const f64){ .re = values.re, .im = values.im },
            };
            const ordering: Ordering = if (draw % 4 < 2) .nested_dissection else .minimum_degree;
            var symbolic: Symbolic = try .init(gpa, assembly.pattern, ordering);
            defer symbolic.deinit(gpa);
            widest = @max(widest, symbolic.counts.widest_supernode);
            const n = symbolic.n;

            const Planes = struct { lower: element.Plane(kind), upper: element.Plane(kind), diagonal: element.Plane(kind), work: element.Plane(kind) };
            var planes: [2]Planes = undefined;
            for (&planes) |*made| made.* = .{
                .lower = try element.allocate(gpa, kind, symbolic.lower_steps.len * lanes),
                .upper = try element.allocate(gpa, kind, symbolic.upper_steps.len * lanes),
                .diagonal = try element.allocate(gpa, kind, n * lanes),
                .work = try element.allocate(gpa, kind, n * lanes),
            };
            defer for (planes) |made| inline for (.{ made.lower, made.upper, made.diagonal, made.work }) |plane| element.free(gpa, plane);
            var rhs: [3]element.Plane(kind) = undefined;
            for (&rhs) |*plane| plane.* = try element.allocate(gpa, kind, n * lanes);
            defer for (rhs) |plane| element.free(gpa, plane);
            for (0..n * lanes) |at| {
                const v: One.V = switch (kind) {
                    .real => random.float(f64) - 0.5,
                    .complex => .{ .re = random.float(f64) - 0.5, .im = random.float(f64) - 0.5 },
                };
                One.store(rhs[2], at, v);
                One.store(rhs[1], at, v);
            }

            // The oracle: the column walk, lane by lane at width 1, solved in `rhs[1]`.
            var estimates: [2][2 * lanes]f64 = undefined;
            var column_failed: [lanes]bool = undefined;
            for (0..lanes) |lane| {
                column_failed[lane] = replay.refactorLanes(Lanes(f64, 1), &symbolic, const_values, planes[1], estimates[1][0..lanes], estimates[1][lanes..], n, lanes, lane, pivoting.relative, pivoting.absolute);
                replay.solveLanes(Lanes(f64, 1), &symbolic, planes[1], rhs[1], n, lanes, lane);
            }
            inline for (.{ 1, 2, 4, 8 }) |width| {
                for (0..n * lanes) |at| One.store(rhs[0], at, One.load(rhs[2], at));
                var lane: usize = 0;
                inline for (.{ width, 1 }) |W| while (lane + W <= lanes) : (lane += W) {
                    const F = Lanes(f64, W);
                    const failed = replay.refactorSupernodes(F, &symbolic, const_values, planes[0], estimates[0][0..lanes], estimates[0][lanes..], n, lanes, lane, pivoting.relative, pivoting.absolute);
                    replay.solveLanes(F, &symbolic, planes[0], rhs[0], n, lanes, lane);
                    var failed_lanes: [W]bool = @splat(false);
                    var mask = F.each(failed);
                    while (mask.next()) |at| failed_lanes[at] = true;
                    try testing.expectEqualSlices(bool, column_failed[lane..][0..W], &failed_lanes);
                };
                inline for (.{ "lower", "upper", "diagonal" }) |name| try expectSamePlane(kind, @field(planes[1], name), @field(planes[0], name));
                try expectSamePlane(kind, rhs[1], rhs[0]);
                try expectSameBits(&estimates[1], &estimates[0]);
            }
        }
    }
    try testing.expect(widest >= 8);
}

fn expectSamePlane(comptime kind: element.Kind, expected: element.Plane(kind), actual: element.Plane(kind)) !void {
    switch (kind) {
        .real => try expectSameBits(expected, actual),
        .complex => {
            try expectSameBits(expected.re, actual.re);
            try expectSameBits(expected.im, actual.im);
        },
    }
}

test "a batch's very first factor replays on the order's own structure, bitwise the fresh factor, and seats a fresh one only when no lane passes" {
    // Oracle: `pivot.factor`, the fresh pivoted factor with its own elimination, and the
    // hand-worked matrix of the tests above. A = [4 1 0; 1 1 1; 0 1 2] keeps every
    // preferred row, so its first factor replays on the borrowed structure and equals
    // the fresh factor bit for bit; with 1e-6 in place of the 4 the trial fails, no lane
    // holds the borrowed structure, and the batch seats the fresh factor's own, whose
    // column 0 pivots on row 1.
    const gpa = testing.allocator;
    const r = [_]u32{ 0, 1, 0, 1, 2, 1, 2 };
    const c = [_]u32{ 0, 0, 1, 1, 1, 2, 2 };
    var rows: [7]UnknownId = undefined;
    var columns: [7]UnknownId = undefined;
    for (&rows, &columns, r, c) |*row, *column, at_row, at_column| {
        row.* = .from(at_row);
        column.* = .from(at_column);
    }
    var assembled = try core.pattern.build(gpa, 3, &rows, &columns);
    defer assembled.deinit(gpa);
    var ordered: Symbolic = try .init(gpa, assembled.pattern, .natural);
    defer ordered.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const pivoting: Pivoting = .of(.{});
    for ([_]f64{ 4, 1e-6 }) |corner| {
        var values = [_]f64{ corner, 1, 1, 1, 1, 1, 2 };
        var numeric: Numeric = try .init(gpa, 1);
        defer numeric.deinit(gpa);
        _ = try factor(&ordered, &numeric, &values, pivoting, gpa, &pool, .w1);
        try testing.expect(!numeric.singular[0]);
        try testing.expectEqual(shared, numeric.epoch_of_lane[0]);
        var fresh = try pivot.factor(gpa, &ordered, @as([]const f64, &values), 0, 1, pivoting, null);
        defer fresh.deinit(gpa);
        if (corner == 4) {
            try testing.expect(numeric.seat == .borrowed);
            try expectSameBits(fresh.lower, numeric.lower);
            try expectSameBits(fresh.upper, numeric.upper);
            try expectSameBits(fresh.diagonal, numeric.diagonal);
            try expectSameBits(&.{ fresh.condition, fresh.growth }, &.{ numeric.condition[0], numeric.growth[0] });
        } else {
            try testing.expect(numeric.seat == .owned);
            try testing.expectEqual(@as(u32, 0), numeric.structure().?.step_of_row[1]);
            try testing.expectEqualSlices(u32, fresh.symbolic.step_of_row, numeric.structure().?.step_of_row);
        }
        try testing.expectEqual(@as(u64, 0), numeric.fallback_count);
    }
}

test "lanes that all fall back onto one new sequence re-key the planes, replay there together, and each equals its run alone" {
    // Oracles. (1) Worked by hand, on A = [4 1 0; 1 1 1; 0 1 2] in natural order: every
    // lane first keeps the preferred rows; with 1e-6 in place of the 4 each lane's
    // replay fails pivrel at step 0 and its own fresh factor takes row 1 for column 0
    // and row 0 for column 1, one sequence for all, so the planes hold it, every lane is
    // on them, no lane keeps a factor of its own, and the third values replay there with
    // no fallback, the planes' pairs counted once per lane. Only the first lane's fresh
    // factor is taken: at step 0 row 1 is each lane's largest and the wanted row 0 is
    // 1e-6 of it, so every other lane's trial on that sequence holds (K23). (2) Each lane factored three
    // times and solved as a batch of one lane at width 1 on one worker: the batch at
    // every width on one worker and on three gives every lane the same factor, estimates
    // and solution, bit for bit.
    const gpa = testing.allocator;
    const r = [_]u32{ 0, 1, 0, 1, 2, 1, 2 };
    const c = [_]u32{ 0, 0, 1, 1, 1, 2, 2 };
    var rows: [7]UnknownId = undefined;
    var columns: [7]UnknownId = undefined;
    for (&rows, &columns, r, c) |*row, *column, at_row, at_column| {
        row.* = .from(at_row);
        column.* = .from(at_column);
    }
    var assembled = try core.pattern.build(gpa, 3, &rows, &columns);
    defer assembled.deinit(gpa);
    var ordered: Symbolic = try .init(gpa, assembled.pattern, .natural);
    defer ordered.deinit(gpa);
    const pivoting: Pivoting = .of(.{});
    const lane_count = 6;
    // Slots in column order: (0,0) (1,0) | (0,1) (1,1) (2,1) | (1,2) (2,2), each lane's
    // entries scaled by its own factor so no two lanes are alike.
    const base = [_]f64{ 4, 1, 1, 1, 1, 1, 2 };
    var values: [3][7 * lane_count]f64 = undefined;
    for (&values, 0..) |*set, round| for (base, 0..) |entry, slot| for (0..lane_count) |lane| {
        const scale = 1 + 0.03 * @as(f64, @floatFromInt(lane)) + 0.01 * @as(f64, @floatFromInt(round));
        set[laneIndex(slot, lane, lane_count)] = if (slot == 0 and round > 0) 1e-6 * scale else entry * scale;
    };
    var rhs: [3 * lane_count]f64 = undefined;
    for (&rhs, 0..) |*value, at| value.* = @as(f64, @floatFromInt(at % 5)) - 1.5;

    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var alone: [lane_count]Numeric = undefined;
    var alone_x: [lane_count][3]f64 = undefined;
    for (&alone, &alone_x, 0..) |*one, *x, lane| {
        one.* = try .init(gpa, 1);
        for (values) |set| {
            var own: [7]f64 = undefined;
            for (&own, 0..) |*value, slot| value.* = set[laneIndex(slot, lane, lane_count)];
            _ = try factor(&ordered, one, &own, pivoting, gpa, &single, .w1);
        }
        for (x, 0..) |*value, row| value.* = rhs[laneIndex(row, lane, lane_count)];
        solve(one, x, &single, .w1);
    }
    defer for (&alone) |*one| one.deinit(gpa);

    for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        var numeric: Numeric = try .init(gpa, lane_count);
        defer numeric.deinit(gpa);
        const first_pairs = try factor(&ordered, &numeric, &values[0], pivoting, gpa, &pool, width);
        try testing.expect(numeric.seat == .borrowed);
        const second_pairs = try factor(&ordered, &numeric, &values[1], pivoting, gpa, &pool, width);
        try testing.expectEqual(@as(u64, lane_count), numeric.fallback_count);
        // The second factor: every lane's replay on the order's structure, one
        // fresh factor that seats its own, then every other lane's trial there.
        try testing.expectEqual(first_pairs + (lane_count + 1) * numeric.structure().?.counts.pairs, second_pairs);
        try testing.expect(numeric.seat == .owned);
        try testing.expectEqualSlices(u32, &.{ 1, 0, 2 }, numeric.structure().?.step_of_row);
        const all_shared: [lane_count]u32 = @splat(shared);
        try testing.expectEqualSlices(u32, &all_shared, numeric.epoch_of_lane);
        try testing.expectEqual(@as(usize, 0), numeric.own.items.len);
        const pairs = try factor(&ordered, &numeric, &values[2], pivoting, gpa, &pool, width);
        try testing.expectEqual(@as(u64, lane_count), numeric.fallback_count);
        try testing.expectEqual(numeric.structure().?.counts.pairs * lane_count, pairs);
        var x = rhs;
        solve(&numeric, &x, &pool, width);
        for (&alone, alone_x, 0..) |*one, want, lane| {
            try testing.expect(!numeric.singular[lane]);
            try testing.expectEqual(shared, one.epoch_of_lane[0]);
            try expectSameBits(&.{ one.condition[0], one.growth[0] }, &.{ numeric.condition[lane], numeric.growth[lane] });
            for (0..3) |row| try expectSameBits(want[row .. row + 1], x[laneIndex(row, lane, lane_count)..][0..1]);
            const got = try laneFactor(gpa, &numeric, lane);
            defer for (got) |plane| gpa.free(plane);
            const expected = try laneFactor(gpa, one, 0);
            defer for (expected) |plane| gpa.free(plane);
            for (expected, got) |e, g| try expectSameBits(e, g);
        }
    };
}

test "lanes that re-pivot onto two sequences: trials on the first lane's hold or fail as their own fresh factors choose, each lane bitwise its run alone" {
    // Oracle: each lane factored three times and solved as a batch of one lane at width 1
    // on one worker, where every fresh choice is the lane's own pivoted factor. In the
    // second values each lane has one node row scaled down by 1e-7, row a on even lanes
    // and row b on odd ones, so most lanes fall back and choose one of two sequences; the
    // first fallback seats its own and the others replay there on trial, where only the
    // lanes whose own fresh factor would choose it may stay. The batch at every width on
    // one worker and on three must give every lane the same flags, estimates, factor and
    // solution as its run alone, bit for bit; over the draws some trials must hold and
    // some fail, so the check is not vacuous.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x7e5e47);
    const random = prng.random();
    const lane_count = 9;
    const pivoting: Pivoting = .of(.{});
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var held: u32 = 0;
    var refused: u32 = 0;
    for (0..12) |_| {
        var system: System = try .init(gpa, random, 18, 3);
        defer system.deinit(gpa);
        const pattern = system.assembly.pattern;
        const n = system.n;
        const rows = [2]u32{ random.uintLessThan(u32, 18), random.uintLessThan(u32, 18) };
        var sets: [3][]f64 = undefined;
        for (&sets, 0..) |*set, round| {
            set.* = try system.values(gpa, random, lane_count);
            if (round == 0) continue;
            for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                for (0..lane_count) |lane| {
                    if (pattern.row_of[slot].index() == rows[lane % 2]) set.*[laneIndex(slot, lane, lane_count)] *= 1e-7;
                }
            };
        }
        defer for (sets) |set| gpa.free(set);
        const rhs = try gpa.alloc(f64, n * lane_count);
        defer gpa.free(rhs);
        for (rhs) |*value| value.* = random.float(f64) * 2 - 1;
        var ordered: Symbolic = try .init(gpa, pattern, .minimum_degree);
        defer ordered.deinit(gpa);

        var alone: [lane_count]Numeric = undefined;
        var alone_x: [lane_count][32]f64 = undefined;
        for (&alone, &alone_x, 0..) |*one, *x, lane| {
            one.* = try .init(gpa, 1);
            for (sets) |set| {
                const own = try gpa.alloc(f64, pattern.slotCount());
                defer gpa.free(own);
                for (own, 0..) |*value, slot| value.* = set[laneIndex(slot, lane, lane_count)];
                _ = try factor(&ordered, one, own, pivoting, gpa, &single, .w1);
            }
            for (x[0..n], 0..) |*value, row| value.* = rhs[laneIndex(row, lane, lane_count)];
            solve(one, x[0..n], &single, .w1);
        }
        defer for (&alone) |*one| one.deinit(gpa);

        for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
            var pool: exec.Pool = try .init(gpa, testing.io, workers);
            defer pool.deinit(gpa);
            var numeric: Numeric = try .init(gpa, lane_count);
            defer numeric.deinit(gpa);
            _ = try factor(&ordered, &numeric, sets[0], pivoting, gpa, &pool, width);
            _ = try factor(&ordered, &numeric, sets[1], pivoting, gpa, &pool, width);
            if (workers == 1 and width == .w1 and numeric.seat == .owned) {
                for (numeric.epoch_of_lane[1..]) |epoch| {
                    held += @intFromBool(epoch == shared);
                    refused += @intFromBool(isOwn(epoch));
                }
            }
            _ = try factor(&ordered, &numeric, sets[2], pivoting, gpa, &pool, width);
            const x = try gpa.dupe(f64, rhs);
            defer gpa.free(x);
            solve(&numeric, x, &pool, width);
            var fallbacks: u64 = 0;
            for (&alone, alone_x, 0..) |*one, want, lane| {
                fallbacks += one.fallback_count;
                try testing.expectEqual(one.singular[0], numeric.singular[lane]);
                if (one.singular[0]) continue;
                try expectSameBits(&.{ one.condition[0], one.growth[0] }, &.{ numeric.condition[lane], numeric.growth[lane] });
                for (0..n) |row| try expectSameBits(want[row .. row + 1], x[laneIndex(row, lane, lane_count)..][0..1]);
                const got = try laneFactor(gpa, &numeric, lane);
                defer for (got) |plane| gpa.free(plane);
                const expected = try laneFactor(gpa, one, 0);
                defer for (expected) |plane| gpa.free(plane);
                for (expected, got) |e, g| try expectSameBits(e, g);
            }
            try testing.expectEqual(fallbacks, numeric.fallback_count);
        };
    }
    try testing.expect(held >= 4);
    try testing.expect(refused >= 4);
}

test "after a singular factor a lane starts afresh, whether its last factor lay on the planes or in a slot of its own" {
    // Oracle: worked by hand on A = [a 1 0; 1 1 1; 0 1 2] in natural order, each lane against
    // its run alone bitwise, and b = A [1 2 3] solved back. a = 4 keeps row 0 for column 0;
    // a = 1e-6 must take row 1 (pivrel against the 1 below); a zero first column has no
    // pivot. Lane 0 stays at a = 4 and holds the planes. Lane 1 takes a = 1e-6 (a slot of
    // its own), then no pivot, then a = 4: the old sequence's pivot 1 passes against 4, so a
    // lane that kept it would solve on row 1, and one that starts afresh takes row 0. Lane 2
    // takes a = 4 (the planes), no pivot, a = 4. Then lane 1 needs a slot again: the one it had.
    const gpa = testing.allocator;
    const r = [_]u32{ 0, 1, 0, 1, 2, 1, 2 };
    const c = [_]u32{ 0, 0, 1, 1, 1, 2, 2 };
    var rows: [7]UnknownId = undefined;
    var columns: [7]UnknownId = undefined;
    for (&rows, &columns, r, c) |*row, *column, at_row, at_column| {
        row.* = .from(at_row);
        column.* = .from(at_column);
    }
    var assembled = try core.pattern.build(gpa, 3, &rows, &columns);
    defer assembled.deinit(gpa);
    var ordered: Symbolic = try .init(gpa, assembled.pattern, .natural);
    defer ordered.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const lanes = 3;
    const none = 0.0;
    const history = [_][lanes]f64{ .{ 4, 1e-6, 4 }, .{ 4, none, none }, .{ 4, 4, 4 }, .{ 4, 1e-6, 4 } };
    var batch: Numeric = try .init(gpa, lanes);
    defer batch.deinit(gpa);
    var alone: [lanes]Numeric = undefined;
    for (&alone) |*one| one.* = try .init(gpa, 1);
    defer for (&alone) |*one| one.deinit(gpa);
    for (history) |heads| {
        var values: [7 * lanes]f64 = undefined;
        var x: [3 * lanes]f64 = undefined;
        for (heads, 0..) |a, lane| {
            const below: f64 = if (a == none) 0 else 1;
            for ([_]f64{ a, below, 1, 1, 1, 1, 2 }, 0..) |value, slot| values[laneIndex(slot, lane, lanes)] = value;
            for ([_]f64{ a + 2, below + 5, 8 }, 0..) |value, row| x[laneIndex(row, lane, lanes)] = value;
        }
        const sides = x;
        _ = try factor(&ordered, &batch, &values, .of(.{}), gpa, &pool, .w2);
        solve(&batch, &x, &pool, .w2);
        try testing.expect(batch.own.items.len <= 1);
        for (&alone, heads, 0..) |*one, a, lane| {
            var own: [7]f64 = undefined;
            for (&own, 0..) |*value, slot| value.* = values[laneIndex(slot, lane, lanes)];
            var y: [3]f64 = undefined;
            for (&y, 0..) |*value, row| value.* = sides[laneIndex(row, lane, lanes)];
            _ = try factor(&ordered, one, &own, .of(.{}), gpa, &pool, .w1);
            solve(one, &y, &pool, .w1);
            try testing.expectEqual(a == none, one.singular[0]);
            try testing.expectEqual(a == none, batch.singular[lane]);
            try expectSameBits(&.{ one.condition[0], one.growth[0] }, &.{ batch.condition[lane], batch.growth[lane] });
            if (a == none) continue;
            for (y, [_]f64{ 1, 2, 3 }, 0..) |got, want, row| {
                try testing.expectApproxEqAbs(want, got, 1e-9);
                try expectSameBits(&.{got}, &.{x[laneIndex(row, lane, lanes)]});
            }
            const got = try laneFactor(gpa, &batch, lane);
            defer for (got) |plane| gpa.free(plane);
            const expected = try laneFactor(gpa, one, 0);
            defer for (expected) |plane| gpa.free(plane);
            for (expected, got) |e, g| try expectSameBits(e, g);
        }
    }
}

test "lanes through random histories of regular, re-pivoting and singular matrices each equal their run alone" {
    // Oracle: each lane's matrices factored in turn as a batch of one lane at width 1,
    // compared after every factor: the singular flag, both estimates, the solution, the count
    // of fallbacks, bit for bit, real and complex. Every round draws each lane one of: values
    // near the first ones, a node row scaled by 1e-7 (its frozen pivot fails), a column of
    // zeros, a NaN. No lane may hold more than one slot of its own.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x51a9);
    const random = prng.random();
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var several: exec.Pool = try .init(gpa, testing.io, 3);
    defer several.deinit(gpa);
    const lane_count = 7;
    inline for (.{ Numeric, ComplexNumeric }) |Batch| for (std.enums.values(exec.Width)) |width| for (0..6) |_| {
        const kind = comptime element.kindOf(Batch.Plane);
        const One = element.Of(Lanes(f64, 1), Batch.Plane);
        var system: System = try .init(gpa, random, 14, 3);
        defer system.deinit(gpa);
        const pattern = system.assembly.pattern;
        const n = system.n;
        const slots = pattern.slotCount();
        var ordered: Symbolic = try .init(gpa, pattern, .minimum_degree);
        defer ordered.deinit(gpa);
        const values = try element.allocate(gpa, kind, slots * lane_count);
        defer element.free(gpa, values);
        const x = try element.allocate(gpa, kind, n * lane_count);
        defer element.free(gpa, x);
        const own = try element.allocate(gpa, kind, slots);
        defer element.free(gpa, own);
        const ys = try element.allocate(gpa, kind, n * lane_count);
        defer element.free(gpa, ys);
        var batch: Batch = try .init(gpa, lane_count);
        defer batch.deinit(gpa);
        var alone: [lane_count]Batch = undefined;
        for (&alone) |*one| one.* = try .init(gpa, 1);
        defer for (&alone) |*one| one.deinit(gpa);
        for (0..10) |_| {
            var singular: [lane_count]bool = @splat(false);
            for (0..lane_count) |lane| {
                const fate = random.uintLessThan(u32, 8);
                const chosen = random.uintLessThan(usize, 14);
                singular[lane] = fate <= 1;
                for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                    const row = pattern.row_of[slot].index();
                    const scale: f64 = if (fate == 0 and column == chosen) 0 else if (fate == 1 and column == chosen) std.math.nan(f64) else if (fate <= 4 and fate >= 2 and row == chosen) 1e-7 else 1;
                    const re = system.dense[row * n + column] * (0.9 + 0.2 * random.float(f64)) * scale;
                    One.store(values, laneIndex(slot, lane, lane_count), if (kind == .real) re else .{ .re = re, .im = 0.1 * re });
                };
            }
            for (0..n * lane_count) |at| {
                const re = random.float(f64) - 0.5;
                One.store(x, at, if (kind == .real) re else .{ .re = re, .im = -re });
            }
            for (&alone, 0..) |*one, lane| {
                for (0..slots) |slot| One.store(own, slot, One.load(values, laneIndex(slot, lane, lane_count)));
                const y = element.range(ys, lane * n, (lane + 1) * n);
                for (0..n) |row| One.store(y, row, One.load(x, laneIndex(row, lane, lane_count)));
                _ = try factor(&ordered, one, if (kind == .real) own else .{ .re = own.re, .im = own.im }, .of(.{}), gpa, &single, .w1);
                solve(one, y, &single, .w1);
            }
            _ = try factor(&ordered, &batch, if (kind == .real) values else .{ .re = values.re, .im = values.im }, .of(.{}), gpa, &several, width);
            solve(&batch, x, &several, width);
            try testing.expect(batch.own.items.len <= lane_count);
            var fallbacks: u64 = 0;
            for (&alone, singular, 0..) |*one, without, lane| {
                fallbacks += one.fallback_count;
                try testing.expect(one.own.items.len <= 1);
                if (without) try testing.expect(one.singular[0]);
                try testing.expectEqual(one.singular[0], batch.singular[lane]);
                try expectSameBits(&.{ one.condition[0], one.growth[0] }, &.{ batch.condition[lane], batch.growth[lane] });
                if (one.singular[0]) continue;
                for (0..n) |row| {
                    const want = One.load(ys, lane * n + row);
                    const got = One.load(x, laneIndex(row, lane, lane_count));
                    if (kind == .real) try expectSameBits(&.{want}, &.{got}) else try expectSameBits(&.{ want.re, want.im }, &.{ got.re, got.im });
                }
            }
            try testing.expectEqual(fallbacks, batch.fallback_count);
        }
    };
}
