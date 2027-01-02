//! Suite: the Newton system's assembly, one slot pass and one row pass at
//! the slots the devices touch (`kernel.pull`), against a reference that
//! sums every slot and every row with plain scalar loops over the full pull
//! maps, in the order the plane-by-plane path summed them.
//! Cites: research/bottlenecks/REPORT.md section 2, item 4; docs/DECISIONS.md A1.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const matrix = @import("matrix");
const device = @import("device");
const assembly = @import("assembly");
const technique = @import("technique");
const circuits = @import("circuits");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const PullMap = @TypeOf(@as(technique.System, undefined).capacitance_iteration);

// ---- private ----

/// The sum of `terms` at lane `lane` of `stage`, from zero in term order, a negated term's sign flipped.
fn termSum(terms: anytype, stage: []const f64, lane: usize, lanes: usize) f64 {
    var total: f64 = 0;
    for (terms) |term| {
        const value = stage[laneIndex(term.cell, lane, lanes)];
        total += if (term.negate) -value else value;
    }
    return total;
}

/// The terms of slot `slot` of `map`.
fn segment(map: PullMap, slot: usize) @TypeOf(map.terms) {
    return map.terms[map.segment_starts[slot]..map.segment_starts[slot + 1]];
}

/// Fills `plane` with draws over six decades, signed, one in ten a zero of either sign.
fn draw(random: std.Random, plane: []f64) void {
    for (plane) |*value| {
        const magnitude = std.math.pow(f64, 10, random.float(f64) * 6 - 3);
        value.* = switch (random.uintLessThan(u8, 10)) {
            0 => if (random.boolean()) 0.0 else -0.0,
            else => if (random.boolean()) magnitude else -magnitude,
        };
    }
}

fn expectSameBits(expected: []const f64, actual: []const f64) !void {
    try testing.expectEqualSlices(u64, @ptrCast(expected), @ptrCast(actual));
}

/// The reduced assembly of `circuit` against the whole one, on `workers`.
fn expectReducedBits(gpa: Allocator, random: std.Random, circuit: *const Circuit, workers: u32) !void {
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, circuit, layout);
    defer system.deinit();
    try testing.expect(try technique.reduce(&system, gpa, circuit, layout));
    const split = &system.reduced.?.split;
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };
    const n: usize = system.unknown_count;
    try testing.expectEqual(n - 2 * split.sources.len, split.unknowns.len);
    const lanes = 3;
    var stage: assembly.Stage = try .init(gpa, circuit, layout, lanes, .none);
    defer stage.deinit(gpa);
    draw(random, stage.cells);
    var planes: technique.Planes = try .init(gpa, &system, lanes);
    defer planes.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, workers);
    defer pool.deinit(gpa);
    const slots = system.conductance.pattern.slotCount();
    const volts = try gpa.alloc(f64, circuit.voltage_sources.volts.len * lanes);
    defer gpa.free(volts);
    for (volts) |*value| value.* = 1 + random.float(f64);
    technique.stampLinear(&system, circuit, stage, &planes, volts, &pool, .w2, site);
    const memory = try gpa.alloc(f64, slots * lanes + 2 * n * lanes);
    defer gpa.free(memory);
    const whole = memory[0 .. slots * lanes];
    const x = memory[slots * lanes ..][0 .. n * lanes];
    const history = memory[(slots + n) * lanes ..];
    draw(random, history);
    const weights = [lanes]f64{ 1e9, 3e10, 2e11 };
    const jacobian_step = try gpa.alloc(f64, slots * lanes);
    defer gpa.free(jacobian_step);
    technique.stampCompanion(&system, &planes, &weights, jacobian_step, &pool, .w2);
    for (0..split.sources.len + 1) |moving| {
        for (x) |*value| value.* = random.float(f64);
        for (split.sources, 0..) |source, k| for (0..lanes) |lane| {
            const off: f64 = if (k == moving and lane == 1) 0.25 else 0;
            const value = -planes.offset[laneIndex(source.branch, lane, lanes)] + off;
            x[laneIndex(source.node, lane, lanes)] = if (source.negative) -value else value;
        };
        for ([_]bool{ false, true }) |stepping| for ([_]technique.Form{ .reduced, .reduced_with_columns }) |form| {
            const companion: technique.Companion = .{ .weights = &weights, .jacobian_step = jacobian_step, .history = history };
            planes.form = .whole;
            if (stepping) technique.assembleTransient(&system, &stage, &planes, x, companion, &pool, .w2, site) else technique.assemble(&system, stage, &planes, x, &pool, .w2, site);
            @memcpy(whole, planes.jacobian);
            planes.form = form;
            @memset(planes.jacobian, std.math.nan(f64));
            if (stepping) technique.assembleTransient(&system, &stage, &planes, x, companion, &pool, .w2, site) else technique.assemble(&system, stage, &planes, x, &pool, .w2, site);
            for (split.from, 0..) |slot, entry| {
                const read = for (0..split.sources.len) |k| {
                    const span = split.columnOf(k);
                    if (entry >= span[0] and entry < span[1]) break form == .reduced_with_columns or k == moving;
                } else true;
                for (0..lanes) |lane| {
                    const got = planes.jacobian[laneIndex(entry, lane, lanes)];
                    if (read) try expectSameBits(&.{whole[laneIndex(slot, lane, lanes)]}, &.{got}) else try testing.expect(std.math.isNan(got));
                }
            }
        };
    }
}

test "the Newton matrix and residual pulled at the slots devices touch are bitwise plain sums over every slot and row, DC and transient, at every width and worker count" {
    // Oracle: a reference implementation with plain scalar loops. Per slot of G: its
    // iteration terms summed from zero in term order, added to the step-size value; in a
    // transient then, at every slot of C, the slot of G it lies at plus each lane's weight
    // times C's iteration terms there (C's own full pull). Per row: the product plus the
    // offset plus the currents' terms; in a transient the charges as their offset plus
    // their terms, and the residual plus (weight times charge plus history). That is the
    // order of the reduce, sum and scatter passes the one-pass pulls replace. The step-size
    // planes, cells, weights and history are random, zeros of both signs included, so the
    // untouched slots' `+ 0` is checked on negative zeros; one cell is a NaN.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xa55e);
    const random = prng.random();
    var circuit = try circuits.ring(gpa, .{ .stages = 5, .segments = 2, .supply = .slow_rc });
    defer circuit.deinit();
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, &circuit, layout);
    defer system.deinit();
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const site: assembly.Site = .{ .io = testing.io, .ledger = &ledger, .worker = 0, .query = .from(0) };
    const g_pattern = system.conductance.pattern;
    const n: usize = system.unknown_count;
    const g_slots: usize = g_pattern.slotCount();
    // G's iteration terms over every slot, from the pull over the slots they touch.
    const touched_at = try gpa.alloc(u32, g_slots);
    defer gpa.free(touched_at);
    @memset(touched_at, std.math.maxInt(u32));
    for (system.jacobian.slots, 0..) |slot, k| touched_at[slot] = @intCast(k);
    try testing.expect(system.jacobian.slots.len < g_slots);

    for ([_]u32{ 1, 3, 9 }) |lanes| {
        var stage: assembly.Stage = try .init(gpa, &circuit, layout, lanes, .none);
        defer stage.deinit(gpa);
        draw(random, stage.cells);
        stage.cells[stage.cells.len / 2] = std.math.nan(f64);
        var planes: technique.Planes = try .init(gpa, &system, lanes);
        defer planes.deinit(gpa);
        const inputs = try gpa.alloc(f64, g_slots * lanes + 3 * n * lanes + 2 * lanes);
        defer gpa.free(inputs);
        draw(random, inputs);
        const jacobian_step = inputs[0 .. g_slots * lanes];
        const x = inputs[g_slots * lanes ..][0 .. n * lanes];
        const history = inputs[g_slots * lanes + n * lanes ..][0 .. n * lanes];
        const weights = inputs[g_slots * lanes + 3 * n * lanes ..][0..lanes];
        for (weights) |*weight| weight.* = (random.float(f64) - 0.2) * 1e12;
        for ([_][]f64{ planes.conductance_step, planes.offset, planes.charge_offset }) |plane| draw(random, plane);
        // A step-size plane is zero, of either sign, wherever nothing constant stamps it.
        for ([_][]f64{ planes.conductance_step, jacobian_step }) |plane| for (0..g_slots) |slot| {
            if (std.mem.findScalar(u32, system.stepped.outer_slots, @intCast(slot)) != null) continue;
            for (plane[slot * lanes ..][0..lanes]) |*value| value.* = if (random.boolean()) 0.0 else -0.0;
        };

        // The reference, DC then transient.
        const want = try gpa.alloc(f64, 2 * g_slots * lanes + 3 * n * lanes);
        defer gpa.free(want);
        const want_dc = want[0 .. g_slots * lanes];
        const want_tran = want[g_slots * lanes ..][0 .. g_slots * lanes];
        const want_residual = want[2 * g_slots * lanes ..][0 .. n * lanes];
        const want_tran_residual = want[2 * g_slots * lanes + n * lanes ..][0 .. n * lanes];
        const want_charge = want[2 * g_slots * lanes + 2 * n * lanes ..][0 .. n * lanes];
        for (0..g_slots) |slot| for (0..lanes) |lane| {
            const at = laneIndex(slot, lane, lanes);
            const k = touched_at[slot];
            const terms = if (k == std.math.maxInt(u32)) &.{} else segment(system.jacobian.conductance, k);
            want_dc[at] = planes.conductance_step[at] + termSum(terms, stage.cells, lane, lanes);
            want_tran[at] = jacobian_step[at] + termSum(terms, stage.cells, lane, lanes);
        };
        for (system.capacitance_slots, 0..) |slot, inner| for (0..lanes) |lane| {
            const at = laneIndex(slot, lane, lanes);
            want_tran[at] = want_tran[at] + weights[lane] * termSum(segment(system.capacitance_iteration, inner), stage.cells, lane, lanes);
        };
        var pool_one: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool_one.deinit(gpa);
        const products = try gpa.alloc(f64, 2 * n * lanes);
        defer gpa.free(products);
        matrix.apply(g_pattern, planes.conductance_step, x, products[0 .. n * lanes], lanes, &pool_one, .w1);
        matrix.apply(g_pattern, jacobian_step, x, products[n * lanes ..], lanes, &pool_one, .w1);
        for (0..n) |row| for (0..lanes) |lane| {
            const at = laneIndex(row, lane, lanes);
            const currents = termSum(segment(system.currents.iteration, row), stage.cells, lane, lanes);
            want_residual[at] = (products[at] + planes.offset[at]) + currents;
            want_charge[at] = planes.charge_offset[at] + termSum(segment(system.charges.iteration, row), stage.cells, lane, lanes);
            want_tran_residual[at] = ((products[n * lanes + at] + planes.offset[at]) + currents) + (weights[lane] * want_charge[at] + history[at]);
        };

        for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
            var pool: exec.Pool = try .init(gpa, testing.io, workers);
            defer pool.deinit(gpa);
            technique.assemble(&system, stage, &planes, x, &pool, width, site);
            try expectSameBits(want_dc, planes.jacobian);
            try expectSameBits(want_residual, planes.residual);
            technique.assembleTransient(&system, &stage, &planes, x, .{ .weights = weights, .jacobian_step = jacobian_step, .history = history }, &pool, width, site);
            try expectSameBits(want_tran, planes.jacobian);
            try expectSameBits(want_tran_residual, planes.residual);
            try expectSameBits(want_charge, planes.charge);
        };
        // What is rounding (SC18): here against the terms' magnitudes summed row by row, a device's slope at the farthest node of any device that has the column. Drawn residuals are none.
        const scratch = try gpa.alloc(f64, n);
        defer gpa.free(scratch);
        stage.cells[stage.cells.len / 2] = 1;
        const step: technique.Companion = .{ .weights = weights, .jacobian_step = jacobian_step, .history = history };
        const accuracy: core.Accuracy = .{};
        const lane = lanes - 1;
        try testing.expect(!technique.isRounding(&system, &circuit, layout, &planes, stage.cells, x, step, accuracy.vntol, lane, .{ products[0..n], scratch }));
        @memset(planes.residual, 0);
        try testing.expect(technique.isRounding(&system, &circuit, layout, &planes, stage.cells, x, step, accuracy.vntol, lane, .{ products[0..n], scratch }));
        for (0..n) |row| {
            const at = laneIndex(row, lane, lanes);
            var terms = @abs(planes.offset[at]) + @abs(weights[lane] * planes.charge[at]) + @abs(history[at]);
            for (0..n) |column| for (g_pattern.column_starts[column]..g_pattern.column_starts[column + 1]) |slot| {
                if (g_pattern.row_of[slot].index() != row) continue;
                const own = @max(@abs(x[laneIndex(column, lane, lanes)]), if (system.voltage[column]) accuracy.vntol else 0);
                terms += @abs(jacobian_step[laneIndex(slot, lane, lanes)]) * own;
                var slope: f64 = 0;
                const k = touched_at[slot];
                if (k != std.math.maxInt(u32)) for (segment(system.jacobian.conductance, k)) |term| {
                    slope += @abs(stage.cells[laneIndex(term.cell, lane, lanes)]);
                };
                if (std.mem.findScalar(u32, system.capacitance_slots, @intCast(slot))) |inner| for (segment(system.capacitance_iteration, inner)) |term| {
                    slope += @abs(weights[lane] * stage.cells[laneIndex(term.cell, lane, lanes)]);
                };
                var most = own;
                for (circuit.batches, layout.offsets) |batch, offsets| if (batch.plane == .iteration) for (0..offsets.instance_count) |instance| {
                    const count = device.layoutOf(device.kindOf(batch)).unknown_count;
                    var has = false;
                    var far: f64 = 0;
                    for (0..count) |row_of| {
                        const entry = layout.entries[offsets.first_unknown + row_of * offsets.instance_count + instance];
                        has = has or entry == column;
                        if (entry < n and system.voltage[entry]) far = @max(far, @abs(x[laneIndex(entry, lane, lanes)]));
                    }
                    if (has and system.voltage[column]) most = @max(most, far);
                };
                terms += slope * most;
            };
            const allowed = 1e-12 * terms + if (system.voltage[row]) 0 else accuracy.vntol;
            for ([_]f64{ 0.99 * allowed, -1.01 * allowed, std.math.nan(f64) }, [_]bool{ true, false, false }) |residual, rounding| {
                planes.residual[at] = residual;
                // Another lane's row says nothing of this one.
                if (lanes > 1) planes.residual[laneIndex(row, 0, lanes)] = 1;
                try testing.expectEqual(rounding, technique.isRounding(&system, &circuit, layout, &planes, stage.cells, x, step, accuracy.vntol, lane, .{ products[0..n], scratch }));
            }
            planes.residual[at] = 0;
        }
    }
}

test "the reduced matrix holds the whole one's bits, and a standing source's column is left alone" {
    // Oracle: the whole assembly at the same iterate, entry for entry through `from`, DC and
    // in a step. In turn each source, and then none, stands off its value in one lane of
    // three: its column is written, the others keep the NaN they held, unless the caller asks
    // for every column. The solve on such planes is `linear/matrix/reduction.zig`'s own test.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xa1f);
    const random = prng.random();
    // The second circuit's wires are untouched entries in stretches longer than a chunk.
    for ([_]u32{ 2, 2 * exec.chunk_len }, [_]u32{ 1, 3 }) |segments, workers| {
        var circuit = try circuits.ring(gpa, .{ .stages = 5, .segments = segments, .supply = .slow_rc });
        defer circuit.deinit();
        try expectReducedBits(gpa, random, &circuit, workers);
    }
}
