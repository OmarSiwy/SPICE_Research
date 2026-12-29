//! The shooting-Newton update of a periodic steady state, one lane batch at
//! a time and without a matrix: the mismatch `x(T) - x(0)` of one period of
//! the flow and products with its map `M = dx(T)/dx(0)` in; the change of
//! the start state (and of the period) out. Driven: `(I - M) dx = x(T) - x(0)`.
//! Autonomous: the period is one more unknown and the phase is pinned,
//! `x(0)[p] = level`, so that `dx[p]` is zero and its place holds the
//! period's change as a share of the period: `n` equations for `n` unknowns
//! as before, `(I - M) dx - T dx(T)/dT share = x(T) - x(0)`. Solved by GMRES
//! (`gmres.zig`), whose loop is the caller's: next to nothing of a start
//! survives a period, so a few products do where a dense update carries one
//! column an unknown.
//! Cites: circuit-sim-by-hand `analyses/08-shooting-pss-and-oscillators.md`
//! sections 1 (shooting-Newton, `M` as the product of the step maps), 3
//! (the period as an unknown, the phase condition `i_L(0) = 0`, the
//! Jacobian's column `x'(T)`) and 7 (GMRES on products); Telichevesky,
//! Kundert and White, DAC 1995; Aprille and Trick, Proc. IEEE 60(1), 1972;
//! docs/DECISIONS.md P17.
//!
//! Contents:
//! - `pub const driven`: the phase entry of a lane without one.
//! - `pub const Phase = struct`: the phase condition `x(0)[entry] = level`.
//! - `pub const Update = struct`: a lane batch's update and its workspace.
//!     - `pub fn init(gpa: Allocator, unknowns: u32, pinned: []const u32) Allocator.Error!Update`
//!     - `pub fn deinit(update: *Update, gpa: Allocator) void`
//!     - `pub fn start(update: *Update, mismatch: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn running(update: Update) bool`
//!     - `pub fn take(update: *Update, end: []const f64, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const gmres = @import("../linear/gmres.zig");
const laneIndex = core.lanes.laneIndex;
const cut = core.take;

/// The phase entry of a lane whose period is its drive's.
pub const driven = std.math.maxInt(u32);

/// The phase condition of an autonomous circuit: the start state's
/// unknown `entry` stands at `level`.
pub const Phase = struct { entry: u32, level: f64 };

/// The update of a lane batch's start states and periods. Between `start` and
/// the end of `running`, `by` and `stretch` are a move whose end `take` waits
/// for; after it they are the update, and `krylov.converged` says in which lanes
/// it came to `share` of the mismatch. In another lane it is the best its products gave.
pub const Update = struct {
    krylov: gmres.Space,
    /// Products taken since `start`.
    taken: u16 = 0,
    /// Per lane the unknown its phase condition pins, or `driven`; the caller's.
    pinned: []const u32,
    memory: []f64,
    /// The changes of the starts, one plane of `n` unknowns, and per lane of
    /// the period as a share of it.
    by: []f64,
    stretch: []f64,
    image: []f64,
    tolerance: []f64,

    /// Allocates the update of `pinned.len` lanes of `unknowns` unknowns.
    /// Caller owns it, keeps `pinned` alive and must `deinit` it with `gpa`.
    /// Asserts at least one of each.
    pub fn init(gpa: Allocator, unknowns: u32, pinned: []const u32) Allocator.Error!Update {
        const lanes = pinned.len;
        const plane = @as(usize, unknowns) * lanes;
        const memory = try gpa.alloc(f64, 2 * plane + 2 * lanes);
        errdefer gpa.free(memory);
        var rest = memory;
        return .{
            .krylov = try .init(gpa, unknowns, @intCast(@min(unknowns, @max(32, directions_max / unknowns))), @intCast(lanes)),
            .pinned = pinned,
            .memory = memory,
            .by = cut(&rest, plane),
            .image = cut(&rest, plane),
            .stretch = cut(&rest, lanes),
            .tolerance = cut(&rest, lanes),
        };
    }

    /// Frees what `init` allocated.
    pub fn deinit(update: *Update, gpa: Allocator) void {
        update.krylov.deinit(gpa);
        gpa.free(update.memory);
        update.* = undefined;
    }

    /// Begins the update of every lane from its `mismatch`, `x(T) - x(0)`,
    /// which it overwrites. A lane whose mismatch is zero moves nowhere.
    /// Asserts a mismatch per unknown and lane.
    pub fn start(update: *Update, mismatch: []f64, pool: *exec.Pool, width: exec.Width) void {
        const lanes = update.pinned.len;
        assert(mismatch.len == update.by.len);
        // Scaled so that every lane ends at an estimate of 1.
        @memset(update.tolerance, 0);
        for (0..mismatch.len / lanes) |row| for (update.tolerance, mismatch[row * lanes ..][0..lanes]) |*sum, value| {
            sum.* += value * value;
        };
        for (update.tolerance) |*sum| sum.* = if (sum.* == 0) 1 else share * @sqrt(sum.*);
        update.scale(mismatch);
        update.krylov.start(mismatch, pool, width);
        update.taken = 0;
        update.turn(pool, width);
    }

    /// Whether some lane still wants a product.
    pub fn running(update: Update) bool {
        return update.krylov.running();
    }

    /// Takes where the period's end goes with `by` and `stretch`, to first
    /// order, `M by + T dx(T)/dT stretch`, and asks for the next, or ends.
    /// Asserts an update that runs and an end per unknown and lane.
    pub fn take(update: *Update, end: []const f64, pool: *exec.Pool, width: exec.Width) void {
        assert(update.running());
        for (update.image, update.by, end) |*image, before, after| image.* = before - after;
        update.scale(update.image);
        update.krylov.arnoldi(update.taken, update.image, pool, width);
        update.taken += 1;
        update.turn(pool, width);
    }

    // ---- private ----

    /// The next direction into `by` and `stretch`, or, once all lanes are done, their update.
    fn turn(update: *Update, pool: *exec.Pool, width: exec.Width) void {
        if (update.running()) {
            const direction = update.krylov.direction(update.taken);
            @memcpy(direction, update.krylov.vector(update.taken));
            @memcpy(update.by, direction);
        } else update.krylov.combine(update.by, pool, width);
        // A pinned entry does not move: its place holds the period's share.
        const lanes = update.pinned.len;
        for (update.pinned, update.stretch, 0..) |entry, *stretch, lane| {
            stretch.* = 0;
            if (entry != driven) std.mem.swap(f64, stretch, &update.by[laneIndex(entry, lane, lanes)]);
        }
    }

    /// Divides a plane by each lane's tolerance.
    fn scale(update: Update, plane: []f64) void {
        const lanes = update.pinned.len;
        for (0..plane.len / lanes) |row| for (plane[row * lanes ..][0..lanes], update.tolerance) |*value, by| {
            value.* /= by;
        };
    }
};

/// The values its directions may take in all: as many products as unknowns up to
/// 2,000 of them, so that an update ends as an elimination would, however many slow
/// modes a circuit has. Sixteen circuits took 1 to 6.
const directions_max = 4_000_000;

/// The share of the mismatch at which an update ends.
const share = 1e-9;

// ---- tests ----

const testing = std.testing;

/// A map given by its matrix and its period's column, on two unknowns and any lanes.
const Given = struct {
    monodromy: [4]f64,
    /// `T dx(T)/dT`.
    column: [2]f64 = .{ 0, 0 },
    lanes: usize,
    end: [4]f64 = undefined,

    fn solve(given: *Given, update: *Update, mismatch: []f64, pool: *exec.Pool) void {
        update.start(mismatch, pool, .w2);
        while (update.running()) {
            for (update.stretch, 0..) |turned, lane| for (0..2) |row| {
                const m = given.monodromy[2 * row ..][0..2];
                given.end[laneIndex(row, lane, given.lanes)] = m[0] * update.by[lane] + m[1] * update.by[given.lanes + lane] + given.column[row] * turned;
            };
            update.take(given.end[0..update.by.len], pool, .w2);
        }
    }
};

test "the driven update is the collection's iteration 0 by hand, and a lane at its orbit beside it stays" {
    // Oracle: analyses/08 section 2 works iteration 0 by hand from M and R:
    // delta = (-0.4497763 V, -3.727304 mA). The inputs are the section's printed
    // values, so the check is to its printed digits. The second lane has no mismatch.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var map: Given = .{ .monodromy = .{ -0.0071888, 3.7738890, -3.98128e-4, -0.0399781 }, .lanes = 2 };
    var update: Update = try .init(gpa, 2, &.{ driven, driven });
    defer update.deinit(gpa);
    var mismatch = [4]f64{ -0.4389432, 0, -4.0553833e-3, 0 };
    map.solve(&update, &mismatch, &pool);
    try testing.expectEqualSlices(bool, &.{ true, true }, update.krylov.converged);
    try testing.expectApproxEqAbs(@as(f64, -0.4497763), update.by[0], 2e-7);
    try testing.expectApproxEqAbs(@as(f64, -3.727304e-3), update.by[2], 2e-9);
    try testing.expectEqual([2]f64{ 0, 0 }, [2]f64{ update.by[1], update.by[3] });
}

test "the autonomous update is the collection's oscillator iteration 0 by hand" {
    // Oracle: analyses/08 section 3: unknowns (v0, T) with the phase condition
    // i_L(0) = 0, delta = (0.25905011 V, 4.7958225e-8 s) from its printed M, x'(T) and R, and
    // no change of i_L(0). The period that the share is of only scales the column: any will do.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const period = 6.3e-6;
    var map: Given = .{ .monodromy = .{ 0.7028705, -0.7233551, 1.8639943e-5, 1.0961722 }, .column = .{ 246.01728 * period, 876.95964 * period }, .lanes = 1 };
    var update: Update = try .init(gpa, 2, &.{1});
    defer update.deinit(gpa);
    var mismatch = [2]f64{ 0.07695964, -4.688611e-5 };
    map.solve(&update, &mismatch, &pool);
    try testing.expect(update.krylov.converged[0]);
    try testing.expectApproxEqAbs(@as(f64, 0.25905011), update.by[0], 2e-7);
    try testing.expectEqual(@as(f64, 0), update.by[1]);
    try testing.expectApproxEqAbs(@as(f64, 4.7958225e-8), update.stretch[0] * period, 2e-14);
}
