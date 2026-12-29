//! The period's mean behind harmonic balance's Krylov solve, a factor for
//! each eight harmonics: the mean `G` and `C` and the angular frequency in;
//! `G + jkwC` for `k = 0 .. K` factored, and with them `M^-1 v` of a vector
//! of samples, out. Eight harmonics are a cache line of an entry, so a factor or a solve goes
//! once through planes that lie side by side, where 33 in one factor are gone
//! through once for every eight of them, 264 bytes from one read to the
//! next. No harmonic reads another: the eights go to the workers. The planes
//! stay from round to round while the mean `G` keeps its pivots. The bytes
//! are those of one factor of all harmonics, for a lane's hang on its own values alone.
//! Cites: docs/DECISIONS.md SS14 (the same cut of a sweep's frequencies), K10 and P23.
//!
//! Contents:
//! - `pub const Eights = struct`: the factors of a period's harmonics.
//!     - `pub fn init(gpa: Allocator, io: std.Io, unknown_count: usize, harmonics: usize) Allocator.Error!Eights`
//!     - `pub fn deinit(eights: *Eights, gpa: Allocator) void`
//!     - `pub fn factor(eights: *Eights, gpa: Allocator, context: anytype, ordered: *const sparse_lu.Symbolic, points: Points, omega: f64) Allocator.Error!u64`
//!     - `pub fn answer(eights: *Eights, context: anytype, roots: spectral.Roots, in: []const f64, out: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const solver = @import("solver");
const small_signal = @import("small_signal");
const sparse_lu = solver.linear.sparse_lu;
const spectral = solver.steady.spectral;
const Points = small_signal.admittance.Points;
const Order = small_signal.Order;
const Split = sparse_lu.Split;

/// The factors of a period's harmonics, the lanes of one factor for each eight (`spectral.Cut`).
pub const Eights = struct {
    cut: spectral.Cut,
    factors: []sparse_lu.ComplexNumeric,
    /// The mean `G`'s pivot order, whose structure the factors replay on.
    order: ?Order = null,
    /// A vector's harmonics.
    bins: Split([]f64),
    /// A worker's room each for the matrices of an eight.
    matrices: Split([]f64) = .{ .re = &.{}, .im = &.{} },
    /// What an eight runs on: a pool of one worker, which holds nothing between calls.
    solo: exec.Pool,

    /// Room for the factors of `harmonics` harmonics, `k = 0` first, and for a vector's. Caller owns them and must
    /// `deinit` them with `gpa`. Errors: `OutOfMemory`, with nothing left allocated.
    pub fn init(gpa: Allocator, io: std.Io, unknown_count: usize, harmonics: usize) Allocator.Error!Eights {
        const cut: spectral.Cut = .{ .harmonics = harmonics };
        const factors = try gpa.alloc(sparse_lu.ComplexNumeric, cut.count());
        errdefer gpa.free(factors);
        var made: usize = 0;
        errdefer for (factors[0..made]) |*one| one.deinit(gpa);
        for (factors, 0..) |*one, eight| {
            one.* = try .init(gpa, @intCast(cut.lanes(eight)));
            made += 1;
        }
        const bins = try sparse_lu.allocatePlane(gpa, .complex, unknown_count * harmonics);
        errdefer sparse_lu.freePlane(gpa, bins);
        const solo = exec.Pool.init(gpa, io, 1) catch return error.OutOfMemory;
        return .{ .cut = cut, .factors = factors, .bins = bins, .solo = solo };
    }

    /// Frees everything with the `gpa` that `init` used.
    pub fn deinit(eights: *Eights, gpa: Allocator) void {
        eights.solo.deinit(gpa);
        sparse_lu.freePlane(gpa, eights.matrices);
        sparse_lu.freePlane(gpa, eights.bins);
        for (eights.factors) |*one| one.deinit(gpa);
        if (eights.order) |*order| order.deinit(gpa);
        gpa.free(eights.factors);
        eights.* = undefined;
    }

    /// Factors `G + jkwC` of every harmonic at the pattern's one point `points`, on the order that `points`' `G` takes
    /// from `ordered`, which must outlive the next call. Returns the pairs. Errors: `OutOfMemory`, after which the factors are not to be used.
    pub fn factor(eights: *Eights, gpa: Allocator, context: anytype, ordered: *const sparse_lu.Symbolic, points: Points, omega: f64) Allocator.Error!u64 {
        assert(points.point_count == 1);
        const count: u32 = @intCast(eights.factors.len);
        const room = points.conductance_slots * eights.cut.lanes(0);
        const workers = @min(count, context.pool.workerCount());
        if (eights.matrices.re.len != workers * room) {
            const larger = try sparse_lu.allocatePlane(gpa, .complex, workers * room);
            sparse_lu.freePlane(gpa, eights.matrices);
            eights.matrices = larger;
        }
        const Shared = struct {
            eights: *Eights,
            gpa: Allocator,
            context: @TypeOf(context),
            points: Points,
            omega: f64,
            again: bool,
            room: usize,
            pairs: std.atomic.Value(u64) = .init(0),
            failed: std.atomic.Value(bool) = .init(false),

            fn one(shared: *@This(), eight: u32, worker: u32) void {
                const pairs = shared.solve(eight, worker) catch return shared.failed.store(true, .monotonic);
                _ = shared.pairs.fetchAdd(pairs, .monotonic);
            }

            fn solve(shared: *@This(), eight: usize, worker: usize) !u64 {
                const own = shared.eights;
                const numeric = &own.factors[eight];
                const lanes = own.cut.lanes(eight);
                // The planes stay where every harmonic stood on the order's own; else each begins as if it had none.
                if (!shared.again or numeric.own.items.len > 0 or numeric.seat == .owned) {
                    const anew: sparse_lu.ComplexNumeric = try .init(shared.gpa, numeric.lane_count);
                    numeric.deinit(shared.gpa);
                    numeric.* = anew;
                }
                var omegas: [spectral.eight]f64 = undefined;
                for (omegas[0..lanes], eight * spectral.eight..) |*w, k| w.* = @as(f64, @floatFromInt(k)) * shared.omega;
                const size = shared.points.conductance_slots * lanes;
                const matrices: Split([]f64) = .{ .re = own.matrices.re[worker * shared.room ..][0..size], .im = own.matrices.im[worker * shared.room ..][0..size] };
                small_signal.admittance.fill(shared.points, @as(*const [spectral.eight]u32, &@splat(0))[0..lanes], omegas[0..lanes], matrices);
                return sparse_lu.factor(own.order.?.symbolic(), numeric, .{ .re = matrices.re, .im = matrices.im }, .of(shared.context.accuracy), shared.gpa, &own.solo, shared.context.width);
            }
        };
        var shared: Shared = .{ .eights = eights, .gpa = gpa, .context = context, .points = points, .omega = omega, .again = try eights.follow(gpa, context, ordered, points.conductance), .room = room };
        context.pool.run(count, &shared, Shared.one);
        if (shared.failed.load(.monotonic)) return error.OutOfMemory;
        return shared.pairs.load(.monotonic);
    }

    /// `out = M^-1 in`: the harmonics of the samples `in`, each solved on its own `G + jkwC`, and back. Allocates nothing.
    pub fn answer(eights: *Eights, context: anytype, roots: spectral.Roots, in: []const f64, out: []f64) void {
        spectral.forwardReal(context.pool, roots, in, eights.bins);
        const Shared = struct { eights: *Eights, width: exec.Width };
        context.pool.run(@intCast(eights.factors.len), &Shared{ .eights = eights, .width = context.width }, struct {
            fn one(shared: *const Shared, eight: u32, _: u32) void {
                const own = shared.eights;
                const n = own.bins.re.len / own.cut.harmonics;
                const from, const size = .{ own.cut.at(n, 0, eight), n * own.cut.lanes(eight) };
                sparse_lu.solve(&own.factors[eight], .{ .re = own.bins.re[from..][0..size], .im = own.bins.im[from..][0..size] }, &own.solo, shared.width);
            }
        }.one);
        spectral.inverseReal(context.pool, roots, .{ .re = eights.bins.re, .im = eights.bins.im }, out);
    }

    // ---- private ----

    /// Takes the order of `conductance`. Whether it is the last one, whose planes the factors then keep.
    fn follow(eights: *Eights, gpa: Allocator, context: anytype, ordered: *const sparse_lu.Symbolic, conductance: []const f64) Allocator.Error!bool {
        var order: Order = try .init(gpa, ordered, conductance, 0, 1, context.accuracy, context.pool);
        if (eights.order) |*last| {
            if (last.ordered == ordered and std.mem.eql(u32, last.symbolic().step_of_row, order.symbolic().step_of_row)) {
                order.deinit(gpa);
                return true;
            }
            last.deinit(gpa);
        }
        eights.order = order;
        return false;
    }
};
