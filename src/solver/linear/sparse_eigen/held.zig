//! A list of roots held against its pencil's determinant: a block and all the
//! roots somebody found for it in; how many there are, and between which sizes
//! the list and the determinant differ, out. `log |det(A + z B)|` less that of
//! the list's own product is one number wherever it is asked for if the list is
//! right, so it is asked near the origin, far out, and a thousandth or two of
//! its size beside each root. Where the answers differ, circles a decade apart
//! tell how many roots there are and which decades have too few or too many.
//! They do not see that a crowd has become a ring; the points beside it do.
//! Cites: docs/DECISIONS.md PZ1.
//!
//! Contents:
//! - `pub const Held = struct`: what the determinant says of a list.
//! - `pub fn against(gpa: Allocator, block: sparse_eigen.Block, roots: []const Root, pool: *exec.Pool) counting.Error!Held`

const std = @import("std");
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const sparse_lu = @import("../sparse_lu/root.zig");
const dense_eigen = @import("../dense_eigen.zig");
const sparse_eigen = @import("../sparse_eigen.zig");
const counting = @import("determinant.zig");
const Root = dense_eigen.Root;
const step = counting.step;

/// How many roots there are, null where nobody can count them, and the sizes between which the list differs, null where it holds.
pub const Held = struct { counted: ?usize, apart: ?[2]f64 };

const Complex = std.math.Complex(f64);

/// How far beside a root the determinant is asked, over its size, by turns: `N` roots in a ring of `N` times one of the two look from there
/// as if they stood in its middle, and from the other do not.
const beside = [_]f64{ 1e-3, 2e-3 };
/// The logarithm that a list may be off by: a root that is off by as much as it is asked from makes 0.35 or 0.7.
const slack = 0.3;

/// Holds `roots`, every finite one that was found of `block`, against its determinant. Allocates scratch from `gpa` and frees it.
/// Errors: `SingularPencil` where no two circles agree. Where a chain at infinity hides the last of the count, only what lies nearer is held.
pub fn against(gpa: Allocator, block: sparse_eigen.Block, roots: []const Root, pool: *exec.Pool) counting.Error!Held {
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const arena = memory.allocator();
    const rates = try sparse_eigen.scaled(arena, block);
    if (rates.most == 0) return .{ .counted = 0, .apart = if (roots.len == 0) null else .{ 0, std.math.inf(f64) } };
    var symbolic = sparse_lu.Symbolic.init(gpa, block.pattern, .minimum_degree) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => return error.SingularPencil,
    };
    defer symbolic.deinit(gpa);
    var least = rates.least;
    for (roots) |root| if (root.s.magnitude() > 0) {
        least = @min(least, root.s.magnitude());
    };
    const smallest = least / (step * step);
    const far = rates.most * 1e9;
    var points: std.ArrayList(Complex) = .empty;
    try points.appendSlice(arena, &.{ .init(0, smallest), .init(0, far / step), .init(0, far) });
    var last: Complex = .init(0, 0);
    for (roots) |root| {
        const size = root.s.magnitude();
        if (root.s.im < 0 or size == 0 or root.s.sub(last).magnitude() <= 1e-9 * size) continue;
        last = root.s;
        // Towards the real line: a crowd's ring lies about its middle.
        try points.append(arena, .init(root.s.re, root.s.im - beside[points.items.len % beside.len] * size));
    }
    // Side by side in one factor stand points that are near in size, whose pivots are.
    std.mem.sort(Complex, points.items, {}, nearer);
    const logs = try arena.alloc(f64, points.items.len);
    const left = try arena.alloc(f64, points.items.len);
    var orders = [_]?sparse_lu.Symbolic{null};
    var determinant: counting.Determinant = .{
        .gpa = gpa,
        .arena = arena,
        .pencil = .{ .pattern = block.pattern, .a = rates.a, .b = rates.b, .symbolic = &symbolic, .units = rates.units, .pivoting = block.pivoting, .width = block.width },
        .pool = pool,
        .solo = pool,
        .smallest = smallest,
        .orders = &orders,
        .units = @constCast(rates.units),
        .looked_from = false,
    };
    defer determinant.deinit();
    try determinant.logsAt(points.items, logs, null);
    unexplained(points.items, logs, roots, left);
    if (for (left) |own| {
        if (!(@abs(own - left[0]) <= slack)) break false;
    } else true) return .{ .counted = roots.len, .apart = null };
    // Something is wrong, or rounding made it so: the circles tell where, and how many there are.
    const total = try determinant.count(std.math.maxInt(usize), @intFromFloat(@ceil(@log(far / smallest) / @log(step))));
    const rest = try arena.alloc(f64, determinant.logs.len);
    unexplained(determinant.points, determinant.logs, roots, rest);
    var apart: ?[2]f64 = null;
    for (determinant.low..determinant.asked) |j| {
        if (@abs(counting.growth(rest, j)) <= 0.1) continue;
        const inner = smallest * std.math.pow(f64, step, @floatFromInt(j));
        apart = joined(apart, .{ if (j == determinant.low) 0 else inner, inner * step });
    }
    try determinant.logsAt(points.items, logs, null);
    unexplained(points.items, logs, roots, left);
    for (points.items, left) |point, own| {
        const size = point.magnitude();
        // Beyond the last circle that counts a chain at infinity speaks; within the smallest every root is that circle's.
        const circle = @max(@round(@log(size / smallest) / @log(step)), @as(f64, @floatFromInt(determinant.low)));
        if (circle > @as(f64, @floatFromInt(determinant.asked))) continue;
        if (@abs(own - counting.mean(rest, @intFromFloat(circle))) > slack) apart = joined(apart, .{ size / 2, size * 2 });
    }
    return .{ .counted = if (determinant.settled) total else null, .apart = apart };
}

// ---- private ----

/// By size.
fn nearer(_: void, x: Complex, y: Complex) bool {
    return x.squaredMagnitude() < y.squaredMagnitude();
}

/// What of the determinant's logarithms at `points` the product of `z - root` does not explain, into `rest`. One logarithm a point:
/// exponents are added, and what is left of the product stays between 1 and 2.
fn unexplained(points: []const Complex, logs: []const f64, roots: []const Root, rest: []f64) void {
    for (points, logs, rest) |point, log, *own| {
        var exponent: i64 = 0;
        var product: f64 = 1;
        for (roots) |root| {
            const across, const up = .{ point.re - root.s.re, point.im - root.s.im };
            const bits: u64 = @bitCast(product * (across * across + up * up));
            exponent += @as(i64, @intCast(bits >> 52)) - 1023;
            product = @bitCast(bits & (1 << 52) - 1 | 1023 << 52);
        }
        own.* = log - (@as(f64, @floatFromInt(exponent)) * std.math.ln2 + @log(product)) / 2;
    }
}

fn joined(all: ?[2]f64, own: [2]f64) [2]f64 {
    const least, const most = all orelse own;
    return .{ @min(least, own[0]), @max(most, own[1]) };
}
