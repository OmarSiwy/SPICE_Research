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
//! test itself. The whole loop runs in f32, sums taken in pieces whose
//! results are added in f64; the same code runs in f64 where f32 stagnates.
//! Every sum is in a fixed order of fixed width, whatever the host.
//! Cites: Eisenstat, Elman and Schultz, 1983; `research/campaign/matrix/
//! REPORT.md` (the stop's line and its check on unseen circuits);
//! docs/DECISIONS.md HF3.
//!
//! Contents:
//! - `pub const directions_max`: the longest a solve may be.
//! - `pub const Stop = struct`: where a solve ends.
//! - `pub const Ending = enum`: how a run of directions ended.
//! - `pub fn Space(comptime T: type) type`: the vectors of one lane's solves.
//!     - `pub fn init(gpa: Allocator, structure: *const Structure) Allocator.Error!Self`, `pub fn deinit(space: *Self, gpa: Allocator) void`
//!     - `pub fn begin(space: *Self, structure: *const Structure, system: System) bool`
//!     - `pub fn advance(space: *Self, gpa: Allocator, structure: *const Structure, sweeps: *const Sweeps, stop: Stop, limit: u32) Allocator.Error!Ending`
//! - `pub const System = struct`: one lane's system, its unknowns in elimination order.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Structure = @import("structure.zig").Structure;
const Sweeps = @import("thinned.zig").Sweeps;
const slices = @import("slices.zig");

/// The most directions one factor is given.
pub const directions_max = 100;

/// Where a solve ends, both in units of Newton's test.
pub const Stop = struct {
    /// Against how far the update reaches.
    share: f64 = 1e-1,
    /// Against the test itself, where the update reaches past `reach_far` of them.
    loose: f64 = 1e-3,
};

/// How a run of directions ended.
pub const Ending = enum {
    /// The stop was met.
    solved,
    /// Directions no longer shrink, or are no numbers.
    stalled,
    /// The limit came first.
    spent,
};

/// One lane's system, its unknowns in elimination order. `plane` holds the
/// matrix a slot at a time, this lane at `slot * lanes + lane`.
pub const System = struct {
    plane: []const f64,
    lane: usize,
    lanes: usize,
    rhs: []const f64,
    /// Newton's tolerance of each unknown.
    tolerance: []const f64,
};

/// Updates past this many of Newton's tests cannot be a step's last.
const reach_far = 3;
/// Directions after which the reach of the update is not read again.
const reach_reads = 2;
/// A direction no shorter than half the one `stall_back` before it, from the
/// `stall_from`th on, is rounding.
const stall_from = 12;
const stall_back = 6;
/// Entries of a piece: its vectors stay in the first cache.
const piece = 4096;
/// Entries added in T before the sum goes to f64.
const block = 1024;

/// Past this a number in units of Newton's test is taken for none.
const finite_max = 1e30;

/// The vectors of one lane's solves in `T`, kept from solve to solve. The
/// ones the matrix, a direction or a product fill have the zero past the
/// last unknown that padding reads.
pub fn Space(comptime T: type) type {
    return struct {
        const Self = @This();
        const width = slices.lanes_wide;
        const V = @Vector(width, T);

        n: usize,
        /// The matrix by the places of its slices.
        values: []T,
        /// Per row, one over its diagonal times its unknown's tolerance; the inverse of that; one over the tolerance.
        scale: []T,
        units: []T,
        inverse_tolerance: []T,
        residual: []T,
        /// What the sweeps work on, which are in f32.
        single: []f32,
        /// The update so far.
        solution: []f64,
        /// `R` by rows, `directions_max` a row, and the residual's part along each product.
        triangle: []f64,
        parts: []f64,
        /// Directions and their products, made as they are needed.
        directions: std.ArrayList([]T) = .empty,
        products: std.ArrayList([]T) = .empty,
        /// How far the update reaches, and the directions of the last `advance`.
        reach: f64 = 1,
        used: u32 = 0,

        /// Allocates the vectors every solve needs. Caller owns the result
        /// and must `deinit` it with `gpa`.
        pub fn init(gpa: Allocator, structure: *const Structure) Allocator.Error!Self {
            const n: usize = structure.n;
            const values = try gpa.alloc(T, structure.matrix.slots.len);
            errdefer gpa.free(values);
            const vectors = try gpa.alloc(T, 4 * (n + 1));
            errdefer gpa.free(vectors);
            @memset(vectors, 0);
            const single = try gpa.alloc(f32, n + 1);
            errdefer gpa.free(single);
            const reals = try gpa.alloc(f64, n + directions_max * (directions_max + 1));
            return .{
                .n = n,
                .values = values,
                .scale = vectors[0 .. n + 1],
                .units = vectors[n + 1 ..][0 .. n + 1],
                .inverse_tolerance = vectors[2 * (n + 1) ..][0 .. n + 1],
                .residual = vectors[3 * (n + 1) ..][0 .. n + 1],
                .single = single,
                .solution = reals[0..n],
                .triangle = reals[n..][0 .. directions_max * directions_max],
                .parts = reals[n + directions_max * directions_max ..],
            };
        }

        /// Frees every vector.
        pub fn deinit(space: *Self, gpa: Allocator) void {
            for ([_]*std.ArrayList([]T){ &space.directions, &space.products }) |list| {
                for (list.items) |vector| gpa.free(vector);
                list.deinit(gpa);
            }
            gpa.free(space.values);
            gpa.free(space.scale.ptr[0 .. 4 * (space.n + 1)]);
            gpa.free(space.single);
            gpa.free(space.solution.ptr[0 .. space.n + directions_max * (directions_max + 1)]);
            space.* = undefined;
        }

        /// Takes the system in, its update zero. Whether it can be solved
        /// here: false for a right-hand side or a diagonal that is no number
        /// in `T`. Allocates nothing. Asserts the sizes.
        pub fn begin(space: *Self, structure: *const Structure, system: System) bool {
            const n = space.n;
            assert(system.rhs.len == n and system.tolerance.len == n);
            structure.matrix.fill(T, system.plane, system.lane, system.lanes, space.values);
            @memset(space.solution, 0);
            space.reach = 1;
            space.used = 0;
            var sound = true;
            for (structure.diagonal, system.rhs, system.tolerance, space.scale[0..n], space.units[0..n], space.inverse_tolerance[0..n], space.residual[0..n]) |slot, right, tolerance, *scale, *units, *inverse, *residual| {
                const unit = @abs(system.plane[slot * system.lanes + system.lane]) * tolerance;
                units.* = @floatCast(unit);
                scale.* = @floatCast(1 / unit);
                inverse.* = @floatCast(1 / tolerance);
                residual.* = @floatCast(right / unit);
                sound = sound and @abs(residual.*) < finite_max and unit > 0;
            }
            return sound;
        }

        /// Up to `limit` directions on `sweeps` from where the last run left
        /// the residual and the update, which take their sum. Allocates a
        /// direction the lane's solves never had before. Asserts the limit.
        pub fn advance(space: *Self, gpa: Allocator, structure: *const Structure, sweeps: *const Sweeps, stop: Stop, limit: u32) Allocator.Error!Ending {
            assert(limit >= 1 and limit <= directions_max);
            const n = space.n;
            const before = space.reach;
            var shrunk: [directions_max]f64 = undefined;
            var k: usize = 0;
            var ending: Ending = .spent;
            space.used = 0;
            if (norm(space.residual[0..n]) == 0) return .solved;
            while (k < limit) : (k += 1) {
                try space.grow(gpa, k);
                const direction = space.directions.items[k];
                const product = space.products.items[k];
                space.precondition(sweeps, direction);
                if (k > 0 and k <= reach_reads) space.reach = @max(before, space.furthest(k));
                const next = space.farthest(direction);
                if (next <= @max(stop.share * space.reach, if (space.reach > reach_far) stop.loose else 0)) {
                    ending = .solved;
                    break;
                }
                shrunk[k] = next;
                if (!(next < finite_max) or (k >= stall_from and next > 0.5 * shrunk[k - stall_back])) {
                    ending = .stalled;
                    break;
                }
                structure.matrix.multiply(T, space.values, direction, space.scale, product);
                if (!space.join(k, product[0..n])) {
                    ending = .stalled;
                    break;
                }
            }
            var weights: [directions_max]f64 = undefined;
            space.weigh(k, &weights);
            for (space.directions.items[0..k], weights[0..k]) |direction, weight| {
                for (space.solution, direction[0..n]) |*value, step| value.* += weight * step;
            }
            if (ending == .solved) for (space.solution, space.directions.items[k][0..n]) |*value, step| {
                value.* += step;
            };
            if (ending == .spent) for (space.solution, space.inverse_tolerance[0..n]) |value, inverse| {
                space.reach = @max(space.reach, @abs(value) * inverse);
            };
            space.used = @intCast(k + @intFromBool(ending == .solved));
            return ending;
        }

        // ---- private ----

        fn grow(space: *Self, gpa: Allocator, k: usize) Allocator.Error!void {
            for ([_]*std.ArrayList([]T){ &space.directions, &space.products }) |list| {
                if (list.items.len > k) continue;
                try list.ensureUnusedCapacity(gpa, 1);
                const vector = try gpa.alloc(T, space.n + 1);
                @memset(vector, 0);
                list.appendAssumeCapacity(vector);
            }
        }

        /// The direction of the residual: `(L D U)^-1` of it, unscaled.
        fn precondition(space: *Self, sweeps: *const Sweeps, direction: []T) void {
            const n = space.n;
            const work = if (T == f32) direction else space.single;
            for (work[0..n], space.residual[0..n], space.units[0..n]) |*value, residual, unit| value.* = @floatCast(residual * unit);
            work[n] = 0;
            sweeps.apply(work);
            if (T != f32) for (direction, work) |*value, single| {
                value.* = single;
            };
        }

        /// The largest entry of `vector` in units of Newton's test; no
        /// number where one of them is none.
        fn farthest(space: *const Self, vector: []const T) f64 {
            const n = space.n;
            var most: V = @splat(0);
            var wild: @Vector(width, bool) = @splat(false);
            var i: usize = 0;
            while (i + width <= n) : (i += width) {
                const size = @abs(@as(V, vector[i..][0..width].*)) * @as(V, space.inverse_tolerance[i..][0..width].*);
                most = @max(most, size);
                wild = @select(bool, size < @as(V, @splat(finite_max)), wild, @as(@Vector(width, bool), @splat(true)));
            }
            var largest: f64 = @reduce(.Max, most);
            if (@reduce(.Or, wild)) return std.math.inf(f64);
            while (i < n) : (i += 1) {
                const size = @abs(vector[i]) * space.inverse_tolerance[i];
                if (!(size < finite_max)) return std.math.inf(f64);
                largest = @max(largest, size);
            }
            return largest;
        }

        /// How far the update of the first `k` directions reaches, at least one test.
        fn furthest(space: *const Self, k: usize) f64 {
            assert(k <= reach_reads);
            var weights: [directions_max]f64 = undefined;
            space.weigh(k, &weights);
            var most: V = @splat(1);
            var largest: T = 1;
            var i: usize = 0;
            while (i < space.n) {
                const wide = i + width <= space.n;
                if (wide) {
                    var sum: V = @splat(0);
                    for (space.directions.items[0..k], weights[0..k]) |direction, weight| sum += @as(V, @splat(@floatCast(weight))) * @as(V, direction[i..][0..width].*);
                    most = @max(most, @abs(sum) * @as(V, space.inverse_tolerance[i..][0..width].*));
                    i += width;
                    continue;
                }
                var sum: T = 0;
                for (space.directions.items[0..k], weights[0..k]) |direction, weight| sum += @as(T, @floatCast(weight)) * direction[i];
                largest = @max(largest, @abs(sum) * space.inverse_tolerance[i]);
                i += 1;
            }
            return @max(largest, @reduce(.Max, most));
        }

        /// The weights of the first `k` directions in the update: the
        /// triangle solved from its last row.
        fn weigh(space: *const Self, k: usize, weights: *[directions_max]f64) void {
            @memcpy(weights[0..k], space.parts[0..k]);
            var i = k;
            while (i > 0) {
                i -= 1;
                const row = space.triangle[i * directions_max ..][0..directions_max];
                for (row[i + 1 .. k], weights[i + 1 .. k]) |entry, weight| weights[i] -= entry * weight;
                weights[i] /= row[i];
            }
        }

        /// Makes product `k` orthogonal to the earlier ones and of length
        /// one, and takes its part out of the residual. False where nothing
        /// is left of it.
        fn join(space: *Self, k: usize, product: []T) bool {
            const n = space.n;
            var along: [directions_max]f64 = @splat(0);
            var at: usize = 0;
            while (at < n) : (at += piece) {
                const end = @min(n, at + piece);
                for (space.products.items[0..k], along[0..k]) |earlier, *sum| sum.* += dot(product[at..end], earlier[at..end]);
            }
            at = 0;
            while (at < n) : (at += piece) {
                const end = @min(n, at + piece);
                for (space.products.items[0..k], along[0..k]) |earlier, sum| subtract(product[at..end], @floatCast(sum), earlier[at..end]);
            }
            const length = @sqrt(dot(product, product));
            if (!(length > 0) or !std.math.isFinite(length)) return false;
            const part = dot(product, space.residual[0..n]) / length;
            for (along[0..k], 0..) |sum, row| space.triangle[row * directions_max + k] = sum;
            space.triangle[k * directions_max + k] = length;
            space.parts[k] = part;
            const turn: V = @splat(@floatCast(1 / length));
            const step: V = @splat(@floatCast(part));
            var i: usize = 0;
            while (i + width <= n) : (i += width) {
                const unit = @as(V, product[i..][0..width].*) * turn;
                product[i..][0..width].* = unit;
                space.residual[i..][0..width].* = @as(V, space.residual[i..][0..width].*) - step * unit;
            }
            while (i < n) : (i += 1) {
                product[i] *= turn[0];
                space.residual[i] -= step[0] * product[i];
            }
            return true;
        }

        fn norm(vector: []const T) T {
            var largest: T = 0;
            for (vector) |value| largest = @max(largest, @abs(value));
            return largest;
        }

        /// The product of two vectors: thirty-two sums a block, the blocks added in f64.
        fn dot(a: []const T, b: []const T) f64 {
            var all: f64 = 0;
            var at: usize = 0;
            while (at < a.len) : (at += block) {
                const end = @min(a.len, at + block);
                var sums: [2]V = @splat(@splat(0));
                var i = at;
                while (i + 2 * width <= end) : (i += 2 * width) {
                    inline for (&sums, .{ 0, width }) |*sum, offset| sum.* += @as(V, a[i + offset ..][0..width].*) * @as(V, b[i + offset ..][0..width].*);
                }
                var rest: T = 0;
                while (i < end) : (i += 1) rest += a[i] * b[i];
                const parts: [width]T = sums[0] + sums[1];
                for (parts) |sum| all += sum;
                all += rest;
            }
            return all;
        }

        fn subtract(y: []T, factor: T, x: []const T) void {
            const wide: V = @splat(factor);
            var i: usize = 0;
            while (i + width <= y.len) : (i += width) y[i..][0..width].* = @as(V, y[i..][0..width].*) - wide * @as(V, x[i..][0..width].*);
            while (i < y.len) : (i += 1) y[i] -= factor * x[i];
        }
    };
}
