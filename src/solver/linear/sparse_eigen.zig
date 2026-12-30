//! The finite eigenvalues of one large block of a sparse pencil, all or those
//! nearest the origin: its matrices on one pattern in; each `s` with
//! `det(A + s B) = 0`, as often as it is one, and how many there are, out. Windows (`window.zig`) find them, a round of them side by side; the
//! determinant counts them, and says when to stop and where to look.
//! *The count.* The mean of `log |det(A + z B)|` over a circle grows by one a
//! factor of e in its radius for every root inside (Jensen), so four points on a half circle a
//! decade tell how many roots each decade has, before one is known. The roots found must
//! rebuild those logarithms: a decade in which they do not is searched
//! on, and when all are explained none is lost, none invented and none counted wrong.
//! *Equal parts.* A window sees one copy or two of a root that stands a thousand
//! times. Roots nearer each other than rounding tells apart are a group, and the
//! determinant at two points beside it counts the group.
//! Cites: Ericsson and Ruhe, Math. Comp. 35 (1980) 1251 (one shift after the
//! other, and a count that proves the whole); Grimes, Lewis and Simon, SIMAX 15
//! (1994) 228 (where the next shift goes); Kamgnia and Philippe, ETNA 40 (2013) 1
//! (eigenvalues counted by a sparse factor's determinant); Ahlfors, Complex
//! Analysis, 3rd ed., 5.3.1 (Jensen's formula); docs/DECISIONS.md PZ1.
//!
//! Contents:
//! - `pub const Block = struct`: the matrices, and how a pivot is tested.
//! - `pub const Found = struct`: the roots, how many are counted, and where the two differ.
//! - `pub const Scaled = struct`: a block in units that suit it.
//! - `pub const Error`: why no eigenvalues came out.
//! - `pub fn every(gpa: Allocator, block: Block, wanted: usize, pool: *exec.Pool) Error!Found`
//! - `pub fn scaled(arena: Allocator, block: Block) Allocator.Error!Scaled`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const sparse_lu = @import("sparse_lu/root.zig");
const dense_eigen = @import("dense_eigen.zig");
const window = @import("sparse_eigen/window.zig");
const counting = @import("sparse_eigen/determinant.zig");
const finding = @import("sparse_eigen/known.zig");
const Root = dense_eigen.Root;
const Disc = finding.Disc;
const growth = counting.growth;
const step = counting.step;
const angles = counting.angles;
const same = finding.same;

/// `A` and `B` on one pattern with a diagonal, and how a pivot of theirs is tested.
pub const Block = struct {
    pattern: core.pattern.Pattern,
    a: []const f64,
    b: []const f64,
    pivoting: sparse_lu.Pivoting,
    width: exec.Width,
};

/// The roots, and how many the determinant counts, null where it cannot say.
pub const Found = struct {
    roots: []Root,
    counted: ?usize,
    /// The sizes between which the roots and the count differ; null where every root is there.
    apart: ?[2]f64 = null,
};

/// A block in units that suit it, and the rates of its slowest and its fastest unknown, both 0 where it has no charge.
pub const Scaled = struct { a: []f64, b: []f64, units: []const f64, least: f64, most: f64 };

/// Why no eigenvalues came out.
pub const Error = counting.Error;

const Complex = std.math.Complex(f64);

/// Windows a round, whatever the workers: one pencil, one answer.
const abreast = 16;
/// How far about a value known others are looked for that it may have hidden, over its size.
const neighbourhood = 1e-4;
/// How often what stands among a group that has no whole count is looked for, before the group is joined to its neighbour.
const looks_max = 3;
/// Rounds of counting between two rounds of windows.
const passes_max = 64;
/// Rounds, and looks in a row after which no more of the determinant is explained.
const rounds_max = 100; // and one more for every sixteen roots
const idle_max = 20;

/// Where to look, and how large a disc may come of it.
const Pick = struct { at: Complex, reach: f64 };

/// A place where a root may stand: how far outside of every disc it lies, how large a disc about it may turn out, and how many of its
/// window's values stood nearer that did not stand either: the farther out, the less it is one.
const Hint = struct { at: Complex, gap: f64, reach: f64, rank: f64 = 0 };

/// One block's search.
const Search = struct {
    gpa: Allocator,
    /// What lives as long as the search.
    arena: Allocator,
    determinant: counting.Determinant,
    known: finding.Known,
    vectors: u32,
    /// Where every root is known.
    discs: std.ArrayList(Disc) = .empty,
    hints: std.ArrayList(Hint) = .empty,
    picks: std.ArrayList(Pick) = .empty,
    /// How often a group that the determinant could not count was looked at, by its centre's bits.
    split: std.AutoHashMapUnmanaged([2]u64, u32) = .empty,
    windows: u32 = 0,
    random: std.Random.DefaultPrng = .init(0x5eed),

    /// Looks from every pick, side by side, and takes in what was seen, in the order of the picks.
    fn look(search: *Search) Allocator.Error!void {
        const Work = struct {
            search: *Search,
            picks: []const Pick,
            seen: [abreast]window.Error!window.Seen = undefined,

            fn one(work: *@This(), index: u32, _: u32) void {
                const pick = work.picks[index];
                work.seen[index] = window.look(work.search.gpa, work.search.determinant.pencilAt(pick.at), pick.at, work.search.vectors, pick.reach, work.search.determinant.solo);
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
        search.determinant.pool.run(@intCast(picks.len), &work, Work.one);
        var short = false;
        defer for (work.seen[0..picks.len]) |*result| if (result.*) |*seen| seen.deinit(search.gpa) else |_| {};
        for (picks, work.seen[0..picks.len]) |pick, result| {
            const seen = result catch |err| {
                short = short or err == error.OutOfMemory;
                continue;
            };
            try search.known.learn(seen.values, search.windows);
            search.windows += 1;
            // Where nothing stands yet the next goes nearer.
            const radius = if (seen.radius > 0) seen.radius else if (seen.beyond.len > 0) 0.5 * seen.beyond[0].sub(pick.at).magnitude() else continue;
            try search.cover(pick.at, radius);
            if (pick.at.im != 0) try search.cover(pick.at.conjugate(), radius);
            for (seen.beyond, 0..) |place, rank| if (search.determinant.decadeOf(place) != null) {
                var hint = search.placed(place, &.{});
                hint.rank = @floatFromInt(rank);
                try search.hints.append(search.arena, hint);
            };
        }
        if (short) return error.OutOfMemory;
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

    /// Picks hints in the decades that `open` names, each where a disc as large as its neighbours' would just touch them.
    fn choose(search: *Search, open: []const bool) Allocator.Error!void {
        search.picks.clearRetainingCapacity();
        const pool = try search.gpa.dupe(Hint, search.hints.items);
        defer search.gpa.free(pool);
        for (pool) |*hint| if (!open[search.determinant.decadeOf(hint.at).?]) {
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
                const score = @max(times, 1 / times) * (1 + hint.rank);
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

    /// Counts the groups of the decades that `open` names, or without it those that stand more than once, by the determinant beside them: true where one is whole that was not counted before.
    /// Those that are no whole number are picked, for a root unknown stands among them; and joined to their neighbours the next time.
    fn recount(search: *Search, open: ?[]const bool) Allocator.Error!bool {
        var memory: std.heap.ArenaAllocator = .init(search.gpa);
        defer memory.deinit();
        const arena = memory.allocator();
        // What a unit of a value's count adds to the rise from one point to the other.
        const Part = struct { group: u32, rise: f64 };
        const Asked = struct { group: u32, neighbour: f64 = std.math.inf(f64), behind: f64 = std.math.inf(f64), rise: f64 = 0, own: f64 = 0, parts: []const Part = &.{} };
        var asked: std.ArrayList(Asked) = .empty;
        for (search.known.groups.items, 0..) |group, index| {
            const decade = search.determinant.decadeOf(group.center) orelse continue;
            if ((if (open) |named| named[decade] else group.size > 1) and !search.known.isCounted(group)) try asked.append(arena, .{ .group = @intCast(index) });
        }
        search.picks.clearRetainingCapacity();
        if (asked.items.len == 0) return false;
        const points = try arena.alloc(Complex, 2 * asked.items.len);
        const logs = try arena.alloc(f64, points.len);
        for (asked.items, 0..) |*own, k| {
            const group = search.known.groups.items[own.group];
            // As near as its own bounds let: one unknown weighs four squares of this over its distance. At most a sixth of the way to a
            // neighbour that is known, for what stands farther then weighs less than the group's own.
            for (search.known.groups.items, 0..) |other, index| if (index != own.group) {
                const away = other.center.sub(group.center).magnitude();
                own.neighbour = @min(own.neighbour, away - other.extent);
                own.behind = @min(own.behind, away + other.extent);
            };
            const radius = @max(@min(own.neighbour / 6, @max(10 * same * group.center.magnitude(), 10 * group.extent)), group.extent, 3 * group.off);
            for (points[2 * k ..][0..2], [2]f64{ 1, 3 }) |*point, times| point.* = group.center.add(.init(0, times * radius));
            var parts: std.ArrayList(Part) = .empty;
            for (search.known.groups.items, 0..) |other, index| {
                // Farther than ten thousand times this circle, a thousand roots weigh a hundred-thousandth of one.
                if (other.center.sub(group.center).magnitude() - other.extent > 1e4 * radius) continue;
                const rise = search.known.riseOf(other, points[2 * k ..][0..2].*);
                if (index == own.group) own.own = rise;
                try parts.append(arena, .{ .group = @intCast(index), .rise = rise });
            }
            own.parts = parts.items;
        }
        try search.determinant.logsAt(points, logs, null);
        for (asked.items, 0..) |*own, k| own.rise = logs[2 * k + 1] - logs[2 * k];
        for (0..40) |_| {
            var moved: f64 = 0;
            for (asked.items) |own| {
                var left = own.rise;
                for (own.parts) |part| left -= part.rise * search.known.groups.items[part.group].count;
                const group = &search.known.groups.items[own.group];
                const next = @max(group.count + left / own.own, 0);
                moved = @max(moved, @abs(next - group.count));
                group.count = next;
            }
            if (moved < 1e-3) break;
        }
        var whole = false;
        var joined = false;
        for (asked.items, 0..) |own, k| {
            const group = &search.known.groups.items[own.group];
            const reach = points[2 * k].sub(group.center).magnitude();
            // How many stand at which of its values is not known, which weighs by the square of their distance from the middle.
            const spread = group.extent / reach;
            const open_share: f64 = if (spread < 0.2) 0.5 * group.count * spread * spread else 0;
            const is_whole = @abs(group.count - @round(group.count)) <= @min(0.1 + open_share, 0.4);
            // As many as are counted, or it matters little which of them stands more than once.
            const is_told = @round(group.count) == @as(f64, @floatFromInt(group.mass)) or group.extent <= finding.doubt * group.center.magnitude();
            const looks = try search.split.getOrPutValue(search.arena, .{ @bitCast(group.center.re), @bitCast(group.center.im) }, 0);
            if (is_whole and (is_told or looks.value_ptr.* >= looks_max)) {
                try search.known.settle(group, @round(group.count));
                whole = true;
            } else {
                group.count = @floatFromInt(group.mass);
                looks.value_ptr.* += 1;
                // The nearest one whole, or nothing is joined: a hair away at first, and as far as makes no doubt where no look has helped
                // and the two stand alone, for in a crowd one join would bring on the next until all were one.
                const wider = 1.01 * own.behind + same * group.center.magnitude();
                const size = group.center.magnitude();
                const joins = !is_whole and looks.value_ptr.* > looks_max and (wider <= finding.blur_max * size or
                    looks.value_ptr.* > 2 * looks_max and wider <= finding.doubt * size and search.standsAlone(group.center, wider));
                if (joins) {
                    try search.known.blurs.append(search.arena, .{ .center = group.center, .radius = wider });
                    joined = true;
                } else if (search.picks.items.len < abreast) search.picks.appendAssumeCapacity(.{ .at = if (group.center.im < reach) .init(group.center.re, 0) else group.center, .reach = reach });
            }
        }
        if (joined) try search.known.gather();
        return whole or joined;
    }

    /// Whether no group stands across the edge of the disc of `radius` about `center`, nor beside it by less than half of that.
    fn standsAlone(search: *const Search, center: Complex, radius: f64) bool {
        return for (search.known.groups.items) |other| {
            const away = other.center.sub(center).magnitude();
            if (away + other.extent > radius and away - other.extent < 1.5 * radius) break false;
        } else true;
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
        for (search.known.groups.items, 0..) |group, index| {
            if (!open[search.determinant.decadeOf(group.center) orelse continue]) continue;
            const radius = neighbourhood * group.center.magnitude();
            if (nears.items.len > 0) {
                const last = &nears.items[nears.items.len - 1];
                if (group.center.sub(search.known.groups.items[last.first].center).magnitude() < radius) {
                    last.count = index - last.first;
                    continue;
                }
            }
            try nears.append(arena, .{ .first = index, .count = 0 });
            for ([2]f64{ 1, 3 }) |times| try points.append(arena, group.center.add(.init(0, times * radius)));
        }
        if (nears.items.len == 0) return;
        const logs = try arena.alloc(f64, points.items.len);
        try search.determinant.logsAt(points.items, logs, null);
        var hiding: usize = 0;
        for (nears.items, 0..) |near, k| {
            var left = logs[2 * k + 1] - logs[2 * k];
            for (search.known.groups.items) |group| left -= group.count * search.known.riseOf(group, points.items[2 * k ..][0..2].*);
            if (left / @log(3.0) < 0.5) continue;
            nears.items[hiding] = near;
            hiding += 1;
        }
        // Beside any of a neighbourhood's, from nearer or farther: which hides another nothing tells, so a whole round looks.
        const random = search.random.random();
        if (hiding > 0) for (0..@max(hiding, abreast / 2)) |k| {
            if (search.picks.items.len == abreast) break;
            const near = nears.items[k % hiding];
            const center = search.known.groups.items[near.first + random.uintAtMost(usize, near.count)].center;
            search.picks.appendAssumeCapacity(.{ .at = center, .reach = neighbourhood * center.magnitude() * std.math.pow(f64, 10, -3 * random.float(f64)) });
        };
    }

    /// Picks the places where the determinant is smaller than the roots known explain, in the decades that miss some.
    fn guess(search: *Search, rest: []const f64, open: []const bool) void {
        for (open, 0..) |is_open, decade| {
            if (!is_open or search.picks.items.len == abreast) continue;
            const j = search.determinant.low + decade - @min(decade, 1);
            var least: usize = j * angles;
            for (least..least + angles) |k| {
                if (rest[k] < rest[least]) least = k;
            }
            const size = search.determinant.points[least].magnitude() * std.math.pow(f64, step, search.random.random().float(f64) - @as(f64, if (decade == 0) 1 else 0));
            const point = search.determinant.points[least];
            const flat = point.im < 0.5 * point.magnitude();
            search.picks.appendAssumeCapacity(.{ .at = if (flat) .init(std.math.copysign(size, point.re), 0) else point.mul(.init(size / point.magnitude(), 0)), .reach = 0.1 * size });
        }
    }

    /// The roots within the last circle, each group's as often as it counts: its values, the best known first, and from the first again.
    /// The sizes that the decades `open` names lie between, or all.
    fn apartOver(search: *const Search, open: []const bool) [2]f64 {
        const determinant = &search.determinant;
        const first = std.mem.findScalar(bool, open, true) orelse 0;
        const last = std.mem.findScalarLast(bool, open, true) orelse open.len - 1;
        const radius = determinant.smallest * std.math.pow(f64, step, @floatFromInt(determinant.low));
        return .{ if (first == 0) 0 else radius * std.math.pow(f64, step, @floatFromInt(first - 1)), radius * std.math.pow(f64, step, @floatFromInt(last)) };
    }

    /// Where some are missing, a group of a decade that `open` names is given once, in doubt, until the determinant has counted it.
    fn finish(search: *const Search, all: bool, total: usize, missing: f64, open: []const bool) Allocator.Error!Found {
        var roots: std.ArrayList(Root) = .empty;
        errdefer roots.deinit(search.gpa);
        const within = search.determinant.smallest * std.math.pow(f64, step, @floatFromInt(search.determinant.asked));
        for (search.known.groups.items) |group| {
            const outside = group.center.magnitude() > within;
            if (outside and search.determinant.settled) continue;
            const unsure = outside or missing > 0 and !search.known.isCounted(group) and open[search.determinant.decadeOf(group.center) orelse continue];
            const members = search.known.values.items[group.first..][0..group.size];
            // Rounding makes pairs of some equal roots and leaves others on the real line: a group is so many roots, not so many values.
            var left: usize = if (unsure) 1 else @intFromFloat(@round(group.count));
            var k: usize = 0;
            while (left > 0) : (k += 1) {
                const value = members[k % members.len];
                // Nor is it known which of a wide group stands more than once.
                const guessed = k >= members.len and group.extent > finding.doubt * value.s.magnitude();
                const doubtful = unsure or guessed or value.off > finding.doubt * value.s.magnitude();
                const pair = value.s.im != 0 and (left >= 2 or unsure);
                try roots.append(search.gpa, .{ .s = if (pair) value.s else .init(value.s.re, 0), .doubtful = doubtful });
                if (pair) try roots.append(search.gpa, .{ .s = value.s.conjugate(), .doubtful = doubtful });
                left -|= if (pair) 2 else 1;
            }
        }
        // What is handed on is held against the count once more, whatever was found before.
        const seen: ?[2]f64 = if (missing == 0 and (!all or total == roots.items.len)) null else search.apartOver(open);
        // Where nobody can count, nothing is said to be all.
        const least = if (seen) |own| own[0] else within;
        const apart = if (search.determinant.settled) seen else .{ least, std.math.inf(f64) };
        return .{ .roots = try roots.toOwnedSlice(search.gpa), .counted = if (all) total else null, .apart = apart };
    }
};

/// The eigenvalues of `block`, nearest the origin first: at least the `wanted` nearest, or all there are, each as often as
/// it stands, how many there are, and where some are missing. The same for every number of workers. The caller owns the roots.
/// Allocates from `gpa`. Errors: `SingularPencil`, `OutOfMemory`. Asserts that something is wanted.
pub fn every(gpa: Allocator, block: Block, wanted: usize, pool: *exec.Pool) Error!Found {
    assert(wanted >= 1);
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const arena = memory.allocator();
    const rates = try scaled(arena, block);
    if (rates.most == 0) return .{ .roots = try gpa.alloc(Root, 0), .counted = 0 }; // no charge in it: nothing finite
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
        .determinant = .{
            .gpa = gpa,
            .arena = arena,
            .pencil = .{ .pattern = block.pattern, .a = rates.a, .b = rates.b, .symbolic = &symbolic, .units = rates.units, .pivoting = block.pivoting, .width = block.width },
            .pool = pool,
            .solo = &solo,
            .smallest = smallest,
        },
        .known = .{ .gpa = gpa, .arena = arena },
        // A third to two fifths of them give a root. By the clock 48 to 64 are best for a line, whose windows then share a cache; a factor
        // that is thick is paid by more, and its circuits have crowds of equal parts, which more see through.
        .vectors = @intCast(std.math.clamp(10 * (symbolic.lower_steps.len + symbolic.upper_steps.len) / block.pattern.unknownCount(), 48, 100)),
    };
    const determinant = &search.determinant;
    const known = &search.known;
    defer determinant.deinit();
    try search.picks.ensureTotalCapacity(arena, abreast);
    const total = try determinant.count(wanted, circles);
    if (total == 0 and determinant.settled) return .{ .roots = try gpa.alloc(Root, 0), .counted = 0 };
    const all = wanted >= total and determinant.settled;
    // The first round where the count grows, evenly over the roots.
    const inside = growth(determinant.logs, determinant.high - 1);
    var next: f64 = inside / (abreast + 1);
    var before: f64 = 0;
    for (determinant.low..determinant.high) |j| {
        const here = growth(determinant.logs, j);
        var at_last: f64 = 0;
        while (next < here and search.picks.items.len < abreast) : (next += inside / (abreast + 1)) {
            const size = determinant.smallest * std.math.pow(f64, step, @as(f64, @floatFromInt(j)) - 0.5 + (next - before) / (here - before));
            if (size < 1.2 * at_last) continue;
            at_last = size;
            search.picks.appendAssumeCapacity(.{ .at = .init(-size, 0), .reach = 0.25 * size });
        }
        before = @max(before, here);
    }
    const rest = try arena.alloc(f64, determinant.logs.len);
    const open = try arena.alloc(bool, determinant.decades());
    var idle: u32 = 0;
    var afresh = false;
    var best = std.math.inf(f64);
    const missing: f64 = for (0..rounds_max + total / abreast) |_| {
        try search.look();
        try known.gather();
        const left: f64 = for (0..passes_max) |_| {
            known.unexplained(determinant.points, determinant.logs, rest, pool);
            // A decade is open where the roots known do not make the count grow as it does; one near its end is born in the next.
            @memset(open, false);
            var lost: f64 = 0;
            var held: f64 = 0;
            var over = false;
            for (determinant.low..determinant.asked) |j| {
                const now = growth(rest, j);
                over = over or now < held - 0.1;
                if (@abs(now - held) > 0.1) {
                    open[j - determinant.low] = true;
                    open[j - determinant.low + 1] = true;
                }
                held = now;
                lost = @max(lost, @abs(now));
            }
            if (lost <= 0.1 and (!all or known.number() == total)) {
                // The sum is right. A root that windows saw more than once is believed when the determinant has counted it, for rounding
                // makes copies too, and a copy may stand in for one that is missing.
                if (try search.recount(null)) continue;
                if (search.picks.items.len == 0) break 0;
                idle += 1;
                break 0.5;
            }
            if (lost < best - 0.5) {
                best = lost;
                idle = 0;
                afresh = false;
            } else idle += 1;
            // Far more values than roots: what windows say of one does not agree, for rounding makes them, and more windows make more.
            if (idle > idle_max or known.values.items.len > 2 * total + 100) {
                if (try search.recount(open)) continue;
                break lost;
            }
            // One root of two windows that lies outside of both their bounds counts twice: the determinant tells.
            if (over and try search.recount(open)) continue;
            try search.choose(open);
            if (search.picks.items.len > 0) break @max(lost, 0.5);
            if (try search.recount(open)) continue;
            // A count made while a neighbour was unknown may have taken it for its own: all of them once more, with what is known now.
            if (idle > idle_max / 2 and !afresh) {
                afresh = true;
                for (known.groups.items) |group| if (open[determinant.decadeOf(group.center) orelse continue]) known.unsettle(group);
                if (try search.recount(open)) continue;
            }
            try search.probe(open);
            if (search.picks.items.len == 0) search.guess(rest, open);
            break @max(lost, 0.5);
        } else best;
        if (left == 0) break 0;
        if (idle > idle_max or known.values.items.len > 2 * total + 100) break left;
    } else 1;
    return search.finish(all, total, missing, open);
}

/// `block`'s matrices with a unit of every unknown worth about as much charge, which makes a circuit without gain symmetric but
/// for its sources and its vectors at right angles; and the rates of the slowest and of the fastest unknown.
pub fn scaled(arena: Allocator, block: Block) Allocator.Error!Scaled {
    const n: usize = block.pattern.unknownCount();
    const starts = block.pattern.column_starts;
    const a = try arena.dupe(f64, block.a);
    const b = try arena.dupe(f64, block.b);
    const weights = try arena.alloc(f64, 4 * n);
    const units = try arena.alloc(f64, n);
    @memset(units, 1);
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
    if (whole[1] == 0) return .{ .a = a, .b = b, .units = units, .least = 0, .most = 0 };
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
    return if (most == 0) .{ .a = a, .b = b, .units = units, .least = 1, .most = 1 } else .{ .a = a, .b = b, .units = units, .least = least, .most = most };
}

// ---- private ----

/// `hint` once there is `disc`: the scale about a disc is its own, and larger the farther one is.
fn narrowed(hint: Hint, disc: Disc) Hint {
    const away = hint.at.sub(disc.center).magnitude();
    return .{ .at = hint.at, .rank = hint.rank, .gap = @min(hint.gap, away - disc.radius), .reach = @min(hint.reach, @max(disc.radius, 0.5 * away)) };
}

// ---- tests ----

test {
    _ = finding;
}
