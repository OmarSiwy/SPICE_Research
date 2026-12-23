//! The held solver: one factor for many matrices. A lane batch's Newton
//! systems in, their updates out, each solved by GCR on the assembled
//! matrix itself (`gcr.zig`) behind a thinned sparse factor (`thinned.zig`)
//! that was made once for a length of time step and is kept over iterations
//! and steps. No device's state enters that factor (`Values.passive`), so
//! it does not tire; what it does not know the directions repair, and a
//! transient of some hundred iterations needs about ten.
//!
//! Every lane learns on its own, from counts alone, so its answers are those
//! of its run alone and of every other run:
//! - a new length of step leans on the nearest factor within `near` of it and
//!   gets its own once the directions beyond that factor's mean have cost
//!   what a factor does;
//! - a solve that has spent the price of a factor makes one of its own
//!   matrix and goes on with it; that one serves its length of step until a
//!   solve costs more than its mean, itself included;
//! - with a `Price`, a length whose solves come out dearer than an exact
//!   factor is solved exactly from then on, and so is a longer one that is
//!   met later next to it, which would take more directions;
//! - a solve that stagnates in f32 is done again in f64, and one that
//!   does so again is solved by the exact factor, which keeps its pivot test.
//! Cites: `research/campaign/matrix/REPORT.md` (Y5c, mx-incomplete,
//! mx-whole, leaning, the stop); `research/testbed/engine/held_linear.hpp`
//! and `stale.cpp`; docs/DECISIONS.md HF1 to HF6.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const provides`, `pub const lever`: the operator's declarations.
//! - `pub const Structure`: what is kept of one topology (`structure.zig`).
//! - `pub const taken`: the currents of a matrix, taken out before a solve.
//! - `pub const branches`: the matrix that the factor is made of (`branches.zig`).
//! - `pub const Options = struct`: the campaign's settings.
//! - `pub const Price = struct`: what an exact solve and a direction cost.
//!     - `pub fn direction(price: Price, sweep_entries: u64, matrix_entries: u64, unknowns: u64) f64`
//! - `pub const Symbolic = struct`: the topology's part, borrowed.
//! - `pub const Numeric = struct`: one lane batch's factors and vectors.
//!     - `pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric`
//!     - `pub fn deinit(numeric: *Numeric, gpa: Allocator) void`
//!     - `pub fn totals(numeric: *const Numeric) Totals`
//!     - `pub fn smallEver(numeric: *const Numeric, lane: usize) u32`
//! - `pub fn factor(symbolic: Symbolic, numeric: *Numeric, given: Values, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64`
//! - `pub fn fit(gpa: Allocator, pattern: core.pattern.Pattern, structure: *Structure, passive: []const f64) Allocator.Error!?u64`
//! - `pub fn solve(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const digits = @import("../digits.zig");
const exact = @import("../exact.zig");
const system = @import("../system.zig");
const gcr = @import("gcr.zig");
const shelf = @import("shelf.zig");
const nodes = @import("nodes.zig");
const tree = @import("tree.zig");
const Crew = @import("crew.zig").Crew;
const laneIndex = core.lanes.laneIndex;
const Values = system.Values;
const Totals = system.Totals;

/// What the solver keeps of one topology.
pub const Structure = @import("structure.zig").Structure;
/// The currents of a matrix, taken out before a solve.
pub const taken = @import("taken.zig");
/// The matrix of branches behind a linearised lane.
pub const branches = @import("branches.zig").branches;
/// The settings.
pub const Options = shelf.Options;
/// The prices a length of step is chosen by.
pub const Price = shelf.Price;

/// The planner's tag for this item (`plan.Item`).
pub const item = .held_factor;
/// Its class (`plan.Class`): the solution moves within the stop test.
pub const class = .tolerance;
/// Nothing beyond the system's own: it reads the assembled matrix.
pub const requires: core.requirements.Set = .empty;
/// None of R5, R6 or R9: no transposed or complex solve.
pub const provides: core.requirements.Set = .empty;
/// Against frozen-pattern replay.
pub const lever: core.LeverClass = .tolerance;

/// The topology's part, which outlives the batches on it.
pub const Symbolic = struct {
    structure: *const Structure,
    /// The currents of the matrix, where it has any: `structure` is then of the nodes that stay.
    taken: ?*const taken.Taken = null,
    /// The factor a lane falls back on, on the matrix's own pattern.
    exact: exact.Exact,
    options: Options = .{},
    /// Null where the caller wants this solver whatever it costs.
    price: ?Price = null,

    /// The matrix's own unknowns and slots.
    fn whole(symbolic: *const Symbolic) [2]u32 {
        return if (symbolic.taken) |currents| .{ currents.matrix.unknownCount(), currents.matrix.slotCount() } else .{ symbolic.structure.n, symbolic.structure.slot_count };
    }
};

/// One lane batch's state.
pub const Numeric = struct {
    lanes: []Lane,
    /// Per lane: whether its matrix was found singular, by the exact factor.
    singular: []bool,
    /// Per lane, zero: a thinned factor's growth says nothing of the matrix.
    growth: []f64,
    /// What the last `factor` read, borrowed until the next; and that without its currents, where there are any.
    given: Values = .{ .jacobian = &.{}, .jacobian_step = &.{} },
    values: Values = .{ .jacobian = &.{}, .jacobian_step = &.{} },
    space: ?taken.Space = null,
    accuracy: core.Accuracy = .{},

    /// Allocates the state of `lane_count` lanes. Caller owns the result and
    /// must `deinit` it with `gpa`. Asserts that `lane_count >= 1`.
    pub fn init(gpa: Allocator, symbolic: Symbolic, lane_count: u32) Allocator.Error!Numeric {
        assert(lane_count >= 1);
        const singular = try gpa.alloc(bool, lane_count);
        errdefer gpa.free(singular);
        @memset(singular, false);
        const growth = try gpa.alloc(f64, lane_count);
        errdefer gpa.free(growth);
        @memset(growth, 0);
        const lanes = try gpa.alloc(Lane, lane_count);
        errdefer gpa.free(lanes);
        var made: usize = 0;
        errdefer for (lanes[0..made]) |*lane| lane.deinit(gpa);
        for (lanes) |*lane| {
            lane.* = try .init(gpa, symbolic.structure, symbolic.whole()[0]);
            made += 1;
        }
        const space: ?taken.Space = if (symbolic.taken) |currents| try .init(gpa, currents, lane_count) else null;
        return .{ .lanes = lanes, .singular = singular, .growth = growth, .space = space };
    }

    /// Frees everything the batch's solves allocated, with the same `gpa`.
    pub fn deinit(numeric: *Numeric, gpa: Allocator) void {
        for (numeric.lanes) |*lane| lane.deinit(gpa);
        if (numeric.space) |*space| space.deinit(gpa);
        gpa.free(numeric.lanes);
        gpa.free(numeric.singular);
        gpa.free(numeric.growth);
        numeric.* = undefined;
    }

    /// What every solve did since `init`.
    pub fn totals(numeric: *const Numeric) Totals {
        var sum: Totals = .{};
        for (numeric.lanes) |*lane| inline for (comptime std.meta.fieldNames(Totals)) |name| {
            @field(sum, name) += @field(lane.totals, name);
        };
        return sum;
    }

    /// The last unknown of lane `lane` that its exact factor took under
    /// `pivtol`, or `digits.none`. The held factor takes no pivot by that test:
    /// the iteration on the matrix itself judges it.
    pub fn smallEver(numeric: *const Numeric, lane: usize) u32 {
        return if (numeric.lanes[lane].exact) |*direct| direct.smallEver(0) else digits.none;
    }
};

/// One lane: its factors, what it learnt, and its vectors.
const Lane = struct {
    shelf: shelf.Shelf = .{},
    space: gcr.Space(f32),
    /// The vectors of the second try, made when it is first needed.
    precise: ?gcr.Space(f64) = null,
    /// The workers of its solves, one unless it is the batch's only lane.
    crew: Crew,
    /// Per step: where its unknown stands in the iterate; empty until the first solve.
    iterate_at: []u32 = &.{},
    /// The exact factor of one lane, its matrix where the batch has more than one, and its right-hand side.
    exact: ?exact.Numeric = null,
    exact_values: []f64 = &.{},
    exact_rhs: []f64,
    totals: Totals = .{},
    /// Whether the last solve is to be done, or done again, by the exact factor; whether memory ran out in it.
    unsolved: bool = false,
    out_of_memory: bool = false,

    fn init(gpa: Allocator, structure: *const Structure, unknown_count: u32) Allocator.Error!Lane {
        const exact_rhs = try gpa.alloc(f64, unknown_count);
        errdefer gpa.free(exact_rhs);
        var crew: Crew = try .init(gpa, structure.tree.parts);
        errdefer crew.deinit(gpa);
        return .{ .space = try .init(gpa, structure), .crew = crew, .exact_rhs = exact_rhs };
    }

    /// A run of directions behind the factor in use, by as many workers as
    /// the solve's own pool and the matrix say, whoever made the factor.
    fn run(lane: *Lane, comptime T: type, space: *gcr.Space(T), solving: *const Solving, asked: gcr.Asked) Allocator.Error!gcr.Ending {
        const size = if (asked.system.lanes > 1) 1 else crewSize(solving.symbolic, solving.pool);
        const layout = try lane.shelf.sweeps().layoutFor(solving.gpa, solving.symbolic.structure, solving.pool, size);
        lane.crew.begin(solving.pool, @min(size, layout.shares.units));
        return space.solve(solving.gpa, solving.pool, &lane.crew, solving.symbolic.structure, layout, asked);
    }

    /// Adds the last run of directions to what the lane counts and learns.
    fn count(lane: *Lane, structure: *const Structure) void {
        const used = lane.space.used;
        lane.totals.iterations += used;
        lane.totals.pairs += used * (lane.shelf.sweeps().entries + structure.slot_count + shelf.vectors_a_direction * @as(u64, structure.n));
        lane.shelf.learn(used);
    }

    fn deinit(lane: *Lane, gpa: Allocator) void {
        lane.shelf.deinit(gpa);
        lane.space.deinit(gpa);
        if (lane.precise) |*space| space.deinit(gpa);
        if (lane.exact) |*made| made.deinit(gpa);
        gpa.free(lane.exact_values);
        gpa.free(lane.exact_rhs);
        gpa.free(lane.iterate_at);
        lane.crew.deinit(gpa);
        lane.* = undefined;
    }
};

/// Nanoseconds of a direction that repay a worker's two meetings and its waits in the sweeps.
const direction_least = 4000;

/// What `solve` hands every lane.
const Solving = struct { symbolic: Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool };

/// Takes the batch's matrices in and gives every running lane the factor its
/// length of step calls for, making one where there is none: of the matrix
/// `given.passive` gives, or exact. Returns the products done. Allocates
/// for a factor. Errors: `OutOfMemory`, after which nothing is to be solved.
/// Asserts a weight for every lane, their unknowns and the passive matrix.
pub fn factor(symbolic: Symbolic, numeric: *Numeric, given: Values, accuracy: core.Accuracy, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
    const lanes = numeric.lanes.len;
    const weights = given.weights.?;
    assert(weights.len == lanes);
    assert(given.jacobian.len == @as(usize, symbolic.whole()[1]) * lanes);
    const values = if (numeric.space) |*space| space.enter(given) else given;
    numeric.given = given;
    numeric.values = values;
    numeric.accuracy = accuracy;
    var products: u64 = 0;
    for (numeric.lanes, weights, 0..) |*lane, weight, index| {
        if (!runs(values, index)) continue;
        numeric.singular[index] = false;
        const made = lane.shelf.count();
        lane.crew.begin(pool, if (lanes == 1) crewSize(symbolic, pool) else 1);
        products += try lane.shelf.choose(gpa, symbolic.structure, symbolic.options, symbolic.price, values, index, weight, .{ .pool = pool, .crew = &lane.crew });
        lane.totals.held_factors += lane.shelf.count().held - made.held;
        lane.totals.own_factors += lane.shelf.count().own - made.own;
        if (lane.shelf.using != .exact) {
            // Laid out here, so that a solve's time is the solve's.
            _ = try lane.shelf.sweeps().layoutFor(gpa, symbolic.structure, pool, lane.crew.size);
            continue;
        }
        products += try refactor(symbolic, numeric, index, gpa, pool, width);
        lane.totals.chosen_exact += 1;
    }
    return products;
}

/// Makes the first held factor of a topology, of `passive`, a matrix on
/// `pattern` as `Values.passive` gives it, to learn two things: the entries
/// its sweeps read, returned, null where it has none; and how the unknowns
/// fall into parts, by which `structure` is cut anew. Scratch from `gpa`, freed before it returns.
pub fn fit(gpa: Allocator, pattern: core.pattern.Pattern, structure: *Structure, passive: []const f64) Allocator.Error!?u64 {
    const defaults: Options = .{};
    var columns = try nodes.columnsOf(gpa, structure, passive, defaults.cut) orelse return null;
    defer columns.deinit(gpa);
    const parts = tree.partsOf(structure.n);
    if (parts > 1) try structure.cut(gpa, pattern, columns.starts.items, columns.others.items, parts);
    return 2 * @as(u64, columns.others.items.len);
}

/// Solves `A x = rhs` in place for every running lane, `A` the matrix of the
/// last `factor`; a lane whose exact factor is singular gets NaN. Allocates
/// where a lane needs more directions than ever before, a factor of its own
/// matrix, a second try or its first exact factor. Errors: `OutOfMemory`,
/// after which the lanes' results are not to be used. Asserts the size of `rhs`.
pub fn solve(symbolic: Symbolic, numeric: *Numeric, rhs: []f64, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!void {
    const lanes = numeric.lanes.len;
    assert(rhs.len == @as(usize, symbolic.whole()[0]) * lanes);
    const side = if (numeric.space) |*space| space.enterSide(numeric.given.jacobian, rhs) else rhs;
    const solving: Solving = .{ .symbolic = symbolic, .numeric = numeric, .rhs = side, .gpa = gpa, .pool = pool };
    if (lanes == 1) oneLane(&solving, 0, 0) else pool.run(@intCast(lanes), &solving, oneLane);
    for (numeric.lanes, 0..) |*lane, index| {
        if (!runs(numeric.values, index)) continue;
        if (lane.out_of_memory) return error.OutOfMemory;
        if (!lane.unsolved) {
            if (numeric.space) |*space| space.leave(numeric.given.jacobian, index, rhs);
            continue;
        }
        // One lane after another: this factor may use the whole pool.
        if (lane.shelf.using != .exact) {
            lane.totals.fallbacks += 1;
            lane.totals.pairs += try refactor(symbolic, numeric, index, gpa, pool, width);
        }
        for (lane.exact_rhs, 0..) |*value, unknown| value.* = rhs[laneIndex(unknown, index, lanes)];
        lane.exact.?.solve(symbolic.exact, lane.exact_rhs, pool, width);
        for (lane.exact_rhs, 0..) |value, unknown| rhs[laneIndex(unknown, index, lanes)] = if (numeric.singular[index]) std.math.nan(f64) else value;
    }
}

// ---- private ----

/// The workers one lane's solves are worth: none that would get less than
/// `direction_least` of a direction, by the planner's kind of prices. How
/// many there are moves no bit.
fn crewSize(symbolic: Symbolic, pool: *const exec.Pool) u32 {
    const structure = symbolic.structure;
    if (symbolic.options.crew) |asked| return @min(asked, pool.workerCount(), structure.tree.parts);
    if (!pool.awake()) return 1;
    const direction = 1.4 * @as(f64, @floatFromInt(structure.slot_count)) + 0.35 * shelf.vectors_a_direction * @as(f64, @floatFromInt(structure.n));
    return @intFromFloat(std.math.clamp(direction / direction_least, 1, @as(f64, @floatFromInt(@min(pool.workerCount(), structure.tree.parts)))));
}

fn runs(values: Values, lane: usize) bool {
    return if (values.running) |running| running[lane] else true;
}

/// Lane `index`'s solve behind its held factor, in its own vectors.
fn oneLane(solving: *const Solving, index: u32, _: u32) void {
    const lane = &solving.numeric.lanes[index];
    if (!runs(solving.numeric.values, index)) return;
    lane.out_of_memory = false;
    lane.totals.solves += 1;
    lane.unsolved = !(iterate(solving, lane, index) catch blk: {
        lane.out_of_memory = true;
        break :blk true;
    });
}

/// Whether the held factor solved the lane's system, its update then in `rhs`.
fn iterate(solving: *const Solving, lane: *Lane, index: usize) Allocator.Error!bool {
    if (lane.shelf.using == .exact) return false;
    const numeric = solving.numeric;
    const structure = solving.symbolic.structure;
    const options = solving.symbolic.options;
    const values = numeric.values;
    const gpa = solving.gpa;
    if (lane.iterate_at.len == 0) {
        lane.iterate_at = try gpa.alloc(u32, structure.n);
        for (lane.iterate_at, structure.unknown_of) |*at, unknown| at.* = if (values.unknowns) |own| own[unknown] else unknown;
    }
    const given: gcr.System = .{
        .plane = values.jacobian,
        .lane = index,
        .lanes = numeric.lanes.len,
        .rhs = solving.rhs,
        .iterate = values.iterate,
        .iterate_at = lane.iterate_at,
        .relative = numeric.accuracy.reltol,
        .absolute = numeric.accuracy.vntol,
    };
    const renews = lane.shelf.using == .held and options.renew > 0;
    var stop = options.stop;
    if (numeric.space) |*space| stop.least = space.least(numeric.given, numeric.accuracy, stop.share, index);
    var asked: gcr.Asked = .{ .system = given, .stop = stop, .limit = if (renews) options.renew else gcr.directions_max };
    var ending = try lane.run(f32, &lane.space, solving, asked);
    if (ending == .unsound) return false;
    lane.count(structure);
    if (renews and ending == .spent) {
        // It has cost what a factor does: one of this very matrix, and on from here.
        if (try lane.shelf.own(gpa, structure, options, values, index)) lane.totals.own_factors += 1;
        asked.limit = gcr.directions_max;
        asked.resumed = true;
        ending = try lane.run(f32, &lane.space, solving, asked);
        lane.count(structure);
    }
    lane.shelf.settle();
    if (ending == .solved) return true;
    if (lane.precise == null) lane.precise = try .init(gpa, structure);
    asked = .{ .system = given, .stop = .{ .share = stop.share, .loose = 0, .least = stop.least }, .limit = gcr.directions_max };
    ending = try lane.run(f64, &lane.precise.?, solving, asked);
    if (ending == .unsound) return false;
    lane.totals.iterations += lane.precise.?.used;
    return ending == .solved;
}

/// Lane `index`'s exact factor of its own matrix. Returns its pairs.
fn refactor(symbolic: Symbolic, numeric: *Numeric, index: usize, gpa: Allocator, pool: *exec.Pool, width: exec.Width) Allocator.Error!u64 {
    const lane = &numeric.lanes[index];
    const lanes = numeric.lanes.len;
    if (lane.exact == null) {
        if (lanes > 1) lane.exact_values = try gpa.alloc(f64, symbolic.whole()[1]);
        lane.exact = try .init(gpa, symbolic.exact, 1);
    }
    for (lane.exact_values, 0..) |*value, slot| value.* = numeric.given.jacobian[laneIndex(slot, index, lanes)];
    const plane = if (lanes > 1) lane.exact_values else numeric.given.jacobian;
    const pairs = try lane.exact.?.refactor(symbolic.exact, plane, numeric.accuracy, gpa, pool, width);
    numeric.singular[index] = lane.exact.?.factor.singular[0];
    return pairs;
}

// ---- tests ----

test {
    _ = @import("branches.zig");
    _ = @import("slices.zig");
    _ = @import("structure.zig");
    _ = taken;
    _ = nodes;
    _ = @import("heap.zig");
    _ = @import("rows.zig");
    _ = @import("sides.zig");
    _ = @import("sweeps.zig");
    _ = @import("thinned.zig");
    _ = tree;
    _ = @import("crew.zig");
    _ = gcr;
    _ = shelf;
    _ = @import("tests.zig");
}
