//! The determinant of a sparse pencil as a count of its roots: the pencil and
//! a range of sizes in; how many roots lie within each of a row of circles, a
//! decade apart, and `log |det(A + z B)|` wherever it is asked for, out. The mean
//! of that logarithm over a circle grows by one a factor of e in the radius
//! for every root inside (Jensen), and four points on a half circle, eight with
//! their mirror images, give the mean of a root ten times nearer or farther to 1e-9.
//! A logarithm is a sum over the pivots of a factor, a batch of points its
//! lanes. The order of the pivots is chosen once a circle and kept, for a
//! factor that looks for them anew costs ten that do not.
//! Cites: Ahlfors, Complex Analysis, 3rd ed., 5.3.1 (Jensen's formula);
//! Kamgnia and Philippe, ETNA 40 (2013) 1 (eigenvalues counted by the
//! determinant of a sparse factor); Chen and Demmel, LAA 309 (2000) 261
//! (balancing by products alone); docs/DECISIONS.md PZ1.
//!
//! Contents:
//! - `pub const angles`, `pub const step`: the points of a half circle, and the ratio of two circles.
//! - `pub const Error`: why nothing can be counted.
//! - `pub const Determinant = struct`: the pencil and its circles.
//!     - `pub fn count(determinant: *Determinant, wanted: usize, circles: usize) Error!usize`
//!     - `pub fn pencilAt(determinant: *const Determinant, z: Complex) window.Pencil`
//!     - `pub fn logsAt(determinant: *Determinant, points: []const Complex, out: []f64, rounded: ?[]bool) Allocator.Error!void`
//!     - `pub fn decadeOf(determinant: *const Determinant, z: Complex) ?usize`
//!     - `pub fn decades(determinant: *const Determinant) usize`
//!     - `pub fn deinit(determinant: *Determinant) void`
//! - `pub fn growth(logs: []const f64, j: usize) f64`, `pub fn mean(logs: []const f64, j: usize) f64`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const sparse_lu = @import("../sparse_lu/root.zig");
const window = @import("window.zig");
const laneIndex = core.lanes.laneIndex;

/// Points on a half circle.
pub const angles = 4;
/// Between two circles.
pub const step = 10.0;

/// Why nothing can be counted.
pub const Error = Allocator.Error || error{
    /// The determinant is zero for every `s`, or rounding alone: its logarithm settles on no whole number of roots.
    SingularPencil,
};

/// A pencil, and the circles its roots are counted on.
pub const Determinant = struct {
    gpa: Allocator,
    /// What lives as long as the search.
    arena: Allocator,
    pencil: window.Pencil,
    pool: *exec.Pool,
    /// One worker's, for what a worker does by itself.
    solo: *exec.Pool,
    /// The smallest circle's radius; circle `j` is `step^j` times as large.
    smallest: f64,
    /// The pivots' order that each circle's own first factor chose, the pencil's where that held: `A` leads near the origin and `B` far
    /// out, and a factor that finds its pivots anew costs ten that find them where they were.
    orders: []?sparse_lu.Symbolic = &.{},
    /// Whether windows look from the circles too, which want units that suit; a count wants none.
    looked_from: bool = true,
    /// The unknowns' units that suit each circle, one after the other.
    units: []f64 = &.{},
    /// `log |det|` at `angles` points of each circle, no number where rounding made it.
    points: []Complex = &.{},
    logs: []f64 = &.{},
    /// The circles counted by, `low .. high + 1`; and the last within which every root is asked for, whose count the roots between it and
    /// `high` still touch.
    low: usize = 0,
    high: usize = 0,
    asked: usize = 0,
    /// Whether the count is one number at last, however far out.
    settled: bool = true,

    /// The pencil with the order of its pivots that suits `z`.
    pub fn pencilAt(determinant: *const Determinant, z: Complex) window.Pencil {
        var pencil = determinant.pencil;
        const nearest = @round(@log(z.magnitude() / determinant.smallest) / @log(step));
        // Within the smallest circle that counts rounding chooses, and the origin's logarithm is no number that a circle has.
        const least: f64 = @floatFromInt(determinant.low);
        const circle: usize = @intFromFloat(if (nearest > least) @min(nearest, @as(f64, @floatFromInt(determinant.orders.len - 1))) else least);
        if (determinant.orders[circle]) |*suited| pencil.symbolic = suited;
        const n = pencil.units.len;
        pencil.units = determinant.units[circle * n ..][0..n];
        return pencil;
    }

    /// Finds the order of each circle.
    fn putInOrder(determinant: *Determinant) Allocator.Error!void {
        const Work = struct {
            determinant: *Determinant,
            short: std.atomic.Value(bool) = .init(false),

            fn one(work: *@This(), index: u32, _: u32) void {
                work.determinant.orderOf(index) catch work.short.store(true, .monotonic);
            }
        };
        var work: Work = .{ .determinant = determinant };
        determinant.pool.run(@intCast(determinant.orders.len), &work, Work.one);
        if (work.short.load(.monotonic)) return error.OutOfMemory;
    }

    fn orderOf(determinant: *Determinant, circle: usize) Allocator.Error!void {
        const gpa = determinant.gpa;
        const pencil = determinant.pencil;
        var numeric: sparse_lu.ComplexNumeric = try .init(gpa, 1);
        defer numeric.deinit(gpa);
        const matrix = try sparse_lu.allocatePlane(gpa, .complex, pencil.a.len);
        defer sparse_lu.freePlane(gpa, matrix);
        window.shifted(pencil, determinant.points[circle * angles], matrix, 0, 1);
        _ = try sparse_lu.factor(pencil.symbolic, &numeric, .{ .re = matrix.re, .im = matrix.im }, pencil.pivoting, gpa, determinant.solo, pencil.width);
        if (determinant.looked_from and !numeric.singular[0]) try determinant.balance(&numeric, determinant.units[circle * pencil.units.len ..][0..pencil.units.len]);
        // The planes go without the structure they lie on, which stays here.
        if (numeric.seat == .owned) {
            determinant.orders[circle] = numeric.seat.owned;
            numeric.seat = .{ .borrowed = pencil.symbolic };
        }
    }

    /// The units in which `M = (A + z B)^-1 B` has rows as large as its columns, by products with vectors of signs alone (Chen and
    /// Demmel). Along a chain of stages the voltages shrink a billion times and what they do to its end grows as much; in volts all round
    /// such a matrix has no eigenvalues to rounding, in units of its own it is as good as any.
    fn balance(determinant: *Determinant, numeric: *sparse_lu.ComplexNumeric, units: []f64) Allocator.Error!void {
        const gpa = determinant.gpa;
        const pencil = determinant.pencil;
        const n = units.len;
        const starts = pencil.pattern.column_starts;
        const rows = try sparse_lu.allocatePlane(gpa, .complex, n);
        defer sparse_lu.freePlane(gpa, rows);
        const columns = try sparse_lu.allocatePlane(gpa, .complex, n);
        defer sparse_lu.freePlane(gpa, columns);
        const scratch = try gpa.alloc(f64, 3 * n);
        defer gpa.free(scratch);
        const signs, const across, const down = .{ scratch[0..n], scratch[n..][0..n], scratch[2 * n ..] };
        var random: std.Random.DefaultPrng = .init(0x5eed);
        var first: f64 = 0;
        for (0..balancings) |turn| {
            @memset(scratch[n..], 0);
            for (0..guesses) |_| {
                for (signs) |*sign| sign.* = if (random.random().boolean()) 1 else -1;
                // `D^-1 M D` on the signs: the squares of its rows.
                @memset(rows.re, 0);
                @memset(rows.im, 0);
                for (0..n) |column| for (starts[column]..starts[column + 1]) |slot| {
                    rows.re[pencil.pattern.row_of[slot].index()] += pencil.b[slot] * units[column] * signs[column];
                };
                sparse_lu.solve(numeric, rows, determinant.solo, pencil.width);
                // Its transpose on them: those of its columns.
                for (columns.re, columns.im, signs, units) |*re, *im, sign, unit| {
                    re.* = sign / unit;
                    im.* = 0;
                }
                sparse_lu.solveTransposed(numeric, columns, determinant.solo, pencil.width);
                for (0..n) |column| {
                    var sum: [2]f64 = .{ 0, 0 };
                    for (starts[column]..starts[column + 1]) |slot| {
                        const row = pencil.pattern.row_of[slot].index();
                        sum[0] += pencil.b[slot] * columns.re[row];
                        sum[1] += pencil.b[slot] * columns.im[row];
                    }
                    const unit = units[column] * units[column];
                    across[column] += (rows.re[column] * rows.re[column] + rows.im[column] * rows.im[column]) / unit;
                    down[column] += (sum[0] * sum[0] + sum[1] * sum[1]) * unit;
                }
            }
            var whole: f64 = 0;
            for (across) |square| whole += square / @as(f64, @floatFromInt(n));
            if (turn == 0) first = whole;
            if (turn + 1 == balancings) {
                // Units that do not make the matrix a good deal smaller are but the guesses' own.
                if (!(whole < worth * worth * first)) @memset(units, 1);
                return;
            }
            for (units, across, down) |*unit, square, other| {
                // An unknown without charge moves no other: it is only to be no larger than they are.
                const times = @sqrt(@sqrt(square / if (other > 0) other else whole));
                if (std.math.isFinite(times) and times > 0) unit.* *= times;
            }
        }
    }

    /// `log |det(A + z B)|` at every one of `points`, a batch of them the lanes of one factor, no number where it is
    /// zero; and into `rounded`, if it is asked for, where rounding alone can have made a pivot.
    pub fn logsAt(determinant: *Determinant, points: []const Complex, out: []f64, rounded: ?[]bool) Allocator.Error!void {
        const Work = struct {
            determinant: *Determinant,
            points: []const Complex,
            out: []f64,
            lanes: usize,
            rounded: ?[]bool,
            short: std.atomic.Value(bool) = .init(false),

            fn batch(work: *@This(), index: u32, _: u32) void {
                const first = index * work.lanes;
                const end = @min(first + work.lanes, work.points.len);
                work.determinant.logsOf(work.points[first..end], work.out[first..end], if (work.rounded) |told| told[first..end] else null) catch work.short.store(true, .monotonic);
            }
        };
        // As many as leave a worker's planes within 16 MB.
        const entries = determinant.pencil.symbolic.lower_steps.len + determinant.pencil.symbolic.upper_steps.len;
        const lanes: usize = if (entries < 1 << 17) 8 else if (entries < 1 << 18) 4 else 1;
        var work: Work = .{ .determinant = determinant, .points = points, .out = out, .lanes = lanes, .rounded = rounded };
        determinant.pool.run(@intCast(std.math.divCeil(usize, points.len, lanes) catch unreachable), &work, Work.batch);
        if (work.short.load(.monotonic)) return error.OutOfMemory;
    }

    /// One batch, on the worker that calls it.
    fn logsOf(determinant: *Determinant, points: []const Complex, out: []f64, rounded: ?[]bool) Allocator.Error!void {
        const gpa = determinant.gpa;
        const pencil = determinant.pencilAt(points[0]);
        const lanes = points.len;
        var numeric: sparse_lu.ComplexNumeric = try .init(gpa, @intCast(lanes));
        defer numeric.deinit(gpa);
        const matrix = try sparse_lu.allocatePlane(gpa, .complex, pencil.a.len * lanes);
        defer sparse_lu.freePlane(gpa, matrix);
        for (points, 0..) |at, lane| window.shifted(pencil, at, matrix, lane, lanes);
        // A count is a hundredth of a logarithm: beside a root, where a pivot is small wherever it stands, the order kept will do.
        const pivoting: sparse_lu.Pivoting = if (rounded == null) .{ .relative = 1e-10, .absolute = pencil.pivoting.absolute } else pencil.pivoting;
        _ = try sparse_lu.factor(pencil.symbolic, &numeric, .{ .re = matrix.re, .im = matrix.im }, pivoting, gpa, determinant.solo, pencil.width);
        for (out, 0..) |*log, lane| {
            if (rounded) |told| told[lane] = numeric.singular[lane] or numeric.isRounded(lane);
            if (numeric.singular[lane]) {
                log.* = std.math.nan(f64);
                continue;
            }
            const epoch = numeric.epoch_of_lane[lane];
            const own = epoch < numeric.own.items.len;
            const pivots = if (own) numeric.own.items[epoch].diagonal else numeric.diagonal;
            var sum: f64 = 0;
            for (0..pencil.pattern.unknownCount()) |pivot| {
                const at = if (own) pivot else laneIndex(pivot, lane, lanes);
                sum += @log(pivots.re[at] * pivots.re[at] + pivots.im[at] * pivots.im[at]);
            }
            log.* = sum / 2;
        }
    }

    /// Counts the roots by size: which circles tell, and how many lie within the last of them that is asked for.
    pub fn count(determinant: *Determinant, wanted: usize, circles: usize) Error!usize {
        determinant.points = try determinant.arena.alloc(Complex, circles * angles);
        determinant.logs = try determinant.arena.alloc(f64, circles * angles);
        for (determinant.points, 0..) |*point, k| {
            const angle = std.math.pi * (@as(f64, @floatFromInt(k % angles)) + 0.5) / angles;
            const radius = determinant.smallest * std.math.pow(f64, step, @floatFromInt(k / angles));
            point.* = .init(radius * @cos(angle), radius * @sin(angle));
        }
        determinant.orders = try determinant.arena.alloc(?sparse_lu.Symbolic, circles);
        @memset(determinant.orders, null);
        determinant.units = try determinant.arena.alloc(f64, circles * determinant.pencil.units.len);
        @memset(determinant.units, 1);
        try determinant.putInOrder();
        const rounded = try determinant.arena.alloc(bool, circles * angles);
        try determinant.logsAt(determinant.points, determinant.logs, rounded);
        // The farthest three steps in a row that agree on a whole number. It is the count if they are the last there are: where the
        // logarithm goes on moving behind them, for terms that cancel have left rounding in it (a chain at infinity inside the block, a
        // farad afloat beside femtofarads), nobody knows how many roots there are, and only what lies within the last circle before that is asked for.
        var last = circles - 1;
        while (last >= 3 and !determinant.agrees(last)) last -= 1;
        determinant.settled = last == circles - 1;
        while (!determinant.settled and last + 1 < circles) : (last += 1) {
            const touched = std.mem.findScalar(bool, rounded[(last + 1) * angles ..][0..angles], true) != null;
            // Nor does a count ever fall.
            if (touched or !(growth(determinant.logs, last) > growth(determinant.logs, @max(last, 1) - 1) - 0.1)) break;
        }
        if (last < 3) return error.SingularPencil;
        // The circles down to where rounding makes pivots: what lies within is counted by the smallest of them.
        determinant.low = last;
        while (determinant.low > 0 and std.mem.findScalar(bool, rounded[(determinant.low - 1) * angles ..][0..angles], true) == null) determinant.low -= 1;
        if (last - determinant.low < 3) determinant.low = last - 3;
        const total = @round(growth(determinant.logs, last - 1));
        determinant.high = last;
        determinant.asked = last;
        if (@as(f64, @floatFromInt(wanted)) < total) for (determinant.low..last) |j| if (growth(determinant.logs, j) >= @as(f64, @floatFromInt(wanted)) - 1e-3) {
            determinant.asked = j + 1;
            determinant.high = @min(j + 2, last);
            break;
        };
        return @intFromFloat(@max(total, 0));
    }

    /// Whether the count is one whole number over the last three steps up to circle `j`.
    fn agrees(determinant: *const Determinant, j: usize) bool {
        if (j < 3) return false;
        const inside = growth(determinant.logs, j - 1);
        return for ([_]f64{ @round(inside), growth(determinant.logs, j - 2), growth(determinant.logs, j - 3) }) |other| {
            if (!(@abs(inside - other) < 1e-3)) break false;
        } else true;
    }

    /// The decade of `z` among the circles counted by, the first all that lies within the smallest of them, or null.
    pub fn decadeOf(determinant: *const Determinant, z: Complex) ?usize {
        const decade = @floor(@log(z.magnitude() / determinant.smallest) / @log(step)) - @as(f64, @floatFromInt(determinant.low)) + 1;
        if (!(decade < @as(f64, @floatFromInt(determinant.decades())))) return null;
        return @intFromFloat(@max(decade, 0));
    }

    pub fn decades(determinant: *const Determinant) usize {
        return determinant.high - determinant.low + 1;
    }

    /// Frees the orders.
    pub fn deinit(determinant: *Determinant) void {
        for (determinant.orders) |*suited| if (suited.*) |*own| own.deinit(determinant.gpa);
    }
};

const Complex = std.math.Complex(f64);

/// Rounds of balancing a circle, and vectors of signs a round, whose mean tells a row's size to a factor of two or so.
const balancings = 5;
const guesses = 4;
/// The size, over what it was, under which a balanced matrix is worth its units.
const worth = 0.1;

/// How many roots lie within circles `j` and `j + 1` of `logs`, on the mean of all between.
pub fn growth(logs: []const f64, j: usize) f64 {
    return (mean(logs, j + 1) - mean(logs, j)) / @log(step);
}

/// The mean of `logs` over circle `j`.
pub fn mean(logs: []const f64, j: usize) f64 {
    var sum: f64 = 0;
    for (logs[j * angles ..][0..angles]) |log| sum += log;
    return sum / angles;
}
