//! What stands behind a Krylov solve on the products of a box: the mean slopes `G0` and `C0` of a circuit and the angular frequency of each product in;
//! `(G0 + j v C0)^-1` of a plane of products out. Products whose frequencies lie within a tenth of each other share one factor, at the middle of them: of two near tones
//! they come in bunches, 19 for the 116 products of 16 and 3 harmonics. A factor at a frequency under zero is the conjugate of that above it. Nothing here depends on another
//! product, so the bunches go to the workers, some products side by side as the lanes of one solve.
//! Cites: docs/DECISIONS.md P37.
//!
//! Contents:
//! - `pub const Bunches = struct`: the factors of one circuit's mean at the frequencies of its products.
//!     - `pub fn init(gpa: Allocator, context: anytype, products: usize, conductance: []const f64) Allocator.Error!Bunches`
//!     - `pub fn deinit(bunches: *Bunches, gpa: Allocator) void`
//!     - `pub fn factor(bunches: *Bunches, gpa: Allocator, context: anytype, mean: [2][]const f64, omega: []const f64) Allocator.Error!void`
//!     - `pub fn answer(bunches: *Bunches, context: anytype, direction: Direction, plane: []f64, rooms: []f64, room: usize) u32`
//! - `pub fn roomOf(n: usize) usize`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const exec = @import("exec");
const sparse_lu = @import("sparse_lu");
const small_signal = @import("small_signal");
const alone = @import("alone.zig");
const Direction = @import("march.zig").Direction;
const Split = sparse_lu.Split;

/// The factors of one circuit's mean at the frequencies of its products, `n` unknowns and `S` products.
pub const Bunches = struct {
    /// The mean's pivot order.
    order: small_signal.Order,
    /// A factor a bunch, those of the last frequencies first.
    factors: std.ArrayList(sparse_lu.ComplexNumeric) = .empty,
    /// The products by the size of their frequency, and that frequency; `ends[b]` is where bunch `b` ends among them.
    sorted: []u32,
    omega: []f64,
    ends: std.ArrayList(u32),
    /// The products that have something to be answered, and what is solved together of them: some of one bunch.
    live: []u32,
    tasks: std.ArrayList(Task),
    sizes: []f64,
    solo: exec.Pool,

    const Task = struct { bunch: u32, first: u32, count: u32 };

    /// Room for `products` products, without factors yet, on the order that the mean `conductance` takes. Caller owns it and must `deinit` it with `gpa`. Errors: `OutOfMemory`, with nothing left allocated.
    pub fn init(gpa: Allocator, context: anytype, products: usize, conductance: []const f64) Allocator.Error!Bunches {
        var order: small_signal.Order = try .init(gpa, context.linear.member.sparse_lu.symbolic, conductance, 0, 1, context.accuracy, context.pool);
        errdefer order.deinit(gpa);
        const words = try gpa.alloc(u32, 2 * products);
        errdefer gpa.free(words);
        const values = try gpa.alloc(f64, 2 * products);
        errdefer gpa.free(values);
        var ends: std.ArrayList(u32) = try .initCapacity(gpa, products);
        errdefer ends.deinit(gpa);
        var tasks: std.ArrayList(Task) = try .initCapacity(gpa, products);
        errdefer tasks.deinit(gpa);
        return .{ .order = order, .sorted = words[0..products], .live = words[products..], .omega = values[0..products], .sizes = values[products..], .ends = ends, .tasks = tasks, .solo = exec.Pool.init(gpa, context.site.io, 1) catch return error.OutOfMemory };
    }

    /// Frees everything with the `gpa` that `init` used.
    pub fn deinit(bunches: *Bunches, gpa: Allocator) void {
        bunches.solo.deinit(gpa);
        bunches.tasks.deinit(gpa);
        bunches.ends.deinit(gpa);
        gpa.free(bunches.omega.ptr[0 .. 2 * bunches.omega.len]);
        gpa.free(bunches.sorted.ptr[0 .. 2 * bunches.sorted.len]);
        for (bunches.factors.items) |*one| one.deinit(gpa);
        bunches.factors.deinit(gpa);
        bunches.order.deinit(gpa);
        bunches.* = undefined;
    }

    /// Factors `mean`, `G` and `C` on their patterns, for products at the angular frequencies `omega`. Errors: `OutOfMemory`, after which the factors are not to be used.
    pub fn factor(bunches: *Bunches, gpa: Allocator, context: anytype, mean: [2][]const f64, omega: []const f64) Allocator.Error!void {
        @memcpy(bunches.omega, omega);
        for (bunches.sorted, 0..) |*product, at| product.* = @intCast(at);
        std.mem.sort(u32, bunches.sorted, bunches.omega, struct {
            fn lower(of: []const f64, a: u32, b: u32) bool {
                return @abs(of[a]) < @abs(of[b]);
            }
        }.lower);
        bunches.ends.clearRetainingCapacity();
        var least: f64 = 0;
        for (bunches.sorted, 0..) |product, at| {
            const own = @abs(omega[product]);
            if (at > 0 and own <= least * (1 + near)) continue;
            if (at > 0) bunches.ends.appendAssumeCapacity(@intCast(at));
            least = own;
        }
        bunches.ends.appendAssumeCapacity(@intCast(omega.len));
        while (bunches.factors.items.len < bunches.ends.items.len) try bunches.factors.append(gpa, try .init(gpa, 1));
        try alone.each(gpa, context, @intCast(bunches.ends.items.len), &Job{ .bunches = bunches, .mean = mean, .gpa = gpa }, Job.one);
    }

    /// `plane`, `[unknown * 2 S + product]` real parts and then the imaginary ones of each unknown, becomes the mean's answer to it, or its transpose's. A product with next to nothing in it is
    /// not solved and has none. `rooms` is a room of `room` values, `roomOf(n)` at the least, for each worker. Returns the products solved. Allocates nothing.
    pub fn answer(bunches: *Bunches, context: anytype, direction: Direction, plane: []f64, rooms: []f64, room: usize) u32 {
        const count = bunches.omega.len;
        const n = plane.len / (2 * count);
        assert(plane.len == 2 * n * count and room >= roomOf(n));
        @memset(bunches.sizes, 0);
        for (0..n) |row| for (bunches.sizes, plane[2 * row * count ..][0..count], plane[(2 * row + 1) * count ..][0..count]) |*size, re, im| {
            size.* += re * re + im * im;
        };
        const least = silent * silent * std.mem.max(f64, bunches.sizes);
        bunches.tasks.clearRetainingCapacity();
        var next: u32 = 0;
        var first: u32 = 0;
        for (bunches.ends.items, 0..) |end, bunch| {
            var open: u32 = lanes;
            for (bunches.sorted[first..end]) |product| {
                if (!(bunches.sizes[product] > least)) continue;
                if (open == lanes) {
                    bunches.tasks.appendAssumeCapacity(.{ .bunch = @intCast(bunch), .first = next, .count = 0 });
                    open = 0;
                }
                bunches.tasks.items[bunches.tasks.items.len - 1].count += 1;
                bunches.live[next] = product;
                next += 1;
                open += 1;
            }
            first = end;
        }
        for (bunches.sizes, 0..) |size, product| if (!(size > least)) for (0..2 * n) |line| {
            plane[line * count + product] = 0;
        };
        const Shared = struct { bunches: *Bunches, direction: Direction, plane: []f64, n: usize, rooms: []f64, room: usize, width: exec.Width };
        context.pool.run(@intCast(bunches.tasks.items.len), &Shared{ .bunches = bunches, .direction = direction, .plane = plane, .n = n, .rooms = rooms, .room = room, .width = context.width }, struct {
            fn one(shared: *const Shared, index: u32, worker: u32) void {
                const own = shared.bunches;
                const task, const all = .{ own.tasks.items[index], own.omega.len };
                const size = shared.n * task.count;
                const products = own.live[task.first..][0..task.count];
                var scratch = shared.rooms[worker * shared.room ..][0..shared.room];
                const sides: Split([]f64) = .{ .re = take(&scratch, size), .im = take(&scratch, size) };
                const work: Split([]f64) = .{ .re = take(&scratch, size), .im = take(&scratch, size) };
                for (0..shared.n) |row| for (products, 0..) |product, lane| {
                    sides.re[row * task.count + lane] = shared.plane[2 * row * all + product];
                    sides.im[row * task.count + lane] = std.math.copysign(@as(f64, 1), own.omega[product]) * shared.plane[(2 * row + 1) * all + product];
                };
                // One without a factor stays as it is: a preconditioner may live with that.
                _ = switch (shared.direction) {
                    .forward => sparse_lu.solveShared(.direct, &own.factors.items[task.bunch], sides, work, task.count, &own.solo, shared.width),
                    .transposed => sparse_lu.solveShared(.transposed, &own.factors.items[task.bunch], sides, work, task.count, &own.solo, shared.width),
                };
                for (0..shared.n) |row| for (products, 0..) |product, lane| {
                    shared.plane[2 * row * all + product] = sides.re[row * task.count + lane];
                    shared.plane[(2 * row + 1) * all + product] = std.math.copysign(@as(f64, 1), own.omega[product]) * sides.im[row * task.count + lane];
                };
            }
        }.one);
        return next;
    }

    /// What the workers factor, each bunch on one.
    const Job = struct {
        bunches: *Bunches,
        mean: [2][]const f64,
        gpa: Allocator,

        fn one(job: *const Job, context: anytype, bunch: usize) Allocator.Error!void {
            const own, const gpa = .{ job.bunches, job.gpa };
            const mean = job.mean;
            const first = if (bunch == 0) 0 else own.ends.items[bunch - 1];
            const omega = (@abs(own.omega[own.sorted[first]]) + @abs(own.omega[own.sorted[own.ends.items[bunch] - 1]])) / 2;
            const values = try sparse_lu.allocatePlane(gpa, .complex, mean[0].len);
            defer sparse_lu.freePlane(gpa, values);
            small_signal.admittance.fill(.{ .point_count = 1, .conductance_slots = @intCast(mean[0].len), .conductance = mean[0], .capacitance = mean[1], .capacitance_slots = context.system.capacitance_slots }, &.{0}, &.{omega}, values);
            const pivoting: sparse_lu.Pivoting = .{ .relative = context.accuracy.pivrel, .absolute = 0 };
            const numeric = &own.factors.items[bunch];
            _ = try sparse_lu.factor(own.order.symbolic(), numeric, .{ .re = values.re, .im = values.im }, pivoting, gpa, context.pool, context.width);
            if (!numeric.singular[0]) return;
            // A node that only capacitors hold keeps its charge, whatever the rest does: a trace of them, as a tenth of a percent of the slowest product has, says so.
            const slowest = for (own.sorted) |product| {
                if (own.omega[product] != 0) break 1e-3 * @abs(own.omega[product]);
            } else 1;
            for (context.system.capacitance_slots, mean[1]) |slot, farads| values.re[slot] += slowest * farads;
            _ = try sparse_lu.factor(own.order.symbolic(), numeric, .{ .re = values.re, .im = values.im }, pivoting, gpa, context.pool, context.width);
        }
    };
};

/// The share by which the frequencies of a bunch differ.
const near = 0.1;
/// The products one solve takes side by side.
const lanes = 8;
/// A product whose part of a plane is no more than this of the largest has nothing to be answered.
const silent = 1e-12;

/// The values `answer` wants of a worker's room, of `n` unknowns.
pub fn roomOf(n: usize) usize {
    return 4 * lanes * n;
}
