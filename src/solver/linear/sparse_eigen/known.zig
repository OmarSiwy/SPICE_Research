//! The roots a search has found so far, from windows that overlap: their values
//! with bounds in; groups of what stands together, how often each group counts,
//! and what of the determinant they explain, out. Two windows that see one root
//! see it as far apart as their bounds, so within those it is the same; and
//! values nearer each other than rounding tells apart, or than the determinant
//! can count alone, are one group.
//! Cites: Golub and Van Loan, 4th ed., 7.2 (how far rounding moves equal
//! eigenvalues); docs/DECISIONS.md PZ1.
//!
//! Contents:
//! - `pub const same`, `pub const blur_max`: how near makes a group, and how far one is joined.
//! - `pub const doubt`: the bound from which a root is in doubt.
//! - `pub const Value = struct`: a value of a window, and which window's.
//! - `pub const Group = struct`: values that count together.
//! - `pub const Disc = struct`: a part of the plane.
//! - `pub const Known = struct`: all of them.
//!     - `pub fn learn(known: *Known, values: []const window.Value, by: u32) Allocator.Error!void`
//!     - `pub fn gather(known: *Known) Allocator.Error!void`
//!     - `pub fn riseOf(known: *const Known, group: Group, points: [2]Complex) f64`
//!     - `pub fn number(known: *const Known) usize`
//!     - `pub fn unexplained(known: *const Known, points: []const Complex, logs: []const f64, rest: []f64, pool: *exec.Pool) void`
//!     - `pub fn isCounted(known: *const Known, group: Group) bool`
//!     - `pub fn settle(known: *Known, group: *Group, count: f64) Allocator.Error!void`, `pub fn unsettle(known: *Known, group: Group) void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const window = @import("window.zig");

/// Nearer than this share of their size, two roots are of one group.
pub const same = 1e-10;
/// As far as this share groups are joined that cannot be counted alone; as far as `doubt` where no look has helped.
pub const blur_max = 1e-6;
/// A root whose bound is more than this share of it is in doubt.
pub const doubt = 1e-3;

/// A value of a window, and which window's.
pub const Value = struct { s: Complex, off: f64, by: u32 };

/// Values nearer each other than rounding or `same` tells apart: `size` of them from `first` on, the best known first. They are `mass`
/// roots, a pair two, and stand for `count`.
pub const Group = struct { center: Complex, extent: f64, off: f64, first: u32, size: u32, mass: u32, count: f64 };

/// A part of the plane.
pub const Disc = struct { center: Complex, radius: f64 };

/// The values and their groups.
pub const Known = struct {
    gpa: Allocator,
    /// What lives as long as the search.
    arena: Allocator,
    values: std.ArrayList(Value) = .empty,
    groups: std.ArrayList(Group) = .empty,
    /// How often the groups stand that the determinant has counted, by their centre's bits.
    sure: std.AutoHashMapUnmanaged([2]u64, f64) = .empty,
    /// Within each of these what is known is one group.
    blurs: std.ArrayList(Disc) = .empty,

    /// Takes in the values of window `by`. Within both their bounds of another window's they are the same roots, and the window that saw more
    /// of them there keeps them, or as many of them better.
    pub fn learn(known: *Known, values: []const window.Value, by: u32) Allocator.Error!void {
        const all = &known.values;
        const before = all.items.len;
        for (values) |value| try all.append(known.arena, .{ .s = value.s, .off = value.off, .by = by });
        const own = all.items[before..];
        const lost = try known.gpa.alloc(bool, all.items.len);
        defer known.gpa.free(lost);
        @memset(lost, false);
        for (own, before..) |value, at| {
            var others: usize = 0;
            var best = std.math.inf(f64);
            for (all.items[0..before]) |other| if (isSame(value, other)) {
                others += 1;
                best = @min(best, other.off);
            };
            if (others == 0) continue;
            var here: usize = 0;
            for (own) |other| here += @intFromBool(isSame(value, other));
            lost[at] = here < others or (here == others and value.off >= best);
            if (!lost[at]) for (all.items[0..before], lost[0..before]) |other, *gone| {
                gone.* = gone.* or isSame(value, other);
            };
        }
        var kept: usize = 0;
        for (all.items, lost) |value, gone| if (!gone) {
            all.items[kept] = value;
            kept += 1;
        };
        all.shrinkRetainingCapacity(kept);
    }

    /// Sorts the values and joins those that stand together; a group counts as often as it was seen until the determinant has counted it.
    pub fn gather(known: *Known) Allocator.Error!void {
        const values = known.values.items;
        std.mem.sort(Value, values, {}, leftOf);
        const leader = try known.gpa.alloc(u32, values.len);
        defer known.gpa.free(leader);
        var widest: f64 = 0;
        for (leader, values, 0..) |*own, value, k| {
            own.* = @intCast(k);
            widest = @max(widest, 10 * value.off);
        }
        for (known.blurs.items) |blur| widest = @max(widest, 2 * blur.radius);
        for (values, 0..) |value, k| for (values[k + 1 ..], k + 1..) |other, l| {
            const apart = along(other.s) - along(value.s);
            const link = @max(same * value.s.magnitude(), @min(10 * @max(value.off, other.off), 3 * doubt * value.s.magnitude()));
            if (apart > @max(same * value.s.magnitude(), widest)) break;
            if (other.s.sub(value.s).magnitude() > link and !known.isBlurred(value.s, other.s)) continue;
            const p, const q = .{ leaderOf(leader, @intCast(k)), leaderOf(leader, @intCast(l)) };
            leader[@max(p, q)] = @min(p, q);
        };
        while (try known.regroup(leader)) {}
    }

    /// What one more root of `group` adds to the determinant's logarithm from one point to the other, on the mean of its values.
    pub fn riseOf(known: *const Known, group: Group, points: [2]Complex) f64 {
        var rise: f64 = 0;
        for (known.values.items[group.first..][0..group.size]) |member| for ([_]Complex{ member.s, member.s.conjugate() }, 0..) |s, half| {
            if (half == 1 and s.im == 0) continue;
            rise += @log(points[1].sub(s).magnitude() / points[0].sub(s).magnitude());
        };
        return rise / @as(f64, @floatFromInt(group.mass));
    }

    /// The roots known, a pair for two.
    pub fn number(known: *const Known) usize {
        var sum: f64 = 0;
        for (known.groups.items) |group| sum += @round(group.count);
        return @intFromFloat(sum);
    }

    /// What of the determinant's logarithms at `points` the roots known do not explain, into `rest`.
    pub fn unexplained(known: *const Known, points: []const Complex, logs: []const f64, rest: []f64, pool: *exec.Pool) void {
        const Work = struct {
            known: *const Known,
            points: []const Complex,
            logs: []const f64,
            rest: []f64,

            fn eight(work: *@This(), index: u32, _: u32) void {
                const own = work.known;
                const first = @as(usize, index) * 8;
                const end = @min(first + 8, work.rest.len);
                var x: [8]f64 = @splat(1);
                var y: [8]f64 = @splat(1);
                for (work.points[first..end], 0..) |point, lane| {
                    x[lane] = point.re;
                    y[lane] = point.im;
                }
                var sum: Eight = @splat(0);
                for (own.groups.items) |group| {
                    const weight: Eight = @splat(group.count / @as(f64, @floatFromInt(group.mass)) / 2);
                    for (own.values.items[group.first..][0..group.size]) |member| {
                        const across = @as(Eight, x) - @as(Eight, @splat(member.s.re));
                        const up = @as(Eight, y) - @as(Eight, @splat(member.s.im));
                        sum += weight * @log(across * across + up * up);
                        if (member.s.im == 0) continue;
                        const down = @as(Eight, y) + @as(Eight, @splat(member.s.im));
                        sum += weight * @log(across * across + down * down);
                    }
                }
                const sums: [8]f64 = sum;
                for (work.rest[first..end], work.logs[first..end], sums[0 .. end - first]) |*left, log, found| left.* = log - found;
            }
        };
        var work: Work = .{ .known = known, .points = points, .logs = logs, .rest = rest };
        pool.run(@intCast(std.math.divCeil(usize, rest.len, 8) catch unreachable), &work, Work.eight);
    }

    /// Whether the determinant has counted `group`.
    pub fn isCounted(known: *const Known, group: Group) bool {
        return known.sure.contains(keyOf(group.center));
    }

    /// Counts `group` as the determinant does, from here on.
    pub fn settle(known: *Known, group: *Group, count: f64) Allocator.Error!void {
        group.count = count;
        try known.sure.put(known.arena, keyOf(group.center), count);
    }

    /// Takes the count of `group` back.
    pub fn unsettle(known: *Known, group: Group) void {
        _ = known.sure.remove(keyOf(group.center));
    }

    fn isBlurred(known: *const Known, x: Complex, y: Complex) bool {
        return for (known.blurs.items) |blur| {
            if (x.sub(blur.center).magnitude() <= blur.radius and y.sub(blur.center).magnitude() <= blur.radius) break true;
        } else false;
    }

    /// The groups that `leader` names, their members side by side; two of which one lies within the other's own extent or bound
    /// become one, and true, for no circle counts either alone.
    fn regroup(known: *Known, leader: []u32) Allocator.Error!bool {
        const values = known.values.items;
        const Pair = struct { leader: u32, value: Value };
        const pairs = try known.gpa.alloc(Pair, values.len);
        defer known.gpa.free(pairs);
        for (pairs, values, 0..) |*pair, value, k| pair.* = .{ .leader = leaderOf(leader, @intCast(k)), .value = value };
        std.mem.sort(Pair, pairs, {}, struct {
            fn before(_: void, x: Pair, y: Pair) bool {
                return if (x.leader != y.leader) x.leader < y.leader else x.value.off < y.value.off;
            }
        }.before);
        known.groups.clearRetainingCapacity();
        for (pairs, values, 0..) |pair, *value, k| {
            value.* = pair.value;
            leader[k] = if (k > 0 and pairs[k - 1].leader == pair.leader) leader[k - 1] else @intCast(k);
            if (k == 0 or pairs[k - 1].leader != pair.leader) try known.groups.append(known.arena, .{ .center = .init(0, 0), .extent = 0, .off = 0, .first = @intCast(k), .size = 0, .mass = 0, .count = 0 });
            known.groups.items[known.groups.items.len - 1].size += 1;
        }
        for (known.groups.items) |*group| {
            const members = values[group.first..][0..group.size];
            for (members) |member| group.center = group.center.add(member.s);
            group.center = group.center.div(.init(@floatFromInt(group.size), 0));
            for (members) |member| {
                group.extent = @max(group.extent, member.s.sub(group.center).magnitude());
                group.off = @max(group.off, member.off);
                group.mass += if (member.s.im == 0) 1 else 2;
            }
            group.count = known.sure.get(keyOf(group.center)) orelse @floatFromInt(group.mass);
        }
        var most: f64 = 0;
        for (known.groups.items) |group| most = @max(most, group.extent, 3 * group.off);
        var joined = false;
        // By their first members along one line; a centre lies within its extent of its own first.
        for (known.groups.items, 0..) |group, k| for (known.groups.items[k + 1 ..]) |other| {
            if (along(other.center) - along(group.center) > 3 * (most + @max(group.extent, 3 * group.off))) break;
            const near = @max(group.extent, other.extent, 3 * group.off, 3 * other.off);
            if (other.center.sub(group.center).magnitude() - group.extent - other.extent > near) continue;
            leader[leaderOf(leader, other.first)] = leaderOf(leader, group.first);
            joined = true;
        };
        return joined;
    }
};

const Complex = std.math.Complex(f64);
const Eight = @Vector(8, f64);

// ---- private ----

/// Whether two values may be one root, within both their bounds.
fn isSame(x: Value, y: Value) bool {
    return x.s.sub(y.s).magnitude() <= 3 * (x.off + y.off) + 1e-12 * x.s.magnitude();
}

fn keyOf(center: Complex) [2]u64 {
    return .{ @bitCast(center.re), @bitCast(center.im) };
}

/// The first member of `k`'s group, the way there halved.
fn leaderOf(leader: []u32, k: u32) u32 {
    var at = k;
    while (leader[at] != at) {
        leader[at] = leader[leader[at]];
        at = leader[at];
    }
    return at;
}

/// Where `s` lies along a slanting line, on which neither the poles of resistors nor those of coils fall together: no two points are
/// farther apart there than in the plane.
fn along(s: Complex) f64 {
    return 0.6 * s.re + 0.8 * s.im;
}

fn leftOf(_: void, x: Value, y: Value) bool {
    if (along(x.s) != along(y.s)) return along(x.s) < along(y.s);
    if (x.s.im != y.s.im) return x.s.im < y.s.im;
    return x.off < y.off;
}

// ---- tests ----

const testing = std.testing;

test "a group that rounding has split into a pair and a real value counts roots, a pair for two" {
    // Oracle: by hand. Four roots at -1 in the products `(z + 1)^4`: one window saw one of them on the real line and two as a pair a
    // hair off it. From 1e-6 to three times that above -1 the logarithm of four rises by 4 log 3, and each root's share is log 3.
    const gpa = testing.allocator;
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    var known: Known = .{ .gpa = gpa, .arena = memory.allocator() };
    try known.learn(&.{ .{ .s = .init(-1, 0), .off = 1e-12 }, .{ .s = .init(-1, 1e-12), .off = 1e-12 } }, 0);
    try known.gather();
    try testing.expectEqual(1, known.groups.items.len);
    try testing.expectEqual(3, known.number());
    const group = &known.groups.items[0];
    const rise = known.riseOf(group.*, .{ .init(-1, 1e-6), .init(-1, 3e-6) });
    try testing.expectApproxEqAbs(@log(3.0), rise, 1e-5);
    try known.settle(group, @round(4 * @log(3.0) / rise));
    try testing.expectEqual(4, known.number());
    // Its logarithm at a point elsewhere is that of four.
    var rest: [1]f64 = undefined;
    var pool = try exec.Pool.init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    known.unexplained(&.{.init(1, 0)}, &.{4 * @log(2.0)}, &rest, &pool);
    try testing.expectApproxEqAbs(0, rest[0], 1e-9);
}

test "of two windows that see the same roots the one that saw more of them keeps them" {
    // Oracle: by hand: a double root seen once from afar and twice from near, and one that only the first window saw.
    const gpa = testing.allocator;
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    var known: Known = .{ .gpa = gpa, .arena = memory.allocator() };
    try known.learn(&.{ .{ .s = .init(-2, 0), .off = 1e-7 }, .{ .s = .init(-5, 3), .off = 1e-9 } }, 0);
    try known.learn(&.{ .{ .s = .init(-2.0000001, 0), .off = 1e-12 }, .{ .s = .init(-2.0000001, 0), .off = 1e-12 } }, 1);
    try known.gather();
    try testing.expectEqual(4, known.number());
    try testing.expectEqual(2, known.groups.items.len);
    try testing.expectEqual(-5, known.groups.items[1].center.re); // farther along the slanting line than -2
}
