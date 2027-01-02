//! The steady state of a circuit driven by several tones that share no useful period: a circuit, one parameter row per lane
//! (the tones, how many harmonics of each, and the unknowns that are asked for) in; per lane every product of the
//! harmonics out, its frequency, its harmonic of each tone and every unknown's complex amplitude there. Which tone is
//! strongest one small signal a tone at the operating point says; its orbit alone, by harmonic balance, is where the box
//! of all tones begins (`periodic.tones`). Of the other tones the one with the most harmonics takes the slopes as
//! samples. Each lane is solved on its own, so its bytes are its run alone.
//! Cites: as `steady.box`; docs/DECISIONS.md P36.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const drops_positions`, `pub const family`, `pub const iterations_estimate`
//! - `pub const Params = struct`: one steady state.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn productsOf(params: Params) u64`, `pub fn phasesOf(params: Params) u64`, `pub fn holds(circuit: *const Circuit, params: Params) u64`: its size, before it runs.
//! - `pub const Context`: what one lane batch runs on.
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const sparse_lu = @import("sparse_lu");
const technique = @import("technique");
const registry = @import("registry");
const periodic = @import("periodic");
const device = @import("device");
const small_signal = @import("small_signal");
const several = periodic.tones;
const Tones = several.Tones;
const box_of = @import("steady").box;
const Axis = box_of.Axis;
const Box = box_of.Box;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "qpss";

/// As a period by harmonic balance.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one, .complex_solves });

/// The phases of a box do not follow one another, so nothing that turns along them is run (`pss.drops_positions`).
pub const drops_positions = true;

/// The lane family the planner prices a batch as.
pub const family = .periodic;

/// An estimate for the planner, never a limit: the rounds of the orbit and of the box.
pub const iterations_estimate = 12;

/// One steady state.
pub const Params = struct {
    /// The tones in hertz, two at least, and as many counts of harmonics.
    tones: []const f64,
    harmonics: []const u16,
    /// The unknowns whose products decide when it ends; every node for none.
    outputs: []const core.UnknownId = &.{},
    /// The row of the session's `op` table it starts from.
    start: u32 = 0,
};

/// It starts from an operating point.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "op", "", "", "" }, .params = .{ params.start, 0, 0, 0 }, .count = 1 };
}

/// The products of a row: one of each pair of a product and its conjugate.
pub fn productsOf(params: Params) u64 {
    var all: u64 = 1;
    for (params.harmonics) |harmonics| all *|= 2 * @as(u64, harmonics) + 1;
    return (all +| 1) / 2;
}

/// The phases of a row's box, the most harmonics on the axis whose slopes are samples: no fewer, whichever tone is the strongest.
pub fn phasesOf(params: Params) u64 {
    const most: u64 = std.mem.max(u16, params.harmonics);
    return (2 * productsOf(params) -| 1) / (2 * most + 1) *| (most + 2);
}

/// The bytes that a row on `circuit` holds while it is solved, sooner too few than too many: its waves at the products, with the directions of a round of ten steps, and at the phases, and there
/// the devices' slopes, of which half fall on one entry of the matrix with others.
pub fn holds(circuit: *const Circuit, params: Params) u64 {
    var slopes: u64 = 0;
    for (circuit.batches) |batch| {
        const record = device.layoutOf(device.kindOf(batch));
        var own: u64 = 0;
        for (record.outputs[0..record.linearize_count]) |output| own += @intFromBool(output.plane == .g or output.plane == .c);
        slopes += batch.instance_count * own;
    }
    const n: u64 = circuit.unknown_count;
    return @sizeOf(f64) *| (25 * 2 * n *| productsOf(params) +| (4 * n + slopes / 2) *| phasesOf(params));
}

/// What one lane batch runs on.
pub const Context = small_signal.Context;

/// Runs one lane batch on `technique`, one lane after the other: lane `l` is session row `lanes.rows[l]` at its row of `table`. Writes into that row of `outcome` a point a
/// product by rising frequency, as `publish` has them, whether it ended, what it took and how far the phases still move it. Allocates its planes from `gpa` and
/// frees them before it returns; the points are grown with `gpa`. Errors: `OutOfMemory`. Asserts a source or a mean for every tone's product.
pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    assert(outcome.waveforms.len == outcome.converged.len);
    for (0..lanes.count()) |lane| try solve(gpa, context, lanes, lane, table[lanes.parameterRow(lane)], outcome);
}

/// The result of one row: the frequency, the harmonic of each tone and every unknown, complex, a row a product. `Y_k` of `x = sum Y_k exp(j k.p)` over both
/// signs: a sine of one volt has half a volt at its product. Copies `points` into `arena`. Asserts whole points.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    assert(names.len == circuit.unknown_count + 1);
    const columns = 1 + params.tones.len + circuit.unknown_count;
    assert(points.len % (2 * columns) == 0);
    const varnames = try arena.alloc([]const u8, columns);
    varnames[0] = "frequency";
    for (varnames[1..][0..params.tones.len], 1..) |*column, tone| column.* = try arena.print("k{d}", .{tone});
    @memcpy(varnames[1 + params.tones.len ..], names[1..]);
    return .{ .plotname = "Quasi-Periodic Steady State", .varnames = varnames, .is_complex = true, .npoints = points.len / (2 * columns), .data = try arena.dupe(f64, points) };
}

// ---- private ----

fn solve(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, lane: usize, row: Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    const n: usize = context.system.unknown_count;
    const count = row.tones.len;
    assert(count >= 2 and count <= box_of.axes_max and row.harmonics.len == count);
    const session_row = lanes.rows[lane].index();
    const rest = outcome.values[lanes.prerequisite(lane, 0).index() * n ..][0..n];
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const arena = memory.allocator();

    // The tones in the box's order, first as they are asked for.
    var tone_of: [box_of.axes_max]u8 = undefined;
    for (tone_of[0..count], 0..) |*tone, at| tone.* = @intCast(at);
    var box = try boxOf(gpa, row, tone_of[0..count]);
    defer box.deinit(gpa);
    var drives = (try several.drivesOf(arena, context.circuit, context.system.source_rows, &box)).?;
    const strongest = try strongestOf(gpa, context, rest, &box, drives);
    std.mem.swap(u8, &tone_of[0], &tone_of[strongest]);
    std.mem.sort(u8, tone_of[1..count], row.harmonics, struct {
        fn fewer(harmonics: []const u16, a: u8, b: u8) bool {
            return if (harmonics[a] != harmonics[b]) harmonics[a] < harmonics[b] else a < b;
        }
    }.fewer);
    box.deinit(gpa);
    box = try boxOf(gpa, row, tone_of[0..count]);
    drives = (try several.drivesOf(arena, context.circuit, context.system.source_rows, &box)).?;

    outcome.converged[session_row] = false;
    var tones, const orbit_rounds = (try begin(gpa, context, arena, &box, drives, rest)) orelse return;
    defer tones.deinit(gpa);
    // Of every node those that stand still to a microvolt are nobody's output.
    const outputs: several.Outputs = if (row.outputs.len > 0) .{ .unknowns = row.outputs } else every: {
        const all = try arena.alloc(core.UnknownId, context.circuit.nodeCount());
        for (all, 0..) |*unknown, at| unknown.* = .from(@intCast(at));
        break :every .{ .unknowns = all, .least = context.accuracy.vntol };
    };
    const result = tones.solve(context, outputs);
    outcome.converged[session_row] = result.converged;
    outcome.iterations[session_row] = @intCast(result.rounds);
    outcome.steps[session_row] = .{ .iterations = result.steps, .rounds = orbit_rounds + result.rounds, .factors = @intCast(tones.behind.ends.items.len), .evaluations = result.evaluated };

    if (outcome.strayed.len != 0 and result.converged and result.moved.share >= several.told) {
        // The tone whose last harmonic is the largest part of that unknown's wave.
        var edges: [box_of.axes_max]f64 = @splat(0);
        const wave = tones.harmonics[result.moved.unknown.index() * tones.span ..][0..tones.span];
        for (box.mixes, 0..) |mix, product| for (edges[0..count], box.axes[0..count], mix[0..count]) |*edge, axis, k| {
            if (@abs(k) == axis.harmonics) edge.* = @max(edge.*, std.math.hypot(wave[product], wave[box.mixes.len + product]));
        };
        var mix: box_of.Mix = @splat(0);
        for (tone_of[0..count], box.mixes[result.moved.product][0..count]) |tone, k| mix[tone] = k;
        outcome.strayed[session_row] = .{ .unknown = result.moved.unknown, .share = result.moved.share, .product = .{ .mix = mix, .tone = tone_of[std.mem.findMax(f64, edges[0..count])] } };
    }

    const published = probe.begin(context.site.io, context.site.ledger);
    const points = &outcome.waveforms[session_row].points;
    const half = box.mixes.len;
    try points.ensureTotalCapacity(gpa, 2 * half * (1 + count + n));
    for (box.mixes, box.omega, 0..) |mix, omega, product| {
        points.appendSliceAssumeCapacity(&.{ omega / (2 * std.math.pi), 0 });
        for (0..count) |tone| points.appendSliceAssumeCapacity(&.{ @floatFromInt(mix[std.mem.findScalar(u8, &tone_of, @intCast(tone)).?]), 0 });
        for (0..n) |unknown| points.appendSliceAssumeCapacity(&.{ tones.harmonics[unknown * tones.span + product], tones.harmonics[unknown * tones.span + half + product] });
    }
    probe.end(published, context.site.io, context.site.ledger, context.site.worker, context.site.query, .output, points.items.len * @sizeOf(f64));
}

/// The box of `row`'s tones in the order `tone_of`.
fn boxOf(gpa: Allocator, row: Params, tone_of: []const u8) Allocator.Error!Box {
    var axes: [box_of.axes_max]Axis = undefined;
    for (axes[0..tone_of.len], tone_of) |*axis, tone| axis.* = .{ .hertz = row.tones[tone], .harmonics = row.harmonics[tone] };
    return .init(gpa, axes[0..tone_of.len], .slopes);
}

/// The axis of `box` whose first harmonic moves some node the most, each alone, by the slopes at the operating point `rest`; the first of those that do as much.
fn strongestOf(gpa: Allocator, context: Context(technique), rest: []const f64, box: *const Box, drives: anytype) Allocator.Error!usize {
    const count: usize = box.count;
    var point: small_signal.Linearized(technique) = try .init(gpa, context.circuit, context.layout, context.system, 1);
    defer point.deinit(gpa);
    point.stage.leaveRest(context.circuit, context.layout);
    point.set(0, rest);
    point.evaluate(context.circuit, context.layout, context.system, context.pool, context.width, context.site);
    const pattern = context.system.conductance.pattern;
    var order: small_signal.Order = try .init(gpa, context.linear.member.sparse_lu.symbolic, point.conductance(), 0, 1, context.accuracy, context.pool);
    defer order.deinit(gpa);
    const values = try sparse_lu.allocatePlane(gpa, .complex, pattern.slotCount() * count);
    defer sparse_lu.freePlane(gpa, values);
    var omegas: [box_of.axes_max]f64 = undefined;
    for (omegas[0..count], box.axes[0..count]) |*omega, axis| omega.* = 2 * std.math.pi * axis.hertz;
    small_signal.admittance.fill(.{ .point_count = 1, .conductance_slots = pattern.slotCount(), .conductance = point.conductance(), .capacitance = point.capacitance(), .capacitance_slots = context.system.capacitance_slots }, @as(*const [box_of.axes_max]u32, &@splat(0))[0..count], omegas[0..count], values);
    var factor: sparse_lu.ComplexNumeric = try .init(gpa, @intCast(count));
    defer factor.deinit(gpa);
    _ = try sparse_lu.factor(order.symbolic(), &factor, .{ .re = values.re, .im = values.im }, .of(context.accuracy), gpa, context.pool, context.width);
    const answers = try sparse_lu.allocatePlane(gpa, .complex, rest.len * count);
    defer sparse_lu.freePlane(gpa, answers);
    @memset(answers.re, 0);
    @memset(answers.im, 0);
    for (drives) |drive| for (0..count) |axis| {
        var first: box_of.Mix = @splat(0);
        first[axis] = 1;
        if (!std.meta.eql(box.mixes[drive.product], first)) continue;
        answers.re[drive.row * count + axis] += drive.re;
        answers.im[drive.row * count + axis] += drive.im;
    };
    sparse_lu.solve(&factor, answers, context.pool, context.width);
    var largest: [box_of.axes_max]f64 = @splat(0);
    for (0..rest.len) |unknown| if (context.system.voltage[unknown]) for (largest[0..count], 0..) |*most, axis| {
        most.* = @max(most.*, std.math.hypot(answers.re[unknown * count + axis], answers.im[unknown * count + axis]));
    };
    return std.mem.findMax(f64, largest[0..count]);
}

/// The strongest tone's orbit alone, from `rest` in every sample, and the box that begins there, with the rounds it took; null where there is none.
fn begin(gpa: Allocator, context: Context(technique), arena: Allocator, box: *Box, drives: anytype, rest: []const f64) Allocator.Error!?struct { Tones(technique), u32 } {
    const samples: usize = box.phases[0];
    // The box goes on from it: a millivolt will do.
    var loose = context;
    loose.accuracy.vntol = @max(loose.accuracy.vntol, orbit_volts);
    loose.accuracy.abstol = @max(loose.accuracy.abstol, orbit_amperes);
    var orbit: periodic.Balance(technique) = try .init(gpa, loose, box.axes[0].harmonics, false);
    defer orbit.deinit(gpa);
    const sources = context.system.source_rows;
    const volts = try arena.alloc(f64, sources.len * samples);
    @memset(volts, 0);
    for (drives) |drive| {
        if (box.weakOrder(drive.product) > 0) continue;
        const source = drive.row - sources[0];
        const k, const both = .{ @as(f64, @floatFromInt(box.mixes[drive.product][0])), @as(f64, if (drive.product == 0) 1 else 2) };
        for (volts[source * samples ..][0..samples], 0..) |*value, sample| {
            const turned = k * box.angle(0, sample);
            value.* += both * (drive.re * @cos(turned) - drive.im * @sin(turned));
        }
    }
    orbit.given = volts;
    const guess = try arena.alloc(f64, rest.len * samples);
    for (rest, 0..) |value, unknown| @memset(guess[unknown * samples ..][0..samples], value);
    const found = try orbit.solve(gpa, loose, guess, 1 / box.axes[0].hertz, null, .{});
    if (!found.converged) return null;
    return .{ try .init(gpa, context, box, drives, &orbit), found.iterations };
}

/// How far the orbit may be off where the box begins, in volts and in amperes.
const orbit_volts = 1e-3;
const orbit_amperes = 1e-6;
