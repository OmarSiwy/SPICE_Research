//! Suite: a pivot under `pivtol` (docs/DECISIONS.md K26). Matrices that are
//! singular, islands of a thousand resistors with no path to ground at
//! conductances from 1e-15 to 1e6 S, alike and mixed, and loops of sources,
//! must stay so wherever the factor under `pivtol` refuses them; matrices
//! with rows of tiny conductances, as a floating transistor body's, must be
//! solved as if those rows were not tiny, alike by the sparse and the dense
//! factor, alone and beside other lanes, and name what was taken.
//! Cites: the graph Laplacian's null vector; docs/DECISIONS.md K26.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const solver = @import("solver");
const run = @import("run");
const sparse_lu = solver.linear.sparse_lu;
const dense_lu = solver.linear.dense_lu;
const direct = solver.linear.direct;
const laneIndex = core.lanes.laneIndex;
const ground = core.circuit.ground;

/// SPICE's own.
const thresholds: sparse_lu.Pivoting = .of(.{});

/// How an island's nodes hang together.
const Shape = enum { chain, tree, mesh };

/// A matrix by its entries, in any order, as stamps add up.
const Stamps = struct {
    n: u32,
    rows: std.ArrayList(core.UnknownId) = .empty,
    columns: std.ArrayList(core.UnknownId) = .empty,
    values: std.ArrayList(f64) = .empty,

    fn deinit(stamps: *Stamps, gpa: Allocator) void {
        stamps.rows.deinit(gpa);
        stamps.columns.deinit(gpa);
        stamps.values.deinit(gpa);
    }

    fn add(stamps: *Stamps, gpa: Allocator, row: usize, column: usize, value: f64) !void {
        try stamps.rows.append(gpa, .from(row));
        try stamps.columns.append(gpa, .from(column));
        try stamps.values.append(gpa, value);
    }

    fn resistor(stamps: *Stamps, gpa: Allocator, a: usize, b: usize, siemens: f64) !void {
        try stamps.add(gpa, a, a, siemens);
        try stamps.add(gpa, b, b, siemens);
        try stamps.add(gpa, a, b, -siemens);
        try stamps.add(gpa, b, a, -siemens);
    }
};

/// A matrix on its pattern.
const Matrix = struct {
    assembly: core.pattern.Assembly,
    values: []f64,

    fn init(gpa: Allocator, stamps: *Stamps) !Matrix {
        var assembly = try core.pattern.build(gpa, stamps.n, stamps.rows.items, stamps.columns.items);
        errdefer assembly.deinit(gpa);
        const pattern = assembly.pattern;
        const values = try gpa.alloc(f64, pattern.slotCount());
        @memset(values, 0);
        for (stamps.rows.items, stamps.columns.items, stamps.values.items) |row, column, value| {
            for (pattern.column_starts[column.index()]..pattern.column_starts[column.index() + 1]) |slot| {
                if (pattern.row_of[slot] == row) values[slot] += value;
            }
        }
        return .{ .assembly = assembly, .values = values };
    }

    fn deinit(matrix: *Matrix, gpa: Allocator) void {
        matrix.assembly.deinit(gpa);
        gpa.free(matrix.values);
    }
};

/// What the factor said of a matrix: with `pivtol` and nothing else, as
/// before, and now.
const Verdict = struct { before: bool, now: bool };

// ---- private ----

/// Whether each factor calls `matrix` singular.
fn judge(gpa: Allocator, matrix: Matrix) !Verdict {
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var symbolic: sparse_lu.Symbolic = try .init(gpa, matrix.assembly.pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    var numeric: sparse_lu.Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    _ = try sparse_lu.factor(&symbolic, &numeric, matrix.values, thresholds, gpa, &pool, .w1);
    return .{ .before = numeric.singular[0] or numeric.small_unknown[0] != solver.linear.digits.none, .now = numeric.singular[0] };
}

/// An island of `n` nodes that no resistor ties to ground, its conductances
/// ten to a power drawn between `low` and `high`.
fn island(gpa: Allocator, random: std.Random, shape: Shape, n: u32, low: f64, high: f64) !Stamps {
    var stamps: Stamps = .{ .n = n };
    errdefer stamps.deinit(gpa);
    const side = std.math.sqrt(n);
    for (1..n) |node| {
        const siemens = [2]f64{ std.math.pow(f64, 10, low + (high - low) * random.float(f64)), std.math.pow(f64, 10, low + (high - low) * random.float(f64)) };
        switch (shape) {
            .chain => try stamps.resistor(gpa, node - 1, node, siemens[0]),
            .tree => try stamps.resistor(gpa, random.uintLessThan(usize, node), node, siemens[0]),
            .mesh => {
                if (node % side != 0) try stamps.resistor(gpa, node - 1, node, siemens[0]);
                if (node >= side) try stamps.resistor(gpa, node - side, node, siemens[1]);
            },
        }
    }
    return stamps;
}

// ---- tests ----

test "an island of a thousand resistors with no path to ground stays singular wherever pivtol refused it, at every conductance" {
    // Oracle: the null vector of ones: no such matrix has an inverse, whatever rounding
    // leaves of its last pivot. Alike conductances at every decade from 1e-15 to 1e6 S, and
    // mixes of three to twenty decades, as a chain, a tree and a mesh. `pivtol` alone lets
    // some through already, whose rounding is above it; no more may.
    const gpa = testing.allocator;
    var generator: std.Random.DefaultPrng = .init(26);
    const random = generator.random();
    var refused: u32 = 0;
    for ([_]Shape{ .chain, .tree, .mesh }) |shape| {
        for (0..60) |round| {
            const low: f64 = if (round < 22) @as(f64, @floatFromInt(round)) - 15 else -15 + 12 * random.float(f64);
            const high = if (round < 22) low + 0.5 else @min(6, low + 3 + 17 * random.float(f64));
            var stamps = try island(gpa, random, shape, 1024, low, high);
            defer stamps.deinit(gpa);
            var matrix: Matrix = try .init(gpa, &stamps);
            defer matrix.deinit(gpa);
            const verdict = try judge(gpa, matrix);
            errdefer std.debug.print("{t}, 1e{d:.1} to 1e{d:.1} S\n", .{ shape, low, high });
            try testing.expectEqual(verdict.before, verdict.now);
            refused += @intFromBool(verdict.now);
        }
    }
    try testing.expect(refused > 100); // 115 of the 180: at large conductances rounding alone passes `pivtol`, as it always did
}

test "an island tied to a grounded circuit by nothing, a loop of sources and a node nothing holds stay singular" {
    // Oracle: by hand. Two ideal sources in parallel have two equal rows; a loop of three
    // between nodes has rows that add up to zero; a node between two current sources, or
    // between capacitors at DC, has a row of zeros.
    const gpa = testing.allocator;
    var generator: std.Random.DefaultPrng = .init(3);
    const random = generator.random();
    for (0..5) |kind| for ([_]f64{ 1e-15, 1e-12, 1e-6, 1, 1e6 }) |siemens| {
        var stamps: Stamps = .{ .n = 9 };
        defer stamps.deinit(gpa);
        // Four nodes, each tied to ground.
        for (0..4) |node| {
            try stamps.add(gpa, node, node, siemens * (1 + random.float(f64)));
            try stamps.resistor(gpa, node, (node + 1) % 4, siemens * (1 + random.float(f64)));
        }
        const ends: []const [2]usize = switch (kind) {
            0 => &.{ .{ 0, 1 }, .{ 0, 1 } },
            1 => &.{ .{ 0, 1 }, .{ 1, 2 }, .{ 2, 0 } },
            2, 3, 4 => &.{},
            else => unreachable,
        };
        for (ends, 4..) |pair, branch| {
            try stamps.add(gpa, branch, pair[0], 1);
            try stamps.add(gpa, branch, pair[1], -1);
            try stamps.add(gpa, pair[0], branch, 1);
            try stamps.add(gpa, pair[1], branch, -1);
        }
        for (4 + ends.len..9) |node| switch (kind) {
            // Five nodes on a ring of their own.
            2 => try stamps.resistor(gpa, node, if (node == 8) 4 else node + 1, siemens * (1 + random.float(f64))),
            // The same, eleven decades under the rest.
            3 => try stamps.resistor(gpa, node, if (node == 8) 4 else node + 1, 1e-11 * siemens * (1 + random.float(f64))),
            // Entries, and nothing in them.
            4 => try stamps.resistor(gpa, node, if (node == 8) 0 else node + 1, 0),
            else => try stamps.add(gpa, node, node, siemens),
        };
        var matrix: Matrix = try .init(gpa, &stamps);
        defer matrix.deinit(gpa);
        const verdict = try judge(gpa, matrix);
        errdefer std.debug.print("kind {d} at {e} S: before {}, now {}\n", .{ kind, siemens, verdict.before, verdict.now });
        try testing.expectEqual(verdict.before, verdict.now);
    };
}

test "rows of tiny conductances are solved as if they were not tiny, by both factors, in every lane, and named" {
    // Oracle: the same system with those rows, right-hand side and all, multiplied back up:
    // the same solution by a factor that has every pivot above `pivtol`. Lanes 1, 2 and 5 have
    // such rows; the others must have the bits of the batch where no lane has any.
    const gpa = testing.allocator;
    var generator: std.Random.DefaultPrng = .init(7);
    const random = generator.random();
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    const n = 40;
    const lanes = 6;
    var stamps: Stamps = .{ .n = n };
    defer stamps.deinit(gpa);
    for (0..n) |node| {
        try stamps.add(gpa, node, node, 1e-3);
        try stamps.resistor(gpa, node, (node + 1) % n, 1e-3 * (1 + random.float(f64)));
        try stamps.resistor(gpa, node, (7 * node + 3) % n, 1e-4 * (1 + random.float(f64)));
    }
    var matrix: Matrix = try .init(gpa, &stamps);
    defer matrix.deinit(gpa);
    const pattern = matrix.assembly.pattern;
    const slots = pattern.slotCount();
    var symbolic: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    var dense: dense_lu.Symbolic = try .init(gpa, pattern);
    defer dense.deinit(gpa);
    const memory = try gpa.alloc(f64, 2 * (slots + n) * lanes);
    defer gpa.free(memory);
    var rest = memory;
    const plain = core.take(&rest, slots * lanes);
    const scaled = core.take(&rest, slots * lanes);
    const want = core.take(&rest, n * lanes);
    const got = core.take(&rest, n * lanes);
    for ([_]direct.Symbolic{ .{ .member = .{ .sparse_lu = .{ .symbolic = &symbolic } } }, .{ .member = .{ .dense_lu = &dense } } }) |member| {
        var reference: direct.Numeric = try .init(gpa, member, lanes);
        defer reference.deinit(gpa);
        var numeric: direct.Numeric = try .init(gpa, member, lanes);
        defer numeric.deinit(gpa);
        // Newton's iterations: the values move, the pivots stay; in round 3 the rows are large again.
        for (0..5) |round| {
            const small: []const usize = if (round == 3) &.{} else &.{ 1, 2, 5 };
            for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                for (0..lanes) |lane| {
                    const value = matrix.values[slot] * (1 + 0.01 * @as(f64, @floatFromInt(round + lane)) * random.float(f64));
                    plain[laneIndex(slot, lane, lanes)] = value;
                    scaled[laneIndex(slot, lane, lanes)] = value * scaleOf(small, lane, row);
                }
            };
            for (0..n) |row| for (0..lanes) |lane| {
                const current = 1e-3 * random.float(f64);
                want[laneIndex(row, lane, lanes)] = current;
                got[laneIndex(row, lane, lanes)] = current * scaleOf(small, lane, row);
            };
            _ = try direct.factor(member, &reference, .{ .jacobian = plain, .jacobian_step = plain }, .{}, gpa, &pool, .w4);
            _ = try direct.factor(member, &numeric, .{ .jacobian = scaled, .jacobian_step = scaled }, .{}, gpa, &pool, .w4);
            try direct.solve(member, &reference, want, gpa, &pool, .w4);
            try direct.solve(member, &numeric, got, gpa, &pool, .w4);
            for (0..lanes) |lane| {
                errdefer std.debug.print("{t}, round {d}, lane {d}\n", .{ member.member, round, lane });
                try testing.expect(!numeric.singular()[lane]);
                const has = std.mem.findScalar(usize, &.{ 1, 2, 5 }, lane) != null;
                if (has) try testing.expect(numeric.smallPivot(member, lane) != null) else try testing.expectEqual(null, numeric.smallPivot(member, lane));
                for (0..n) |row| {
                    const at = laneIndex(row, lane, lanes);
                    if (has) try testing.expectApproxEqRel(want[at], got[at], 1e-9) else try testing.expectEqual(@as(u64, @bitCast(want[at])), @as(u64, @bitCast(got[at])));
                }
            }
        }
    }
}

/// Rows 11 and 30 of the lanes `small`: 1e-14 and 1e-18 of what they were.
fn scaleOf(small: []const usize, lane: usize, row: usize) f64 {
    if (std.mem.findScalar(usize, small, lane) == null) return 1;
    return if (row == 11) 1e-14 else if (row == 30) 1e-18 else 1;
}

test "a floating node, an island of a thousand resistors and two sources in a loop have no operating point, but where capacitors hold the first two" {
    // Oracle: a constant may be added to every voltage of the first two, and the third contradicts
    // itself. Capacitors of one size at both ends, uncharged to begin with, hold one charge:
    // their voltages add up to the source's whatever the resistors, and are equal where those
    // carry more than SPICE's 1 pA (C13).
    const gpa = testing.allocator;
    for (0..3) |kind| for ([_]bool{ false, true }) |held| for ([_]f64{ 1e-3, 1, 1e3, 1e9, 1e13 }) |ohms| {
        errdefer std.debug.print("kind {d}, held {}, at {e} ohm\n", .{ kind, held, ohms });
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const size: u32 = if (kind == 1) 1000 else 1;
        var b: core.circuit.Builder = try .init(arena.allocator(), .{ .nodes = 1 + size, .name_bytes = 8 * (1 + size), .voltage_sources = 2, .resistors = size, .capacitors = 2 });
        const in = b.node("in");
        b.voltageSource(in, ground, 1);
        if (kind == 2) b.voltageSource(in, ground, 2);
        var last = in;
        for (0..size) |k| {
            var label: [8]u8 = undefined;
            const node = b.node(try std.fmt.bufPrint(&label, "n{d}", .{k}));
            if (k > 0) b.resistor(last, node, ohms) else if (held) b.capacitor(in, node, 1e-12);
            if (kind == 2) b.resistor(node, ground, ohms);
            last = node;
        }
        if (held) b.capacitor(last, ground, 1e-12);
        var circuit = try b.finish();
        defer circuit.deinit();
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &circuit, .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }}, .parameters = .{ .op = &.{.{}} }, .machine = &.{ .host = .{ .name = "test host" } } });
        try testing.expectEqual(kind < 2 and held, report.statuses[0] == .complete);
        try testing.expectEqual(if (kind < 2) size else 0, report.adrift.len);
        if (kind == 2 or !held) continue;
        const ends = [2]f64{ report.results[0].data[1], report.results[0].data[size] };
        try testing.expectApproxEqAbs(1, ends[0] + ends[1], 1e-7);
        if (ohms <= 1e3) for (ends) |volts| try testing.expectApproxEqAbs(0.5, volts, 1e-7);
    };
}
