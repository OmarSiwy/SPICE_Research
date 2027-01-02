//! Small signals about the steady state of several tones: the harmonics of every unknown at the products of a box, a small signal's angular frequency `w` and a
//! right-hand side in; the response of every unknown at every product `k`, at the frequency `k.w + w` of its own, out, or the answer of the transposed equations, which noise and
//! the transfers from everywhere stand on. It is the box's own matrix with `k.w + w` for `k.w`, `J(w) = J0 + jw C`, by the same phases, the same projection and the same slopes as
//! a round of `tones.zig`, for answers that are no conjugate pairs: such a wave is two real ones, `a + jb`, and goes through the phases as those. Behind GMRES stands the mean of
//! the slopes over the box at the bunches of `|k.w + w|`.
//! Cites: as `tones.zig`; docs/DECISIONS.md P37.
//!
//! Contents:
//! - `pub fn About(comptime T: type) type`: the circuit linearised about one steady state on technique `T`.
//!     - `pub fn init(gpa: Allocator, context: anytype, box: *Box, harmonics: []const f64) Allocator.Error!Self`
//!     - `pub fn deinit(about: *Self, gpa: Allocator) void`
//!     - `pub fn sides(about: *const Self) usize`, `pub fn sideOf(about: *const Self, mix: Mix) ?usize`, `pub fn productOf(about: *const Self, side: usize) struct { usize, f64 }`
//!     - `pub fn wavesOf(about: *const Self, unknown: usize, other: *const Box, pair: [2][]f64) void`
//!     - `pub fn solve(about: *Self, gpa: Allocator, context: anytype, omega: f64, direction: Direction, rhs: []const f64) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const probe = @import("probe");
const matrix = @import("matrix");
const spectral = @import("steady").spectral;
const bunches = @import("bunches.zig");
const Phases = @import("phases.zig").Phases;
const Rows = @import("rows.zig").Rows;
const Direction = @import("march.zig").Direction;
const Box = @import("steady").box.Box;
const Mix = @import("steady").box.Mix;

/// The share of an answer at which a solve ends, in the unknowns' own units (`conversion.share`).
const share = 1e-12;
/// The most Krylov steps of one solve.
const depth = 128;

/// A circuit linearised about its steady state under several tones. A plane of answers has `S` numbers an unknown, the real parts, then `S` imaginary ones: a side for every product of
/// either sign, those that the box keeps first. A transposed answer has what belongs to product `k` at `-k`, where it is a wave of the phases.
pub fn About(comptime T: type) type {
    return struct {
        box: *Box,
        phases: Phases(T),
        columns: [2]Rows,
        behind: bunches.Bunches,
        mean: [2][]f64,
        memory: []align(64) f64,
        /// The two real waves of a vector, and each one's currents and charges.
        waves: [2][]f64,
        parts: [2][2][]f64,
        rhs: []f64,
        image: []f64,
        /// What the last `solve` found.
        answer: []f64,
        /// The angular frequency of each side.
        omega: []f64,
        krylov: matrix.gmres.Space,

        const Self = @This();

        /// Linearises the circuit at the phases of the wave `harmonics`, `2 H` numbers an unknown. `box` must outlive it. Caller owns it and must `deinit` it with `gpa`.
        /// Errors: `OutOfMemory`, with nothing left allocated.
        pub fn init(gpa: Allocator, context: anytype, box: *Box, harmonics: []const f64) Allocator.Error!Self {
            const system = context.system;
            const n: usize = system.unknown_count;
            const count = box.mixes.len;
            const both = 2 * count - 1;
            const slots = [2]usize{ system.conductance.pattern.slotCount(), system.capacitance.pattern.slotCount() };
            var about: Self = undefined;
            about.box = box;
            about.phases = try .init(gpa, context, box, bunches.roomOf(n));
            errdefer about.phases.deinit(gpa);
            about.memory = try gpa.alignedAlloc(f64, .@"64", 12 * n * count + 6 * n * both + slots[0] + slots[1] + both);
            errdefer gpa.free(about.memory);
            var rest: []f64 = about.memory;
            for (&about.waves) |*wave| wave.* = take(&rest, 2 * n * count);
            for (&about.parts) |*pair| for (pair) |*plane| {
                plane.* = take(&rest, 2 * n * count);
            };
            about.rhs, about.image, about.answer = .{ take(&rest, 2 * n * both), take(&rest, 2 * n * both), take(&rest, 2 * n * both) };
            about.mean = .{ take(&rest, slots[0]), take(&rest, slots[1]) };
            about.omega = rest;
            about.columns[0] = try .ofColumns(gpa, system.conductance.pattern);
            errdefer about.columns[0].deinit(gpa);
            about.columns[1] = try .ofColumns(gpa, system.capacitance.pattern);
            errdefer about.columns[1].deinit(gpa);
            box.turn(0);
            // What the currents come to is nobody's here.
            _ = about.phases.evaluate(context, harmonics, null, about.waves[0]);
            for (about.phases.slots, about.mean) |from, into| spectral.mean(from, box.all, into);
            about.behind = try .init(gpa, context, both, about.mean[0]);
            errdefer about.behind.deinit(gpa);
            about.krylov = try .init(gpa, @intCast(2 * n * both), depth, 1);
            return about;
        }

        /// Frees everything with the `gpa` that `init` used.
        pub fn deinit(about: *Self, gpa: Allocator) void {
            about.krylov.deinit(gpa);
            about.behind.deinit(gpa);
            for (&about.columns) |*columns| columns.deinit(gpa);
            gpa.free(about.memory);
            about.phases.deinit(gpa);
            about.* = undefined;
        }

        /// How many sides there are: every product of the box, of either sign.
        pub fn sides(about: *const Self) usize {
            return about.omega.len;
        }

        /// The side of the product `mix`, or null outside of the box.
        pub fn sideOf(about: *const Self, mix: Mix) ?usize {
            const product = about.box.find(mix) orelse return null;
            return if (std.meta.eql(about.box.mixes[product], mix)) product else about.box.mixes.len - 1 + product;
        }

        /// The product of a side that the box keeps, and the sign by which the side has it.
        pub fn productOf(about: *const Self, side: usize) struct { usize, f64 } {
            const count = about.box.mixes.len;
            return if (side < count) .{ side, 1 } else .{ side + 1 - count, -1 };
        }

        /// The two real waves of `unknown` in `answer`, at the products of `other`, which has at least those of the box: `2 H` numbers each.
        pub fn wavesOf(about: *const Self, unknown: usize, other: *const Box, pair: [2][]f64) void {
            const both, const half = .{ about.omega.len, other.mixes.len };
            const from = about.answer[2 * unknown * both ..][0 .. 2 * both];
            for (pair) |wave| @memset(wave, 0);
            for (about.box.mixes, 0..) |mix, product| {
                const into = other.find(mix).?;
                // Which of the two signs `other` keeps is that of a frequency, and the same.
                for (pair, pairOf(from, product, null)) |wave, value| wave[into], wave[half + into] = value;
            }
        }

        /// Solves `J(omega) y = rhs`, or of its transpose, into `answer`. Returns whether GMRES came to its end. Errors: `OutOfMemory`. Asserts the right-hand side's size.
        pub fn solve(about: *Self, gpa: Allocator, context: anytype, omega: f64, direction: Direction, rhs: []const f64) Allocator.Error!bool {
            const site = context.site;
            assert(rhs.len == about.rhs.len);
            const factored = probe.begin(site.io, site.ledger);
            const turned: f64 = if (direction == .forward) 1 else -1;
            for (about.omega, 0..) |*own, side| {
                const product, const sign = about.productOf(side);
                own.* = turned * sign * about.box.omega[product] + omega;
            }
            try about.behind.factor(gpa, context, about.mean, about.omega);
            probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, about.behind.ends.items.len);
            const solved = probe.begin(site.io, site.ledger);
            @memcpy(about.rhs, rhs);
            about.preconditioned(context, direction, about.rhs);
            var sum: f64 = 0;
            for (about.rhs) |value| sum += value * value;
            const tolerance = share * @sqrt(sum);
            if (!(tolerance > 0) or !std.math.isFinite(tolerance)) {
                @memset(about.answer, 0);
                probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 0);
                return tolerance == 0;
            }
            for (about.rhs) |*value| value.* /= tolerance;
            const krylov = &about.krylov;
            krylov.start(about.rhs, context.pool, context.width);
            var j: u16 = 0;
            while (krylov.running()) : (j += 1) {
                @memcpy(krylov.direction(j), krylov.vector(j));
                about.apply(context, direction, krylov.direction(j), about.image);
                about.preconditioned(context, direction, about.image);
                for (about.image) |*value| value.* /= tolerance;
                krylov.arnoldi(j, about.image, context.pool, context.width);
            }
            krylov.combine(about.answer, context.pool, context.width);
            probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, krylov.steps[0]);
            return krylov.converged[0];
        }

        // ---- private ----

        fn preconditioned(about: *Self, context: anytype, direction: Direction, plane: []f64) void {
            _ = about.behind.answer(context, direction, plane, about.phases.rooms, about.phases.room);
        }

        /// `out = J in` or `J^T in` at the frequencies of `omega`.
        fn apply(about: *Self, context: anytype, direction: Direction, in: []const f64, out: []f64) void {
            switch (direction) {
                .forward => {
                    about.part(in, null);
                    for (about.waves, about.parts) |wave, parts| about.phases.split(context, wave, parts);
                    about.join(.{ about.parts[0][0], about.parts[1][0] }, null, out);
                    about.join(.{ about.parts[0][1], about.parts[1][1] }, about.omega, out);
                },
                .transposed => {
                    for (about.parts) |parts| @memset(parts[0], 0);
                    for ([2]?[]const f64{ null, about.omega }, 0..) |turned, which| {
                        about.part(in, turned);
                        for (about.waves, about.parts) |wave, parts| about.phases.transposed(context, @intCast(which), &about.columns[which], wave, parts[0]);
                    }
                    about.join(.{ about.parts[0][0], about.parts[1][0] }, null, out);
                },
            }
        }

        /// The two real waves `a` and `b` of `a + jb`, which `in` has side by side for each sign, or of `j omega` times it.
        fn part(about: *Self, in: []const f64, omega: ?[]const f64) void {
            const count, const both = .{ about.box.mixes.len, about.omega.len };
            for (0..about.phases.n) |row| {
                const from = in[2 * row * both ..][0 .. 2 * both];
                const a, const b = .{ about.waves[0][2 * row * count ..][0 .. 2 * count], about.waves[1][2 * row * count ..][0 .. 2 * count] };
                for (0..count) |product| {
                    const pair = pairOf(from, product, omega);
                    a[product], a[count + product] = pair[0];
                    b[product], b[count + product] = pair[1];
                }
            }
        }

        /// What the two real waves `a` and `b` have at `product`, of the sides `from` of `a + jb`.
        fn pairOf(from: []const f64, product: usize, omega: ?[]const f64) [2][2]f64 {
            const own = valueOf(from, product, omega);
            // Of no product at all both signs are one.
            if (product == 0) return .{ .{ own[0], 0 }, .{ own[1], 0 } };
            const other = valueOf(from, from.len / 4 + product, omega);
            return .{ .{ (own[0] + other[0]) / 2, (own[1] - other[1]) / 2 }, .{ (own[1] + other[1]) / 2, (other[0] - own[0]) / 2 } };
        }

        /// Side `side` of an unknown, times `j omega` where there are some.
        fn valueOf(from: []const f64, side: usize, omega: ?[]const f64) [2]f64 {
            const own = [2]f64{ from[side], from[from.len / 2 + side] };
            const turned = omega orelse return own;
            return .{ -turned[side] * own[1], turned[side] * own[0] };
        }

        /// `out`, the sides of `a + jb`; or that times `j omega` added to it.
        fn join(about: *const Self, pair: [2][]const f64, omega: ?[]const f64, out: []f64) void {
            const count, const both = .{ about.box.mixes.len, about.omega.len };
            for (0..about.phases.n) |row| {
                const into = out[2 * row * both ..][0 .. 2 * both];
                const a, const b = .{ pair[0][2 * row * count ..][0 .. 2 * count], pair[1][2 * row * count ..][0 .. 2 * count] };
                for (0..both) |side| {
                    const product, const sign = about.productOf(side);
                    const value = [2]f64{ a[product] - sign * b[count + product], sign * a[count + product] + b[product] };
                    if (omega) |turned| {
                        into[side] -= turned[side] * value[1];
                        into[both + side] += turned[side] * value[0];
                    } else into[side], into[both + side] = value;
                }
            }
        }
    };
}
