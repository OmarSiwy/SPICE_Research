//! Tests of the held solver on systems made here: the sliced sweeps and
//! product against plain loops, both thinned factors against the matrix they
//! are of, and whole batches of solves against the exact factor, each lane
//! against its run alone, with every way out of the held factor taken: a
//! length that leans, a factor of a solve's own matrix, the exact one by
//! price and as the last resort.
//! Cites: docs/DECISIONS.md HF1 to HF6.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const held = @import("root.zig");

const slices = @import("slices.zig");
const nodes = @import("nodes.zig");
const thinned = @import("thinned.zig");
const tree = @import("../sparse_lu/root.zig").tree;
const Crew = @import("../sparse_lu/root.zig").team.Crew;
const digits = @import("../digits.zig");
const exact = @import("../exact.zig");
const sparse_lu = @import("../sparse_lu/root.zig");
const system = @import("../system.zig");
const Structure = held.Structure;
const Pattern = core.pattern.Pattern;
const laneIndex = core.lanes.laneIndex;

/// A square grid of nodes joined by capacitances of 1 to 2, each with one
/// to ground, and "devices": from every node but the first a channel to its
/// neighbour, controlled by a third node, which makes the matrix asymmetric.
/// The node `weak`, if any, holds on by 1e-17 of all that: a pivot under `pivtol`.
const Grid = struct {
    side: u32,
    weak: ?usize = null,
    built: core.pattern.Assembly,
    capacitance: []f64,
    device: []f64,
    /// What neither the step nor the devices scale: where the currents of `wired` enter.
    fixed: []f64,
    gpa: Allocator,

    /// A branch with a current of its own, to ground where it has one end; without inductance an ideal source, whose
    /// volts follow the nodes it `reads` and whose current enters those it `feeds`, by a gain each.
    const Wire = struct { from: usize, to: ?usize = null, henries: f64 = 0, reads: []const Gain = &.{}, feeds: []const Gain = &.{} };
    const Gain = struct { node: usize, gain: f64 };

    /// `grid` with `wires`, whose currents are the unknowns past its nodes.
    fn wired(grid: *const Grid, wires: []const Wire) !Grid {
        const gpa = grid.gpa;
        const base = grid.built.pattern;
        const n = base.unknownCount();
        const Entry = struct { row: core.UnknownId, column: core.UnknownId, c: f64 = 0, g: f64 = 0, one: f64 = 0 };
        var entries: std.MultiArrayList(Entry) = .empty;
        defer entries.deinit(gpa);
        for (0..n) |column| for (base.column_starts[column]..base.column_starts[column + 1]) |slot| {
            try entries.append(gpa, .{ .row = base.row_of[slot], .column = .from(column), .c = grid.capacitance[slot], .g = grid.device[slot] });
        };
        for (wires, n..) |wire, current| {
            for ([_]?usize{ wire.from, wire.to }, [_]f64{ 1, -1 }) |end, sign| if (end) |node| {
                try entries.append(gpa, .{ .row = .from(node), .column = .from(current), .one = sign });
                try entries.append(gpa, .{ .row = .from(current), .column = .from(node), .one = sign });
            };
            for (wire.reads) |read| try entries.append(gpa, .{ .row = .from(current), .column = .from(read.node), .one = -read.gain });
            for (wire.feeds) |fed| try entries.append(gpa, .{ .row = .from(fed.node), .column = .from(current), .one = fed.gain });
            if (wire.henries > 0) try entries.append(gpa, .{ .row = .from(current), .column = .from(current), .c = -wire.henries });
        }
        var built = try core.pattern.build(gpa, @intCast(n + wires.len), entries.items(.row), entries.items(.column));
        errdefer built.deinit(gpa);
        const slots = built.pattern.slotCount();
        const memory = try gpa.alloc(f64, 3 * slots);
        @memset(memory, 0);
        for (0..entries.len) |at| {
            const entry = entries.get(at);
            const slot = slotOf(built.pattern, entry.row.index(), entry.column.index());
            memory[slot] += entry.c;
            memory[slots + slot] += entry.g;
            memory[2 * slots + slot] += entry.one;
        }
        return .{ .side = grid.side, .built = built, .capacitance = memory[0..slots], .device = memory[slots..][0..slots], .fixed = memory[2 * slots ..], .gpa = gpa };
    }

    fn init(gpa: Allocator, side: u32, random: std.Random) !Grid {
        const n = side * side;
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        var linear: std.ArrayList(f64) = .empty;
        defer linear.deinit(gpa);
        var active: std.ArrayList(f64) = .empty;
        defer active.deinit(gpa);
        const Stamp = struct {
            fn add(memory: Allocator, lists: anytype, row: usize, column: usize, c: f64, g: f64) !void {
                try lists[0].append(memory, .from(row));
                try lists[1].append(memory, .from(column));
                try lists[2].append(memory, c);
                try lists[3].append(memory, g);
            }
        };
        const lists = .{ &rows, &columns, &linear, &active };
        for (0..n) |node| {
            try Stamp.add(gpa, lists, node, node, 1 + random.float(f64), 0);
            for ([_]usize{ node + 1, node + side }, [_]bool{ (node + 1) % side != 0, node + side < n }) |other, there| {
                if (!there) continue;
                const c = 1 + random.float(f64);
                for ([_][2]usize{ .{ node, node }, .{ other, other } }) |at| try Stamp.add(gpa, lists, at[0], at[1], c, 0);
                for ([_][2]usize{ .{ node, other }, .{ other, node } }) |at| try Stamp.add(gpa, lists, at[0], at[1], -c, 0);
                // The channel: its own conductance, and one that the gate controls.
                const g = random.float(f64);
                const gate = random.uintLessThan(usize, n);
                for ([_]usize{ node, other }, [_]f64{ 1, -1 }) |row, sign| {
                    try Stamp.add(gpa, lists, row, node, 0, sign * g);
                    try Stamp.add(gpa, lists, row, other, 0, -sign * g * 3);
                    try Stamp.add(gpa, lists, row, gate, 0, sign * g * 2);
                }
            }
        }
        var built = try core.pattern.build(gpa, n, rows.items, columns.items);
        errdefer built.deinit(gpa);
        const slots = built.pattern.slotCount();
        const memory = try gpa.alloc(f64, 3 * slots);
        @memset(memory, 0);
        for (rows.items, columns.items, linear.items, active.items) |row, column, c, g| {
            const slot = slotOf(built.pattern, row.index(), column.index());
            memory[slot] += c;
            memory[slots + slot] += g;
        }
        return .{ .side = side, .built = built, .capacitance = memory[0..slots], .device = memory[slots..][0..slots], .fixed = memory[2 * slots ..], .gpa = gpa };
    }

    /// `grid` with node `node` all but afloat, its own row and what others hold it by.
    fn weaken(grid: *Grid, node: usize) void {
        const pattern = grid.built.pattern;
        for (0..pattern.unknownCount()) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const own = pattern.row_of[slot].index() == node;
            if (own or column == node) grid.capacitance[slot] *= 1e-17;
            if (own) grid.device[slot] *= 1e-17;
        };
        grid.weak = node;
    }

    /// Lane `lane`'s right-hand side, drawn from `seed`.
    fn draw(grid: *const Grid, weight: f64, seed: u64, lane: usize, lanes: usize, rhs: []f64) void {
        var random: std.Random.DefaultPrng = .init(seed);
        for (0..grid.built.pattern.unknownCount()) |row| {
            rhs[laneIndex(row, lane, lanes)] = weight * (random.random().float(f64) - 0.5) * @as(f64, if (row == grid.weak) 1e-17 else 1);
        }
    }

    fn deinit(grid: *Grid) void {
        grid.gpa.free(grid.capacitance.ptr[0 .. 3 * grid.capacitance.len]);
        grid.built.deinit(grid.gpa);
    }

    /// Lane `lane`'s matrix: the capacitances at `weight`, and the devices `drive` strong.
    fn stamp(grid: *const Grid, weight: f64, drive: f64, lane: usize, lanes: usize, plane: []f64) void {
        for (grid.capacitance, grid.device, grid.fixed, 0..) |c, g, one, slot| plane[laneIndex(slot, lane, lanes)] = weight * c + drive * g + one;
    }

    /// The matrix without the devices.
    fn passive(grid: *const Grid) system.Passive {
        return .{ .context = grid, .fill = struct {
            fn fill(context: *const anyopaque, _: Allocator, _: *exec.Pool, _: usize, weight: f64, out: []f64) Allocator.Error!void {
                const self: *const Grid = @ptrCast(@alignCast(context));
                for (self.capacitance, self.fixed, out) |c, one, *value| value.* = weight * c + one;
            }
        }.fill };
    }
};

// ---- tests ----

/// One step of a run: each lane's weight and drive, and whether it still runs.
const Step = struct { weights: []const f64, drives: []const f64, running: ?[]const bool = null };

fn slotOf(pattern: Pattern, row: usize, column: usize) usize {
    for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| if (pattern.row_of[slot].index() == row) return slot;
    unreachable;
}

/// The largest entry of `A x - b` by rows of the pattern, over the largest of `b`.
fn residual(gpa: Allocator, pattern: Pattern, plane: []const f64, x: []const f64, b: []const f64) !f64 {
    const left = try gpa.dupe(f64, b);
    defer gpa.free(left);
    for (0..pattern.unknownCount()) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        left[pattern.row_of[slot].index()] -= plane[slot] * x[column];
    };
    var largest: f64 = 0;
    var size: f64 = 0;
    for (left, b) |l, right| {
        largest = @max(largest, @abs(l));
        size = @max(size, @abs(right));
    }
    return largest / size;
}

/// Solves `steps` one after another on `grid`, `lanes` lanes at once, the
/// right-hand sides drawn from the lane's own seed; every solution lands in
/// `out`, step by step and lane by lane.
fn play(gpa: Allocator, grid: *const Grid, symbolic: held.Symbolic, lanes: u32, seeds: []const u64, steps: []const Step, workers: u32, out: []f64) !system.Totals {
    const pattern = grid.built.pattern;
    const n: usize = pattern.unknownCount();
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    var numeric: held.Numeric = try .init(gpa, symbolic, lanes);
    defer numeric.deinit(gpa);
    const plane = try gpa.alloc(f64, pattern.slotCount() * lanes);
    defer gpa.free(plane);
    const vectors = try gpa.alloc(f64, 2 * n * lanes);
    defer gpa.free(vectors);
    const x = vectors[0 .. n * lanes];
    @memset(x, 1);
    const rhs = vectors[n * lanes ..];
    for (steps, 0..) |step, index| {
        for (0..lanes) |lane| {
            grid.stamp(step.weights[lane], step.drives[lane], lane, lanes, plane);
            grid.draw(step.weights[lane], seeds[lane] + index, lane, lanes, rhs);
        }
        const values: system.Values = .{ .jacobian = plane, .jacobian_step = plane, .weights = step.weights, .iterate = x, .running = step.running, .passive = grid.passive() };
        _ = try held.factor(symbolic, &numeric, values, .{}, gpa, &pool, .w1);
        try held.solve(symbolic, &numeric, rhs, gpa, &pool, .w1);
        for (0..lanes) |lane| for (0..n) |row| {
            out[(index * lanes + lane) * n + row] = rhs[laneIndex(row, lane, lanes)];
        };
    }
    return numeric.totals();
}

test "the sliced sweeps and product are the plain loops', bit for bit" {
    // Oracle: rows one at a time in plain loops, entry by entry in the same order. Random
    // lower triangles of 1 to 200 rows, some empty and some long, so that levels of over
    // sixteen rows and under it both occur; the way up is the same triangle turned over.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x51ce);
    const random = prng.random();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    var wide: usize = 0;
    for (0..40) |round| {
        _ = arena_state.reset(.retain_capacity);
        const arena = arena_state.allocator();
        const n: u32 = 1 + random.uintLessThan(u32, 200);
        const starts = try arena.alloc(u32, n + 1);
        var others: std.ArrayList(u32) = .empty;
        var values: std.ArrayList(f32) = .empty;
        starts[0] = 0;
        for (0..n) |i| {
            for (0..i) |j| if (random.float(f64) < 3 / @as(f64, @floatFromInt(n))) {
                try others.append(arena, @intCast(j));
                try values.append(arena, random.float(f32) - 0.5);
            };
            starts[i + 1] = @intCast(others.items.len);
        }
        const up = round % 2 == 1;
        // Turned over: row `n - 1 - i` reads `n - 1 - j`.
        const own_starts = try arena.dupe(u32, starts);
        const own_others = try arena.dupe(u32, others.items);
        const own_values = try arena.dupe(f32, values.items);
        if (up) {
            var at: u32 = 0;
            for (0..n) |i| {
                own_starts[i] = at;
                for (starts[n - 1 - i]..starts[n - i]) |k| {
                    own_others[at] = n - 1 - others.items[k];
                    own_values[at] = values.items[k];
                    at += 1;
                }
            }
            own_starts[n] = at;
        }
        // Whole, and in two sets of rows of which the second reads the first.
        const all = try arena.alloc(u32, n);
        for (all, 0..) |*row, k| row.* = @intCast(k);
        const half = random.uintAtMost(u32, n);
        const way: slices.Direction = if (up) .up else .down;
        // Now and then rows of a vector so long that its indices take four bytes.
        const last: u32 = if (round % 5 == 4) 70_000 else n;
        const side: slices.Side = try .init(arena, gpa, last, all, own_starts, own_others, own_values, way);
        try testing.expectEqual(last > n, side.others == .wide);
        for (side.slices) |slice| wide += @intFromBool(slice.rows > 1);
        const lower_half: slices.Side = try .init(arena, gpa, last, all[0..half], own_starts[0 .. half + 1], own_others, own_values, way);
        const upper_half: slices.Side = try .init(arena, gpa, last, all[half..], own_starts[half..], own_others, own_values, way);
        const w = try arena.alloc(f32, last + 1);
        for (w) |*value| value.* = random.float(f32) - 0.5;
        w[last] = 0;
        const want = try arena.dupe(f32, w);
        for (0..n) |k| {
            const i = if (up) n - 1 - k else k;
            for (own_starts[i]..own_starts[i + 1]) |entry| want[i] -= own_values[entry] * want[own_others[entry]];
        }
        const in_two = try arena.dupe(f32, w);
        side.sweep(w);
        try testing.expectEqualSlices(u32, @ptrCast(want), @ptrCast(w));
        for (if (up) [_]*const slices.Side{ &upper_half, &lower_half } else [_]*const slices.Side{ &lower_half, &upper_half }) |part| part.sweep(in_two);
        try testing.expectEqualSlices(u32, @ptrCast(want), @ptrCast(in_two));

        // The product of the triangle with a diagonal, so that no row is empty, in f32 and f64, one lane and two.
        const row_starts = try arena.alloc(u32, n + 1);
        const columns = try arena.alloc(u32, others.items.len + n);
        const slots = try arena.alloc(u32, others.items.len + n);
        const plane = try arena.alloc(f64, 2 * slots.len);
        for (plane) |*value| value.* = random.float(f64) - 0.5;
        var at: u32 = 0;
        for (0..n) |i| {
            row_starts[i] = at;
            for (others.items[starts[i]..starts[i + 1]]) |j| {
                columns[at] = j;
                at += 1;
            }
            columns[at] = @intCast(i);
            at += 1;
        }
        row_starts[n] = at;
        for (slots, 0..) |*slot, k| slot.* = @intCast(slots.len - 1 - k);
        const cut = random.uintLessThan(u32, n) / 16 * 16;
        const spans = [2]tree.Span{ .{ .from = 0, .to = cut }, .{ .from = cut, .to = n } };
        const matrix: slices.Matrix = try .init(arena, row_starts, columns, slots, &spans);
        inline for (.{ f32, f64 }) |T| for ([_]usize{ 1, 2 }) |lanes| {
            const filled = try arena.alloc(T, matrix.slots.len);
            for (spans) |span| matrix.fill(T, plane[0 .. slots.len * lanes], lanes - 1, lanes, span, filled);
            const vectors = try arena.alloc(T, 3 * (@as(usize, n) + 1));
            for (vectors) |*value| value.* = random.float(T) - 0.5;
            const x = vectors[0 .. n + 1];
            const scale = vectors[n + 1 ..][0 .. n + 1];
            x[n] = 0;
            const y = vectors[2 * (@as(usize, n) + 1) ..];
            for (spans) |span| matrix.multiply(T, filled, x, scale, span, y);
            for (0..n) |i| {
                var sum: T = 0;
                for (row_starts[i]..row_starts[i + 1]) |k| sum += @as(T, @floatCast(plane[slots[k] * lanes + lanes - 1])) * x[columns[k]];
                try testing.expectEqual(sum * scale[i], y[i]);
            }
        };
    }
    try testing.expect(wide > 10);
}

test "a factor with nothing left out solves its matrix, one with small entries left out nearly" {
    // Oracle: the residual, recomputed from the matrix by plain loops, also of one made again for another matrix on the pattern it has. Cut at zero both
    // factors are exact but for f32; cut at 1e-3 the symmetric one leaves under a tenth and
    // holds fewer entries. A matrix with a negative pivot has no symmetric factor, one with a zero on its diagonal no whole one.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xfac);
    var grid: Grid = try .init(gpa, 14, prng.random());
    defer grid.deinit();
    const pattern = grid.built.pattern;
    const n: usize = pattern.unknownCount();
    var symbolic: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    var structure = (try Structure.init(gpa, pattern, symbolic.column_of_step)).?;
    defer structure.deinit();
    const plane = try gpa.alloc(f64, pattern.slotCount());
    defer gpa.free(plane);
    const b = try gpa.alloc(f64, n);
    defer gpa.free(b);
    const x = try gpa.alloc(f64, n);
    defer gpa.free(x);
    const w = try gpa.alloc(f32, n + 1);
    defer gpa.free(w);
    const aside = try gpa.alloc(f32, n + 1);
    defer gpa.free(aside);
    var entries: [2]u32 = undefined;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var crew: Crew = try .init(gpa, 1);
    defer crew.deinit(gpa);
    crew.begin(&pool, 1);
    for ([_]bool{ true, true, false, false }, [_]f64{ 0, 1e-3, 0, 1e-3 }, [_]f64{ 1e-5, 0.1, 1e-5, 0.1 }, 0..) |is_symmetric, cut, bound, case| {
        grid.stamp(1, if (is_symmetric) 0 else 0.3, 0, 1, plane);
        var sweeps = (if (is_symmetric) try nodes.symmetric(gpa, &structure, plane, cut, &pool, &crew) else try thinned.whole(gpa, &structure, plane, 0, 1, cut)).?;
        defer sweeps.deinit(gpa);
        if (is_symmetric) entries[case] = sweeps.entries;
        for (b) |*value| value.* = prng.random().float(f64) - 0.5;
        for (structure.unknown_of, w[0..n]) |unknown, *value| value.* = @floatCast(b[unknown]);
        w[n] = 0;
        (try sweeps.layoutFor(gpa, &structure, &pool, 1)).apply(w, aside);
        for (structure.unknown_of, w[0..n]) |unknown, value| x[unknown] = value;
        try testing.expect(try residual(gpa, pattern, plane, x, b) < bound);
        if (is_symmetric) continue;
        grid.stamp(1.3, 0.2, 0, 1, plane);
        try testing.expect(try thinned.refill(gpa, &structure, plane, 0, 1, &sweeps));
        for (structure.unknown_of, w[0..n]) |unknown, *value| value.* = @floatCast(b[unknown]);
        (try sweeps.layoutFor(gpa, &structure, &pool, 1)).apply(w, aside);
        for (structure.unknown_of, w[0..n]) |unknown, value| x[unknown] = value;
        try testing.expect(try residual(gpa, pattern, plane, x, b) < bound);
        plane[structure.diagonal[0]] = 0;
        try testing.expect(!try thinned.refill(gpa, &structure, plane, 0, 1, &sweeps));
    }
    try testing.expect(entries[1] < entries[0]);
    plane[structure.diagonal[3]] = -1;
    try testing.expectEqual(null, try nodes.symmetric(gpa, &structure, plane, 0, &pool, &crew));
    grid.stamp(1, 0, 0, 1, plane);
    plane[structure.diagonal[0]] = 0;
    try testing.expectEqual(null, try thinned.whole(gpa, &structure, plane, 0, 1, 0));
}

test "a batch solves as the exact factor does, each lane as alone, down every way out of its held factor" {
    // Oracle: the exact sparse factor of the same matrix within the stop, a hundredth of
    // Newton's test; and each lane's run alone on one worker, bit for bit, where two lanes
    // have run beside it on three, one of them ended early. The steps: a length of its own,
    // one that leans, devices strong enough that a solve makes a factor of its own matrix,
    // and a step so long that the capacitances no longer matter. Then all of it again with
    // a node that all but floats, whose pivot the exact factor takes under `pivtol` in seven of the sixteen solves (K26).
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x9e1d);
    var grid: Grid = try .init(gpa, 12, prng.random());
    defer grid.deinit();
    for ([_]?usize{ null, 77 }) |weak| {
        if (weak) |node| grid.weaken(node);
        try agree(gpa, &grid);
    }
}

test "currents taken out before a held solve come back as the exact factor has them" {
    // Oracle: the exact sparse factor of the matrix with every current in it, as in the test
    // above and by the same steps. A coil between two nodes and one to ground; a chain of three
    // ideal sources given end first; one to a node already held, and one that hangs on it; a
    // coil from a node that leaves, and one whose two ends a chain ties together.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xc011);
    var bare: Grid = try .init(gpa, 12, prng.random());
    defer bare.deinit();
    var grid = try bare.wired(&.{
        .{ .from = 5, .to = 90, .henries = 0.3 }, .{ .from = 40, .henries = 0.02 },
        .{ .from = 33, .to = 34 },                .{ .from = 60, .to = 33 },
        .{ .from = 60, .to = 10 },                .{ .from = 100 },
        .{ .from = 121, .to = 100 },              .{ .from = 34, .to = 70, .henries = 0.1 },
        .{ .from = 10, .to = 34, .henries = 1 },
    });
    defer grid.deinit();
    try agree(gpa, &grid);
}

test "controlled sources taken out before a held solve come back as the exact factor has them" {
    // Oracle: as above. Volts by volts, to ground and between two nodes, one that reads another's output, an ammeter and a coil hung on
    // such an output; a current by a current, between two nodes, one that enters the row of a node that left; and three coupled
    // coils, each behind a wire, the first behind two, whose currents enter the others' rows, the outer end of the second the end of the first coil.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xc012);
    var bare: Grid = try .init(gpa, 12, prng.random());
    defer bare.deinit();
    for ([_][]const Grid.Wire{
        &.{.{ .from = 5, .reads = &.{ .{ .node = 90, .gain = 2 }, .{ .node = 91, .gain = -2 } } }},
        &.{ .{ .from = 100, .to = 101, .reads = &.{.{ .node = 5, .gain = 0.5 }} }, .{ .from = 5, .reads = &.{.{ .node = 60, .gain = 1.5 }} }, .{ .from = 5, .to = 12 }, .{ .from = 12, .to = 120, .henries = 0.3 } },
        &.{.{ .from = 40, .to = 41, .feeds = &.{ .{ .node = 70, .gain = 0.5 }, .{ .node = 71, .gain = -0.5 } } }},
        &.{ .{ .from = 40, .to = 41, .feeds = &.{.{ .node = 5, .gain = 2 }} }, .{ .from = 5, .to = 6, .reads = &.{.{ .node = 41, .gain = 0.3 }} } },
        &.{
            .{ .from = 13, .to = 14, .feeds = &.{.{ .node = 38, .gain = 0.4 }} },                                 .{ .from = 14, .to = 15, .feeds = &.{.{ .node = 63, .gain = -0.2 }} }, .{ .from = 15, .to = 37, .henries = 0.2 },
            .{ .from = 37, .to = 38, .feeds = &.{ .{ .node = 15, .gain = 0.4 }, .{ .node = 63, .gain = 0.1 } } }, .{ .from = 38, .henries = 0.2 },                                       .{ .from = 62, .to = 63, .feeds = &.{ .{ .node = 15, .gain = -0.2 }, .{ .node = 38, .gain = 0.1 } } },
            .{ .from = 63, .henries = 0.1 },
        },
    }) |wires| {
        var grid = try bare.wired(wires);
        defer grid.deinit();
        try agree(gpa, &grid);
    }
}

test "a current that reads another, a coil with a third node or a loop of sources stays, by its number" {
    // Oracle: by hand. The nodes are 0 to 24, the currents 25 on. Two coils coupled through an
    // entry between their currents; a coil whose row reads a third node; three sources in a
    // ring, two across one pair of nodes, and two from one node to ground; two whose volts are each other's; one without a diagonal where only ideal sources may be so;
    // seven stages of two, each reading both of the stage before, the last by 128 ways through them from two nodes.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x4e0);
    var bare: Grid = try .init(gpa, 5, prng.random());
    defer bare.deinit();
    const coils = [_]Grid.Wire{ .{ .from = 1, .to = 2, .henries = 1 }, .{ .from = 7, .to = 8, .henries = 1 } };
    const ring = [_]Grid.Wire{ .{ .from = 1, .to = 2 }, .{ .from = 2, .to = 3 }, .{ .from = 3, .to = 1 } };
    var stages: [14]Grid.Wire = undefined;
    var read: [14][2]Grid.Gain = undefined;
    for (&stages, &read, 0..) |*wire, *pair, k| {
        const before = if (k < 2) 20 else k / 2 * 2 - 2;
        pair.* = .{ .{ .node = before, .gain = 1 }, .{ .node = before + 1, .gain = -1 } };
        wire.* = .{ .from = k, .reads = pair };
    }
    const Case = struct { wires: []const Grid.Wire, entry: ?[2]u32 = null, ideal: u32 = 28, refused: []const u32 };
    for ([_]Case{
        .{ .wires = &coils, .entry = .{ 25, 26 }, .refused = &.{ 25, 26 } },
        .{ .wires = coils[0..1], .entry = .{ 25, 9 }, .refused = &.{25} },
        .{ .wires = &ring, .refused = &.{ 25, 26, 27 } },
        .{ .wires = &.{ ring[0], .{ .from = 2, .to = 1 } }, .refused = &.{ 25, 26 } },
        .{ .wires = &.{ .{ .from = 1 }, .{ .from = 1 } }, .refused = &.{ 25, 26 } },
        .{ .wires = &.{ .{ .from = 1, .reads = &.{.{ .node = 9, .gain = 1 }} }, .{ .from = 9, .reads = &.{.{ .node = 1, .gain = 2 }} } }, .refused = &.{ 25, 26 } },
        .{ .wires = ring[0..1], .ideal = 25, .refused = &.{25} },
        .{ .wires = &stages, .ideal = 39, .refused = &.{25} },
    }) |case| {
        var grid = try bare.wired(case.wires);
        defer grid.deinit();
        const own = grid.built.pattern;
        const n = own.unknownCount();
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (0..n) |column| for (own.row_of[own.column_starts[column]..own.column_starts[column + 1]]) |row| {
            try rows.append(gpa, row);
            try columns.append(gpa, .from(column));
        };
        if (case.entry) |entry| {
            try rows.append(gpa, .from(entry[0]));
            try columns.append(gpa, .from(entry[1]));
        }
        var built = try core.pattern.build(gpa, n, rows.items, columns.items);
        defer built.deinit(gpa);
        const voltage = try gpa.alloc(bool, n);
        defer gpa.free(voltage);
        for (voltage, 0..) |*is_node, unknown| is_node.* = unknown < 25;
        const found = try held.taken.Taken.init(gpa, built.pattern, null, voltage, case.ideal, null);
        try testing.expect(std.mem.findScalar(u32, case.refused, found.refused) != null);
        @memset(voltage, true);
        try testing.expectEqual(.nothing, std.meta.activeTag(try held.taken.Taken.init(gpa, built.pattern, null, voltage, case.ideal, null)));
    }
}

/// The body of the test above, on one grid.
fn agree(gpa: Allocator, grid: *const Grid) !void {
    const pattern = grid.built.pattern;
    const n: usize = pattern.unknownCount();
    var factors: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer factors.deinit(gpa);
    // The unknowns past the grid's nodes are currents.
    const voltage = try gpa.alloc(bool, n);
    defer gpa.free(voltage);
    for (voltage, 0..) |*is_node, unknown| is_node.* = unknown < grid.side * grid.side;
    var currents: ?held.taken.Taken = switch (try held.taken.Taken.init(gpa, pattern, null, voltage, @intCast(n), null)) {
        .nothing => null,
        .taken => |found| found,
        .refused => return error.TestUnexpectedResult,
    };
    defer if (currents) |*taken| taken.deinit();
    const order = if (currents) |*taken| try taken.order(gpa, factors.column_of_step) else factors.column_of_step;
    defer if (currents != null) gpa.free(order);
    var structure = (try Structure.init(gpa, if (currents) |*taken| taken.pattern else pattern, order)).?;
    defer structure.deinit();
    const symbolic: held.Symbolic = .{ .structure = &structure, .taken = if (currents) |*taken| taken else null, .exact = .{ .symbolic = &factors } };
    const lanes = 3;
    const steps = [_]Step{
        .{ .weights = &.{ 10, 10, 20 }, .drives = &.{ 0.5, 1, 1 } },
        .{ .weights = &.{ 10, 12, 20 }, .drives = &.{ 1, 1, 2 } },
        .{ .weights = &.{ 15, 12, 20 }, .drives = &.{ 1, 12, 2 } },
        .{ .weights = &.{ 15, 12, 5 }, .drives = &.{ 2, 14, 2 }, .running = &.{ true, true, false } },
        .{ .weights = &.{ 10, 0.2, 5 }, .drives = &.{ 1, 6, 4 }, .running = &.{ true, true, false } },
        .{ .weights = &.{ 1, 0.2, 5 }, .drives = &.{ 5, 6, 4 } },
    };
    const seeds = [lanes]u64{ 100, 200, 300 };
    const out = try gpa.alloc(f64, steps.len * lanes * n);
    defer gpa.free(out);
    const together = try play(gpa, grid, symbolic, lanes, &seeds, &steps, 3, out);
    try testing.expect(together.own_factors > 0);
    // A solve that stalls gets a factor of its own matrix, also in the place of an older one, before the exact factor: here that is enough.
    try testing.expectEqual(@as(u64, 0), together.fallbacks);
    try testing.expect(together.held_factors > lanes);
    const alone = try gpa.alloc(f64, steps.len * n);
    defer gpa.free(alone);
    const plane = try gpa.alloc(f64, pattern.slotCount());
    defer gpa.free(plane);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var direct: exact.Numeric = try .init(gpa, symbolic.exact, 1);
    defer direct.deinit(gpa);
    const want = try gpa.alloc(f64, n);
    defer gpa.free(want);
    var small: u32 = 0;
    for (0..lanes) |lane| {
        var own: [steps.len]Step = undefined;
        for (steps, &own) |step, *one| one.* = .{ .weights = step.weights[lane..][0..1], .drives = step.drives[lane..][0..1], .running = if (step.running) |running| running[lane..][0..1] else null };
        _ = try play(gpa, grid, symbolic, 1, seeds[lane..][0..1], &own, 1, alone);
        for (steps, 0..) |step, index| {
            const running = if (step.running) |all| all[lane] else true;
            const got = out[(index * lanes + lane) * n ..][0..n];
            try testing.expectEqualSlices(u64, @ptrCast(alone[index * n ..][0..n]), @ptrCast(got));
            if (!running) continue;
            grid.stamp(step.weights[lane], step.drives[lane], 0, 1, plane);
            grid.draw(step.weights[lane], seeds[lane] + index, 0, 1, want);
            _ = try direct.refactor(symbolic.exact, plane, .{}, gpa, &pool, .w1);
            try testing.expect(!direct.factor.singular[0]);
            small += @intFromBool(direct.factor.small_unknown[0] != digits.none);
            direct.solve(symbolic.exact, want, &pool, .w1);
            // Newton's test at an iterate of one volt: 1e-3 relative and 1e-6.
            var reach: f64 = 1;
            for (want[0 .. grid.side * grid.side]) |value| reach = @max(reach, @abs(value) / 1.001e-3);
            // A current is off by what its node's row makes of the volts.
            var siemens: f64 = 1;
            for (plane) |value| siemens = @max(siemens, @abs(value));
            for (want, got, voltage) |expected, value, is_node| try testing.expectApproxEqAbs(expected, value, 1e-2 * 1.001e-3 * reach * if (is_node) 1 else 5 * siemens);
        }
    }
    try testing.expectEqual(grid.weak != null, small > 0);
}

test "a tree holds every row once, each part's own until it meets another's, in whole lines" {
    // Oracle: the thinned factor's own pattern, made again on the new order as one part: with
    // equal values it has the same entries, and none may join two branches. Every row lies
    // in one node and in one part's spans, and every node but the top begins on a whole line.
    // The parts carry the grid: more than half of the rows lie in them, and none has twice its share.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x7ee);
    for ([_]u32{ 5, 24, 40 }, [_]u32{ 2, 4, 8 }) |side, parts| {
        var grid: Grid = try .init(gpa, side, prng.random());
        defer grid.deinit();
        const pattern = grid.built.pattern;
        const n: usize = pattern.unknownCount();
        var symbolic: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
        defer symbolic.deinit(gpa);
        var structure = (try Structure.init(gpa, pattern, symbolic.column_of_step)).?;
        defer structure.deinit();
        const plane = try gpa.alloc(f64, pattern.slotCount());
        defer gpa.free(plane);
        grid.stamp(1, 0, 0, 1, plane);
        var before = (try nodes.columnsOf(gpa, &structure, plane, 1e-3)).?;
        defer before.deinit(gpa);
        try structure.cut(gpa, pattern, before.starts.items, before.others.items, parts);
        const made = structure.tree;
        const seen = try gpa.alloc(u32, 2 * n);
        defer gpa.free(seen);
        @memset(seen, 0);
        for (structure.unknown_of) |unknown| seen[unknown] += 1;
        for (made.spans) |span| for (span.from..span.to) |row| {
            seen[n + row] += 1;
        };
        for (seen) |times| try testing.expectEqual(@as(u32, 1), times);
        var from: u32 = 0;
        for (made.nodes, 0..) |node, index| {
            try testing.expectEqual(from, node.rows.from);
            try testing.expectEqual(@as(u32, 0), from % tree.line);
            for (node.rows.from..node.rows.to) |row| try testing.expectEqual(@as(u32, @intCast(index)), made.node_of[row]);
            from = node.rows.to;
        }
        try testing.expectEqual(@as(u32, @intCast(n)), from);
        // Its sweeps, with the triangles above the parts inverted, solve as nearly as one
        // part's do: the residual recomputed by plain loops, under a tenth.
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var crew: Crew = try .init(gpa, parts);
        defer crew.deinit(gpa);
        crew.begin(&pool, 1);
        var sweeps = (try nodes.symmetric(gpa, &structure, plane, 1e-3, &pool, &crew)).?;
        defer sweeps.deinit(gpa);
        const vectors = try gpa.alloc(f64, 2 * n);
        defer gpa.free(vectors);
        const b = vectors[0..n];
        for (b) |*value| value.* = prng.random().float(f64) - 0.5;
        const single = try gpa.alloc(f32, 2 * (n + 1));
        defer gpa.free(single);
        single[n] = 0;
        for (structure.unknown_of, single[0..n]) |unknown, *value| value.* = @floatCast(b[unknown]);
        (try sweeps.layoutFor(gpa, &structure, &pool, 1)).apply(single[0 .. n + 1], single[n + 1 ..]);
        for (structure.unknown_of, single[0..n]) |unknown, value| vectors[n + unknown] = value;
        try testing.expect(try residual(gpa, pattern, plane, vectors[n..], b) < 0.1);
        // On the same order as one part nothing is left out for joining branches.
        var whole = (try Structure.init(gpa, pattern, structure.unknown_of)).?;
        defer whole.deinit();
        var after = (try nodes.columnsOf(gpa, &whole, plane, 1e-3)).?;
        defer after.deinit(gpa);
        for (0..n) |j| for (after.others.items[after.starts.items[j]..after.starts.items[j + 1]]) |i| {
            try testing.expect(made.above(made.node_of[i], made.node_of[j]));
        };
        if (side < 20) continue;
        const in_parts = made.nodes[parts - 1].rows.to;
        try testing.expect(2 * in_parts > n);
        for (made.nodes[0..parts]) |node| try testing.expect((node.rows.to - node.rows.from) * parts < 2 * in_parts);
    }
}

test "solves on a cut structure have the same bits for every crew, and are the exact factor's solutions" {
    // Oracle: one worker's bits; the exact factor within the stop. Crews of two, three and
    // four, one that does not divide the parts among them, through a length of its own, one
    // that leans, a factor of a solve's own matrix, whose sweeps one worker has and whose rows all share, and that one made again on its pattern.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xc3e3);
    var grid: Grid = try .init(gpa, 24, prng.random());
    defer grid.deinit();
    const pattern = grid.built.pattern;
    const n: usize = pattern.unknownCount();
    var factors: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer factors.deinit(gpa);
    var structure = (try Structure.init(gpa, pattern, factors.column_of_step)).?;
    defer structure.deinit();
    const plane = try gpa.alloc(f64, pattern.slotCount());
    defer gpa.free(plane);
    grid.stamp(1, 0, 0, 1, plane);
    var columns = (try nodes.columnsOf(gpa, &structure, plane, 1e-3)).?;
    defer columns.deinit(gpa);
    try structure.cut(gpa, pattern, columns.starts.items, columns.others.items, 8);
    const steps = [_]Step{
        .{ .weights = &.{10}, .drives = &.{0.5} },
        .{ .weights = &.{12}, .drives = &.{1} },
        .{ .weights = &.{12}, .drives = &.{12} },
        .{ .weights = &.{12}, .drives = &.{16} },
        .{ .weights = &.{12}, .drives = &.{24} },
        .{ .weights = &.{12}, .drives = &.{30} },
        .{ .weights = &.{3}, .drives = &.{6} },
        .{ .weights = &.{10}, .drives = &.{2} },
    };
    const out = try gpa.alloc(f64, 2 * steps.len * n);
    defer gpa.free(out);
    const one = out[0 .. steps.len * n];
    const many = out[steps.len * n ..];
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var direct: exact.Numeric = try .init(gpa, .{ .symbolic = &factors }, 1);
    defer direct.deinit(gpa);
    for ([_]u32{ 1, 2, 3, 4 }) |workers| {
        const symbolic: held.Symbolic = .{ .structure = &structure, .exact = .{ .symbolic = &factors }, .options = .{ .crew = workers, .renew = 8 } };
        const totals = try play(gpa, &grid, symbolic, 1, &.{77}, &steps, workers, if (workers == 1) one else many);
        try testing.expect(totals.held_factors >= 2 and totals.own_factors >= 1);
        try testing.expectEqual(@as(u64, 0), totals.fallbacks);
        if (workers > 1) try testing.expectEqualSlices(u64, @ptrCast(one), @ptrCast(many));
    }
    // A crew that changes from step to step, over factors that others made: one worker's bits throughout.
    {
        var four: exec.Pool = try .init(gpa, testing.io, 4);
        defer four.deinit(gpa);
        const free: held.Symbolic = .{ .structure = &structure, .exact = .{ .symbolic = &factors }, .options = .{ .renew = 8 } };
        var numeric: held.Numeric = try .init(gpa, free, 1);
        defer numeric.deinit(gpa);
        const x = many[0..n];
        @memset(x, 1);
        const rhs = try gpa.alloc(f64, n);
        defer gpa.free(rhs);
        var shared_own = false;
        var refilled = false;
        for (steps, [_][2]u32{ .{ 1, 4 }, .{ 3, 3 }, .{ 2, 1 }, .{ 3, 2 }, .{ 1, 4 }, .{ 2, 3 }, .{ 4, 2 }, .{ 1, 1 } }, 0..) |step, crews, index| {
            grid.stamp(step.weights[0], step.drives[0], 0, 1, plane);
            var random: std.Random.DefaultPrng = .init(77 + index);
            for (rhs) |*value| value.* = step.weights[0] * (random.random().float(f64) - 0.5);
            const values: system.Values = .{ .jacobian = plane, .jacobian_step = plane, .weights = step.weights, .iterate = x, .passive = grid.passive() };
            var sized = free;
            sized.options.crew = crews[0];
            _ = try held.factor(sized, &numeric, values, .{}, gpa, &four, .w1);
            sized.options.crew = crews[1];
            try held.solve(sized, &numeric, rhs, gpa, &four, .w1);
            // Every solve had its own number of workers, also behind a factor of its own matrix, where all but the sweeps is shared.
            try testing.expectEqual(crews[1], numeric.lanes[0].crew.size);
            shared_own = shared_own or (numeric.lanes[0].shelf.using == .own and crews[1] > 1);
            for (numeric.lanes[0].shelf.owned.items) |made| refilled = refilled or made.refills > 0;
            try testing.expectEqualSlices(u64, @ptrCast(one[index * n ..][0..n]), @ptrCast(rhs));
        }
        try testing.expect(shared_own and refilled);
    }
    // One source in one part after another: what a worker sees of the solve is then nearly nothing for the others.
    var crewed: exec.Pool = try .init(gpa, testing.io, 3);
    defer crewed.deinit(gpa);
    const sides = try gpa.alloc(f64, 3 * n);
    defer gpa.free(sides);
    @memset(sides, 1);
    grid.stamp(10, 1, 0, 1, plane);
    const values: system.Values = .{ .jacobian = plane, .jacobian_step = plane, .weights = &.{10}, .iterate = sides[0..n], .passive = grid.passive() };
    for (structure.tree.nodes[0..structure.tree.parts]) |part| {
        for ([_]u32{ 1, 3 }, [_][]f64{ sides[n..][0..n], sides[2 * n ..] }, [_]*exec.Pool{ &pool, &crewed }) |crew, rhs, team| {
            const symbolic: held.Symbolic = .{ .structure = &structure, .exact = .{ .symbolic = &factors }, .options = .{ .crew = crew } };
            var numeric: held.Numeric = try .init(gpa, symbolic, 1);
            defer numeric.deinit(gpa);
            @memset(rhs, 0);
            rhs[structure.unknown_of[part.rows.from]] = 1;
            _ = try held.factor(symbolic, &numeric, values, .{}, gpa, team, .w1);
            try held.solve(symbolic, &numeric, rhs, gpa, team, .w1);
        }
        try testing.expectEqualSlices(u64, @ptrCast(sides[n..][0..n]), @ptrCast(sides[2 * n ..]));
    }
    const want = try gpa.alloc(f64, n);
    defer gpa.free(want);
    for (steps, 0..) |step, index| {
        grid.stamp(step.weights[0], step.drives[0], 0, 1, plane);
        var random: std.Random.DefaultPrng = .init(77 + index);
        for (want) |*value| value.* = step.weights[0] * (random.random().float(f64) - 0.5);
        _ = try direct.refactor(.{ .symbolic = &factors }, plane, .{}, gpa, &pool, .w1);
        direct.solve(.{ .symbolic = &factors }, want, &pool, .w1);
        var reach: f64 = 1;
        for (want) |value| reach = @max(reach, @abs(value) / 1.001e-3);
        for (want, one[index * n ..][0..n]) |expected, value| try testing.expectApproxEqAbs(expected, value, 1e-2 * 1.001e-3 * reach);
    }
}

test "a length is solved exactly once its directions cost more, a system no iteration solves at once" {
    // Oracle: the counts by hand. With an exact solve priced at nothing the first three
    // solves go behind the held factor and the rest are exact; a shorter step starts held
    // again and a longer one exact. A right-hand side past f32's range has no iteration at
    // all: one fallback, and the exact answer. A singular matrix then gives NaN and says so.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x7a1);
    var grid: Grid = try .init(gpa, 9, prng.random());
    defer grid.deinit();
    const pattern = grid.built.pattern;
    const n: usize = pattern.unknownCount();
    var factors: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer factors.deinit(gpa);
    var structure = (try Structure.init(gpa, pattern, factors.column_of_step)).?;
    defer structure.deinit();
    const free: held.Symbolic = .{ .structure = &structure, .exact = .{ .symbolic = &factors }, .price = .{ .exact = 0, .sweep_entry = 1, .matrix_entry = 1, .vector_entry = 1 } };
    const same: Step = .{ .weights = &.{10}, .drives = &.{1} };
    const steps = [_]Step{ same, same, same, same, same, .{ .weights = &.{100}, .drives = &.{1} }, .{ .weights = &.{2}, .drives = &.{1} } };
    const out = try gpa.alloc(f64, steps.len * n);
    defer gpa.free(out);
    const totals = try play(gpa, &grid, free, 1, &.{7}, &steps, 1, out);
    try testing.expectEqual(@as(u64, 3), totals.chosen_exact);
    try testing.expectEqual(@as(u64, 7), totals.solves);
    try testing.expectEqual(@as(u64, 0), totals.fallbacks);

    const symbolic: held.Symbolic = .{ .structure = &structure, .exact = .{ .symbolic = &factors } };
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var numeric: held.Numeric = try .init(gpa, symbolic, 1);
    defer numeric.deinit(gpa);
    const plane = try gpa.alloc(f64, pattern.slotCount());
    defer gpa.free(plane);
    grid.stamp(10, 1, 0, 1, plane);
    const ones = try gpa.alloc(f64, n);
    defer gpa.free(ones);
    @memset(ones, 1);
    const rhs = try gpa.alloc(f64, n);
    defer gpa.free(rhs);
    @memset(rhs, 1e60);
    const values: system.Values = .{ .jacobian = plane, .jacobian_step = plane, .weights = &.{10}, .iterate = ones, .passive = grid.passive() };
    _ = try held.factor(symbolic, &numeric, values, .{}, gpa, &pool, .w1);
    try held.solve(symbolic, &numeric, rhs, gpa, &pool, .w1);
    try testing.expectEqual(@as(u64, 1), numeric.totals().fallbacks);
    try testing.expect(!numeric.singular[0]);
    const right = try gpa.alloc(f64, n);
    defer gpa.free(right);
    @memset(right, 1e60);
    try testing.expect(try residual(gpa, pattern, plane, rhs, right) < 1e-10);
    @memset(plane, 0);
    @memset(rhs, 1);
    _ = try held.factor(symbolic, &numeric, values, .{}, gpa, &pool, .w1);
    try held.solve(symbolic, &numeric, rhs, gpa, &pool, .w1);
    try testing.expect(numeric.singular[0]);
    try testing.expect(std.math.isNan(rhs[0]));
}

test "nodes that hold on to the rest by less than f32 sees are solved exactly" {
    // Oracle: by hand. Two nodes joined by 15 S, each with `held_by` to ground and the same current in: both rise
    // by the current over `held_by`, half a volt. With 1e-6 S, 7e-8 of the diagonal, the iteration's numbers round that hold
    // away: the solve said solved at 0.554 V. With 1e-3 S it is seen and stays with the held factor.
    const gpa = testing.allocator;
    var built = try core.pattern.build(gpa, 2, &.{ .from(0), .from(1), .from(0), .from(1) }, &.{ .from(0), .from(0), .from(1), .from(1) });
    defer built.deinit(gpa);
    var factors: sparse_lu.Symbolic = try .init(gpa, built.pattern, .minimum_degree);
    defer factors.deinit(gpa);
    var structure = (try Structure.init(gpa, built.pattern, factors.column_of_step)).?;
    defer structure.deinit();
    const symbolic: held.Symbolic = .{ .structure = &structure, .exact = .{ .symbolic = &factors } };
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    for ([_]f64{ 1e-6, 1e-3 }, [_]u64{ 1, 0 }) |held_by, exactly| {
        const plane = [4]f64{ 15 + held_by, -15, -15, 15 + held_by };
        const Same = struct {
            fn fill(context: *const anyopaque, _: Allocator, _: *exec.Pool, _: usize, _: f64, out: []f64) Allocator.Error!void {
                @memcpy(out, @as(*const [4]f64, @ptrCast(@alignCast(context))));
            }
        };
        var numeric: held.Numeric = try .init(gpa, symbolic, 1);
        defer numeric.deinit(gpa);
        var rhs: [2]f64 = @splat(0.5 * held_by);
        const values: system.Values = .{ .jacobian = &plane, .jacobian_step = &plane, .weights = &.{1}, .iterate = &.{ 1, 1 }, .passive = .{ .context = &plane, .fill = Same.fill } };
        _ = try held.factor(symbolic, &numeric, values, .{}, gpa, &pool, .w1);
        try held.solve(symbolic, &numeric, &rhs, gpa, &pool, .w1);
        for (rhs) |rise| try testing.expectApproxEqRel(0.5, rise, 1e-4);
        try testing.expectEqual(exactly, numeric.totals().chosen_exact);
    }
}
