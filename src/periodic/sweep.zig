//! A small signal about a period at all frequencies of a sweep: the
//! conversion matrix of an orbit, the frequencies and one right-hand side in;
//! each frequency's answer out, handed to the caller as it comes. The matrix
//! is a straight line in the frequency, `J(w) = J0 + jw C`, so what a
//! solve at one frequency found, kept with its two images `J0 p` and `C p`,
//! has a residual at every other frequency by sums alone. A frequency first
//! asks the best answer in the span of what is kept (a small least-squares
//! problem on one orthonormal basis of all images); where that leaves too
//! much, GMRES solves for the rest, and that is kept in turn. The
//! frequencies go in rounds: a few spread over the band, each from nothing,
//! then those halfway between, and so on. What a round finds is kept once
//! the round has ended, so its frequencies do not wait for each other, are
//! handed to the workers one by one, and an answer does not hang on who found it when.
//! Cites: Telichevesky, Kundert and White, DAC 1996 (products at one
//! frequency used at the others); Gourary, Rusakov, Ulyanov, Zharov and
//! Mulvaney, DATE 2003 (the same behind any preconditioner);
//! docs/DECISIONS.md P19.
//!
//! Contents:
//! - `pub fn sweep(comptime T: type, gpa: Allocator, context: anytype, conversion: *const Conversion(T), band: small_signal.Sweep, direction: Direction, rhs: []const f64, published: *std.ArrayList(f64), width: usize, answers: anytype, comptime put: anytype) Allocator.Error!bool`
//! - `pub fn eachLane(gpa: Allocator, context: anytype, count: u32, points: u32, job: anytype, comptime one: anytype) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const take = core.take;
const solver = @import("solver");
const small_signal = @import("small_signal");
const conversions = @import("conversion.zig");
const Conversion = conversions.Conversion;
const Behind = conversions.Behind;
const Solve = conversions.Solve;
const norm = conversions.norm;
const Direction = @import("march.zig").Direction;
const Lone = core.lanes.Lanes(f64, 1);
const Complex = std.math.Complex(f64);

/// The frequencies of the first round, at least, each solved from nothing: with fewer the next rounds do as much, one after the other.
const first_round = 8;

/// The most frequencies of one round.
const round_max = 16;

/// The most answers kept. Six circuits needed 7 to 18 for four decades.
const kept_max = 24;

/// The part of an answer at which a solve ends that others are to be made of: what it leaves, they leave.
const kept_share = 0.1 * conversions.share;

/// How much further off an answer is than what it leaves behind the preconditioners of the band's middle, before a solve elsewhere has told.
const unknown_factor = 10;

/// What the solves of a sweep have found: directions `p`, and an orthonormal basis of what one preconditioner makes of their images `J0 p` and `C p`.
const Space = struct {
    /// Room for this many directions, and how many there are, with how many vectors in the basis.
    most: u32,
    kept: u32 = 0,
    rank: u32 = 0,
    pump: f64,
    memory: []f64,
    directions: []f64,
    basis: []f64,
    /// What the basis does not reach of the right-hand side, behind the same preconditioner, and its share of each basis vector.
    rest: []f64,
    side: [2 * kept_max]Complex = undefined,
    /// Each image in the basis: `rows[2 i]` of `J0 p_i`, `rows[2 i + 1]` of `C p_i` times the pump's frequency.
    rows: [2 * kept_max][2 * kept_max]Complex = undefined,

    fn init(gpa: Allocator, size: usize, pump: f64, most: u32) Allocator.Error!Space {
        const memory = try gpa.alloc(f64, (1 + 3 * @as(usize, most)) * size);
        var rest = memory;
        return .{ .most = most, .pump = pump, .memory = memory, .directions = take(&rest, most * size), .basis = take(&rest, 2 * most * size), .rest = rest };
    }

    fn deinit(space: *Space, gpa: Allocator) void {
        gpa.free(space.memory);
        space.* = undefined;
    }

    fn vector(space: *const Space, plane: []f64, index: usize) []f64 {
        return plane[index * space.rest.len ..][0..space.rest.len];
    }

    /// Keeps the answers that a round `found` and laid behind the last kept, each at its place in the round, with its two images: whoever solved them, the basis is the same.
    fn keep(space: *Space, found: []const bool) void {
        const first = space.kept;
        for (found, first..) |is, at| if (is) {
            if (at != space.kept) @memcpy(space.vector(space.directions, space.kept), space.vector(space.directions, at));
            for ([2]f64{ 1, space.pump }, 0..) |weight, part| {
                const image = space.vector(space.basis, 2 * at + part);
                for (image) |*value| value.* *= weight;
                space.enter(image, &space.rows[2 * space.kept + part]);
            }
            space.kept += 1;
        };
    }

    /// Takes `image` apart by the basis into `row`, and what is left of it in as one more vector where that is more than rounding.
    fn enter(space: *Space, image: []f64, row: *[2 * kept_max]Complex) void {
        @memset(row, .init(0, 0));
        const size = norm(image);
        // Twice, for what the first pass leaves of a vector near the span is rounding.
        for (0..2) |_| for (0..space.rank) |index| {
            const base = space.vector(space.basis, index);
            const part = product(base, image);
            row[index] = row[index].add(part);
            subtract(image, part, base);
        };
        const left = norm(image);
        if (left <= 1e-14 * size) return;
        const base = space.vector(space.basis, space.rank);
        for (base, image) |*into, value| into.* = value / left;
        row[space.rank] = .init(left, 0);
        space.side[space.rank] = product(base, space.rest);
        subtract(space.rest, space.side[space.rank], base);
        space.rank += 1;
    }

    /// The best answer at `omega` in the span of the directions, into `out`: least squares on the basis, a column a direction, by
    /// Gram and Schmidt. Returns the norm of what it leaves over the answer's.
    fn guess(space: *const Space, omega: f64, out: []f64) f64 {
        const count = space.kept;
        const turn: Complex = .init(0, omega / space.pump);
        var left = space.side;
        var columns: [kept_max][2 * kept_max]Complex = undefined;
        var upper: [kept_max][kept_max]Complex = @splat(@splat(.init(0, 0)));
        var shares: [kept_max]Complex = undefined;
        for (0..count) |j| {
            const column = columns[j][0..space.rank];
            for (column, space.rows[2 * j][0..space.rank], space.rows[2 * j + 1][0..space.rank]) |*into, still, charge| into.* = still.add(turn.mul(charge));
            const size = length(column);
            for (0..2) |_| for (0..j) |i| {
                const part = inner(columns[i][0..space.rank], column);
                upper[i][j] = upper[i][j].add(part);
                for (column, columns[i][0..space.rank]) |*into, value| into.* = into.sub(part.mul(value));
            };
            // One that the others span to rounding takes no share.
            const own = length(column);
            const stands = own > 1e-13 * size;
            upper[j][j] = .init(if (stands) own else 1, 0);
            for (column) |*value| value.* = if (stands) value.div(upper[j][j]) else .init(0, 0);
            shares[j] = inner(column, left[0..space.rank]);
            for (left[0..space.rank], column) |*into, value| into.* = into.sub(shares[j].mul(value));
        }
        @memset(out, 0);
        var j = count;
        while (j > 0) {
            j -= 1;
            for (j + 1..count) |k| shares[j] = shares[j].sub(upper[j][k].mul(shares[k]));
            shares[j] = shares[j].div(upper[j][j]);
            subtract(out, shares[j].neg(), space.vector(space.directions, j));
        }
        return std.math.hypot(norm(space.rest), length(left[0..space.rank])) / norm(out);
    }
};

/// Solves `J(w) p = rhs`, or `J(w)^T y = rhs`, at every frequency of `band`
/// and appends `width` values for each to `published`, in the band's order:
/// `put(answers, pool, hertz, answer, scratch, into)` writes them into `into`, `pool` its own to use, called
/// once a frequency, in any order and on any worker of the pool. `answer` and `scratch` are real
/// equivalents, `scratch` free to write. Returns whether every frequency has an answer; what is
/// published ends before the first that has none. The bytes do not depend on
/// the workers. Errors: `OutOfMemory`. Asserts a frequency and the right-hand side's size.
pub fn sweep(comptime T: type, gpa: Allocator, context: anytype, conversion: *const Conversion(T), band: small_signal.Sweep, direction: Direction, rhs: []const f64, published: *std.ArrayList(f64), width: usize, answers: anytype, comptime put: anytype) Allocator.Error!bool {
    const count = band.count();
    assert(count >= 1);
    const before = published.items.len;
    try published.ensureUnusedCapacity(gpa, width * count);
    published.items.len += width * count;
    const widest = std.math.log2_int_ceil(u32, @divCeil(count, first_round));
    const workers = try gpa.alloc(?Worker(T), context.pool.workerCount());
    @memset(workers, null);
    defer {
        for (workers) |*worker| if (worker.*) |*made| made.deinit(gpa);
        gpa.free(workers);
    }
    var round: Round(T, @TypeOf(context), @TypeOf(answers), put) = .{
        .gpa = gpa,
        .context = context,
        .conversion = conversion,
        .band = band,
        .middle = 2 * std.math.pi * band.frequency(count / 2),
        .direction = direction,
        .rhs = rhs,
        .answers = answers,
        .points = published.items[before..],
        .width = width,
        .workers = workers,
        .space = try .init(gpa, rhs.len, conversion.omega_pump, if (widest == 0) 0 else @min(count, kept_max)),
    };
    defer round.space.deinit(gpa);
    if (widest > 0) {
        // The images are read behind the preconditioners of the band's middle, where a residual is near to an error.
        const own = round.alone(0) catch return error.OutOfMemory;
        (try workers[0].?.middleAt(gpa, own, round.middle)).answer(own, direction, rhs, round.space.rest);
    }

    var ended = count;
    for (0..widest + 1) |level| {
        round.is_kept = level < widest;
        round.part = if (round.is_kept) kept_share else conversions.share;
        var next: u32 = 0;
        while (next < ended) {
            round.filled = 0;
            while (next < ended and round.filled < round_max) : (next += 1) if (levelOf(next, count, widest) == level) {
                round.indices[round.filled] = next;
                round.filled += 1;
            };
            if (round.filled == 0) break;
            round.left.store(round.filled, .monotonic);
            context.pool.run(@min(round.filled, context.pool.workerCount()), &round, @TypeOf(round).help);
            for (round.indices[0..round.filled], round.ends[0..round.filled]) |index, end| switch (end) {
                .answered => {},
                .unsolved => ended = @min(ended, index),
                .out_of_memory => return error.OutOfMemory,
            };
            round.space.keep(round.found[0..round.filled]);
            // What the solves of the round told, the worst of it; from the first that did.
            const worst = std.mem.max(f64, round.factors[0..round.filled]);
            if (worst > 0) round.factor = if (round.factor == unknown_factor) worst else @max(round.factor, worst);
        }
    }
    published.shrinkRetainingCapacity(before + width * ended);
    return ended == count;
}

/// Calls `one(job, context, lane)` for each of a batch's `count` lanes, whose sweeps have at most `points` frequencies: one after the other, each
/// with the whole pool, or, where that would leave more of the pool idle, side by side, each on a pool of one. Errors: `OutOfMemory`.
pub fn eachLane(gpa: Allocator, context: anytype, count: u32, points: u32, job: anytype, comptime one: anytype) Allocator.Error!void {
    const workers = context.pool.workerCount();
    if (@min(count, workers) <= @min(points, workers)) {
        for (0..count) |lane| try one(job, context, lane);
        return;
    }
    const failed = try gpa.alloc(bool, count);
    defer gpa.free(failed);
    const Shared = struct {
        gpa: Allocator,
        context: @TypeOf(context),
        job: @TypeOf(job),
        failed: []bool,

        fn call(shared: *const @This(), lane: u32, worker: u32) !void {
            var solo: exec.Pool = try .init(shared.gpa, shared.context.site.io, 1);
            defer solo.deinit(shared.gpa);
            var own = shared.context;
            own.pool = &solo;
            own.site.worker = worker;
            try one(shared.job, own, lane);
        }

        fn run(shared: *const @This(), lane: u32, worker: u32) void {
            shared.failed[lane] = if (shared.call(lane, worker)) |_| false else |_| true;
        }
    };
    const shared: Shared = .{ .gpa = gpa, .context = context, .job = job, .failed = failed };
    context.pool.run(count, &shared, Shared.run);
    if (std.mem.findScalar(bool, failed, true) != null) return error.OutOfMemory;
}

// ---- private ----

/// What one worker solves with: a pool of one, for the frequencies are what is handed out, its planes, and the preconditioners of the
/// band's middle, once it has something to keep.
fn Worker(comptime T: type) type {
    return struct {
        solo: exec.Pool,
        work: Solve(T),
        answer: []f64,
        middle: ?Behind(T) = null,

        const Self = @This();

        fn init(gpa: Allocator, io: std.Io, conversion: *const Conversion(T)) !Self {
            var solo: exec.Pool = try .init(gpa, io, 1);
            errdefer solo.deinit(gpa);
            var work: Solve(T) = try .init(gpa, conversion);
            errdefer work.deinit(gpa);
            return .{ .solo = solo, .work = work, .answer = try gpa.alloc(f64, work.rhs.len) };
        }

        fn deinit(worker: *Self, gpa: Allocator) void {
            if (worker.middle) |*middle| middle.deinit(gpa);
            gpa.free(worker.answer);
            worker.work.deinit(gpa);
            worker.solo.deinit(gpa);
            worker.* = undefined;
        }

        fn middleAt(worker: *Self, gpa: Allocator, context: anytype, omega: f64) Allocator.Error!*Behind(T) {
            if (worker.middle == null) {
                var middle: Behind(T) = try .init(gpa, worker.work.behind.conversion);
                errdefer middle.deinit(gpa);
                _ = try middle.factorAt(gpa, context, omega);
                worker.middle = middle;
            }
            return &worker.middle.?;
        }
    };
}

/// A round of a sweep: what its frequencies read, which none of them writes, and what each writes, at its place in the round.
fn Round(comptime T: type, comptime Context: type, comptime Answers: type, comptime put: anytype) type {
    return struct {
        gpa: Allocator,
        context: Context,
        conversion: *const Conversion(T),
        band: small_signal.Sweep,
        /// The angular frequency of the band's middle.
        middle: f64,
        direction: Direction,
        rhs: []const f64,
        answers: Answers,
        /// Every frequency's `width` values, one frequency after the other.
        points: []f64,
        width: usize,
        /// By worker, made when it first has a frequency.
        workers: []?Worker(T),
        space: Space,
        /// How far off an answer is over what it leaves behind the middle's preconditioners: the worst that a solve has told.
        factor: f64 = unknown_factor,
        part: f64 = conversions.share,
        /// Whether later rounds read what this one finds.
        is_kept: bool = false,
        filled: u32 = 0,
        /// The places nobody has taken: those under it.
        left: std.atomic.Value(u32) = .init(0),
        indices: [round_max]u32 = undefined,
        found: [round_max]bool = undefined,
        factors: [round_max]f64 = undefined,
        ends: [round_max]enum { answered, unsolved, out_of_memory } = undefined,

        const Self = @This();

        /// Worker `index`'s part: whatever is left, the highest frequency first, for those take the most steps.
        fn help(round: *Self, _: u32, index: u32) void {
            while (true) {
                const left = round.left.fetchSub(1, .monotonic);
                if (left == 0 or left > round_max) return;
                round.ends[left - 1] = if (round.solve(left - 1, index)) |solved| (if (solved) .answered else .unsolved) else |_| .out_of_memory;
            }
        }

        /// The context of worker `index`, which it makes if it has none.
        fn alone(round: *Self, index: u32) !Context {
            const own = &round.workers[index];
            if (own.* == null) own.* = try .init(round.gpa, round.context.site.io, round.conversion);
            var context = round.context;
            context.pool = &own.*.?.solo;
            context.site.worker = index;
            return context;
        }

        /// The answer at one place, by the span of what is kept or by a solve for the rest. Returns whether that ended.
        fn solve(round: *Self, place: usize, index: u32) !bool {
            const context = try round.alone(index);
            const worker = &round.workers[index].?;
            const work = &worker.work;
            const space = &round.space;
            const at_band = round.indices[place];
            const hertz = round.band.frequency(at_band);
            const omega = 2 * std.math.pi * hertz;
            round.found[place] = false;
            round.factors[place] = 0;
            const missing = if (space.kept == 0) 1 else space.guess(omega, worker.answer);
            if (!(round.factor * missing <= conversions.share)) {
                if (!try work.run(round.gpa, context, omega, round.direction, round.rhs, if (space.kept == 0) null else worker.answer, round.part)) return false;
                if (space.kept == 0) @memcpy(worker.answer, work.result) else {
                    round.factors[place] = work.off / missing;
                    for (worker.answer, work.result) |*x, more| x.* += more;
                }
                const at = space.kept + place;
                if (round.is_kept and at < space.most) {
                    const middle = try worker.middleAt(round.gpa, context, round.middle);
                    @memcpy(space.vector(space.directions, at), work.result);
                    round.conversion.images(context, round.direction, work.result, work.rhs, work.image, middle.bins);
                    middle.answer(context, round.direction, work.rhs, space.vector(space.basis, 2 * at));
                    middle.answer(context, round.direction, work.image, space.vector(space.basis, 2 * at + 1));
                    round.found[place] = true;
                }
            }
            const published = probe.begin(context.site.io, context.site.ledger);
            put(round.answers, context.pool, hertz, worker.answer, work.behind.bins, round.points[at_band * round.width ..][0..round.width]);
            probe.end(published, context.site.io, context.site.ledger, index, context.site.query, .output, round.width * @sizeOf(f64));
            return true;
        }
    };
}

/// The round of frequency `index` of `count`: the first has every `2^widest`th and the last, each after it those halfway between.
fn levelOf(index: u32, count: u32, widest: u32) u32 {
    return if (index == count - 1) 0 else widest -| @ctz(index);
}

/// `a^H b` of two real equivalents.
fn product(a: []const f64, b: []const f64) Complex {
    const n = a.len / 2;
    const dot = solver.linear.gmres.dot;
    return .init(dot(Lone, a[0..n], b[0..n], n, 1, 0) + dot(Lone, a[n..], b[n..], n, 1, 0), dot(Lone, a[0..n], b[n..], n, 1, 0) - dot(Lone, a[n..], b[0..n], n, 1, 0));
}

/// `y -= s x` on real equivalents.
fn subtract(y: []f64, s: Complex, x: []const f64) void {
    const n = y.len / 2;
    for (y[0..n], y[n..], x[0..n], x[n..]) |*re, *im, a, b| {
        re.* -= s.re * a - s.im * b;
        im.* -= s.re * b + s.im * a;
    }
}

/// `a^H b`.
fn inner(a: []const Complex, b: []const Complex) Complex {
    var sum: Complex = .init(0, 0);
    for (a, b) |x, y| sum = sum.add(x.conjugate().mul(y));
    return sum;
}

fn length(a: []const Complex) f64 {
    return @sqrt(inner(a, a).re);
}
