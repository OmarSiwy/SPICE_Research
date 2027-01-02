//! Small signals about the steady state of several tones: a circuit, one parameter row per lane (a steady state, the source that carries the signal or the output
//! that is listened at, a frequency sweep, and the products that are asked for) in; per frequency `f` and product `k` every unknown's complex response at
//! `f + k.f_tones` out, or the transfer into the output from a unit that enters each unknown's equation there. The circuit is linearised once about the state that the `qpss`
//! row published, at the phases of its box (`periodic.About`). Each frequency is a solve from nothing, so a lane's bytes are its run alone.
//! Cites: as `steady.box`; docs/DECISIONS.md P37.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const drops_positions`, `pub const family`, `pub const iterations_estimate`
//! - `pub const SourceId`: a voltage source of the circuit.
//! - `pub const Params = struct`: one sweep.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub const Context`: what one lane batch runs on.
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const technique = @import("technique");
const registry = @import("registry");
const periodic = @import("periodic");
const small_signal = @import("small_signal");
const Mix = @import("steady").box.Mix;
const Published = periodic.tones.Published;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "qpac";

/// As `pac`.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .complex_solves });

/// As `qpss`, whose phases it stands on.
pub const drops_positions = true;

/// The lane family the planner prices a batch as.
pub const family = .frequency;

/// It iterates no Newton: one linear solve a frequency.
pub const iterations_estimate = 0;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// What one lane batch runs on.
pub const Context = small_signal.Context;

/// One sweep.
pub const Params = struct {
    /// The row of the session's `qpss` table it is about, and that row's tones and harmonics.
    state: u32 = 0,
    tones: []const f64,
    harmonics: []const u16,
    /// The source that carries the small signal, a volt times `magnitude` at phase zero; `.none` where an output is named.
    source: SourceId = .none,
    magnitude: f64 = 1,
    /// The unknown that the transfers are to; `.none` for the response of all to `source`. And the node its volts are measured against, `.none` for ground.
    output: core.UnknownId = .none,
    against: core.UnknownId = .none,
    sweep: small_signal.Sweep,
    /// The products that are given, by their harmonic of each tone, every one of them in the box.
    products: []const Mix,
};

/// A sweep needs its steady state first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "qpss", "", "", "" }, .params = .{ params.state, 0, 0, 0 }, .count = 1 };
}

/// Runs one lane batch on `technique`, one lane after the other: lane `l` is session row `lanes.rows[l]` at its row of `table`. Writes into that row of `outcome` a point a
/// frequency and product, in their order, up to the first frequency whose solve did not end, and whether there was none. Allocates its planes from `gpa` and frees them before
/// it returns; the points are grown with `gpa`. Errors: `OutOfMemory`. Asserts a source or an output, and products of the box.
pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    assert(outcome.waveforms.len == outcome.converged.len);
    for (0..lanes.count()) |lane| try sweep(gpa, context, lanes, lane, table[lanes.parameterRow(lane)], outcome);
}

/// The result of one sweep: per frequency and product its frequency, which is under zero where the signal is turned over, and every unknown, complex. Copies `points` into
/// `arena`. Asserts whole points.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    const stride = 2 * (@as(usize, circuit.unknown_count) + 1);
    assert(names.len == circuit.unknown_count + 1);
    assert(points.len % stride == 0);
    _ = params;
    const varnames = try arena.dupe([]const u8, names);
    varnames[0] = "frequency";
    return .{ .plotname = "QPAC Analysis", .varnames = varnames, .is_complex = true, .npoints = points.len / stride, .data = try arena.dupe(f64, points) };
}

// ---- private ----

fn sweep(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, lane: usize, row: Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    const system = context.system;
    const n: usize = system.unknown_count;
    const session_row = lanes.rows[lane].index();
    assert((row.source == .none) != (row.output == .none));
    const state: Published = .{ .points = outcome.waveforms[lanes.prerequisite(lane, 0).index()].points.items, .count = row.tones.len, .n = n };
    const order = state.orderOf(row.harmonics, system.voltage);
    var box = try order.box(gpa, row.tones, row.harmonics, .slopes);
    defer box.deinit(gpa);
    const harmonics = try gpa.alloc(f64, 2 * n * box.mixes.len);
    defer gpa.free(harmonics);
    state.into(order, &box, harmonics);
    var about: periodic.About(technique) = try .init(gpa, context, &box, harmonics);
    defer about.deinit(gpa);

    const sides = about.sides();
    const rhs = try gpa.alloc(f64, 2 * n * sides);
    defer gpa.free(rhs);
    @memset(rhs, 0);
    // The signal stands at no product of the tones, and so does what is heard.
    if (row.source != .none) rhs[2 * system.source_rows[row.source.index()] * sides] = row.magnitude;
    if (row.output != .none) rhs[2 * row.output.index() * sides] = 1;
    if (row.against != .none) rhs[2 * row.against.index() * sides] = -1;

    const points = &outcome.waveforms[session_row].points;
    outcome.iterations[session_row] = 0;
    outcome.converged[session_row] = false;
    for (0..row.sweep.count()) |index| {
        const hertz = row.sweep.frequency(@intCast(index));
        if (!try about.solve(gpa, context, 2 * std.math.pi * hertz, if (row.source != .none) .forward else .transposed, rhs)) return;
        try points.ensureUnusedCapacity(gpa, row.products.len * 2 * (n + 1));
        for (row.products) |product| {
            var mix = product;
            var at = hertz;
            for (row.tones, mix[0..row.tones.len]) |tone, k| at += tone * @as(f64, @floatFromInt(k));
            // A transposed answer has what enters at a product at its conjugate.
            if (row.source == .none) for (&mix) |*k| {
                k.* = -k.*;
            };
            const side = about.sideOf(order.byAxis(mix)).?;
            points.appendSliceAssumeCapacity(&.{ at, 0 });
            for (0..n) |unknown| points.appendSliceAssumeCapacity(&.{ about.answer[2 * unknown * sides + side], about.answer[(2 * unknown + 1) * sides + side] });
        }
    }
    outcome.converged[session_row] = true;
}
