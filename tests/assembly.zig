//! Suite: the device stage on the shared example. The circuit and an
//! unknown plane in; the staged outputs and the pulled planes checked out:
//! against the research collection's operating point, against a naive
//! scatter in contribution order, across worker counts, widths and lanes,
//! and through the ledger's counts.
//! Cites: build brief 4.10 (the oracle table) and 4.11 ("Counts are
//! deterministic and are tests"); circuit-sim-by-hand `00-shared-example.md`
//! sections 3, 4 and 7, through `fixtures/devices.zon`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const assembly = @import("assembly");
const shared_example = @import("shared_example.zig");
const contract = device.contract;
const Circuit = core.circuit.Circuit;
const UnknownId = core.UnknownId;
const Nodes = shared_example.Nodes;
/// The collection's operating point and the planes there, from `fixtures/generate.py`.
const fixture: Fixture = @import("fixtures/devices.zon");

/// The part of `fixtures/devices.zon` this suite reads.
const Fixture = struct {
    source: []const u8,
    models_sha256: []const u8,
    cases: []const struct {
        kind: device.Kind,
        label: []const u8,
        card: []const f64,
        inputs: []const f64,
        outputs: []const f64,
        noise: []const f64,
    },
    circuit: struct { x: [4]f64, f: [4]f64, q: [4]f64, g: [16]f64, c: [16]f64 },
};

/// One staged output entering a destination: the planes of a naive scatter.
const Contribution = struct { row: UnknownId, column: UnknownId, source: device.staging.Term };

/// Dense planes over the circuit's unknowns, accumulated in contribution order.
const Dense = struct {
    n: usize,
    f: []f64,
    q: []f64,
    g: []f64,
    c: []f64,

    fn init(gpa: Allocator, n: usize) !Dense {
        const memory = try gpa.alloc(f64, 2 * n + 2 * n * n);
        @memset(memory, 0);
        return .{ .n = n, .f = memory[0..n], .q = memory[n .. 2 * n], .g = memory[2 * n ..][0 .. n * n], .c = memory[2 * n + n * n ..] };
    }

    fn deinit(dense: *Dense, gpa: Allocator) void {
        gpa.free(dense.f.ptr[0 .. 2 * dense.n + 2 * dense.n * dense.n]);
    }
};

/// The device stage of one run: the circuit, its layout, its planes and a ledger.
const Run = struct {
    circuit: Circuit,
    layout: assembly.Layout,
    stage: assembly.Stage,
    ledger: probe.Ledger,
    x: []f64,

    /// Builds `which` and an unknown plane of `lane_count` lanes, every
    /// lane at the collection's operating point for the reference circuit,
    /// and at a fixed bias for the floating one.
    fn init(gpa: Allocator, which: Which, lane_count: u32) !Run {
        var circuit = switch (which) {
            .reference => try shared_example.build(gpa, .reference),
            .floating => try buildFloating(gpa),
        };
        errdefer circuit.deinit();
        var layout: assembly.Layout = try .init(gpa, &circuit);
        errdefer layout.deinit(gpa);
        var stage: assembly.Stage = try .init(gpa, &circuit, layout, lane_count, .none);
        errdefer stage.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 1);
        errdefer ledger.deinit(gpa);
        const x = try gpa.alloc(f64, @as(usize, layout.entry_count) * lane_count);
        @memset(x, 0);
        var run: Run = .{ .circuit = circuit, .layout = layout, .stage = stage, .ledger = ledger, .x = x };
        for (0..lane_count) |lane| switch (which) {
            .reference => run.setOperatingPoint(lane),
            .floating => for (0..circuit.unknown_count) |unknown| {
                x[laneIndex(unknown, lane, lane_count)] = 0.35 + 0.125 * @as(f64, @floatFromInt(unknown));
            },
        };
        return run;
    }

    fn deinit(run: *Run, gpa: Allocator) void {
        gpa.free(run.x);
        run.ledger.deinit(gpa);
        run.stage.deinit(gpa);
        run.layout.deinit(gpa);
        run.circuit.deinit();
    }

    /// Writes the collection's operating point into lane `lane`: the two
    /// sources' nodes, then `x = [v_d, v_e, v_o, i_L]`.
    fn setOperatingPoint(run: *Run, lane: usize) void {
        const lanes = run.stage.lane_count;
        run.x[laneIndex(Nodes.vdd.index(), lane, lanes)] = 5.0;
        run.x[laneIndex(Nodes.g.index(), lane, lanes)] = 1.0;
        for (reduced(run.circuit), fixture.circuit.x) |unknown, value| run.x[laneIndex(unknown, lane, lanes)] = value;
    }

    fn site(run: *Run) assembly.Site {
        return .{ .io = testing.io, .ledger = &run.ledger, .worker = 0, .query = .from(0) };
    }
};

/// The circuits the suite runs: the shared example, and one whose charge
/// sites are stamped on two nodes.
const Which = enum { reference, floating };

// ---- private ----

/// A circuit with a floating CNL, so a charge site's minus stamp lands on
/// a node and the pull map holds negated terms. The shared example has
/// none: C1 sits on ground.
fn buildFloating(gpa: Allocator) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .batches = 3 });
    errdefer b.deinit();
    const p = b.node("");
    const n = b.node("");
    const c1 = try device.card(&b, .cnl, .{ .a = 0.1 }, 2);
    c1.instance(&b, .{ p, n }, .{ .c0 = 1e-9 });
    c1.instance(&b, .{ n, core.circuit.ground }, .{ .c0 = 2e-9 });
    const q1 = try device.card(&b, .em1, .{}, 1);
    q1.instance(&b, .{ p, n, core.circuit.ground }, .{});
    const l1 = try device.card(&b, .lrs, .{}, 1);
    l1.instance(&b, .{ p, n }, .{ .l = 1e-6, .rs = 2 });
    return b.finish();
}

/// The unknowns of the collection's reduced system, `[v_d, v_e, v_o, i_L]`,
/// as unknowns of the circuit. The inductor current is the internal
/// unknown of the one LRS batch.
fn reduced(circuit: Circuit) [4]u32 {
    for (circuit.batches) |batch| {
        if (device.kindOf(batch) == .lrs) return .{ Nodes.d.index(), Nodes.e.index(), Nodes.out.index(), batch.internal(0, 0).index() };
    }
    unreachable;
}

/// The unknown of row or column `unknown` of `instance`: a terminal's node
/// or an internal unknown. Written from the circuit's own accessors, not
/// from the layout's gather tape.
fn unknownOf(batch: core.circuit.Batch, unknown: u8, instance: u32) UnknownId {
    if (unknown < batch.terminal_count) return Circuit.unknownOf(batch.terminal(unknown)[instance]);
    return batch.internal(unknown - batch.terminal_count, instance);
}

/// Every contribution of every staged `linearize` output to plane `plane`,
/// in batch, output and instance order, with a charge site's stamps applied.
fn contributions(gpa: Allocator, circuit: Circuit, layout: assembly.Layout, comptime plane: contract.Plane) ![]Contribution {
    var list: std.ArrayList(Contribution) = .empty;
    errdefer list.deinit(gpa);
    for (circuit.batches, 0..) |batch, batch_index| switch (device.handWrittenOf(device.kindOf(batch)).?) {
        inline else => |kind| {
            const D = device.Device(kind);
            inline for (comptime contract.outputs(D, .linearize), 0..) |output, index| {
                if (comptime output.plane != plane) continue;
                for (0..batch.instance_count) |at| {
                    const instance: u32 = @intCast(at);
                    const source: device.staging.Term = .{ .cell = @intCast(layout.cell(.from(batch_index), index, instance)) };
                    const column: UnknownId = switch (plane) {
                        .g, .c => unknownOf(batch, output.column, instance),
                        .f, .q => .from(0),
                    };
                    switch (plane) {
                        .f, .g => try list.append(gpa, .{
                            .row = unknownOf(batch, output.row, instance),
                            .column = column,
                            .source = source,
                        }),
                        .q, .c => inline for (D.q_stamps) |stamp| {
                            if (stamp.site == output.row) try list.append(gpa, .{
                                .row = unknownOf(batch, @backingInt(stamp.row), instance),
                                .column = column,
                                .source = .{ .cell = source.cell, .negate = stamp.sign == .minus },
                            });
                        },
                    }
                }
            }
        },
    };
    return list.toOwnedSlice(gpa);
}

/// Adds the staged outputs into dense planes, one contribution at a time.
fn scatter(gpa: Allocator, run: *const Run, lane: usize) !Dense {
    var dense: Dense = try .init(gpa, run.circuit.unknown_count);
    errdefer dense.deinit(gpa);
    inline for (.{ contract.Plane.f, contract.Plane.q, contract.Plane.g, contract.Plane.c }) |plane| {
        const list = try contributions(gpa, run.circuit, run.layout, plane);
        defer gpa.free(list);
        for (list) |entry| {
            if (entry.row == .none or entry.column == .none) continue;
            const staged = run.stage.cells[@as(usize, entry.source.cell) * run.stage.lane_count + lane];
            const value = if (entry.source.negate) -staged else staged;
            switch (plane) {
                .f => dense.f[entry.row.index()] += value,
                .q => dense.q[entry.row.index()] += value,
                .g => dense.g[entry.row.index() * dense.n + entry.column.index()] += value,
                .c => dense.c[entry.row.index() * dense.n + entry.column.index()] += value,
            }
        }
    }
    return dense;
}

/// The value of `plane` at `row` and `column` in `dense`; the column of
/// `f` and `q` is unknown 0.
fn denseAt(dense: Dense, plane: contract.Plane, row: usize, column: usize) f64 {
    return switch (plane) {
        .f => dense.f[row],
        .q => dense.q[row],
        .g => dense.g[row * dense.n + column],
        .c => dense.c[row * dense.n + column],
    };
}

/// Builds and frees one two-lane run: the allocation-failure test's body.
fn initAndDeinit(gpa: Allocator) !void {
    var run: Run = try .init(gpa, .reference, 2);
    defer run.deinit(gpa);
}

fn expectClose(expected: f64, actual: f64, scale: f64) !void {
    try testing.expectApproxEqAbs(expected, actual, 1e-12 * @abs(expected) + 1e-14 * scale);
}

/// Bitwise equal, except that a NaN matches any NaN: the sign and payload of a
/// sum of NaNs depend on which operand the compiler puts first, which two
/// different loops need not agree on (IEEE 754 leaves both unspecified).
fn expectSameSums(expected: []const f64, actual: []const f64) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |e, a| {
        if (std.math.isNan(e)) {
            try testing.expect(std.math.isNan(a));
        } else {
            try testing.expectEqual(@as(u64, @bitCast(e)), @as(u64, @bitCast(a)));
        }
    }
}

fn expectSameBits(expected: []const f64, actual: []const f64) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |e, a| try testing.expectEqual(@as(u64, @bitCast(e)), @as(u64, @bitCast(a)));
}

test "the shared example has the unknowns, devices and classes the collection counts" {
    // Oracle: 00-shared-example.md section 7: N = 8 for full MNA (five nodes, two source
    // branches, the inductor current), m = 9 devices of which 3 are nonlinear (M1, Q1, C1).
    var circuit = try shared_example.build(testing.allocator, .reference);
    defer circuit.deinit();
    try testing.expectEqual(@as(u32, 5), circuit.nodeCount());
    try testing.expectEqual(@as(u32, 8), circuit.unknown_count);
    var instances: u32 = 0;
    var nonlinear: u32 = 0;
    for (circuit.batches) |batch| {
        instances += batch.instance_count;
        if (batch.plane == .iteration) nonlinear += batch.instance_count;
    }
    try testing.expectEqual(@as(usize, 9), instances + circuit.voltage_sources.volts.len);
    try testing.expectEqual(@as(u32, 3), nonlinear);
    // M1, Q1 and C1 touch every node; the three branch currents are linear-only.
    try testing.expectEqualSlices(UnknownId, &.{ .from(0), .from(1), .from(2), .from(3), .from(4) }, circuit.device_touched);
    try testing.expectEqualSlices(UnknownId, &.{ .from(5), .from(6), .from(7) }, circuit.linear_only);
    try testing.expectEqualStrings("out", circuit.nodeName(Nodes.out));
    // RE and RL share a card and a resistance: one class, led by RE.
    for (circuit.batches) |batch| if (batch.instance_count == 2) {
        try testing.expectEqualSlices(u32, &.{ 0, 0 }, batch.representative);
        try testing.expectEqual(@as(u32, 1), batch.class_count);
    };
}

test "every variant builds with the elements section 5 gives it" {
    // Oracle: 00-shared-example.md section 5, counted by hand per variant.
    const gpa = testing.allocator;
    const Expected = struct { variant: shared_example.Variant, nodes: u32, unknowns: u32, resistors: usize, grounded: usize, nonlinear: u32 };
    for ([_]Expected{
        .{ .variant = .reference, .nodes = 5, .unknowns = 8, .resistors = 0, .grounded = 0, .nonlinear = 3 },
        .{ .variant = .linear_c, .nodes = 5, .unknowns = 8, .resistors = 0, .grounded = 1, .nonlinear = 2 },
        .{ .variant = .feedback, .nodes = 6, .unknowns = 9, .resistors = 2, .grounded = 0, .nonlinear = 3 },
        .{ .variant = .cv_loop, .nodes = 5, .unknowns = 8, .resistors = 0, .grounded = 1, .nonlinear = 3 },
        .{ .variant = .diode_bench, .nodes = 2, .unknowns = 3, .resistors = 0, .grounded = 0, .nonlinear = 2 },
    }) |expected| {
        var circuit = try shared_example.build(gpa, expected.variant);
        defer circuit.deinit();
        var nonlinear: u32 = 0;
        for (circuit.batches) |batch| {
            if (batch.plane == .iteration) nonlinear += batch.instance_count;
        }
        try testing.expectEqual(expected.nodes, circuit.nodeCount());
        try testing.expectEqual(expected.unknowns, circuit.unknown_count);
        try testing.expectEqual(expected.resistors, circuit.resistors.siemens.len);
        try testing.expectEqual(expected.grounded, circuit.grounded_capacitors.farads.len);
        try testing.expectEqual(@as(usize, 0), circuit.coupling_capacitors.farads.len);
        try testing.expectEqual(expected.nonlinear, nonlinear);
    }
}

test "the staged planes at the operating point match the collection's f, q, G and C" {
    // Oracle: `fixtures/devices.zon` (`f`, `q`, `G`, `Cm` of the collection's models.py at
    // its own operating point), against a naive scatter of the staged outputs written from
    // the circuit's accessors. The collection's system is the 4 x 4 block of d, e, out and
    // the inductor current; the sources pin the other nodes.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var run: Run = try .init(gpa, .reference, 1);
    defer run.deinit(gpa);
    assembly.evaluate(.linearize, &run.circuit, run.layout, &run.stage, run.x, &pool, .w1, run.site());
    var dense = try scatter(gpa, &run, 0);
    defer dense.deinit(gpa);

    const block = reduced(run.circuit);
    for (block, 0..) |row, r| {
        // Every row balances at the operating point: a KCL residual near rounding.
        try testing.expectApproxEqAbs(fixture.circuit.f[r], dense.f[row], 1e-14);
        try expectClose(fixture.circuit.q[r], dense.q[row], 0);
        for (block, 0..) |column, c| {
            try expectClose(fixture.circuit.g[r * 4 + c], dense.g[row * dense.n + column], 0.25);
            try expectClose(fixture.circuit.c[r * 4 + c], dense.c[row * dense.n + column], 0);
        }
    }
}

test "pulled planes equal a naive scatter in contribution order, bitwise, for 1 and N workers and every width" {
    // Oracle: `scatter`, which adds each staged contribution into a dense plane in
    // contribution order and uses neither the pattern nor the pull map; then the run on one
    // worker at width 1, bitwise, for every other worker count and width. All four planes,
    // on the shared example and on a circuit with a floating charge site, whose minus
    // stamp is the only source of negated terms. Lane 1 holds a NaN unknown and lane 2 a
    // shifted bias.
    const gpa = testing.allocator;
    const lane_count = 3;
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var negated: usize = 0;
    for ([_]Which{ .reference, .floating }) |which| {
        var reference: Run = try .init(gpa, which, lane_count);
        defer reference.deinit(gpa);
        reference.x[0 * lane_count + 1] = std.math.nan(f64);
        reference.x[1 * lane_count + 2] += 0.03;
        assembly.evaluate(.linearize, &reference.circuit, reference.layout, &reference.stage, reference.x, &single, .w1, reference.site());

        inline for (.{ contract.Plane.f, contract.Plane.q, contract.Plane.g, contract.Plane.c }) |plane| {
            const list = try contributions(gpa, reference.circuit, reference.layout, plane);
            defer gpa.free(list);
            const rows = try gpa.alloc(UnknownId, list.len);
            defer gpa.free(rows);
            const columns = try gpa.alloc(UnknownId, list.len);
            defer gpa.free(columns);
            const sources = try gpa.alloc(device.staging.Term, list.len);
            defer gpa.free(sources);
            for (list, rows, columns, sources) |entry, *row, *column, *source| {
                row.* = entry.row;
                column.* = entry.column;
                source.* = entry.source;
                negated += @intFromBool(entry.source.negate and entry.row != .none);
            }
            var pattern = try core.pattern.build(gpa, reference.circuit.unknown_count, rows, columns);
            defer pattern.deinit(gpa);
            var map = try device.staging.build(gpa, pattern.slot_map, sources);
            defer map.deinit(gpa);
            const slot_count = map.slotCount();
            try testing.expect(slot_count > 0);

            const expected = try gpa.alloc(f64, @as(usize, slot_count) * lane_count);
            defer gpa.free(expected);
            for (0..lane_count) |lane| {
                var dense = try scatter(gpa, &reference, lane);
                defer dense.deinit(gpa);
                for (0..reference.circuit.unknown_count) |column| {
                    for (pattern.pattern.column_starts[column]..pattern.pattern.column_starts[column + 1]) |slot| {
                        expected[laneIndex(slot, lane, lane_count)] = denseAt(dense, plane, pattern.pattern.row_of[slot].index(), column);
                    }
                }
            }

            const first = try gpa.alloc(f64, expected.len);
            defer gpa.free(first);
            assembly.assemble(map, reference.stage, first, &single, .w1, reference.site());
            try expectSameSums(expected, first);
            for ([_]u32{ 1, 3 }) |worker_count| for (std.enums.values(exec.Width)) |width| {
                var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
                defer pool.deinit(gpa);
                var run: Run = try .init(gpa, which, lane_count);
                defer run.deinit(gpa);
                @memcpy(run.x, reference.x);
                assembly.evaluate(.linearize, &run.circuit, run.layout, &run.stage, run.x, &pool, width, run.site());
                try expectSameBits(reference.stage.cells, run.stage.cells);
                const pulled = try gpa.alloc(f64, expected.len);
                defer gpa.free(pulled);
                @memset(pulled, -1);
                assembly.assemble(map, run.stage, pulled, &pool, width, run.site());
                try expectSameBits(first, pulled);
            };
        }
    }
    // The floating CNL's minus stamp lands on node `n` in q and in both columns of c.
    try testing.expectEqual(@as(usize, 3), negated);
}

test "each lane of a staged batch equals its own run alone, a NaN lane included" {
    // Oracle: the same circuit staged at one lane, once per lane's unknowns.
    const gpa = testing.allocator;
    const lane_count = 4;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    inline for (.{ contract.Mode.linearize, contract.Mode.residual }) |mode| {
        var batch: Run = try .init(gpa, .reference, lane_count);
        defer batch.deinit(gpa);
        batch.x[Nodes.d.index() * lane_count + 1] = std.math.nan(f64);
        batch.x[Nodes.out.index() * lane_count + 2] = std.math.inf(f64);
        batch.x[Nodes.g.index() * lane_count + 3] = 0.2;
        assembly.evaluate(mode, &batch.circuit, batch.layout, &batch.stage, batch.x, &pool, .w4, batch.site());
        for (0..lane_count) |lane| {
            var alone: Run = try .init(gpa, .reference, 1);
            defer alone.deinit(gpa);
            for (alone.x, 0..) |*value, entry| value.* = batch.x[laneIndex(entry, lane, lane_count)];
            assembly.evaluate(mode, &alone.circuit, alone.layout, &alone.stage, alone.x, &pool, .w1, alone.site());
            // `residual` stages into the first cells of each batch's range; the rest keep
            // whatever the allocator left, so only the staged columns are compared.
            for (batch.circuit.batches, batch.layout.offsets) |shape, offsets| {
                const record = device.layoutOf(device.kindOf(shape));
                for (0..if (mode == .linearize) record.linearize_count else record.residual_count) |output| {
                    const wide = device.staging.column(f64, batch.stage.cells, offsets.first_cell, offsets.instance_count, @intCast(output), lane_count);
                    const one = device.staging.column(f64, alone.stage.cells, offsets.first_cell, offsets.instance_count, @intCast(output), 1);
                    for (one, 0..) |expected, instance| {
                        try testing.expectEqual(@as(u64, @bitCast(expected)), @as(u64, @bitCast(wide[laneIndex(instance, lane, lane_count)])));
                    }
                }
            }
        }
    }
}

test "the evaluate and assemble regions count batches, instances and slots, whatever the worker count" {
    // Oracle: by hand. The reference circuit has 6 batches and 7 instances; a staging run
    // at L lanes is 6 calls and 7 L items, and a pull of S slots is 1 call and S L items.
    comptime std.debug.assert(probe.enabled);
    const gpa = testing.allocator;
    const lane_count = 2;
    for ([_]u32{ 1, 3 }) |worker_count| {
        var pool: exec.Pool = try .init(gpa, testing.io, worker_count);
        defer pool.deinit(gpa);
        var run: Run = try .init(gpa, .reference, lane_count);
        defer run.deinit(gpa);
        assembly.evaluate(.linearize, &run.circuit, run.layout, &run.stage, run.x, &pool, .w2, run.site());
        assembly.evaluate(.residual, &run.circuit, run.layout, &run.stage, run.x, &pool, .w2, run.site());

        var assembled = try core.pattern.build(gpa, 1, &.{ .from(0), .from(0) }, &.{ .from(0), .from(0) });
        defer assembled.deinit(gpa);
        var map = try device.staging.build(gpa, assembled.slot_map, &.{ .{ .cell = 0 }, .{ .cell = 1, .negate = true } });
        defer map.deinit(gpa);
        var plane: [lane_count]f64 = undefined;
        assembly.assemble(map, run.stage, &plane, &pool, .w2, run.site());

        const evaluated = run.ledger.totals(.from(0), .evaluate);
        try testing.expectEqual(@as(u64, 12), evaluated.calls);
        try testing.expectEqual(@as(u64, 2 * 7 * lane_count), evaluated.items);
        const pulled = run.ledger.totals(.from(0), .assemble);
        try testing.expectEqual(@as(u64, 1), pulled.calls);
        try testing.expectEqual(@as(u64, 1 * lane_count), pulled.items);
        for (0..lane_count) |lane| try testing.expectEqual(run.stage.cells[lane] - run.stage.cells[lane_count + lane], plane[lane]);
    }
}

test "the stage and the layout leak nothing when an allocation fails" {
    // Oracle: std.testing.checkAllAllocationFailures, which fails each allocation in turn.
    try testing.checkAllAllocationFailures(testing.allocator, initAndDeinit, .{});
}
