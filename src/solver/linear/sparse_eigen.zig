//! The finite eigenvalues of one large block of a sparse pencil, all or those
//! nearest the origin: its matrices on one pattern in; each `s` with
//! `det(A + s B) = 0`, as often as it is one, and the number of those not found
//! out. Windows (`window.zig`) find them, a round of them side by side; the
//! determinant counts them, and says when to stop and where to look.
//! *The count.* The mean of `log |det(A + z B)|` over a circle grows by one a
//! factor of e in its radius for every root inside (Jensen), so four points on a half circle a
//! decade tell how many roots each decade has, before one is known. The roots found must
//! rebuild those logarithms: a decade in which they do not is searched
//! on, and when all are explained none is lost, none invented and none counted wrong.
//! *Equal parts.* A window sees one copy or two of a root that stands a thousand
//! times. Roots nearer each other than a ten-millionth are a group, and the
//! determinant at two points beside it counts the group.
//! Cites: Ericsson and Ruhe, Math. Comp. 35 (1980) 1251 (one shift after the
//! other, and a count that proves the whole); Grimes, Lewis and Simon, SIMAX 15
//! (1994) 228 (where the next shift goes); Kamgnia and Philippe, ETNA 40 (2013) 1
//! (eigenvalues counted by a sparse factor's determinant); Ahlfors, Complex
//! Analysis, 3rd ed., 5.3.1 (Jensen's formula); docs/DECISIONS.md PZ1.
//!
//! Contents:
//! - `pub const Block = struct`: the matrices, and how a pivot is tested.
//! - `pub const Found = struct`: the roots, and how many are missing.
//!     - `pub const unknown`
//! - `pub const Error`: why no eigenvalues came out.
//! - `pub fn every(gpa: Allocator, block: Block, wanted: usize, pool: *exec.Pool) Error!Found`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const sparse_lu = @import("sparse_lu/root.zig");
const dense_eigen = @import("dense_eigen.zig");
const window = @import("window.zig");
const laneIndex = core.lanes.laneIndex;
const Complex = std.math.Complex(f64);
const Root = dense_eigen.Root;

/// `A` and `B` on one pattern with a diagonal, and how a pivot of theirs is tested.
pub const Block = struct {
    pattern: core.pattern.Pattern,
    a: []const f64,
    b: []const f64,
    pivoting: sparse_lu.Pivoting,
    width: exec.Width,
};

/// The roots, and how many of those asked for the determinant counts and no window showed.
pub const Found = struct {
    roots: []Root,
    missing: u32,

    /// In the place of `missing`: the determinant does not agree with the roots, and no number tells how.
    pub const unknown = std.math.maxInt(u32);
};

/// Why no eigenvalues came out.
pub const Error = Allocator.Error || error{
    /// The determinant is zero for every `s`, or rounding alone: its logarithm settles on no whole number of roots.
    SingularPencil,
};

const Eight = @Vector(8, f64);

/// Windows a round, whatever the workers: one pencil, one answer.
const abreast = 16;
/// Points on a half circle; with their mirror images eight, and a root ten times nearer or farther counts to 1e-9.
const angles = 4;
/// Between two circles.
const step = 10.0;
/// Nearer than this share of their size, two roots are of one group; and as far as that groups are joined that cannot be counted alone.
const same = 1e-10;
const blur_max = 1e-6;
/// How far about a value known others are looked for that it may have hidden, over its size.
const neighbourhood = 1e-4;
/// A root whose bound is more than this share of it is in doubt.
const doubt = 1e-3;
/// Rounds, and looks in a row after which no more of the determinant is explained.
const rounds_max = 100;
const idle_max = 20;

/// Where to look, and how large a disc may come of it.
const Pick = struct { at: Complex, reach: f64 };

/// A place where a root may stand: how far outside of every disc it lies, and how large a disc about it may turn out.
const Hint = struct { at: Complex, gap: f64, reach: f64 };

/// A disc in which every root is known.
const Disc = struct { center: Complex, radius: f64 };

/// A value of a window, and which window's.
const Known = struct { s: Complex, off: f64, by: u32 };

/// Values nearer each other than rounding or `same` tells apart.
const Group = struct { center: Complex, extent: f64, off: f64, first: u32, size: u32, count: f64 };

/// One block's search.
const Search = struct {
    gpa: Allocator,
    arena: Allocator,
    pencil: window.Pencil,
    pool: *exec.Pool,
    /// One worker's, for what a worker does by itself.
    solo: *exec.Pool,
    vectors: u32,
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
    known: std.ArrayList(Known) = .empty,
    groups: std.ArrayList(Group) = .empty,
    discs: std.ArrayList(Disc) = .empty,
    hints: std.ArrayList(Hint) = .empty,
    picks: std.ArrayList(Pick) = .empty,
    /// Groups the determinant has counted, by their centre's bits.
    sure: std.AutoHashMapUnmanaged([2]u64, f64) = .empty,
    /// Those it could not, looked at once.
    split: std.AutoHashMapUnmanaged([2]u64, void) = .empty,
    /// Within each of these what is known is one group.
    blurs: std.ArrayList(Disc) = .empty,
    windows: u32 = 0,
    random: std.Random.DefaultPrng = .init(0x5eed),

    /// The pencil with the order of its pivots that suits `z`.
    fn pencilAt(search: *const Search, z: Complex) window.Pencil {
        var pencil = search.pencil;
        const circle = @round(@log(z.magnitude() / search.smallest) / @log(step));
        const last: f64 = @floatFromInt(search.orders.len - 1);
        // The origin's logarithm is no number that a circle has.
        const own = &search.orders[@intFromFloat(if (circle > 0) @min(circle, last) else 0)];
        if (own.*) |*suited| pencil.symbolic = suited;
        return pencil;
    }

    /// Finds the order of each circle.
    fn putInOrder(search: *Search) Allocator.Error!void {
        const Work = struct {
            search: *Search,
            short: std.atomic.Value(bool) = .init(false),

            fn one(work: *@This(), index: u32, _: u32) void {
                work.search.orderOf(index) catch work.short.store(true, .monotonic);
            }
        };
        var work: Work = .{ .search = search };
        search.pool.run(@intCast(search.orders.len), &work, Work.one);
        if (work.short.load(.monotonic)) return error.OutOfMemory;
    }

    fn orderOf(search: *Search, circle: usize) Allocator.Error!void {
        const gpa = search.gpa;
        const pencil = search.pencil;
        var numeric: sparse_lu.ComplexNumeric = try .init(gpa, 1);
        defer numeric.deinit(gpa);
        const matrix = try sparse_lu.allocatePlane(gpa, .complex, pencil.a.len);
        defer sparse_lu.freePlane(gpa, matrix);
        window.shifted(pencil, search.points[circle * angles], matrix, 0, 1);
        _ = try sparse_lu.factor(pencil.symbolic, &numeric, .{ .re = matrix.re, .im = matrix.im }, pencil.pivoting, gpa, search.solo, pencil.width);
        // The planes go without the structure they lie on, which stays here.
        if (numeric.seat == .owned) {
            search.orders[circle] = numeric.seat.owned;
            numeric.seat = .{ .borrowed = pencil.symbolic };
        }
    }

    /// `log |det(A + z B)|` at every one of `points`, a batch of them the lanes of one factor, no number where it is
    /// zero; and into `rounded`, if it is asked for, where rounding alone can have made a pivot.
    fn determinants(search: *Search, points: []const Complex, out: []f64, rounded: ?[]bool) Allocator.Error!void {
        const Work = struct {
            search: *Search,
            points: []const Complex,
            out: []f64,
            lanes: usize,
            rounded: ?[]bool,
            short: std.atomic.Value(bool) = .init(false),

            fn batch(work: *@This(), index: u32, _: u32) void {
                const first = index * work.lanes;
                const end = @min(first + work.lanes, work.points.len);
                work.search.determinantsOf(work.points[first..end], work.out[first..end], if (work.rounded) |told| told[first..end] else null) catch work.short.store(true, .monotonic);
            }
        };
        // As many as leave a worker's planes within 16 MB.
        const entries = search.pencil.symbolic.lower_steps.len + search.pencil.symbolic.upper_steps.len;
        const lanes: usize = if (entries < 1 << 17) 8 else if (entries < 1 << 18) 4 else 1;
        var work: Work = .{ .search = search, .points = points, .out = out, .lanes = lanes, .rounded = rounded };
        search.pool.run(@intCast(std.math.divCeil(usize, points.len, lanes) catch unreachable), &work, Work.batch);
        if (work.short.load(.monotonic)) return error.OutOfMemory;
    }

    /// One batch, on the worker that calls it.
    fn determinantsOf(search: *Search, points: []const Complex, out: []f64, rounded: ?[]bool) Allocator.Error!void {
        const gpa = search.gpa;
        const pencil = search.pencilAt(points[0]);
        const lanes = points.len;
        var numeric: sparse_lu.ComplexNumeric = try .init(gpa, @intCast(lanes));
        defer numeric.deinit(gpa);
        const matrix = try sparse_lu.allocatePlane(gpa, .complex, pencil.a.len * lanes);
        defer sparse_lu.freePlane(gpa, matrix);
        for (points, 0..) |at, lane| window.shifted(pencil, at, matrix, lane, lanes);
        // A count is a hundredth of a logarithm: beside a root, where a pivot is small wherever it stands, the order kept will do.
        const pivoting: sparse_lu.Pivoting = if (rounded == null) .{ .relative = 1e-10, .absolute = pencil.pivoting.absolute } else pencil.pivoting;
        _ = try sparse_lu.factor(pencil.symbolic, &numeric, .{ .re = matrix.re, .im = matrix.im }, pivoting, gpa, search.solo, pencil.width);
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
    fn count(search: *Search, wanted: usize, circles: usize) Error!usize {
        search.points = try search.arena.alloc(Complex, circles * angles);
        search.logs = try search.arena.alloc(f64, circles * angles);
        for (search.points, 0..) |*point, k| {
            const angle = std.math.pi * (@as(f64, @floatFromInt(k % angles)) + 0.5) / angles;
            const radius = search.smallest * std.math.pow(f64, step, @floatFromInt(k / angles));
            point.* = .init(radius * @cos(angle), radius * @sin(angle));
        }
        search.orders = try search.arena.alloc(?sparse_lu.Symbolic, circles);
        @memset(search.orders, null);
        try search.putInOrder();
        const rounded = try search.arena.alloc(bool, circles * angles);
        try search.determinants(search.points, search.logs, rounded);
        // The farthest three steps in a row that agree on a whole number: rounding may count one too many out there, and that is told,
        // where one too few would be lost in silence.
        var last = circles - 1;
        while (last >= 3 and !search.agrees(last)) last -= 1;
        if (last < 3) return error.SingularPencil;
        // The circles down to where rounding makes pivots: what lies within is counted by the smallest of them.
        search.low = last;
        while (search.low > 0 and std.mem.findScalar(bool, rounded[(search.low - 1) * angles ..][0..angles], true) == null) search.low -= 1;
        if (last - search.low < 3) search.low = last - 3;
        const total = @round(growth(search.logs, last - 1));
        search.high = last;
        search.asked = last;
        if (@as(f64, @floatFromInt(wanted)) < total) for (search.low..last) |j| if (growth(search.logs, j) >= @as(f64, @floatFromInt(wanted)) - 1e-3) {
            search.asked = j + 1;
            search.high = @min(j + 2, last);
            break;
        };
        return @intFromFloat(@max(total, 0));
    }

    /// Whether the count is one whole number over the last three steps up to circle `j`.
    fn agrees(search: *const Search, j: usize) bool {
        if (j < 3) return false;
        const inside = growth(search.logs, j - 1);
        return for ([_]f64{ @round(inside), growth(search.logs, j - 2), growth(search.logs, j - 3) }) |other| {
            if (!(@abs(inside - other) < 1e-3)) break false;
        } else true;
    }

    /// The decade of `z` among the circles counted by, the first all that lies within the smallest of them, or null.
    fn decadeOf(search: *const Search, z: Complex) ?usize {
        const decade = @floor(@log(z.magnitude() / search.smallest) / @log(step)) - @as(f64, @floatFromInt(search.low)) + 1;
        if (!(decade < @as(f64, @floatFromInt(search.decades())))) return null;
        return @intFromFloat(@max(decade, 0));
    }

    fn decades(search: *const Search) usize {
        return search.high - search.low + 1;
    }

    /// Looks from every pick, side by side, and takes in what was seen, in the order of the picks.
    fn look(search: *Search) Allocator.Error!void {
        const Work = struct {
            search: *Search,
            picks: []const Pick,
            seen: [abreast]window.Error!window.Seen = undefined,

            fn one(work: *@This(), index: u32, _: u32) void {
                const pick = work.picks[index];
                work.seen[index] = window.look(work.search.gpa, work.search.pencilAt(pick.at), pick.at, work.search.vectors, pick.reach, work.search.solo);
            }
        };
        const picks = search.picks.items;
        assert(picks.len <= abreast);
        for (picks) |*pick| {
            // Off the place itself, where a root may stand.
            const aside = 1e-3 * pick.reach;
            pick.at.re += aside * search.random.random().floatNorm(f64);
            if (pick.at.im != 0) pick.at.im = @abs(pick.at.im + aside * search.random.random().floatNorm(f64));
        }
        var work: Work = .{ .search = search, .picks = picks };
        search.pool.run(@intCast(picks.len), &work, Work.one);
        var short = false;
        defer for (work.seen[0..picks.len]) |*result| if (result.*) |*seen| seen.deinit(search.gpa) else |_| {};
        for (picks, work.seen[0..picks.len]) |pick, result| {
            const seen = result catch |err| {
                short = short or err == error.OutOfMemory;
                continue;
            };
            try search.learn(seen.values);
            search.windows += 1;
            // Where nothing stands yet the next goes nearer.
            const radius = if (seen.radius > 0) seen.radius else if (seen.beyond.len > 0) 0.5 * seen.beyond[0].sub(pick.at).magnitude() else continue;
            try search.cover(pick.at, radius);
            if (pick.at.im != 0) try search.cover(pick.at.conjugate(), radius);
            for (seen.beyond) |place| if (search.decadeOf(place) != null) try search.hints.append(search.arena, search.placed(place, &.{}));
        }
        if (short) return error.OutOfMemory;
    }

    /// Takes in a window's values. Within both their bounds of another window's they are the same roots, and the window that saw more
    /// of them there keeps them, or as many of them better.
    fn learn(search: *Search, values: []const window.Value) Allocator.Error!void {
        const known = &search.known;
        const before = known.items.len;
        for (values) |value| try known.append(search.arena, .{ .s = value.s, .off = value.off, .by = search.windows });
        const own = known.items[before..];
        const lost = try search.gpa.alloc(bool, known.items.len);
        defer search.gpa.free(lost);
        @memset(lost, false);
        for (own, before..) |value, at| {
            var others: usize = 0;
            var best = std.math.inf(f64);
            for (known.items[0..before]) |other| if (isSame(value, other)) {
                others += 1;
                best = @min(best, other.off);
            };
            if (others == 0) continue;
            var here: usize = 0;
            for (own) |other| here += @intFromBool(isSame(value, other));
            lost[at] = here < others or (here == others and value.off >= best);
            if (!lost[at]) for (known.items[0..before], lost[0..before]) |other, *gone| {
                gone.* = gone.* or isSame(value, other);
            };
        }
        var kept: usize = 0;
        for (known.items, lost) |value, gone| if (!gone) {
            known.items[kept] = value;
            kept += 1;
        };
        known.shrinkRetainingCapacity(kept);
    }

    /// Adds a disc, and drops the hints within it.
    fn cover(search: *Search, center: Complex, radius: f64) Allocator.Error!void {
        const disc: Disc = .{ .center = center, .radius = radius };
        try search.discs.append(search.arena, disc);
        var kept: usize = 0;
        for (search.hints.items) |hint| {
            const now = narrowed(hint, disc);
            if (now.gap <= 1e-6 * now.at.magnitude()) continue;
            search.hints.items[kept] = now;
            kept += 1;
        }
        search.hints.shrinkRetainingCapacity(kept);
    }

    /// `at` among the discs and `more` of them.
    fn placed(search: *const Search, at: Complex, more: []const Disc) Hint {
        var hint: Hint = .{ .at = at, .gap = std.math.inf(f64), .reach = std.math.inf(f64) };
        for ([_][]const Disc{ search.discs.items, more }) |discs| for (discs) |disc| {
            hint = narrowed(hint, disc);
        };
        return hint;
    }

    /// Sorts the values and joins those that stand together; a group counts as often as it was seen until the determinant has counted it.
    fn gather(search: *Search) Allocator.Error!void {
        const known = search.known.items;
        std.mem.sort(Known, known, {}, leftOf);
        const leader = try search.gpa.alloc(u32, known.len);
        defer search.gpa.free(leader);
        var widest: f64 = 0;
        for (leader, known, 0..) |*own, value, k| {
            own.* = @intCast(k);
            widest = @max(widest, 10 * value.off);
        }
        for (known, 0..) |value, k| for (known[k + 1 ..], k + 1..) |other, l| {
            const apart = other.s.re - value.s.re;
            const link = @max(same * value.s.magnitude(), @min(10 * @max(value.off, other.off), 3 * doubt * value.s.magnitude()));
            if (apart > @max(blur_max * value.s.magnitude(), widest)) break;
            if (other.s.sub(value.s).magnitude() > link and !search.isBlurred(value.s, other.s)) continue;
            const p, const q = .{ leaderOf(leader, @intCast(k)), leaderOf(leader, @intCast(l)) };
            leader[@max(p, q)] = @min(p, q);
        };
        while (try search.regroup(leader)) {}
    }

    fn isBlurred(search: *const Search, x: Complex, y: Complex) bool {
        return for (search.blurs.items) |blur| {
            if (x.sub(blur.center).magnitude() <= blur.radius and y.sub(blur.center).magnitude() <= blur.radius) break true;
        } else false;
    }

    /// The groups that `leader` names, their members side by side; two of which one lies within the other's own extent or bound
    /// become one, and true, for no circle counts either alone.
    fn regroup(search: *Search, leader: []u32) Allocator.Error!bool {
        const known = search.known.items;
        const Pair = struct { leader: u32, value: Known };
        const pairs = try search.gpa.alloc(Pair, known.len);
        defer search.gpa.free(pairs);
        for (pairs, known, 0..) |*pair, value, k| pair.* = .{ .leader = leaderOf(leader, @intCast(k)), .value = value };
        std.mem.sort(Pair, pairs, {}, struct {
            fn before(_: void, x: Pair, y: Pair) bool {
                return if (x.leader != y.leader) x.leader < y.leader else x.value.off < y.value.off;
            }
        }.before);
        search.groups.clearRetainingCapacity();
        for (pairs, known, 0..) |pair, *value, k| {
            value.* = pair.value;
            leader[k] = if (k > 0 and pairs[k - 1].leader == pair.leader) leader[k - 1] else @intCast(k);
            if (k == 0 or pairs[k - 1].leader != pair.leader) try search.groups.append(search.arena, .{ .center = .init(0, 0), .extent = 0, .off = 0, .first = @intCast(k), .size = 0, .count = 0 });
            search.groups.items[search.groups.items.len - 1].size += 1;
        }
        for (search.groups.items) |*group| {
            const members = known[group.first..][0..group.size];
            for (members) |member| group.center = group.center.add(member.s);
            group.center = group.center.div(.init(@floatFromInt(group.size), 0));
            for (members) |member| {
                group.extent = @max(group.extent, member.s.sub(group.center).magnitude());
                group.off = @max(group.off, member.off);
            }
            group.count = search.sure.get(keyOf(group.center)) orelse @floatFromInt(group.size);
        }
        var joined = false;
        for (search.groups.items, 0..) |group, k| for (search.groups.items[k + 1 ..]) |other| {
            const near = @max(group.extent, other.extent, 3 * group.off, 3 * other.off);
            if (other.center.sub(group.center).magnitude() - group.extent - other.extent > near) continue;
            leader[leaderOf(leader, other.first)] = leaderOf(leader, group.first);
            joined = true;
        };
        return joined;
    }

    /// What of the determinant's logarithms the roots known do not explain, into `rest`.
    fn unexplained(search: *Search, rest: []f64) void {
        const Work = struct {
            search: *const Search,
            rest: []f64,

            fn eight(work: *@This(), index: u32, _: u32) void {
                const own = work.search;
                const first = @as(usize, index) * 8;
                const end = @min(first + 8, work.rest.len);
                var x: [8]f64 = @splat(1);
                var y: [8]f64 = @splat(1);
                for (own.points[first..end], 0..) |point, lane| {
                    x[lane] = point.re;
                    y[lane] = point.im;
                }
                var sum: Eight = @splat(0);
                for (own.groups.items) |group| {
                    const weight: Eight = @splat(group.count / @as(f64, @floatFromInt(group.size)) / 2);
                    for (own.known.items[group.first..][0..group.size]) |member| {
                        const across = @as(Eight, x) - @as(Eight, @splat(member.s.re));
                        const up = @as(Eight, y) - @as(Eight, @splat(member.s.im));
                        sum += weight * @log(across * across + up * up);
                        if (member.s.im == 0) continue;
                        const down = @as(Eight, y) + @as(Eight, @splat(member.s.im));
                        sum += weight * @log(across * across + down * down);
                    }
                }
                const sums: [8]f64 = sum;
                for (work.rest[first..end], own.logs[first..end], sums[0 .. end - first]) |*left, log, found| left.* = log - found;
            }
        };
        var work: Work = .{ .search = search, .rest = rest };
        search.pool.run(@intCast(std.math.divCeil(usize, rest.len, 8) catch unreachable), &work, Work.eight);
    }

    /// The roots known, a pair for two.
    fn number(search: *const Search) usize {
        var sum: f64 = 0;
        for (search.groups.items) |group| for (search.known.items[group.first..][0..group.size]) |member| {
            sum += group.count / @as(f64, @floatFromInt(group.size)) * @as(f64, if (member.s.im == 0) 1 else 2);
        };
        return @intFromFloat(@round(sum));
    }

    /// Picks hints in the decades that `open` names, each where a disc as large as its neighbours' would just touch them.
    fn choose(search: *Search, open: []const bool) Allocator.Error!void {
        search.picks.clearRetainingCapacity();
        const pool = try search.gpa.dupe(Hint, search.hints.items);
        defer search.gpa.free(pool);
        for (pool) |*hint| if (!open[search.decadeOf(hint.at).?]) {
            hint.gap = 0;
        };
        var taken: [2 * abreast]Disc = undefined;
        var discs: usize = 0;
        while (search.picks.items.len < abreast) {
            var best: ?Hint = null;
            var least = std.math.inf(f64);
            for (pool) |hint| {
                if (hint.gap <= 1e-6 * hint.at.magnitude()) continue;
                const times = hint.gap / (0.9 * hint.reach);
                const score = @max(times, 1 / times);
                if (score < least) {
                    least = score;
                    best = hint;
                }
            }
            const hint = best orelse return;
            var pick: Pick = .{ .at = hint.at, .reach = hint.reach };
            // One near the real line is looked at from there, where the arithmetic is real.
            if (pick.at.im < 0.5 * pick.reach and search.placed(.init(pick.at.re, 0), taken[0..discs]).gap > 0) {
                pick.at.im = 0;
            } else if (pick.at.im != 0) pick.reach = @min(pick.reach, pick.at.im);
            search.picks.appendAssumeCapacity(pick);
            for (0..if (pick.at.im == 0) @as(usize, 1) else 2) |half| {
                const disc: Disc = .{ .center = if (half == 0) pick.at else pick.at.conjugate(), .radius = 0.9 * pick.reach };
                taken[discs] = disc;
                discs += 1;
                for (pool) |*other| other.* = narrowed(other.*, disc);
            }
        }
    }

    /// Counts the groups of the decades that `open` names by the determinant beside them: true where one is whole that was not counted before.
    /// Those that are no whole number are picked, for a root unknown stands among them; and joined to their neighbours the next time.
    fn recount(search: *Search, open: []const bool) Allocator.Error!bool {
        var memory: std.heap.ArenaAllocator = .init(search.gpa);
        defer memory.deinit();
        const arena = memory.allocator();
        // What a unit of a value's count adds to the rise from one point to the other.
        const Part = struct { group: u32, rise: f64 };
        const Asked = struct { group: u32, neighbour: f64 = std.math.inf(f64), rise: f64 = 0, own: f64 = 0, parts: []const Part = &.{} };
        var asked: std.ArrayList(Asked) = .empty;
        for (search.groups.items, 0..) |group, index| {
            const decade = search.decadeOf(group.center) orelse continue;
            if (open[decade] and !search.sure.contains(keyOf(group.center))) try asked.append(arena, .{ .group = @intCast(index) });
        }
        if (asked.items.len == 0) return false;
        search.picks.clearRetainingCapacity();
        const points = try arena.alloc(Complex, 2 * asked.items.len);
        const logs = try arena.alloc(f64, points.len);
        for (asked.items, 0..) |*own, k| {
            const group = search.groups.items[own.group];
            // As near as its own bounds let: one unknown weighs four squares of this over its distance. At most a sixth of the way to a
            // neighbour that is known, for what stands farther then weighs less than the group's own.
            for (search.groups.items, 0..) |other, index| if (index != own.group) {
                own.neighbour = @min(own.neighbour, other.center.sub(group.center).magnitude() - other.extent);
            };
            const radius = @max(@min(own.neighbour / 6, @max(10 * same * group.center.magnitude(), 10 * group.extent)), group.extent, 3 * group.off);
            for (points[2 * k ..][0..2], [2]f64{ 1, 3 }) |*point, times| point.* = group.center.add(.init(0, times * radius));
            var parts: std.ArrayList(Part) = .empty;
            for (search.groups.items, 0..) |other, index| {
                // Farther than ten thousand times this circle, a thousand roots weigh a hundred-thousandth of one.
                if (other.center.sub(group.center).magnitude() - other.extent > 1e4 * radius) continue;
                const rise = search.riseOf(other, points[2 * k ..][0..2].*);
                if (index == own.group) own.own = rise;
                try parts.append(arena, .{ .group = @intCast(index), .rise = rise });
            }
            own.parts = parts.items;
        }
        try search.determinants(points, logs, null);
        for (asked.items, 0..) |*own, k| own.rise = logs[2 * k + 1] - logs[2 * k];
        for (0..40) |_| {
            var moved: f64 = 0;
            for (asked.items) |own| {
                var left = own.rise;
                for (own.parts) |part| left -= part.rise * search.groups.items[part.group].count;
                const group = &search.groups.items[own.group];
                const next = @max(group.count + left / own.own, 0);
                moved = @max(moved, @abs(next - group.count));
                group.count = next;
            }
            if (moved < 1e-3) break;
        }
        var whole = false;
        var joined = false;
        for (asked.items, 0..) |own, k| {
            const group = &search.groups.items[own.group];
            const reach = points[2 * k].sub(group.center).magnitude();
            // How many stand at which of its values is not known, which weighs by the square of their distance from the middle.
            const spread = group.extent / reach;
            const open_share: f64 = if (spread < 0.2) 0.5 * group.count * spread * spread else 0;
            if (@abs(group.count - @round(group.count)) <= @min(0.1 + open_share, 0.4)) {
                group.count = @round(group.count);
                try search.sure.put(search.arena, keyOf(group.center), group.count);
                whole = true;
            } else {
                group.count = @floatFromInt(group.size);
                const again = try search.split.getOrPut(search.arena, keyOf(group.center));
                const wider = 1.01 * own.neighbour + same * group.center.magnitude();
                if (again.found_existing and wider <= blur_max * group.center.magnitude()) {
                    try search.blurs.append(search.arena, .{ .center = group.center, .radius = wider });
                    joined = true;
                } else if (search.picks.items.len < abreast) search.picks.appendAssumeCapacity(.{ .at = if (group.center.im < reach) .init(group.center.re, 0) else group.center, .reach = reach });
            }
        }
        if (joined) try search.gather();
        return whole or joined;
    }

    /// What one more of every value of `group` adds to the determinant's logarithm from one point to the other, on their mean.
    fn riseOf(search: *const Search, group: Group, points: [2]Complex) f64 {
        var rise: f64 = 0;
        for (search.known.items[group.first..][0..group.size]) |member| for ([_]Complex{ member.s, member.s.conjugate() }, 0..) |s, half| {
            if (half == 1 and s.im == 0) continue;
            rise += @log(points[1].sub(s).magnitude() / points[0].sub(s).magnitude());
        };
        return rise / @as(f64, @floatFromInt(group.size));
    }

    /// Picks where the determinant counts more in the neighbourhood of what is known than that: from afar a window tells one root from
    /// another a millionth away as little as an eye does.
    fn probe(search: *Search, open: []const bool) Allocator.Error!void {
        var memory: std.heap.ArenaAllocator = .init(search.gpa);
        defer memory.deinit();
        const arena = memory.allocator();
        var points: std.ArrayList(Complex) = .empty;
        // A neighbourhood's first group, which is its middle, and how many more it holds.
        const Near = struct { first: usize, count: usize };
        var nears: std.ArrayList(Near) = .empty;
        for (search.groups.items, 0..) |group, index| {
            if (!open[search.decadeOf(group.center) orelse continue]) continue;
            const radius = neighbourhood * group.center.magnitude();
            if (nears.items.len > 0) {
                const last = &nears.items[nears.items.len - 1];
                if (group.center.sub(search.groups.items[last.first].center).magnitude() < radius) {
                    last.count = index - last.first;
                    continue;
                }
            }
            try nears.append(arena, .{ .first = index, .count = 0 });
            for ([2]f64{ 1, 3 }) |times| try points.append(arena, group.center.add(.init(0, times * radius)));
        }
        if (nears.items.len == 0) return;
        const logs = try arena.alloc(f64, points.items.len);
        try search.determinants(points.items, logs, null);
        for (nears.items, 0..) |near, k| {
            var left = logs[2 * k + 1] - logs[2 * k];
            for (search.groups.items) |group| left -= group.count * search.riseOf(group, points.items[2 * k ..][0..2].*);
            if (left / @log(3.0) < 0.5 or search.picks.items.len == abreast) continue;
            // Beside any of them: which hides another nothing tells.
            const center = search.groups.items[near.first + search.random.random().uintAtMost(usize, near.count)].center;
            search.picks.appendAssumeCapacity(.{ .at = center, .reach = neighbourhood * center.magnitude() * std.math.pow(f64, 10, -3 * search.random.random().float(f64)) });
        }
    }

    /// Picks the places where the determinant is smaller than the roots known explain, in the decades that miss some.
    fn guess(search: *Search, rest: []const f64, open: []const bool) void {
        for (open, 0..) |is_open, decade| {
            if (!is_open or search.picks.items.len == abreast) continue;
            const j = search.low + decade - @min(decade, 1);
            var least: usize = j * angles;
            for (least..least + angles) |k| {
                if (rest[k] < rest[least]) least = k;
            }
            const size = search.points[least].magnitude() * std.math.pow(f64, step, search.random.random().float(f64) - @as(f64, if (decade == 0) 1 else 0));
            const point = search.points[least];
            const flat = point.im < 0.5 * point.magnitude();
            search.picks.appendAssumeCapacity(.{ .at = if (flat) .init(std.math.copysign(size, point.re), 0) else point.mul(.init(size / point.magnitude(), 0)), .reach = 0.1 * size });
        }
    }

    /// The roots within the last circle, each group's as often as it counts: its values, the best known first, and from the first again.
    /// Where some are missing, a group of a decade that `open` names is given once, in doubt, until the determinant has counted it.
    fn finish(search: *const Search, all: bool, total: usize, missing: f64, open: []const bool) Allocator.Error!Found {
        var roots: std.ArrayList(Root) = .empty;
        errdefer roots.deinit(search.gpa);
        const within = search.smallest * std.math.pow(f64, step, @floatFromInt(search.asked));
        for (search.groups.items) |group| {
            const unsure = missing > 0 and !search.sure.contains(keyOf(group.center)) and open[search.decadeOf(group.center) orelse continue];
            for (0..if (unsure) 1 else @as(usize, @intFromFloat(@round(group.count)))) |k| {
                const value = search.known.items[group.first + k % group.size];
                if (value.s.magnitude() > within) continue;
                const doubtful = unsure or (value.s.magnitude() > 0 and value.off > doubt * value.s.magnitude());
                try roots.append(search.gpa, .{ .s = value.s, .doubtful = doubtful });
                if (value.s.im != 0) try roots.append(search.gpa, .{ .s = value.s.conjugate(), .doubtful = doubtful });
            }
        }
        const lost: usize = if (missing == 0) 0 else if (all and total > roots.items.len) total - roots.items.len else Found.unknown;
        return .{ .roots = try roots.toOwnedSlice(search.gpa), .missing = @intCast(lost) };
    }
};

/// The eigenvalues of `block`, nearest the origin first: at least the `wanted` nearest, or all there are, each as often as
/// it stands, and how many of them were not found. The same for every number of workers. The caller owns the roots.
/// Allocates from `gpa`. Errors: `SingularPencil`, `OutOfMemory`. Asserts that something is wanted.
pub fn every(gpa: Allocator, block: Block, wanted: usize, pool: *exec.Pool) Error!Found {
    assert(wanted >= 1);
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const arena = memory.allocator();
    const n = block.pattern.unknownCount();
    const rates = try scaled(arena, block);
    if (rates.most == 0) return .{ .roots = try gpa.alloc(Root, 0), .missing = 0 }; // no charge in it: nothing finite
    var symbolic = sparse_lu.Symbolic.init(gpa, block.pattern, .minimum_degree) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => return error.SingularPencil,
    };
    defer symbolic.deinit(gpa);
    // A ladder of ten thousand has a root a billion times slower than its nodes, a leak one that is slower still; none is
    // much faster than the fastest node but where charges cancel.
    const smallest = rates.least * 1e-16;
    const circles: usize = @intFromFloat(@ceil(@log(rates.most * 1e9 / smallest) / @log(step)));
    var solo = exec.Pool.init(gpa, pool.io, 1) catch return error.OutOfMemory;
    defer solo.deinit(gpa);
    var search: Search = .{
        .gpa = gpa,
        .arena = arena,
        .pencil = .{ .pattern = block.pattern, .a = rates.a, .b = rates.b, .symbolic = &symbolic, .pivoting = block.pivoting, .width = block.width },
        .pool = pool,
        .solo = &solo,
        // A small matrix's iteration goes with the cube of it, the rest with the unknowns.
        .vectors = @intCast(std.math.clamp(n / 60, 48, 100)),
        .smallest = smallest,
    };
    defer for (search.orders) |*suited| if (suited.*) |*own| own.deinit(gpa);
    try search.picks.ensureTotalCapacity(arena, abreast);
    const total = try search.count(wanted, circles);
    if (total == 0) return .{ .roots = try gpa.alloc(Root, 0), .missing = 0 };
    const all = wanted >= total;
    // The first round where the count grows, evenly over the roots.
    const inside = growth(search.logs, search.high - 1);
    var next: f64 = inside / (abreast + 1);
    var before: f64 = 0;
    for (search.low..search.high) |j| {
        const here = growth(search.logs, j);
        var at_last: f64 = 0;
        while (next < here and search.picks.items.len < abreast) : (next += inside / (abreast + 1)) {
            const size = search.smallest * std.math.pow(f64, step, @as(f64, @floatFromInt(j)) - 0.5 + (next - before) / (here - before));
            if (size < 1.2 * at_last) continue;
            at_last = size;
            search.picks.appendAssumeCapacity(.{ .at = .init(-size, 0), .reach = 0.25 * size });
        }
        before = @max(before, here);
    }
    const rest = try arena.alloc(f64, search.logs.len);
    const open = try arena.alloc(bool, search.decades());
    var idle: u32 = 0;
    var best = std.math.inf(f64);
    const missing: f64 = for (0..rounds_max) |_| {
        try search.look();
        try search.gather();
        const left: f64 = while (true) {
            search.unexplained(rest);
            // A decade is open where the roots known do not make the count grow as it does; one near its end is born in the next.
            @memset(open, false);
            var lost: f64 = 0;
            var held: f64 = 0;
            var over = false;
            for (search.low..search.asked) |j| {
                const now = growth(rest, j);
                over = over or now < held - 0.1;
                if (@abs(now - held) > 0.1) {
                    open[j - search.low] = true;
                    open[j - search.low + 1] = true;
                }
                held = now;
                lost = @max(lost, @abs(now));
            }
            if (lost <= 0.1 and (!all or search.number() == total)) break 0;
            if (lost < best - 0.5) {
                best = lost;
                idle = 0;
            } else idle += 1;
            // Far more values than roots: what windows say of one does not agree, for rounding makes them, and more windows make more.
            if (idle > idle_max or search.known.items.len > 2 * total + 100) {
                if (try search.recount(open)) continue;
                break lost;
            }
            // One root of two windows that lies outside of both their bounds counts twice: the determinant tells.
            if (over and try search.recount(open)) continue;
            try search.choose(open);
            if (search.picks.items.len > 0) break @max(lost, 0.5);
            const counted = try search.recount(open);
            if (counted) continue;
            try search.probe(open);
            if (search.picks.items.len == 0) search.guess(rest, open);
            break @max(lost, 0.5);
        };
        if (left == 0) break 0;
        if (idle > idle_max or search.known.items.len > 2 * total + 100) break left;
    } else 1;
    return search.finish(all, total, missing, open);
}

// ---- private ----

/// The mean of circle `j`'s logarithms.
fn mean(logs: []const f64, j: usize) f64 {
    var sum: f64 = 0;
    for (logs[j * angles ..][0..angles]) |log| sum += log;
    return sum / angles;
}

/// How many roots lie within circles `j` and `j + 1`, on the mean of all between.
fn growth(logs: []const f64, j: usize) f64 {
    return (mean(logs, j + 1) - mean(logs, j)) / @log(step);
}

/// `hint` once there is `disc`: the scale about a disc is its own, and larger the farther one is.
fn narrowed(hint: Hint, disc: Disc) Hint {
    const away = hint.at.sub(disc.center).magnitude();
    return .{ .at = hint.at, .gap = @min(hint.gap, away - disc.radius), .reach = @min(hint.reach, @max(disc.radius, 0.5 * away)) };
}

/// Whether two values may be one root, within both their bounds.
fn isSame(x: Known, y: Known) bool {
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

fn leftOf(_: void, x: Known, y: Known) bool {
    if (x.s.re != y.s.re) return x.s.re < y.s.re;
    if (x.s.im != y.s.im) return x.s.im < y.s.im;
    return x.off < y.off;
}

/// `block`'s matrices with a unit of every unknown worth about as much charge, which makes a circuit without gain symmetric but
/// for its sources and its vectors at right angles; and the rates of the slowest and of the fastest unknown.
fn scaled(arena: Allocator, block: Block) Allocator.Error!struct { a: []f64, b: []f64, least: f64, most: f64 } {
    const n: usize = block.pattern.unknownCount();
    const starts = block.pattern.column_starts;
    const a = try arena.dupe(f64, block.a);
    const b = try arena.dupe(f64, block.b);
    const weights = try arena.alloc(f64, 4 * n);
    @memset(weights, 0);
    // The rows' currents and charges, then the columns'.
    const rows, const columns = .{ weights[0 .. 2 * n], weights[2 * n ..] };
    var whole: [2]f64 = .{ 0, 0 };
    for (0..n) |column| for (starts[column]..starts[column + 1]) |slot| {
        const row = block.pattern.row_of[slot].index();
        for ([_]f64{ @abs(a[slot]), @abs(b[slot]) }, 0..) |size, which| {
            rows[which * n + row] += size;
            columns[which * n + column] += size;
            whole[which] += size;
        }
    };
    if (whole[1] == 0) return .{ .a = a, .b = b, .least = 0, .most = 0 };
    for ([_][]f64{ rows, columns }) |sizes| for (sizes[0..n], sizes[n..]) |*own, charge| {
        const heft = if (charge > 0) charge else own.* * whole[1] / whole[0];
        own.* = if (heft > 0) 1 / @sqrt(heft) else 1;
    };
    var least = std.math.inf(f64);
    var most: f64 = 0;
    for (0..n) |column| {
        var sizes: [2]f64 = .{ 0, 0 };
        for (starts[column]..starts[column + 1]) |slot| {
            const scale = rows[block.pattern.row_of[slot].index()] * columns[column];
            a[slot] *= scale;
            b[slot] *= scale;
            sizes[0] += @abs(a[slot]);
            sizes[1] += @abs(b[slot]);
        }
        if (sizes[0] == 0 or sizes[1] == 0) continue;
        least = @min(least, sizes[0] / sizes[1]);
        most = @max(most, sizes[0] / sizes[1]);
    }
    // Charge without a current anywhere: every root stands at the origin, and any rate tells that.
    return if (most == 0) .{ .a = a, .b = b, .least = 1, .most = 1 } else .{ .a = a, .b = b, .least = least, .most = most };
}
