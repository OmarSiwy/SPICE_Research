//! Noise about the steady state of several tones: a circuit, one parameter row per lane (a steady state, an output and a frequency sweep) in; per frequency the
//! output's density, as `noise` gives it, and each source's share out. One transposed solve a frequency (`periodic.About`) says what a unit that enters any equation at any
//! product of the tones makes of the output at `f`. A source is a stationary noise, of density `1 / |f|^e`, `e` zero for a white one, times a factor `m` that goes with the
//! tones, `m^2` its density at 1 Hz. So what it brings from `f - k.f_tones` is the harmonic `k` of `m y`, `y` the answer as a wave of the phases, and its share is the sum of
//! their squares over all products, each by the density where it comes from: for every source, white or falling, the one sum over the side bands.
//! The phases that `m y` is taken at are as many as a box of two harmonics more on the last axis has: twice those of the state.
//! Cites: as `steady.box`; docs/DECISIONS.md P38, NO5 (the sign of a density).
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const carried_noise`, `pub const drops_positions`, `pub const family`, `pub const iterations_estimate`
//! - `pub const Params = struct`: one sweep.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub const Context`: what one lane batch runs on.
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const probe = @import("probe");
const exec = @import("exec");
const device = @import("device");
const technique = @import("technique");
const registry = @import("registry");
const periodic = @import("periodic");
const small_signal = @import("small_signal");
const noise_sources = small_signal.noise_sources;
const boxes = @import("steady").box;
const Box = boxes.Box;
const Published = periodic.tones.Published;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "qpnoise";

/// As `pnoise`.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .adjoint_solves, .complex_solves, .noise_definitions });

/// Every source, for a falling one is taken where it comes from.
pub const carried_noise: device.Carried = .white_and_flicker;

/// As `qpss`, whose phases it stands on.
pub const drops_positions = true;

/// The lane family the planner prices a batch as.
pub const family = .frequency;

/// It iterates no Newton: one transposed solve a frequency.
pub const iterations_estimate = 0;

/// What one lane batch runs on.
pub const Context = small_signal.Context;

/// One sweep.
pub const Params = struct {
    /// The row of the session's `qpss` table it is about, and that row's tones and harmonics.
    state: u32 = 0,
    tones: []const f64,
    harmonics: []const u16,
    /// The unknown whose noise is measured, and the node its volts are measured against, `.none` for ground.
    output: core.UnknownId,
    against: core.UnknownId = .none,
    sweep: small_signal.Sweep,
};

/// The sources along the steady state, at the phases of a box of their own.
const Folded = struct {
    box: *const Box,
    sources: *const noise_sources.Sources,
    /// Each source's factor at each phase, `[source * P + phase]`, with its density's sign; and how its density falls.
    factors: []f64,
    exponents: []f64,
    /// The answer as two real waves, `[unknown * P + phase]`, and a plane of zeros where ground reads.
    answer: [2][]f64,
    still: []const f64,
    rooms: []f64,
    room: usize,
    omega: f64 = 0,
    into: []f64 = &.{},

    /// The share of `source`, by all products it comes from.
    fn put(folded: *const Folded, source: u32, worker: u32) void {
        const sources, const box = .{ folded.sources, folded.box };
        folded.into[source] = 0;
        if (sources.follows[source]) return; // in its source's first row
        var room = folded.rooms[worker * folded.room ..][0..folded.room];
        const all, const half = .{ box.all, box.mixes.len };
        const made = [2][]f64{ take(&room, all), take(&room, all) };
        for (made) |wave| @memset(wave, 0);
        // The rows of one source add as amplitudes, each with its factor.
        var row = source;
        while (row != noise_sources.Sources.last) : (row = sources.next[row]) {
            const factor = folded.factors[row * @as(usize, all) ..][0..all];
            for (made, folded.answer) |wave, y| {
                for (wave, factor, folded.at(y, sources.row[row]), folded.at(y, sources.return_row[row])) |*sum, m, enters, leaves| sum.* += m * (enters - leaves);
            }
        }
        const harmonics = [2][]f64{ take(&room, 2 * half), take(&room, 2 * half) };
        for (made, harmonics) |wave, out| box.project(wave, folded.still, out, room);
        const a, const b = harmonics;
        const exponent = folded.exponents[source];
        var sum: f64 = 0;
        for (box.omega, 0..) |omega, product| {
            const by = 1 / box.taperOf(product);
            for ([_]f64{ 1, -1 }) |sign| {
                if (product == 0 and sign < 0) continue;
                const re, const im = .{ by * (a[product] - sign * b[half + product]), by * (sign * a[half + product] + b[product]) };
                const from = @abs(folded.omega - sign * omega);
                // At zero what falls as 1/f has no number, and is left out.
                if (exponent != 0 and from <= boxes.at_zero * folded.omega) continue;
                sum += (re * re + im * im) * if (exponent == 0) 1 else std.math.pow(f64, from / (2 * std.math.pi), -exponent);
            }
        }
        folded.into[source] = sum;
    }

    fn at(folded: *const Folded, plane: []const f64, unknown: u32) []const f64 {
        return if (unknown == folded.sources.ground) folded.still else plane[unknown * @as(usize, folded.box.all) ..][0..folded.box.all];
    }
};

/// A sweep needs its steady state first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "qpss", "", "", "" }, .params = .{ params.state, 0, 0, 0 }, .count = 1 };
}

/// Runs one lane batch on `technique`, one lane after the other: lane `l` is session row `lanes.rows[l]` at its row of `table`. Writes into that row of `outcome` a point a
/// frequency (the frequency, the output's density per root hertz, each source's share in the output's unit squared per hertz), up to the first frequency whose solve did not
/// end, and whether there was none. Allocates its planes from `gpa` and frees them before it returns; the points are grown with `gpa`. Errors: `OutOfMemory`. Asserts an
/// output of the circuit.
pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    assert(outcome.waveforms.len == outcome.converged.len);
    for (0..lanes.count()) |lane| try sweep(gpa, context, lanes, lane, table[lanes.parameterRow(lane)], outcome);
}

/// The result of one sweep: per frequency the output's density and each source's share, named `onoise_spectrum` and by source. Copies `points` into `arena`. Asserts whole points.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = params;
    _ = names;
    const columns = 2 + noise_sources.count(circuit, carried_noise);
    assert(points.len % columns == 0);
    const varnames = try arena.alloc([]const u8, columns);
    varnames[0..2].* = .{ "frequency", "onoise_spectrum" };
    try noise_sources.names(arena, circuit, carried_noise, "", varnames[2..]);
    return .{ .plotname = "QPNOISE Analysis", .varnames = varnames, .is_complex = false, .npoints = points.len / columns, .data = try arena.dupe(f64, points) };
}

// ---- private ----

fn sweep(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, lane: usize, row: Params, outcome: registry.analysis.Outcome) Allocator.Error!void {
    const system, const site = .{ context.system, context.site };
    const n: usize = system.unknown_count;
    const session_row = lanes.rows[lane].index();
    assert(row.output.index() < n and row.against != row.output);
    const state: Published = .{ .points = outcome.waveforms[lanes.prerequisite(lane, 0).index()].points.items, .count = row.tones.len, .n = n };
    const order = state.orderOf(row.harmonics, system.voltage);
    var box = try order.box(gpa, row.tones, row.harmonics, .slopes);
    defer box.deinit(gpa);
    // Two harmonics more on the last axis, all of whose phases are samples.
    var more: [boxes.axes_max]u16 = undefined;
    @memcpy(more[0..row.harmonics.len], row.harmonics);
    more[order.tone_of[row.harmonics.len - 1]] += 2;
    var fine = try order.box(gpa, row.tones, more[0..row.harmonics.len], .plain);
    defer fine.deinit(gpa);
    assert(fine.phases[0] == box.phases[0]);

    const all: usize = fine.all;
    const count: usize = noise_sources.count(context.circuit, carried_noise);
    const room = fine.room + 2 * all + 4 * fine.mixes.len;
    const memory = try gpa.alloc(f64, 2 * n * (box.mixes.len + fine.mixes.len) + 2 * n * all + count * all + count + all + room * context.pool.workerCount());
    defer gpa.free(memory);
    var rest = memory;
    const harmonics, const waves = .{ take(&rest, 2 * n * box.mixes.len), take(&rest, 2 * n * fine.mixes.len) };
    var folded: Folded = .{
        .box = &fine,
        .sources = undefined,
        .answer = .{ take(&rest, n * all), take(&rest, n * all) },
        .factors = take(&rest, count * all),
        .exponents = take(&rest, count),
        .still = still: {
            const zeros = take(&rest, all);
            @memset(zeros, 0);
            break :still zeros;
        },
        .rooms = rest,
        .room = room,
    };
    state.into(order, &box, harmonics);
    const places = try gpa.alloc(u32, box.mixes.len);
    defer gpa.free(places);
    for (places, box.mixes) |*place, mix| place.* = fine.find(mix).?;
    var about: periodic.About(technique) = try .init(gpa, context, &box, harmonics);
    defer about.deinit(gpa);

    const densities = probe.begin(site.io, site.ledger);
    const strong: usize = fine.phases[0];
    var sources: noise_sources.Sources = try .init(gpa, context.circuit, context.layout, @intCast(strong), carried_noise);
    defer sources.deinit(gpa);
    folded.sources = &sources;
    state.into(order, &fine, waves);
    for (0..n) |unknown| fine.waves(.value, waves[2 * unknown * fine.mixes.len ..][0 .. 2 * fine.mixes.len], folded.answer[0][unknown * all ..][0..all], folded.rooms[0..room]);
    const point = about.phases.point;
    for (0..fine.rows) |line| {
        for (0..n) |unknown| @memcpy(point[unknown * strong ..][0..strong], folded.answer[0][unknown * all + line * strong ..][0..strong]);
        sources.evaluate(context.circuit, context.layout, point, &about.phases.stage, context.pool);
        for (0..count) |source| {
            for (folded.factors[source * all + line * strong ..][0..strong], sources.density[source * strong ..][0..strong]) |*factor, density| factor.* = std.math.copysign(@sqrt(@abs(density)), density);
            folded.exponents[source] = sources.exponent[source * strong];
        }
    }
    probe.end(densities, site.io, site.ledger, site.worker, site.query, .evaluate, @as(u64, count) * all);

    const sides = about.sides();
    const rhs = try gpa.alloc(f64, 2 * n * sides);
    defer gpa.free(rhs);
    @memset(rhs, 0);
    rhs[2 * row.output.index() * sides] = 1;
    if (row.against != .none) rhs[2 * row.against.index() * sides] = -1;

    const points = &outcome.waveforms[session_row].points;
    outcome.iterations[session_row] = 0;
    outcome.converged[session_row] = false;
    for (0..row.sweep.count()) |index| {
        const hertz = row.sweep.frequency(@intCast(index));
        if (!try about.solve(gpa, context, 2 * std.math.pi * hertz, .transposed, rhs)) return;
        const into = try points.addManyAsSlice(gpa, 2 + count);
        // The answer at the finer phases, as two real waves.
        for (0..n) |unknown| {
            var scratch = folded.rooms[0..room];
            const pair = [2][]f64{ take(&scratch, 2 * fine.mixes.len), take(&scratch, 2 * fine.mixes.len) };
            about.wavesOf(unknown, places, pair);
            for (pair, folded.answer) |wave, plane| fine.waves(.value, wave, plane[unknown * all ..][0..all], scratch);
        }
        folded.omega, folded.into = .{ 2 * std.math.pi * hertz, into[2..] };
        context.pool.run(@intCast(count), &folded, Folded.put);
        var total: f64 = 0;
        for (into[2..]) |share| total += share;
        into[0..2].* = .{ hertz, @sqrt(total) };
    }
    outcome.converged[session_row] = true;
}
