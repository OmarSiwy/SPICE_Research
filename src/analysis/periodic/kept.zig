//! Whether a period that was found is the circuit's: one run in time from
//! its own start, on a finer grid than it was found on, and how far its
//! waves are off by their means and first harmonics, over their swings.
//! A period of harmonic balance is held against its own run alone
//! (`strayedFrom`), which sees every wave but a slow one: a filter of a
//! thousand periods ends within a thousandth of where it began however wrong
//! it stands. Shooting has the period's map as well (`finer`): what is left
//! between the run's two ends goes through it, so a slow node is told by how
//! far it would drift.
//! Cites: docs/DECISIONS.md P15, P24, P36; Aprille and Trick, Proc. IEEE
//! 60(1), 1972 (the period's map).
//!
//! Contents:
//! - `pub fn strayedFrom(comptime T: type, gpa: Allocator, context: anytype, hold: Hold, start: []const f64, length: f64, found: []const f64, samples: usize, patient: bool) Allocator.Error!Strayed`
//! - `pub fn sourcesStray(circuit: *const Circuit, samples: usize, length: f64, share: f64) bool`
//! - `pub fn finer(comptime T: type, gpa: Allocator, context: anytype, hold: Hold, flow: *Flow(T), half: *const Steps, start: []f64, length: *f64, pinned: u32) Allocator.Error!struct { Strayed, ?Flow(T) }`
//! - `pub fn patience(accuracy: core.Accuracy) u16`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const registry = @import("registry");
const shooting = @import("steady").shooting;
const Flow = @import("flow.zig").Flow;
const Grid = @import("flow.zig").Grid;
const Hold = @import("balance.zig").Hold;
const Steps = @import("stepped.zig").Steps;
const Circuit = core.circuit.Circuit;
const Strayed = registry.analysis.Strayed;

/// The least steps of the period in time that decides whether a balance stands.
const steps_checked = 1024;

/// How far a coarse look may be off for the found one to stand: a third of what is told.
const looked_max = Strayed.told / 3.0;

/// The mean of a wave over its period, twice its first harmonic, and between what it swings.
const Wave = struct {
    mean: f64 = 0,
    first: [2]f64 = @splat(0),
    low: f64 = std.math.inf(f64),
    high: f64 = -std.math.inf(f64),

    /// A point at the share `place` of the period, which stands for the share `part` of it.
    fn add(wave: *Wave, place: f64, part: f64, value: f64) void {
        const angle = 2 * std.math.pi * place;
        wave.mean += part * value;
        wave.first[0] += 2 * part * value * @cos(angle);
        wave.first[1] += 2 * part * value * @sin(angle);
        wave.low = @min(wave.low, value);
        wave.high = @max(wave.high, value);
    }

    /// The point `at` of `count` equal ones.
    fn addOf(wave: *Wave, at: usize, count: usize, value: f64) void {
        const part = 1 / @as(f64, @floatFromInt(count));
        wave.add(@as(f64, @floatFromInt(at)) * part, part, value);
    }

    /// How far `other`'s mean or first harmonic is from `wave`'s, over the larger swing; zero up to `floor`.
    fn apart(wave: Wave, other: Wave, floor: f64) f64 {
        const off = @max(@abs(wave.mean - other.mean), std.math.hypot(wave.first[0] - other.first[0], wave.first[1] - other.first[1]));
        return if (off > floor) off / (@max(wave.high, other.high) - @min(wave.low, other.low)) else 0;
    }
};

/// The unknown whose wave a period in time from `start` does not keep, and how far it is off by its mean or its first harmonic, over its
/// swing (DECISIONS P15), or that a step of it fails. `found[unknown * samples + sample]` is the period of `length` that was found, of a circuit that holds `hold`.
/// A step takes `itl4` iterations at the most, or as many as an operating point with patience, which a period that was hard to find asks for.
/// A run of one step more than there are samples serves where it keeps them all and no source has more between the samples than in them; else a run of `steps_checked` or more decides.
pub fn strayedFrom(comptime T: type, gpa: Allocator, context: anytype, hold: Hold, start: []const f64, length: f64, found: []const f64, samples: usize, patient: bool) Allocator.Error!Strayed {
    assert(found.len == start.len * samples);
    // Not on the samples' own grid: what folds onto the first harmonic there would fold alike.
    for ([_]usize{ samples + 1, @max(steps_checked, 2 * samples) }, [_]bool{ false, true }) |steps, decides| {
        var flow: Flow(T) = try .init(gpa, context, 1, @intCast(steps), false, .{});
        defer flow.deinit(gpa);
        flow.hold(0, hold.source, hold.volts);
        // By its own points alone. Begun at `found`, a step with several solutions would take the one that is to be judged (DECISIONS P24).
        flow.foretells = true;
        if (patient) flow.limit = patience(context.accuracy);
        try flow.period(gpa, context, start, &.{length});
        if (flow.failed[0]) continue;
        var furthest: Strayed = .{};
        for (0..start.len) |unknown| {
            var ran: Wave = .{};
            for (0..steps) |step| ran.addOf(step, steps, flow.point(step)[unknown]);
            var had: Wave = .{};
            for (found[unknown * samples ..][0..samples], 0..) |value, sample| had.addOf(sample, samples, value);
            // What Newton may leave of a level is no matter of the samples.
            const floor = context.accuracy.reltol * @max(@abs(ran.low), @abs(ran.high)) + floorOf(context, unknown);
            const share = ran.apart(had, floor);
            if (share > furthest.share) furthest = .{ .unknown = .from(@intCast(unknown)), .share = share };
        }
        if (decides or furthest.share < looked_max and !sourcesStray(context.circuit, samples, length, looked_max)) return furthest;
    }
    return .{ .unsolved = true };
}

/// Whether `samples` points of the period miss a source: a sine above the harmonics they hold, or corners whose mean or first harmonic
/// is another on a fine grid by more than `share` of the swing.
// ponytail: a pulse shorter than a thousandth of the period is missed; take the mean between its corners if one ever is that short.
pub fn sourcesStray(circuit: *const Circuit, samples: usize, length: f64, share: f64) bool {
    const waveform = core.circuit.waveform;
    const sources = circuit.voltage_sources;
    return for (sources.shapes, sources.parameter_starts) |shape, first| {
        const parameters = sources.parameters[first..];
        const strays = switch (shape) {
            .constant, .step, .exponential => false, // these repeat only where they stand still (`waveform.repeats`)
            .sine => 2 * parameters[2] * length > @as(f64, @floatFromInt(samples)),
            .pulse, .pwl => corners: {
                var waves: [2]Wave = @splat(.{});
                for (&waves, [_]usize{ steps_checked, samples }) |*wave, count| for (0..count) |at| {
                    wave.addOf(at, count, waveform.steadyValue(shape, parameters, length * @as(f64, @floatFromInt(at)) / @as(f64, @floatFromInt(count))));
                };
                break :corners waves[0].apart(waves[1], 0) > share;
            },
        };
        if (strays) break true;
    } else false;
}

/// How far the period that `flow` found is from the one on `half`, its steps cut in two: the unknown that is furthest off, by its mean or its first harmonic over
/// its swing, or that a step fails. From `start` one period runs on the halves; what its end leaves of a period is carried through the found one's map, as a round of
/// shooting does, and the whole orbit with it. So the flow that is returned, `start` and `length` are the halves' own period by that round, of whose error what they
/// moved by is the larger part or all. `pinned` is the unknown of the phase condition, or `shooting.driven`. Caller owns the flow and keeps `half`; null where a step failed.
/// Errors: `OutOfMemory`. Asserts a flow of one lane with the map of its last period, which is `length` long from `start`.
pub fn finer(comptime T: type, gpa: Allocator, context: anytype, hold: Hold, flow: *Flow(T), half: *const Steps, start: []f64, length: *f64, pinned: u32) Allocator.Error!struct { Strayed, ?Flow(T) } {
    const n = start.len;
    const points = @as(usize, flow.steps) + 1;
    assert(flow.lane_count == 1 and half.places.items.len == 2 * points - 1);
    var run: Flow(T) = try .init(gpa, context, 1, 2 * flow.steps, false, half.grid());
    errdefer run.deinit(gpa);
    run.hold(0, hold.source, hold.volts);
    run.limit = patience(context.accuracy);
    run.foretells = true;
    try run.period(gpa, context, start, length[0..1]);
    var update: shooting.Update = try .init(gpa, @intCast(n), &.{pinned});
    defer update.deinit(gpa);
    const memory = try gpa.alloc(f64, n * (points + 1));
    defer gpa.free(memory);
    const mismatch, const found = .{ memory[0..n], memory[n..] };
    for (mismatch, run.point(run.steps), start) |*miss, end, begun| miss.* = end - begun;
    update.start(mismatch, context.pool, context.width);
    while (!run.failed[0] and update.running()) update.take(flow.carry(context, update.by, update.stretch, false), context.pool, context.width);
    // A map of a period that outgrows a number says nothing of it.
    if (run.failed[0] or !std.math.isFinite(update.krylov.estimate[0])) {
        run.deinit(gpa);
        return .{ .{ .unsolved = true }, null };
    }
    for (0..points) |at| @memcpy(found[at * n ..][0..n], flow.point(at));
    _ = flow.carry(context, update.by, update.stretch, true);
    for (start, update.by) |*value, by| value.* += by;
    length.* += update.stretch[0] * length.*;
    var furthest: Strayed = .{ .halved = true };
    for (0..n) |unknown| {
        // From the start's level on: over unlike steps the harmonic of a level is not quite zero.
        const level = found[unknown];
        var had: Wave = .{};
        var moved: Wave = .{};
        var before: f64 = 0;
        for (0..points) |at| {
            const value = found[at * n + unknown];
            const by = flow.point(at)[unknown] - value;
            run.orbit[2 * at * n + unknown] += by;
            if (at > 0) run.orbit[(2 * at - 1) * n + unknown] += (before + by) / 2;
            before = by;
            had.add(flow.grid.places[at], partOf(flow.grid, at), value - level);
        }
        // Each by all of its own points: a spike between two of the found one's is the same charge only so.
        for (0..2 * points - 1) |at| moved.add(run.grid.places[at], partOf(run.grid, at), run.point(at)[unknown] - level);
        // What is left of a level behind Newton's last round, whose error goes with the square.
        const floor = context.accuracy.reltol * context.accuracy.reltol * (@abs(level) + had.high - had.low) + floorOf(context, unknown);
        const share = had.apart(moved, floor);
        if (!(share <= furthest.share)) furthest = .{ .unknown = .from(@intCast(unknown)), .share = share, .halved = true };
    }
    return .{ furthest, run };
}

/// The iterations a step gets where there is patience.
pub fn patience(accuracy: core.Accuracy) u16 {
    return @max(accuracy.itl1, accuracy.itl4);
}

// ---- private ----

/// The share of the period that point `at` stands for, half of both steps beside it.
fn partOf(grid: Grid, at: usize) f64 {
    return ((if (at > 0) grid.shareOf(at) else 0) + (if (at + 1 < grid.places.len) grid.shareOf(at + 1) else 0)) / 2;
}

/// What SPICE lets open of an unknown at zero.
fn floorOf(context: anytype, unknown: usize) f64 {
    return if (context.system.voltage[unknown]) context.accuracy.vntol else context.accuracy.abstol;
}
