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
//! determinant of a sparse factor); docs/DECISIONS.md PZ1.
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
//! - `pub fn growth(logs: []const f64, j: usize) f64`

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
    /// `log |det|` at `angles` points of each circle, no number where rounding made it.
    points: []Complex = &.{},
    logs: []f64 = &.{},
    /// The circles counted by, `low .. high + 1`; and the last within which every root is asked for, whose count the roots between it and
    /// `high` still touch.
    low: usize = 0,
    high: usize = 0,
    asked: usize = 0,

    /// The pencil with the order of its pivots that suits `z`.
    pub fn pencilAt(determinant: *const Determinant, z: Complex) window.Pencil {
        var pencil = determinant.pencil;
        const circle = @round(@log(z.magnitude() / determinant.smallest) / @log(step));
        const last: f64 = @floatFromInt(determinant.orders.len - 1);
        // The origin's logarithm is no number that a circle has.
        const own = &determinant.orders[@intFromFloat(if (circle > 0) @min(circle, last) else 0)];
        if (own.*) |*suited| pencil.symbolic = suited;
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
        // The planes go without the structure they lie on, which stays here.
        if (numeric.seat == .owned) {
            determinant.orders[circle] = numeric.seat.owned;
            numeric.seat = .{ .borrowed = pencil.symbolic };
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
        try determinant.putInOrder();
        const rounded = try determinant.arena.alloc(bool, circles * angles);
        try determinant.logsAt(determinant.points, determinant.logs, rounded);
        // The farthest three steps in a row that agree on a whole number: rounding may count one too many out there, and that is told,
        // where one too few would be lost in silence.
        var last = circles - 1;
        while (last >= 3 and !determinant.agrees(last)) last -= 1;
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

/// How many roots lie within circles `j` and `j + 1` of `logs`, on the mean of all between.
pub fn growth(logs: []const f64, j: usize) f64 {
    return (mean(logs, j + 1) - mean(logs, j)) / @log(step);
}

// ---- private ----

/// The mean of circle `j`'s logarithms.
fn mean(logs: []const f64, j: usize) f64 {
    var sum: f64 = 0;
    for (logs[j * angles ..][0..angles]) |log| sum += log;
    return sum / angles;
}
