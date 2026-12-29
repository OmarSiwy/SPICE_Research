//! One lane's solve behind a factor of another matrix: a linear system, the
//! sweeps of the factor and Newton's tolerances in, the update out. GCR as
//! GMRES keeps it: every direction is what the sweeps make of the residual,
//! its product with the exact matrix is made orthogonal to the earlier ones,
//! and the update is read off the triangle at the end. The rows are divided
//! by their diagonal and by the tolerance of their unknown, so a residual's
//! size and a direction are in units of Newton's test.
//!
//! The stop is the next direction, which estimates the error unknown by
//! unknown: it ends the solve, and is added, once it is under `share` of how
//! far the update reaches, in those units and at least one. The published
//! point is Newton's last update, so that one has to be good; an update that
//! reaches past three tests cannot be the last and stops at `loose` of the
//! test itself. The whole loop runs in f32; the same code runs in f64 where f32 stagnates.
//!
//! One pass of sums serves a direction: its product against the earlier ones
//! and against the residual, both against the earlier ones, so that what
//! rounding left of the residual along those is taken out too. Its length
//! follows from the sums, and is measured again only where most of it goes.
//! Every worker of the crew does the rows it owns and all meet twice a
//! direction, over its size and over the sums; and once more, for worker 0 to
//! sweep, behind a whole matrix's factor. A sum is made part by part of
//! the structure's tree, in f32 over at most 1,024 rows and in f64 beyond,
//! and the parts are added in their order: the bits are the same for any
//! number of workers and any host.
//! Cites: Eisenstat, Elman and Schultz, 1983; `research/campaign/matrix/
//! REPORT.md` (the stop's line and its check on unseen circuits);
//! `research/testbed/engine/held_linear.hpp` (one pass of sums);
//! docs/DECISIONS.md HF3, HF6 and HF18.
//!
//! Contents:
//! - `pub const directions_max`: the longest a solve may be.
//! - `pub const Stop = struct`: where a solve ends.
//! - `pub const Ending = enum`: how a run of directions ended.
//! - `pub const System = struct`: one lane's system as the caller holds it.
//! - `pub fn Space(comptime T: type) type`: the vectors of one lane's solves.
//!     - `pub fn init(gpa: Allocator, structure: *const Structure) Allocator.Error!Self`, `pub fn deinit(space: *Self, gpa: Allocator) void`
//!     - `pub fn solve(space: *Self, gpa: Allocator, pool: *exec.Pool, crew: *Crew, structure: *const Structure, sweeps: *const Layout, asked: Asked) Allocator.Error!Ending`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const crews = @import("crew.zig");
const slices = @import("slices.zig");
const Crew = crews.Crew;
const Worker = crews.Worker;
const Span = @import("tree.zig").Span;
const Structure = @import("structure.zig").Structure;
const Layout = @import("sweeps.zig").Layout;

/// The most directions one factor is given.
pub const directions_max = 100;

/// Where a solve ends, both in units of Newton's test.
pub const Stop = struct {
    /// Against how far the update reaches.
    share: f64 = 1e-5,
    /// Against the test itself, where the update reaches past `reach_far` of them.
    loose: f64 = 1e-3,
};

/// How a run of directions ended.
pub const Ending = enum {
    /// The stop was met; the update is in the right-hand side's place.
    solved,
    /// Directions no longer shrink, or are no numbers.
    stalled,
    /// The limit came first.
    spent,
    /// A right-hand side or a diagonal that is no number here.
    unsound,
};

/// One lane's system, lane `lane` of `lanes` adjacent ones an entry. The
/// solution replaces `rhs`. Newton's tolerance of an unknown is
/// `relative` of its iterate and `absolute`.
pub const System = struct {
    plane: []const f64,
    lane: usize,
    lanes: usize,
    rhs: []f64,
    iterate: []const f64,
    /// Per step: where its unknown stands in `iterate`.
    iterate_at: []const u32,
    relative: f64,
    absolute: f64,
};

/// One run of directions: up to `limit` of them, from the system's start or
/// (`resumed`) from where the last run left the residual and the update.
pub const Asked = struct { system: System, stop: Stop, limit: u32, resumed: bool = false };

/// Updates past this many of Newton's tests cannot be a step's last.
const reach_far = 3;
/// Directions after which the reach of the update is not read again.
const reach_reads = 2;
/// A direction no shorter than half the one `stall_back` before it, from the
/// `stall_from`th on, is rounding.
const stall_from = 12;
const stall_back = 6;
/// Rows of a piece: what one loop over the directions takes at a time, and
/// the most that are added in `T` before the sum goes to f64.
const piece = 1024;
/// What is left of a product once the earlier ones are out, squared and in
/// shares of the whole, under which it is measured again.
const measured_again = 1e-3;
/// Past this a number in units of Newton's test is taken for none.
const finite_max = 1e30;
/// A part's sums, in whole pairs of cache lines: its product against every
/// earlier one and itself, then the residual against the same.
const sums_stride = std.mem.alignForward(usize, 2 * (directions_max + 1), 16);
const residual_sums = sums_stride / 2;

/// The vectors of one lane's solves in `T`, kept from solve to solve, whole
/// slices long and zero past the last unknown, which padding reads.
pub fn Space(comptime T: type) type {
    return struct {
        const Self = @This();
        const width = slices.lanes_wide;
        const V = @Vector(width, T);
        const Wide = @Vector(width, f64);

        n: usize,
        /// Entries of a vector.
        length: usize,
        /// The matrix by the places of its slices.
        values: []T,
        /// Per row, one over its diagonal times its unknown's tolerance; the inverse of that; one over the tolerance.
        scale: []T,
        units: []T,
        inverse_tolerance: []T,
        residual: []T,
        /// What the sweeps work on, which are in f32; empty where that is a direction itself.
        single: []f32,
        /// The sweeps' scratch.
        aside: []f32,
        /// The update so far.
        solution: []f64,
        /// `R` by rows, `directions_max` a row, and the residual's part along each product.
        triangle: []f64,
        along: []f64,
        /// Per part: its sums, `sums_stride` of them.
        sums: []align(64) f64,
        /// Directions and their products, made as they are needed.
        directions: std.ArrayList([]T) = .empty,
        products: std.ArrayList([]T) = .empty,
        /// How far the update reaches, and the directions of the last run.
        reach: f64 = 1,
        used: u32 = 0,

        /// Allocates the vectors every solve needs. Caller owns the result
        /// and must `deinit` it with `gpa`.
        pub fn init(gpa: Allocator, structure: *const Structure) Allocator.Error!Self {
            const n: usize = structure.n;
            const length = std.mem.alignForward(usize, n + 1, width);
            const values = try gpa.alloc(T, structure.matrix.slots.len);
            errdefer gpa.free(values);
            const vectors = try gpa.alignedAlloc(T, .@"64", 4 * length);
            errdefer gpa.free(vectors);
            @memset(vectors, 0);
            const singles = try gpa.alloc(f32, if (T == f32) length else 2 * length);
            errdefer gpa.free(singles);
            @memset(singles, 0);
            const sums = try gpa.alignedAlloc(f64, .@"64", sums_stride * structure.tree.parts);
            errdefer gpa.free(sums);
            const reals = try gpa.alloc(f64, length + directions_max * (directions_max + 1));
            @memset(reals[0..length], 0);
            return .{
                .n = n,
                .length = length,
                .values = values,
                .scale = vectors[0..length],
                .units = vectors[length..][0..length],
                .inverse_tolerance = vectors[2 * length ..][0..length],
                .residual = vectors[3 * length ..][0..length],
                .single = singles[length..],
                .aside = singles[0..length],
                .solution = reals[0..length],
                .triangle = reals[length..][0 .. directions_max * directions_max],
                .along = reals[length + directions_max * directions_max ..],
                .sums = sums,
            };
        }

        /// Frees every vector.
        pub fn deinit(space: *Self, gpa: Allocator) void {
            for ([_]*std.ArrayList([]T){ &space.directions, &space.products }) |list| {
                for (list.items) |vector| gpa.free(@as([]align(64) T, @alignCast(vector)));
                list.deinit(gpa);
            }
            gpa.free(space.values);
            gpa.free(@as([]align(64) T, @alignCast(space.scale.ptr[0 .. 4 * space.length])));
            gpa.free(space.aside.ptr[0 .. space.aside.len + space.single.len]);
            gpa.free(space.sums);
            gpa.free(space.solution.ptr[0 .. space.length + directions_max * (directions_max + 1)]);
            space.* = undefined;
        }

        /// One run of directions behind `sweeps`, by as many workers of
        /// `pool` as `crew` was told. Allocates a direction the lane's solves
        /// never had before. Errors: `OutOfMemory`. Asserts the limit.
        pub fn solve(space: *Self, gpa: Allocator, pool: *exec.Pool, crew: *Crew, structure: *const Structure, sweeps: *const Layout, asked: Asked) Allocator.Error!Ending {
            assert(asked.limit >= 1 and asked.limit <= directions_max);
            assert(asked.system.rhs.len == space.n * asked.system.lanes and asked.system.iterate_at.len == space.n);
            if (!asked.resumed) space.reach = 1;
            try space.grow(gpa, 0);
            var run: Run = .{ .space = space, .gpa = gpa, .structure = structure, .sweeps = sweeps, .asked = asked, .reach_before = space.reach, .crew = crew };
            if (crew.size == 1) run.work(0, 0) else pool.run(crew.size, &run, Run.work);
            crew.end(&run.last);
            if (run.out_of_memory) return error.OutOfMemory;
            space.used = run.k + @intFromBool(run.ending == .solved);
            if (run.ending != .solved) for (0..structure.tree.parts) |part| {
                space.reach = @max(space.reach, space.sums[part * sums_stride]);
            };
            return run.ending.?;
        }

        // ---- private ----

        fn grow(space: *Self, gpa: Allocator, k: usize) Allocator.Error!void {
            for ([_]*std.ArrayList([]T){ &space.directions, &space.products }) |list| {
                if (list.items.len > k) continue;
                try list.ensureUnusedCapacity(gpa, 1);
                const vector = try gpa.alignedAlloc(T, .@"64", space.length);
                @memset(vector, 0);
                list.appendAssumeCapacity(vector);
            }
        }

        /// The weights of the first `k` directions in the update: the
        /// triangle solved from its last row.
        fn weigh(space: *const Self, k: usize, weights: *[directions_max]f64) void {
            @memcpy(weights[0..k], space.along[0..k]);
            var i = k;
            while (i > 0) {
                i -= 1;
                const row = space.triangle[i * directions_max ..][0..directions_max];
                for (row[i + 1 .. k], weights[i + 1 .. k]) |entry, weight| weights[i] -= entry * weight;
                weights[i] /= row[i];
            }
        }

        /// One run, shared by its workers. What a meeting's end writes, worker 0 alone does.
        const Run = struct {
            space: *Self,
            gpa: Allocator,
            structure: *const Structure,
            sweeps: *const Layout,
            asked: Asked,
            crew: *Crew,
            reach_before: f64,
            /// The direction being made, as worker 0 counts; the others count along.
            k: u32 = 0,
            ending: ?Ending = null,
            out_of_memory: bool = false,
            /// Of the last direction: what its product takes of each earlier one, and what the residual does.
            taken: [directions_max]T = undefined,
            rest: [directions_max]T = undefined,
            /// One over the product's length and the residual's part along it; whether they are still to be measured.
            turn: T = 0,
            step: T = 0,
            again: bool = false,
            weights: [directions_max]f64 = undefined,
            shrunk: [directions_max + 1]f64 = undefined,
            last: Worker = undefined,

            fn work(run: *Run, index: u32, _: u32) void {
                var worker: Worker = .of(run.crew, index);
                const space = run.space;
                const shares = &run.sweeps.shares;
                const units = worker.units(shares);
                const spans = shares.owned[units.from..units.to];
                const parts: Span = .{ .from = shares.sets[units.from].lo, .to = shares.sets[units.to - 1].hi };
                const first = parts.from * sums_stride;
                if (run.asked.resumed) {
                    space.sums[first] = 0;
                } else {
                    var sound = true;
                    for (spans) |own| for (own) |span| {
                        run.structure.matrix.fill(T, run.asked.system.plane, run.asked.system.lane, run.asked.system.lanes, span, space.values);
                        sound = run.take(span) and sound;
                    };
                    space.sums[first] = if (sound) 0 else std.math.inf(f64);
                }
                var k: u32 = 0;
                while (true) : (k += 1) {
                    // The rows of a node that others own are read once its branches are through: no meeting before the way up.
                    const making: Making = .{ .run = run, .k = k, .swept = if (T == f32) space.directions.items[k] else space.single };
                    if (run.sweeps.alone) {
                        for (spans) |own| making.enter(own);
                        worker.meet(&making, Making.sweepAlone);
                    } else {
                        worker.walk(shares, .up, &making, Making.rise);
                        worker.walk(shares, .down, &making, Making.fall);
                    }
                    making.measure(spans, first);
                    worker.meet(run, Run.judge);
                    if (run.ending != null) break;
                    for (spans) |own| for (own) |span| run.structure.matrix.multiply(T, space.values, space.directions.items[k], space.scale, span, space.products.items[k]);
                    for (parts.from..parts.to) |part| making.dots(@intCast(part), k);
                    worker.meet(run, Run.join);
                    const again = run.again;
                    for (spans) |own| for (own) |span| making.subtract(span, !again);
                    if (again) {
                        for (parts.from..parts.to) |part| making.dots(@intCast(part), 0);
                        worker.meet(run, Run.joinMeasured);
                        for (spans) |own| for (own) |span| making.turnAndStep(span);
                    }
                    if (run.out_of_memory) break;
                }
                run.finish(spans, parts);
                if (index == 0) run.last = worker;
            }

            /// The rows `span` of the system into elimination order and Newton's units. Whether all are numbers there.
            fn take(run: *Run, span: Span) bool {
                const space = run.space;
                const system = run.asked.system;
                const unknown_of = run.structure.unknown_of;
                const diagonal = run.structure.diagonal;
                var sound = true;
                var i: usize = span.from;
                if (system.lanes == 1) {
                    var wild: @Vector(width, bool) = @splat(false);
                    while (i + width <= span.to) : (i += width) {
                        const size = @abs(slices.gather(f64, width, u32, system.iterate, system.iterate_at[i..][0..width]));
                        const tolerance = size * @as(Wide, @splat(system.relative)) + @as(Wide, @splat(system.absolute));
                        const pivot = @abs(slices.gather(f64, width, u32, system.plane, diagonal[i..][0..width]));
                        const unit = pivot * tolerance;
                        // One division for the three quotients.
                        const scale = @as(Wide, @splat(1)) / unit;
                        const residual: V = @floatCast(slices.gather(f64, width, u32, system.rhs, unknown_of[i..][0..width]) * scale);
                        space.units[i..][0..width].* = @as(V, @floatCast(unit));
                        space.scale[i..][0..width].* = @as(V, @floatCast(scale));
                        space.inverse_tolerance[i..][0..width].* = @as(V, @floatCast(pivot * scale));
                        space.residual[i..][0..width].* = residual;
                        const all: @Vector(width, bool) = @splat(true);
                        wild = @select(bool, @abs(residual) < @as(V, @splat(finite_max)), @select(bool, unit > @as(Wide, @splat(0)), wild, all), all);
                    }
                    sound = !@reduce(.Or, wild);
                }
                while (i < span.to) : (i += 1) {
                    const tolerance = system.relative * @abs(system.iterate[system.iterate_at[i] * system.lanes + system.lane]) + system.absolute;
                    const pivot = @abs(system.plane[diagonal[i] * system.lanes + system.lane]);
                    const unit = pivot * tolerance;
                    const scale = 1 / unit;
                    space.units[i] = @floatCast(unit);
                    space.scale[i] = @floatCast(scale);
                    space.inverse_tolerance[i] = @floatCast(pivot * scale);
                    space.residual[i] = @floatCast(system.rhs[unknown_of[i] * system.lanes + system.lane] * scale);
                    sound = sound and @abs(space.residual[i]) < finite_max and unit > 0;
                }
                @memset(space.solution[span.from..span.to], 0);
                return sound;
            }

            /// Worker 0, over every worker's sizes: whether the solve ends here, and then the update's weights.
            fn judge(run: *Run) void {
                const space = run.space;
                const k = run.k;
                var largest: f64 = 0;
                var furthest: f64 = 0;
                var sound = true;
                for (0..run.crew.size) |index| {
                    const other: Worker = .of(run.crew, @intCast(index));
                    const first = run.sweeps.shares.sets[other.units(&run.sweeps.shares).from].lo * sums_stride;
                    sound = sound and (k > 0 or space.sums[first] == 0);
                    largest = @max(largest, space.sums[first + 1]);
                    furthest = @max(furthest, space.sums[first + 2]);
                }
                if (k > 0 and k <= reach_reads) space.reach = @max(run.reach_before, furthest);
                run.shrunk[k] = largest;
                run.ending = if (!sound)
                    .unsound
                else if (largest <= @max(run.asked.stop.share * space.reach, if (space.reach > reach_far) run.asked.stop.loose else 0))
                    .solved
                else if (!(largest < finite_max) or (k >= stall_from and largest > 0.5 * run.shrunk[k - stall_back]))
                    .stalled
                else if (k == run.asked.limit)
                    .spent
                else
                    null;
                if (run.ending != null) space.weigh(k, &run.weights);
            }

            /// Worker 0, over every part's sums: what the product and the residual lose, and the product's length.
            fn join(run: *Run) void {
                const space = run.space;
                const k = run.k;
                var all: [2][directions_max + 1]f64 = @splat(@splat(0));
                for (0..run.structure.tree.parts) |part| {
                    const sums = space.sums[part * sums_stride ..][0..sums_stride];
                    for (&all, [2][]const f64{ sums[0 .. k + 1], sums[residual_sums..][0 .. k + 1] }) |*to, from| {
                        for (to[0 .. k + 1], from) |*sum, own| sum.* += own;
                    }
                }
                const whole = all[0][k];
                var left = whole;
                var part = all[1][k];
                for (0..k) |j| {
                    space.triangle[j * directions_max + k] = all[0][j];
                    left -= all[0][j] * all[0][j];
                    part -= all[0][j] * all[1][j];
                    space.along[j] += all[1][j];
                    run.taken[j] = @floatCast(all[0][j]);
                    run.rest[j] = @floatCast(all[1][j]);
                }
                run.again = !(left > measured_again * whole);
                if (!run.again) run.know(left, part);
            }

            /// Worker 0, over the sums of what was left of the product.
            fn joinMeasured(run: *Run) void {
                var square: f64 = 0;
                var part: f64 = 0;
                for (0..run.structure.tree.parts) |at| {
                    square += run.space.sums[at * sums_stride];
                    part += run.space.sums[at * sums_stride + residual_sums];
                }
                run.know(square, part);
            }

            /// Takes in the product's length, squared, and its part of the residual before it is scaled; then on to the next direction.
            fn know(run: *Run, square: f64, part: f64) void {
                const space = run.space;
                const k = run.k;
                const length = @sqrt(square);
                // Nothing left of it: the next direction shows that nothing shrinks.
                const inverse = if (length > 0) 1 / length else 0;
                space.triangle[k * directions_max + k] = if (length > 0) length else 1;
                space.along[k] = part * inverse;
                run.turn = @floatCast(inverse);
                run.step = @floatCast(part * inverse);
                run.k += 1;
                if (run.k <= reach_reads) space.weigh(run.k, &run.weights);
                space.grow(run.gpa, run.k) catch {
                    run.out_of_memory = true;
                };
            }

            /// Adds the directions to the update; where it is the solution, that goes to the right-hand side's place.
            fn finish(run: *Run, spans: []const []const Span, parts: Span) void {
                const space = run.space;
                const ending = run.ending orelse return;
                if (ending == .unsound) return;
                const system = run.asked.system;
                var most: Wide = @splat(0);
                for (spans) |own| for (own) |span| {
                    var at: usize = span.from;
                    while (at < span.to) : (at += piece) {
                        const end = @min(span.to, at + piece);
                        for (space.directions.items[0..run.k], run.weights[0..run.k]) |direction, weight| {
                            const times: Wide = @splat(weight);
                            var i = at;
                            while (i < end) : (i += width) space.solution[i..][0..width].* = @as(Wide, space.solution[i..][0..width].*) + times * @as(Wide, @floatCast(@as(V, direction[i..][0..width].*)));
                        }
                    }
                    switch (ending) {
                        .solved => {
                            const direction = space.directions.items[run.k];
                            for (space.solution[span.from..span.to], direction[span.from..span.to], run.structure.unknown_of[span.from..span.to]) |*value, step, unknown| {
                                value.* += step;
                                system.rhs[unknown * system.lanes + system.lane] = value.*;
                            }
                        },
                        .spent, .stalled => {
                            var i: usize = span.from;
                            while (i < span.to) : (i += width) most = @max(most, @abs(@as(Wide, space.solution[i..][0..width].*)) * @as(Wide, @floatCast(@as(V, space.inverse_tolerance[i..][0..width].*))));
                        },
                        .unsound => {},
                    }
                };
                // Per part, zero but for a worker's first: the caller takes the largest.
                for (parts.from..parts.to) |part| space.sums[part * sums_stride] = 0;
                space.sums[parts.from * sums_stride] = @reduce(.Max, most);
            }
        };

        /// One direction in the making, as one worker sees it.
        const Making = struct {
            run: *Run,
            k: u32,
            /// What the sweeps work on: the direction itself where they share a type.
            swept: []f32,

            /// The residual at the rows `spans` as the sweeps take it: out of Newton's units.
            fn enter(making: *const Making, spans: []const Span) void {
                const space = making.run.space;
                for (spans) |span| {
                    for (making.swept[span.from..span.to], space.residual[span.from..span.to], space.units[span.from..span.to]) |*value, residual, unit| value.* = @floatCast(residual * unit);
                }
            }

            /// Both sweeps, by worker 0: a whole matrix's factor may join parts, so no row of them is another's to do.
            fn sweepAlone(making: *const Making) void {
                making.run.sweeps.apply(making.swept, making.run.space.aside);
            }

            fn rise(making: *const Making, set: u32) void {
                making.enter(making.run.sweeps.shares.sets[set].spans);
                making.run.sweeps.sides[set].rise(making.swept, making.run.space.aside);
            }

            fn fall(making: *const Making, set: u32) void {
                const w = making.swept;
                for (making.run.sweeps.shares.sets[set].spans) |span| {
                    for (w[span.from..span.to], making.run.sweeps.inverse[span.from..span.to]) |*value, inverse| value.* *= inverse;
                }
                making.run.sweeps.sides[set].fall(w, making.run.space.aside);
            }

            /// How large the direction is and, where it is looked at, how
            /// far the update of the ones before it reaches: into the first of the worker's sums.
            fn measure(making: *const Making, spans: []const []const Span, first: usize) void {
                const space = making.run.space;
                const direction = space.directions.items[making.k];
                const looks = making.k > 0 and making.k <= reach_reads;
                var most: V = @splat(0);
                var furthest: V = @splat(0);
                var wild: @Vector(width, bool) = @splat(false);
                for (spans) |own| for (own) |span| {
                    if (T != f32) for (direction[span.from..span.to], space.single[span.from..span.to]) |*value, single| {
                        value.* = single;
                    };
                    var i: usize = span.from;
                    while (i < span.to) : (i += width) {
                        const inverse: V = space.inverse_tolerance[i..][0..width].*;
                        const size = @abs(@as(V, direction[i..][0..width].*)) * inverse;
                        most = @max(most, size);
                        wild = @select(bool, size < @as(V, @splat(finite_max)), wild, @as(@Vector(width, bool), @splat(true)));
                        if (!looks) continue;
                        var sum: V = @splat(0);
                        for (space.directions.items[0..making.k], making.run.weights[0..making.k]) |earlier, weight| sum += @as(V, @splat(@floatCast(weight))) * @as(V, earlier[i..][0..width].*);
                        furthest = @max(furthest, @abs(sum) * inverse);
                    }
                };
                space.sums[first + 1] = if (@reduce(.Or, wild)) std.math.inf(f64) else @reduce(.Max, most);
                space.sums[first + 2] = @reduce(.Max, furthest);
            }

            /// Part `part`'s sums of the product against the first `earlier`
            /// products and itself, and of the residual against the same.
            fn dots(making: *const Making, part: u32, earlier: u32) void {
                const space = making.run.space;
                const tree = &making.run.structure.tree;
                const sums = space.sums[part * sums_stride ..][0..sums_stride];
                const c = space.products.items[making.k];
                var j: u32 = 0;
                while (j < earlier) : (j += 2) {
                    const pair = [2][]const T{ space.products.items[j], if (j + 1 < earlier) space.products.items[j + 1] else c };
                    making.dotPair(tree.spansOf(part), c, pair, .{ &sums[j], &sums[j + 1], &sums[residual_sums + j], &sums[residual_sums + j + 1] });
                }
                if (earlier % 2 == 0) {
                    // Alone: against itself, twice over.
                    var unused: [2]f64 = undefined;
                    making.dotPair(tree.spansOf(part), c, .{ c, c }, .{ &sums[earlier], &unused[0], &sums[residual_sums + earlier], &unused[1] });
                }
            }

            fn dotPair(making: *const Making, spans: []const Span, c: []const T, pair: [2][]const T, out: [4]*f64) void {
                const residual = making.run.space.residual;
                var all: [4]Wide = @splat(@splat(0));
                var parts: [4]V = @splat(@splat(0));
                var held: usize = 0;
                for (spans) |span| {
                    var i: usize = span.from;
                    while (i < span.to) {
                        const end = @min(span.to, i + piece - held);
                        held += end - i;
                        while (i < end) : (i += width) {
                            const own: V = c[i..][0..width].*;
                            const left: V = residual[i..][0..width].*;
                            const a: V = pair[0][i..][0..width].*;
                            const b: V = pair[1][i..][0..width].*;
                            parts[0] += own * a;
                            parts[1] += own * b;
                            parts[2] += left * a;
                            parts[3] += left * b;
                        }
                        if (held < piece) continue;
                        for (&all, &parts) |*sum, *some| {
                            sum.* += @as(Wide, @floatCast(some.*));
                            some.* = @splat(0);
                        }
                        held = 0;
                        i = end;
                    }
                }
                for (out, all, parts) |to, sum, some| to.* = @reduce(.Add, sum + @as(Wide, @floatCast(some)));
            }

            /// Takes the earlier products out of the last one and of the residual, at the rows `span`; and its own part out of that where its length is known (`whole`).
            fn subtract(making: *const Making, span: Span, whole: bool) void {
                const space = making.run.space;
                const c = space.products.items[making.k];
                const residual = space.residual;
                var at: usize = span.from;
                while (at < span.to) : (at += piece) {
                    const end = @min(span.to, at + piece);
                    var j: u32 = 0;
                    while (j < making.k) : (j += 2) {
                        const a = space.products.items[j];
                        const two = j + 1 < making.k;
                        const b = if (two) space.products.items[j + 1] else a;
                        const f = [2]V{ @splat(making.run.taken[j]), @splat(if (two) making.run.taken[j + 1] else 0) };
                        const g = [2]V{ @splat(making.run.rest[j]), @splat(if (two) making.run.rest[j + 1] else 0) };
                        var i = at;
                        while (i < end) : (i += width) {
                            const first: V = a[i..][0..width].*;
                            const second: V = b[i..][0..width].*;
                            c[i..][0..width].* = @as(V, c[i..][0..width].*) - (f[0] * first + f[1] * second);
                            residual[i..][0..width].* = @as(V, residual[i..][0..width].*) - (g[0] * first + g[1] * second);
                        }
                    }
                }
                if (whole) making.turnAndStep(span);
            }

            fn turnAndStep(making: *const Making, span: Span) void {
                const c = making.run.space.products.items[making.k];
                const residual = making.run.space.residual;
                const turn: V = @splat(making.run.turn);
                const step: V = @splat(making.run.step);
                var i: usize = span.from;
                while (i < span.to) : (i += width) {
                    const unit = @as(V, c[i..][0..width].*) * turn;
                    c[i..][0..width].* = unit;
                    residual[i..][0..width].* = @as(V, residual[i..][0..width].*) - step * unit;
                }
            }
        };
    };
}
