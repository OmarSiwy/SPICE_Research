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
const solver = @import("solver");
const assembly = @import("assembly");
const technique = @import("techniques").Module(.charge_flux_mna);
const circuits = @import("circuits");
const laneIndex = core.lanes.laneIndex;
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
        solver.linear.apply(g_pattern, planes.conductance_step, x, products[0 .. n * lanes], lanes, &pool_one, .w1);
        solver.linear.apply(g_pattern, jacobian_step, x, products[n * lanes ..], lanes, &pool_one, .w1);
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
            technique.assembleTransient(&system, stage, &planes, x, .{ .weights = weights, .jacobian_step = jacobian_step, .history = history }, &pool, width, site);
            try expectSameBits(want_tran, planes.jacobian);
            try expectSameBits(want_tran_residual, planes.residual);
            try expectSameBits(want_charge, planes.charge);
        };
    }
}
