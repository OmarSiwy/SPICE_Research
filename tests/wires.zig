//! Suite: the sums of wires in a system's rows (`technique.Wires`): which nodes are one, against a count by hand, and a system with them against the plain one,
//! whose rows are added up here where nothing is lost by it.
//! Cites: docs/DECISIONS.md C27.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const exec = @import("exec");
const assembly = @import("assembly");
const technique = @import("technique");
const sparse_lu = @import("sparse_lu");
const frontend = @import("frontend");
const laneIndex = core.lanes.laneIndex;
const Wires = technique.Wires;

// ---- private ----

/// What is asked of a circuit made from `cards`: `body(circuit, layout, pool, site, ...)`.
fn with(cards: []const u8, arguments: anytype, comptime body: anytype) !void {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{s}\n", .{note.text});
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", cards);
    defer deck.deinit();
    var job = try deck.build(gpa, &pool, &notes, &.{ .host = .{ .name = "fixture" } }, .{});
    defer job.deinit();
    const circuit = &job.built.circuit;
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    layout.dropBlocks();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    try body(arena.allocator(), circuit, &layout, &pool, @as(assembly.Site, .{ .io = testing.io, .ledger = null, .worker = 0, .query = .from(0) }), arguments);
}

fn nodeOf(circuit: *const core.circuit.Circuit, name: []const u8) !u32 {
    return for (0..circuit.nodeCount()) |node| {
        if (std.mem.eql(u8, circuit.nodeName(.from(node)), name)) break @intCast(node);
    } else error.NoNode;
}

// ---- tests ----

test "wires are what resistors, sources and closed channels hold together, one inside another, and what is held well is none" {
    // Oracle: by hand. a and b are on 1 micro-ohm and c and d on 10, which 1 megohm joins: 1e-6 S of 1e6 and of 1e5; together they hang on 1e-15 S. e and f are on 1 ohm and held by
    // 1 kilohm, a thousandth, which is none. g hangs on a source of volts from h, which 1 petaohm holds. k has a capacitor alone.
    const Want = struct { nodes: []const []const u8 };
    try with("nested\nv1 v 0 1\nr1 a b 1u\nr2 c d 10u\nr3 b c 1meg\nr4 d 0 1e15\nr5 e f 1\nr6 f v 1k\nv2 g h 1\nr7 h 0 1e15\nc1 k 0 1p\n.op\n", @as([]const Want, &.{
        .{ .nodes = &.{ "a", "b" } }, .{ .nodes = &.{ "c", "d" } }, .{ .nodes = &.{ "a", "b", "c", "d" } }, .{ .nodes = &.{ "g", "h" } }, .{ .nodes = &.{"k"} },
    }), struct {
        fn ask(arena: std.mem.Allocator, circuit: *const core.circuit.Circuit, layout: *assembly.Layout, pool: *exec.Pool, site: assembly.Site, want: []const Want) !void {
            const wires: Wires = try .of(arena, testing.allocator, circuit, layout.*, pool, .w4, site, .{});
            // Of the two wires inside the larger one gives that its row.
            try testing.expectEqual(want.len - 1, wires.list.len);
            var found: usize = 0;
            for (want) |one| for (wires.list) |wire| {
                if (wire.count != one.nodes.len) continue;
                for (one.nodes) |name| {
                    if (!wires.isOn(wire, try nodeOf(circuit, name))) break;
                } else found += 1;
            };
            try testing.expectEqual(wires.list.len, found);
            for (wires.list, 0..) |wire, index| try testing.expectEqual(index, wires.wire_of[wire.row]);
            // In a transient by steps of 1 ns the capacitor is no weak hold, and a source no resistor.
            const stepped: Wires = try .of(arena, testing.allocator, circuit, layout.*, pool, .w4, site, .{ .per_second = 1e9 });
            try testing.expectEqual(2, stepped.list.len);
        }
    }.ask);
}

test "the row of a wire is the sum of its nodes' rows, currents, charges and slopes, and every other row is its own to the bit" {
    // Oracle: the plain system at the same drawn volts, its rows added up. The wires here hang on micro- and nanosiemens, so what that loses lies under what is asked; a transistor has
    // its gate's resistance, its inner gate and two of its terminals on wires, where only the sum of its currents is anybody's.
    const cards = "sums\nv1 v 0 1\nr1 w0 w1 1u\nr2 w1 w2 3\nl1 w2 w3 1n\ne1 w3 w4 v 0 0.5\nr3 w4 v 100meg\nc1 w0 0 1p\nc2 w1 w4 2p\nc3 w2 u0 3p\n" ++
        "m1 o w3 u0 0 n w=2u l=0.1u\nm2 w1 v w4 0 n w=1u l=0.1u\nr4 u0 u1 2u\nr5 u1 0 1g\nr6 v o 10k\ng1 0 u1 w0 o 1n\nd1 u0 o d\n" ++
        ".model n nmos(level=54 version=4.8 rgatemod=2 rshg=0.1)\n.model d d(is=1e-14 rs=10)\n.op\n";
    try with(cards, {}, struct {
        fn ask(arena: std.mem.Allocator, circuit: *const core.circuit.Circuit, layout: *assembly.Layout, pool: *exec.Pool, site: assembly.Site, _: void) !void {
            const wires = try arena.create(Wires);
            wires.* = try .of(arena, testing.allocator, circuit, layout.*, pool, .w4, site, .{});
            try testing.expect(wires.list.len >= 2);
            const lanes = 3;
            const n: usize = circuit.unknown_count;
            var systems: [2]technique.System = .{ try technique.unknowns(testing.allocator, circuit, layout.*), undefined };
            defer systems[0].deinit();
            layout.share_cell_count = @intCast(wires.shares.len);
            systems[1] = try technique.summedUnknowns(testing.allocator, circuit, layout.*, wires);
            defer systems[1].deinit();
            var planes: [2]technique.Planes = undefined;
            const x = try arena.alloc(f64, (n + 1) * lanes);
            @memset(x, 0);
            var stage: assembly.Stage = try .init(arena, circuit, layout.*, lanes, .none);
            assembly.linearize(.step_size, circuit, layout.*, &stage, x, pool, .w4, site);
            const volts = try arena.alloc(f64, circuit.voltage_sources.volts.len * lanes);
            @memset(volts, 1);
            for (x[0 .. n * lanes], 0..) |*value, at| value.* = assembly.drawn.fractionOf(at);
            assembly.seedLimits(circuit, layout.*, &stage, x, pool);
            assembly.linearize(.iteration, circuit, layout.*, &stage, x, pool, .w4, site);
            const weights = [lanes]f64{ 1e6, 1e9, 3e11 };
            const history = try arena.alloc(f64, n * lanes);
            @memset(history, 0);
            const charges = [2][]f64{ try arena.alloc(f64, n * lanes), try arena.alloc(f64, n * lanes) };
            for (&systems, &planes, charges) |*system, *own, charge| {
                own.* = try .init(arena, system, lanes);
                technique.stampLinear(system, circuit, stage, own, volts, pool, .w4, site);
                const step = try arena.alloc(f64, own.jacobian.len);
                technique.stampCompanion(system, own, &weights, step, pool, .w4);
                technique.capacitance(system, &stage, own, pool, .w4);
                technique.charges(system, &stage, own, x[0 .. n * lanes], charge, pool, .w4);
                technique.assembleTransient(system, &stage, own, x[0 .. n * lanes], .{ .weights = &weights, .jacobian_step = step, .history = history }, pool, .w4, site);
            }
            // As dense tables: a row's currents and charges, then its slopes and capacitances by every column.
            const width = 2 + 2 * n;
            const tables = [2][]f64{ try arena.alloc(f64, n * width), try arena.alloc(f64, n * width) };
            for (0..lanes) |lane| {
                for (&systems, &planes, charges, tables) |*system, *own, charge, table| {
                    @memset(table, 0);
                    for (0..n) |row| table[row * width ..][0..2].* = .{ own.residual[laneIndex(row, lane, lanes)], charge[laneIndex(row, lane, lanes)] };
                    for ([_]core.pattern.Pattern{ system.conductance.pattern, system.capacitance.pattern }, [_][]const f64{ own.jacobian, own.capacitance }, 0..) |pattern, values, which| {
                        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                            table[pattern.row_of[slot].index() * width + 2 + which * n + column] = values[laneIndex(slot, lane, lanes)];
                        };
                    }
                }
                for (0..n) |row| for (0..width) |column| {
                    errdefer std.debug.print("row {d}, column {d}, lane {d}\n", .{ row, column, lane });
                    const got = tables[1][row * width + column];
                    if (wires.wire_of[row] == std.math.maxInt(u32)) {
                        try testing.expectEqual(@as(u64, @bitCast(tables[0][row * width + column] + 0)), @as(u64, @bitCast(got + 0)));
                        continue;
                    }
                    const wire = wires.list[wires.wire_of[row]];
                    var sum: f64 = 0;
                    var size: f64 = 0;
                    for (wires.order[wire.first..][0..wire.count]) |node| {
                        sum += tables[0][node * width + column];
                        size += @abs(tables[0][node * width + column]);
                    }
                    try testing.expect(@abs(sum - got) <= 1e-11 * size);
                };
            }
        }
    }.ask);
}

test "what solves the transposed system with wires is the circuit's own adjoint once it is spread" {
    // Oracle: the plain system's, whose wires hang on enough here to leave it five digits.
    try with("adjoint\nv1 v 0 1\nr1 w0 w1 0.1\nr2 w1 w2 20\nr3 w2 v 100meg\nr4 u0 u1 0.1\nr5 u1 w0 10g\nr6 u1 0 10g\n.op\n", {}, struct {
        fn ask(arena: std.mem.Allocator, circuit: *const core.circuit.Circuit, layout: *assembly.Layout, pool: *exec.Pool, site: assembly.Site, _: void) !void {
            const wires = try arena.create(Wires);
            wires.* = try .of(arena, testing.allocator, circuit, layout.*, pool, .w4, site, .{});
            try testing.expectEqual(2, wires.list.len);
            const n: usize = circuit.unknown_count;
            const x = try arena.alloc(f64, n + 1);
            @memset(x, 0);
            var adjoints: [2][]f64 = undefined;
            for (&adjoints, [_]bool{ false, true }) |*adjoint, is_summed| {
                layout.share_cell_count = if (is_summed) @intCast(wires.shares.len) else 0;
                var system = if (is_summed) try technique.summedUnknowns(testing.allocator, circuit, layout.*, wires) else try technique.unknowns(testing.allocator, circuit, layout.*);
                defer system.deinit();
                var stage: assembly.Stage = try .init(arena, circuit, layout.*, 1, .none);
                var planes: technique.Planes = try .init(arena, &system, 1);
                assembly.linearize(.step_size, circuit, layout.*, &stage, x, pool, .w4, site);
                technique.stampLinear(&system, circuit, stage, &planes, &.{1}, pool, .w4, site);
                technique.assemble(&system, stage, &planes, x[0..n], pool, .w4, site);
                var symbolic: sparse_lu.Symbolic = try .init(testing.allocator, system.conductance.pattern, .minimum_degree);
                defer symbolic.deinit(testing.allocator);
                var numeric: sparse_lu.Numeric = try .init(testing.allocator, 1);
                defer numeric.deinit(testing.allocator);
                _ = try sparse_lu.factor(&symbolic, &numeric, planes.jacobian, .of(.{}), testing.allocator, pool, .w4);
                adjoint.* = try arena.alloc(f64, n);
                @memset(adjoint.*, 0);
                adjoint.*[try nodeOf(circuit, "u0")] = 1;
                sparse_lu.solveTransposed(&numeric, adjoint.*, pool, .w4);
                if (is_summed) wires.spread(adjoint.*, 1);
            }
            // By hand as well: a current into the far wire meets 10 G to ground beside 10.1 G.
            try testing.expectApproxEqRel(5.025e9, adjoints[1][try nodeOf(circuit, "u1")], 1e-4);
            for (adjoints[0], adjoints[1]) |want, got| try testing.expectApproxEqRel(want, got, 1e-4);
        }
    }.ask);
}
