//! The operating point's continuation ladder, per lane: each lane's Newton
//! verdict and iteration count at the end of a solve in; the next solve it
//! runs (its diagonal gmin, its share of the sources, whether it holds its
//! nodesets, its iteration limit and where its iterate starts), or its
//! final verdict, out. As ngspice's `CKTop` climbs it: plain Newton, its
//! nodesets held until it first passes and then released; then gmin
//! stepping (`gminsteps` 1: ngspice's dynamic gmin, its factor grown on an
//! easy rung, shrunk on a hard one, and its fourth root taken on a failed
//! one, which restarts from the last converged rung; more than 1: the fixed
//! spice3 ladder), each rung at most `itl2` iterations and the last solve,
//! with no diagonal, at most `itl1`; then, with dynamic gmin, the same
//! steps taken in the devices' own `gmin` (ngspice's `new_gmin`), on a lane
//! by itself (`Phase.waiting`); then source stepping (`srcsteps` 1:
//! Gillespie's, every source at zero, under ten decades of gmin if that
//! fails, then raised by an adaptive step; more than 1: the fixed spice3
//! ladder), each solve at most `itl2`; and last a solve from where the
//! caller let the circuit settle in time (ngspice's `OPtran`), by itself
//! too. A step count of 0 skips its rung.
//! Every rung holds the nodesets as plain Newton does, and the solve that ends the climb is run once more from there without them (ngspice holds them in the
//! first rung alone, where a diagonal of 1 mS drowns every cell, and forgets them); where no rung ends so, the lane climbs again as if it had none.
//! A lane that starts near its answer (P4's start) has `itl4` iterations to
//! reach it before it climbs from zero as above.
//! A lane that converged may climb again for a sweep's next point: warm,
//! from where its iterate stands within `itl2` and, if that fails, from
//! zero on the whole ladder (ngspice's `dctrcurv.c`, which then calls
//! `CKTop`), or cold, from zero on the whole ladder.
//! Every number is SPICE's own option or a constant of `cktop.c`. Each lane
//! climbs on its own: a lane decides only from its own verdicts and moves
//! only its own entries, and a lane that has finished never changes again,
//! so its bytes equal its run alone. The ladder records, per lane, the rung
//! it converged on and the iterations each rung took.
//! Cites: ngspice `cktop.c` (`CKTop`, `dynamic_gmin`, `new_gmin`, `spice3_gmin`,
//! `gillespie_src`, `spice3_src`), `optran.c` and `niiter.c` (`ipass`: the released
//! nodesets force one more iteration), read at ngspice 45.2; ESpice `main`
//! `src/analysis/dc/op_ladder.zig` and `src/solver/converger.zig` at
//! 9578555 (a held solve, the restart point of both stepping rungs)
//! (docs/PROVENANCE.md); docs/DECISIONS.md C1 to C11, C22.
//!
//! Contents:
//! - `pub const Rung`, from `rungs.zig` with the next two: plain Newton, gmin stepping, the devices' own, source stepping, a transient.
//! - `pub const Record`: how one lane's operating point was reached.
//! - `pub const Options`: the accuracy options the ladder reads.
//! - `pub const Ladder = struct`: the ladder state of every lane of a batch.
//!     - `pub fn init(gpa: Allocator, lane_count: u32, unknown_count: u32, options: Options) Allocator.Error!Ladder`
//!     - `pub fn deinit(ladder: *Ladder, gpa: Allocator) void`
//!     - `pub fn hold(ladder: *Ladder, lane: usize) void`
//!     - `pub fn nearStart(ladder: *Ladder, lane: usize) ?u16`
//!     - `pub fn settle(ladder: *Ladder, lane: usize, iterations: u32) void`
//!     - `pub fn warmStart(ladder: *Ladder, lane: usize) u16`
//!     - `pub fn coldStart(ladder: *Ladder, lane: usize) u16`
//!     - `pub fn lastStart(ladder: *Ladder, lane: usize) u16`
//!     - `pub fn copyLane(ladder: *Ladder, lane: usize, other: *const Ladder, other_lane: usize) void`
//!     - `pub fn waits(ladder: Ladder, lane: usize) bool`
//!     - `pub fn startDeviceGmin(ladder: *Ladder, lane: usize) u16`
//!     - `pub fn startSettled(ladder: *Ladder, lane: usize) u16`
//!     - `pub fn refuseSettled(ladder: *Ladder, lane: usize) void`
//!     - `pub fn acceptSettled(ladder: *Ladder, lane: usize) void`
//!     - `pub fn isLast(ladder: Ladder, lane: usize) bool`
//!     - `pub fn startsCold(ladder: Ladder, lane: usize) bool`
//!     - `pub fn ends(ladder: Ladder, lane: usize) bool`
//!     - `pub fn loading(ladder: Ladder) bool`
//!     - `pub fn advance(ladder: *Ladder, state: *newton.State, x: []f64) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const newton = @import("newton.zig");
const rungs = @import("rungs.zig");

/// A rung of the ladder: what made a lane's operating point (`rungs.zig`).
pub const Rung = rungs.Rung;
/// How one lane's operating point was reached.
pub const Record = rungs.Record;
/// The accuracy options the ladder reads, SPICE's own.
pub const Options = rungs.Options;

/// The ladder state of every lane of one batch, one array per field.
/// Hot: `diagonal`, `scale` and `held`, which the homotopy load reads every
/// iteration; the rest is read once per solve.
pub const Ladder = struct {
    lane_count: u32,
    unknown_count: u32,
    options: Options,
    /// Where each lane stands.
    phases: []Phase,
    /// The diagonal conductance each lane's solve loads on every node, in
    /// siemens; 0 off the gmin rungs.
    diagonal: []f64,
    /// The share of every source each lane's solve loads; 1 off source stepping.
    scale: []f64,
    /// Whether each lane's solve holds its nodesets.
    held: []bool,
    /// Whether each lane has nodesets that its climb heeds, held at the moment or let go.
    given: []bool,
    /// The `gmin` each lane's solve has its devices read, in siemens; 0 for
    /// their cards' own. The caller sets the cards.
    device_gmin: []f64,
    /// Gmin stepping's factor, or source stepping's raise.
    step: []f64,
    /// The last diagonal, or the last source share, a rung converged at.
    good: []f64,
    /// Rungs taken on a fixed ladder, or on the sources-off decades.
    rungs: []u32,
    /// Whether `advance` replaced each lane's iterate: a restart from zero
    /// or from the last converged rung.
    moved: []bool,
    records: []Record,
    /// Each lane's unknowns at its last converged rung (ngspice's `OldRhsOld`).
    saved: []f64,
    /// Lanes whose solve loads a diagonal, scaled sources or holds.
    loading_lanes: u32,
    /// The allocations the float and flag columns above are parts of.
    floats: []f64,
    flags: []bool,

    /// Allocates the state of `lane_count` lanes over `unknown_count`
    /// unknowns, every lane on plain Newton. Caller owns the result and
    /// must `deinit` it with `gpa`.
    /// Asserts that the batch has a lane and an unknown.
    pub fn init(gpa: Allocator, lane_count: u32, unknown_count: u32, options: Options) Allocator.Error!Ladder {
        assert(lane_count >= 1);
        assert(unknown_count >= 1);
        const phases = try gpa.alloc(Phase, lane_count);
        errdefer gpa.free(phases);
        const floats = try gpa.alloc(f64, (5 + @as(usize, unknown_count)) * lane_count);
        errdefer gpa.free(floats);
        const flags = try gpa.alloc(bool, 3 * @as(usize, lane_count));
        errdefer gpa.free(flags);
        const taken = try gpa.alloc(u32, lane_count);
        errdefer gpa.free(taken);
        const records = try gpa.alloc(Record, lane_count);
        @memset(phases, .plain);
        @memset(floats, 0);
        @memset(flags, false);
        @memset(taken, 0);
        @memset(records, .{});
        const lanes: usize = lane_count;
        const ladder: Ladder = .{
            .lane_count = lane_count,
            .unknown_count = unknown_count,
            .options = options,
            .phases = phases,
            .diagonal = floats[0..lanes],
            .scale = floats[lanes..][0..lanes],
            .step = floats[2 * lanes ..][0..lanes],
            .good = floats[3 * lanes ..][0..lanes],
            .device_gmin = floats[4 * lanes ..][0..lanes],
            .saved = floats[5 * lanes ..],
            .held = flags[0..lanes],
            .moved = flags[lanes..][0..lanes],
            .given = flags[2 * lanes ..],
            .rungs = taken,
            .records = records,
            .loading_lanes = 0,
            .floats = floats,
            .flags = flags,
        };
        @memset(ladder.scale, 1);
        return ladder;
    }

    /// Frees the arrays with the `gpa` that `init` allocated them from.
    pub fn deinit(ladder: *Ladder, gpa: Allocator) void {
        gpa.free(ladder.phases);
        gpa.free(ladder.floats);
        gpa.free(ladder.flags);
        gpa.free(ladder.rungs);
        gpa.free(ladder.records);
        ladder.* = undefined;
    }

    /// Makes `lane`'s plain Newton hold its nodesets until it first passes, and every rung behind it to the end of the climb.
    /// Call it before the first iteration, once per lane that has nodesets.
    /// Asserts that the lane has not started.
    pub fn hold(ladder: *Ladder, lane: usize) void {
        assert(ladder.phases[lane] == .plain or ladder.phases[lane] == .cold);
        assert(!ladder.held[lane]);
        ladder.phases[lane] = .held;
        ladder.given[lane] = true;
        ladder.held[lane] = true;
        ladder.loading_lanes += 1;
    }

    /// Records that `lane` converged on plain Newton in `iterations`
    /// iterations run outside the ladder's own solves (B4's shared nominal
    /// factor): its phase is final and its record names plain Newton, as
    /// `advance` leaves a lane plain Newton settled.
    /// Asserts the lane is on plain Newton, not held.
    pub fn settle(ladder: *Ladder, lane: usize, iterations: u32) void {
        assert(ladder.phases[lane] == .plain);
        assert(!ladder.held[lane]);
        ladder.phases[lane] = .converged;
        ladder.records[lane].converged_on = .plain;
        ladder.records[lane].iterations.getPtr(.plain).* += iterations;
        assert(ladder.records[lane].total() >= iterations);
    }

    /// Tells `lane`, at the start of a cold climb, that its iterate stands
    /// near its answer (P4's start): plain Newton within `itl4`, SPICE's limit for a solve
    /// that starts from a prediction, then, if that fails, the whole ladder
    /// from zero. Returns the limit of its first solve, or null, the lane
    /// left as it is, when it holds nodesets.
    pub fn nearStart(ladder: *Ladder, lane: usize) ?u16 {
        if (ladder.phases[lane] == .held) return null;
        assert(ladder.phases[lane] == .plain or ladder.phases[lane] == .cold);
        assert(!ladder.loads(lane));
        ladder.phases[lane] = .warm;
        return ladder.options.itl4;
    }

    /// Starts `lane`, whose climb converged, on a sweep's next point from
    /// where its iterate stands: plain Newton within `itl2`, then, if that
    /// fails, the whole ladder from zero; its record cleared. Returns the
    /// limit of the solve it starts, for `newton.State.restart`. The caller
    /// sets the point, the iterate and the devices' previous point.
    /// Asserts that the lane's climb converged.
    pub fn warmStart(ladder: *Ladder, lane: usize) u16 {
        assert(ladder.phases[lane] == .converged);
        assert(!ladder.loads(lane));
        ladder.phases[lane] = .warm;
        ladder.records[lane] = .{};
        return ladder.options.itl2;
    }

    /// Starts `lane`, whose climb has ended, on a new point from zero on the
    /// whole ladder, as a lane that has not started; its record cleared.
    /// Returns the limit of the solve it starts. The caller sets the point,
    /// a zero iterate and a zero previous point for its devices.
    /// Asserts that the lane's climb has ended.
    pub fn coldStart(ladder: *Ladder, lane: usize) u16 {
        assert(ladder.phases[lane] == .converged or ladder.phases[lane] == .failed);
        assert(!ladder.loads(lane));
        ladder.phases[lane] = .cold;
        ladder.step[lane] = 0;
        ladder.good[lane] = 0;
        ladder.rungs[lane] = 0;
        ladder.records[lane] = .{};
        return ladder.options.itl1;
    }

    /// Puts `lane`, whose every rung failed, on plain Newton from zero once more and returns that solve's iteration limit. Its record goes on.
    /// Asserts a lane that failed.
    pub fn lastStart(ladder: *Ladder, lane: usize) u16 {
        assert(ladder.phases[lane] == .failed);
        assert(!ladder.loads(lane));
        ladder.phases[lane] = .last;
        return ladder.options.itl1;
    }

    /// Makes `lane` stand where `other`'s lane `other_lane`, whose climb left
    /// it or ended, does: its record and its last converged rung with it.
    /// Asserts ladders of one circuit and a lane that loads nothing.
    pub fn copyLane(ladder: *Ladder, lane: usize, other: *const Ladder, other_lane: usize) void {
        assert(ladder.unknown_count == other.unknown_count);
        assert(!other.loads(other_lane) and !ladder.loads(lane));
        ladder.phases[lane] = other.phases[other_lane];
        ladder.given[lane] = other.given[other_lane];
        ladder.records[lane] = other.records[other_lane];
        for (0..ladder.unknown_count) |unknown| {
            ladder.saved[laneIndex(unknown, lane, ladder.lane_count)] = other.saved[laneIndex(unknown, other_lane, other.lane_count)];
        }
    }

    /// Whether `lane` has left the batch's climb for the rung that steps the
    /// devices' own `gmin`: cards are a batch's, so it is climbed by itself.
    pub fn waits(ladder: Ladder, lane: usize) bool {
        return ladder.phases[lane] == .waiting;
    }

    /// Starts `lane`, which waits, on its devices' own `gmin`, from zero:
    /// the caller sets a zero iterate, a zero previous point and, before
    /// every solve from now on, the cards `device_gmin` asks for. Returns
    /// the limit of the solve it starts. If the rung fails, source stepping follows.
    pub fn startDeviceGmin(ladder: *Ladder, lane: usize) u16 {
        assert(ladder.waits(lane));
        ladder.phases[lane] = .device_gmin;
        ladder.step[lane] = ladder.options.gminfactor;
        ladder.good[lane] = rungs.dynamic_gmin_start;
        ladder.device_gmin[lane] = rungs.dynamic_gmin_start / ladder.options.gminfactor;
        ladder.held[lane] = ladder.given[lane];
        ladder.loading_lanes += @intFromBool(ladder.held[lane]);
        return ladder.options.itl2;
    }

    /// Starts `lane`, whose climb failed on every rung, on plain Newton from
    /// where the caller let the circuit settle in time, within `itl1`; the
    /// caller sets the iterate and its devices' previous point. Returns the
    /// limit of the solve.
    pub fn startSettled(ladder: *Ladder, lane: usize) u16 {
        assert(ladder.phases[lane] == .failed);
        assert(!ladder.loads(lane));
        ladder.phases[lane] = .settled;
        return ladder.options.itl1;
    }

    /// Takes back the point that `lane`'s solve of `startSettled` ended on, if it did: the caller found it to be none.
    pub fn refuseSettled(ladder: *Ladder, lane: usize) void {
        ladder.phases[lane] = .failed;
        ladder.records[lane].converged_on = null;
    }

    /// Ends the climb of `lane`, which failed on every rung, at the point the
    /// caller let it settle at: no solve can confirm one whose level only a charge holds.
    pub fn acceptSettled(ladder: *Ladder, lane: usize) void {
        _ = ladder.startSettled(lane);
        _ = ladder.finish(lane, .transient);
    }

    /// Whether `lane` is on the solve of `lastStart`.
    pub fn isLast(ladder: Ladder, lane: usize) bool {
        return ladder.phases[lane] == .last;
    }

    /// Whether `lane` has just been moved to a plain Newton from zero, which
    /// begins as the first solve of a session does, junctions included. The
    /// ladder's own rungs from zero do not.
    pub fn startsCold(ladder: Ladder, lane: usize) bool {
        return ladder.moved[lane] and ladder.phases[lane] == .cold;
    }

    /// Whether `lane` is on a solve of the circuit as it is, whose point
    /// would end its climb: nothing loaded, the devices' own `gmin`.
    pub fn ends(ladder: Ladder, lane: usize) bool {
        return switch (ladder.phases[lane]) {
            .converged, .failed, .waiting => false,
            else => !ladder.loads(lane) and ladder.device_gmin[lane] == 0,
        };
    }

    /// Whether some lane's solve loads a diagonal, scaled sources or holds:
    /// whether the homotopy load has anything to do this iteration.
    pub fn loading(ladder: Ladder) bool {
        assert(ladder.loading_lanes <= ladder.lane_count);
        return ladder.loading_lanes > 0;
    }

    /// The ladder's stage after `newton.accept`: every lane whose solve has
    /// ended and that has not finished takes its next solve (restarted in
    /// `state`) or its final verdict, its iterations added to its record.
    /// `x` is the unknown plane without ground, `unknown_count` entries of
    /// the batch's lanes; a lane that restarts from zero or from its last
    /// converged rung has its entries replaced and `moved` set, and the
    /// caller must make that its devices' previous point. Returns whether
    /// some lane moved. Allocates nothing.
    /// Asserts the size of `x`.
    pub fn advance(ladder: *Ladder, state: *newton.State, x: []f64) bool {
        assert(x.len == @as(usize, ladder.unknown_count) * ladder.lane_count);
        assert(state.verdicts.len == ladder.lane_count);
        @memset(ladder.moved, false);
        var any_moved = false;
        for (0..ladder.lane_count) |lane| {
            const verdict = state.verdicts[lane];
            const phase = ladder.phases[lane];
            if (verdict == .active or phase == .converged or phase == .failed or phase == .waiting) continue;
            ladder.records[lane].iterations.getPtr(rungOf(phase)).* += state.iterations[lane];
            const iterations = state.iterations[lane];
            const was_loading = ladder.loads(lane);
            const start = ladder.next(lane, verdict == .converged, iterations, x);
            ladder.place(lane, start, x);
            switch (start) {
                .finish => state.verdicts[lane] = if (ladder.phases[lane] == .converged) .converged else .failed,
                .keep, .restore, .zero => state.restart(lane, ladder.limitOf(lane, state)),
            }
            any_moved = any_moved or ladder.moved[lane];
            const is_loading = ladder.loads(lane);
            ladder.loading_lanes = ladder.loading_lanes + @intFromBool(is_loading) - @intFromBool(was_loading);
        }
        return any_moved;
    }

    // ---- private ----

    /// Whether `lane`'s solve loads anything into the system.
    fn loads(ladder: Ladder, lane: usize) bool {
        return ladder.held[lane] or ladder.diagonal[lane] != 0 or ladder.scale[lane] != 1;
    }

    /// The iteration limit of the solve `lane` starts: `itl1` for plain
    /// Newton's release (what its hold left of it) and gmin stepping's last
    /// solve, `itl2` on every other rung.
    fn limitOf(ladder: Ladder, lane: usize, state: *const newton.State) u16 {
        assert(state.verdicts[lane] != .active);
        const limit = switch (ladder.phases[lane]) {
            // Released nodesets: the hold's iterations came out of the same `itl1`.
            .plain => ladder.options.itl1 - state.iterations[lane],
            .gmin_final, .device_gmin_final, .cold => ladder.options.itl1,
            .warm, .gmin_dynamic, .gmin_fixed, .device_gmin, .source_zero, .source_zero_gmin, .source_dynamic, .source_fixed => ladder.options.itl2,
            .held, .settled, .last, .waiting, .converged, .failed => unreachable,
        };
        assert(limit >= 1);
        return limit;
    }

    /// The transition of `lane` from the solve that just ended, as
    /// `cktop.c` writes it: updates the lane's phase and rung values and
    /// returns where its next iterate starts.
    fn next(ladder: *Ladder, lane: usize, converged: bool, iterations: u16, x: []f64) Start {
        const options = ladder.options;
        assert(ladder.diagonal[lane] >= 0);
        assert(ladder.scale[lane] >= 0 and ladder.scale[lane] <= 1);
        switch (ladder.phases[lane]) {
            .held => {
                if (converged and iterations < options.itl1) {
                    // INITFIX passed: release the nodesets; ngspice's `ipass` forces one more iteration.
                    ladder.held[lane] = false;
                    ladder.phases[lane] = .plain;
                    return .keep;
                }
                return if (ladder.records[lane].adrift) ladder.finish(lane, null) else ladder.startGmin(lane);
            },
            .plain, .cold => return if (converged) ladder.finish(lane, .plain) else if (ladder.records[lane].adrift) ladder.finish(lane, null) else ladder.startGmin(lane),
            // The solve behind a climb that held its nodesets, without them.
            else => if (!converged and ladder.given[lane] and !ladder.held[lane]) return ladder.finish(lane, null),
        }
        switch (ladder.phases[lane]) {
            .warm => {
                if (converged) return ladder.finish(lane, .plain);
                ladder.phases[lane] = .cold;
                return .zero;
            },
            .gmin_dynamic => return ladder.dynamicGmin(lane, &ladder.diagonal[lane], rungs.dynamic_factor_min, converged, iterations, x),
            .device_gmin => return ladder.dynamicGmin(lane, &ladder.device_gmin[lane], rungs.device_factor_min, converged, iterations, x),
            .device_gmin_final => return if (converged) ladder.finish(lane, .device_gmin) else ladder.startSource(lane),
            .settled => return ladder.finish(lane, if (converged) .transient else null),
            .last => return ladder.finish(lane, if (converged) .plain else null),
            .gmin_fixed => {
                ladder.rungs[lane] += 1;
                if (converged and ladder.rungs[lane] <= options.gminsteps) {
                    ladder.diagonal[lane] /= options.gminfactor;
                    return .keep;
                }
                return ladder.finalGmin(lane);
            },
            .gmin_final => {
                if (converged) return ladder.finish(lane, .gmin);
                if (options.gminsteps != 1 or !options.device_gmin) return ladder.startSource(lane);
                ladder.phases[lane] = .waiting;
                ladder.held[lane] = false;
                return .finish;
            },
            .source_zero => {
                if (converged) return ladder.raiseSources(lane, x);
                // gillespie_src: the sources-off solve again under ten decades of gmin, from 1e10 gmin.
                ladder.phases[lane] = .source_zero_gmin;
                ladder.diagonal[lane] = options.gmin * rungs.sources_off_gmin_ratio;
                ladder.rungs[lane] = 0;
                return .keep;
            },
            .source_zero_gmin => {
                if (!converged) return ladder.finish(lane, null);
                ladder.rungs[lane] += 1;
                ladder.diagonal[lane] /= 10;
                if (ladder.rungs[lane] <= rungs.sources_off_decades) return .keep;
                ladder.diagonal[lane] = 0;
                return ladder.raiseSources(lane, x);
            },
            .source_dynamic => return ladder.gillespie(lane, converged, iterations, x),
            .source_fixed => {
                if (!converged) return ladder.finish(lane, null);
                ladder.rungs[lane] += 1;
                if (ladder.rungs[lane] > options.srcsteps) return ladder.finish(lane, .source);
                const taken: f64 = @floatFromInt(ladder.rungs[lane]);
                ladder.scale[lane] = taken / @as(f64, @floatFromInt(options.srcsteps));
                return .keep;
            },
            .held, .plain, .cold, .waiting, .converged, .failed => unreachable,
        }
    }

    /// One rung of `dynamic_gmin` ended, or of `new_gmin`: `stepped` is the
    /// diagonal of the one, the devices' own gmin of the other, whose factor
    /// a hard rung takes no lower than `hard_factor_min`.
    fn dynamicGmin(ladder: *Ladder, lane: usize, stepped: *f64, hard_factor_min: f64, converged: bool, iterations: u16, x: []f64) Start {
        const options = ladder.options;
        const target = options.gmin;
        const factor = &ladder.step[lane];
        const diagonal = stepped;
        assert(factor.* >= 1);
        assert(diagonal.* > 0);
        defer assert(factor.* >= 1);
        if (converged) {
            if (diagonal.* <= target) return ladder.finalGmin(lane);
            ladder.save(lane, x);
            if (iterations <= options.itl2 / 4) factor.* = @min(factor.* * @sqrt(factor.*), options.gminfactor);
            if (iterations > 3 * @as(u32, options.itl2) / 4) factor.* = @max(@sqrt(factor.*), hard_factor_min);
            ladder.good[lane] = diagonal.*;
            if (diagonal.* < factor.* * target) {
                factor.* = diagonal.* / target;
                diagonal.* = target;
            } else {
                diagonal.* /= factor.*;
            }
            return .keep;
        }
        if (factor.* < rungs.dynamic_factor_min) return ladder.finalGmin(lane);
        factor.* = @sqrt(@sqrt(factor.*));
        diagonal.* = ladder.good[lane] / factor.*;
        return .restore;
    }

    /// One raising solve of `gillespie_src` ended.
    fn gillespie(ladder: *Ladder, lane: usize, converged: bool, iterations: u16, x: []f64) Start {
        const itl2 = ladder.options.itl2;
        const raise = &ladder.step[lane];
        const scale = &ladder.scale[lane];
        const good = &ladder.good[lane];
        assert(scale.* >= good.*);
        assert(raise.* > 0);
        defer assert(scale.* <= 1);
        var start: Start = .keep;
        if (converged) {
            good.* = scale.*;
            ladder.save(lane, x);
            scale.* = good.* + raise.*;
            if (iterations <= itl2 / 4) raise.* *= 1.5;
            if (iterations > 3 * @as(u32, itl2) / 4) raise.* *= 0.5;
        } else {
            if (scale.* - good.* < rungs.source_gap_min) return ladder.finish(lane, null);
            raise.* = @min(raise.* / 10, rungs.source_raise_max);
            scale.* = good.*;
            start = .restore;
        }
        scale.* = @min(scale.*, 1);
        if (good.* >= 1) return ladder.finish(lane, .source);
        if (raise.* < rungs.source_raise_min) return ladder.finish(lane, null);
        return start;
    }

    /// Gmin stepping as `gminsteps` chooses, or source stepping when it is 0; the nodesets held, if the climb heeds any.
    fn startGmin(ladder: *Ladder, lane: usize) Start {
        const options = ladder.options;
        ladder.diagonal[lane] = 0;
        ladder.scale[lane] = 1;
        ladder.held[lane] = ladder.given[lane];
        switch (options.gminsteps) {
            0 => return ladder.startSource(lane),
            1 => {
                ladder.phases[lane] = .gmin_dynamic;
                ladder.step[lane] = options.gminfactor;
                ladder.good[lane] = rungs.dynamic_gmin_start;
                ladder.diagonal[lane] = rungs.dynamic_gmin_start / options.gminfactor;
                return .zero;
            },
            else => {
                // spice3_gmin climbs from where plain Newton stopped.
                ladder.phases[lane] = .gmin_fixed;
                ladder.rungs[lane] = 0;
                ladder.diagonal[lane] = options.gmin * std.math.pow(f64, options.gminfactor, @floatFromInt(options.gminsteps));
                return .keep;
            },
        }
    }

    /// Gmin stepping's last solve: no diagonal and the devices' own cards,
    /// `itl1` iterations, from where the stepping stopped.
    fn finalGmin(ladder: *Ladder, lane: usize) Start {
        ladder.phases[lane] = switch (ladder.phases[lane]) {
            .gmin_dynamic, .gmin_fixed => .gmin_final,
            .device_gmin => .device_gmin_final,
            else => unreachable,
        };
        ladder.diagonal[lane] = 0;
        ladder.device_gmin[lane] = 0;
        return .keep;
    }

    /// Source stepping as `srcsteps` chooses, or the end when it is 0.
    fn startSource(ladder: *Ladder, lane: usize) Start {
        assert(ladder.phases[lane] != .converged);
        assert(ladder.phases[lane] != .failed);
        ladder.diagonal[lane] = 0;
        ladder.scale[lane] = 0;
        ladder.good[lane] = 0;
        ladder.rungs[lane] = 0;
        switch (ladder.options.srcsteps) {
            0 => return ladder.finish(lane, null),
            1 => {
                ladder.phases[lane] = .source_zero;
                return .zero;
            },
            else => {
                // spice3_src climbs from where the last rung stopped.
                ladder.phases[lane] = .source_fixed;
                return .keep;
            },
        }
    }

    /// Gillespie's raise from a converged sources-off solve: the first
    /// raise is 0.001 of every source.
    fn raiseSources(ladder: *Ladder, lane: usize, x: []f64) Start {
        assert(ladder.scale[lane] == 0);
        assert(ladder.diagonal[lane] == 0);
        ladder.save(lane, x);
        ladder.phases[lane] = .source_dynamic;
        ladder.good[lane] = 0;
        ladder.step[lane] = rungs.source_raise_first;
        ladder.scale[lane] = rungs.source_raise_first;
        return .keep;
    }

    /// Ends `lane`'s climb: converged on `rung`, or failed when it is null. One that still holds its nodesets has them let go and solves once more; one that
    /// failed with them climbs without.
    fn finish(ladder: *Ladder, lane: usize, rung: ?Rung) Start {
        assert(ladder.phases[lane] != .converged);
        assert(ladder.records[lane].converged_on == null);
        const holds = ladder.held[lane];
        ladder.held[lane] = false;
        if (rung != null and holds) return .keep;
        const heeds = ladder.given[lane];
        ladder.given[lane] = false;
        if (rung == null and heeds and !ladder.records[lane].adrift) return ladder.startGmin(lane);
        ladder.phases[lane] = if (rung == null) .failed else .converged;
        ladder.records[lane].converged_on = rung;
        ladder.diagonal[lane] = 0;
        ladder.scale[lane] = 1;
        return .finish;
    }

    /// Copies `lane`'s unknowns into its saved column.
    fn save(ladder: *Ladder, lane: usize, x: []const f64) void {
        const lanes = ladder.lane_count;
        assert(lane < lanes);
        assert(x.len == ladder.saved.len);
        for (0..ladder.unknown_count) |unknown| ladder.saved[laneIndex(unknown, lane, lanes)] = x[laneIndex(unknown, lane, lanes)];
    }

    /// Puts `lane`'s next iterate where `start` says: its saved column, or
    /// zero (which is then its saved column too, as ngspice's zeroed copy).
    fn place(ladder: *Ladder, lane: usize, start: Start, x: []f64) void {
        const lanes = ladder.lane_count;
        assert(x.len == ladder.saved.len);
        assert(!ladder.moved[lane]);
        switch (start) {
            .keep, .finish => return,
            .restore => for (0..ladder.unknown_count) |unknown| {
                x[laneIndex(unknown, lane, lanes)] = ladder.saved[laneIndex(unknown, lane, lanes)];
            },
            .zero => for (0..ladder.unknown_count) |unknown| {
                x[laneIndex(unknown, lane, lanes)] = 0;
                ladder.saved[laneIndex(unknown, lane, lanes)] = 0;
            },
        }
        ladder.moved[lane] = true;
    }
};

/// Where a lane stands on the ladder.
const Phase = enum(u8) {
    /// Plain Newton with its nodesets held (ngspice's INITJCT and INITFIX).
    held,
    plain,
    /// Plain Newton from a sweep's last point, within `itl2`, or from P4's start, within `itl4`.
    warm,
    /// Plain Newton from zero within `itl1` on a new point.
    cold,
    /// A rung of ngspice's dynamic gmin stepping (`gminsteps` 1).
    gmin_dynamic,
    /// A rung of spice3 gmin stepping (`gminsteps` above 1).
    gmin_fixed,
    /// Gmin stepping's last solve, with no diagonal.
    gmin_final,
    /// Out of the batch, for the caller to climb by itself from here.
    waiting,
    /// A rung of ngspice's `new_gmin`.
    device_gmin,
    /// Its last solve, on the devices' own cards.
    device_gmin_final,
    /// Gillespie's sources-off solve.
    source_zero,
    /// Gillespie's sources-off solve under ten decades of gmin.
    source_zero_gmin,
    /// Gillespie's raise.
    source_dynamic,
    /// A rung of spice3 source stepping (`srcsteps` above 1).
    source_fixed,
    /// Plain Newton from where the circuit settled in time.
    settled,
    /// Plain Newton from zero once more, behind every rung: what it may stop at besides is the caller's (DECISIONS SC18).
    last,
    converged,
    failed,
};

/// Where a lane's next iterate starts.
const Start = enum(u8) {
    /// Where its last solve left it.
    keep,
    /// At its last converged rung.
    restore,
    /// At zero.
    zero,
    /// Nowhere: the lane has finished.
    finish,
};

comptime {
    assert(@sizeOf(Record) <= 64);
    assert(@sizeOf(Phase) == 1);
    assert(@sizeOf(Start) == 1);
    // A failure leaves at most `rungs.source_raise_max`; each further failure divides the raise by
    // 10, and the re-solve at the last good share between two grows it by 1.5 at most.
    assert(std.math.pow(f64, 0.15, rungs.source_failures_max - 1) * rungs.source_raise_max < rungs.source_raise_min);
}

// ---- private ----

/// The rung a phase's iterations count to.
fn rungOf(phase: Phase) Rung {
    return switch (phase) {
        .held, .plain, .warm, .cold, .last => .plain,
        .gmin_dynamic, .gmin_fixed, .gmin_final => .gmin,
        .device_gmin, .device_gmin_final => .device_gmin,
        .source_zero, .source_zero_gmin, .source_dynamic, .source_fixed => .source,
        .settled => .transient,
        .waiting, .converged, .failed => unreachable,
    };
}

// ---- tests ----

const testing = std.testing;

/// Ends `lane`'s current solve as `verdict` after `iterations`, with the
/// iterate at `marker` in every unknown, and lets the ladder take it.
fn end(ladder: *Ladder, state: *newton.State, x: []f64, verdict: newton.Verdict, iterations: u16, marker: f64) bool {
    @memset(x, marker);
    state.verdicts[0] = verdict;
    state.iterations[0] = iterations;
    return ladder.advance(state, x);
}

test "dynamic gmin stepping follows cktop.c's schedule: growth, shrink, a failed rung's fourth root, the target, the last solve" {
    // Oracle: `dynamic_gmin` of ngspice 45.2's cktop.c, transcribed by hand into Python
    // and run on this sequence of rung outcomes (itl2 50, gminfactor 10, gmin 4e-5 so
    // the target is reached in a few rungs); each printed value typed below. A failed rung
    // restarts from the unknowns of the last converged one; the first starts from zero.
    const gpa = testing.allocator;
    var options: Options = .of(.{ .gmin = 4e-5 });
    options.srcsteps = 0;
    var ladder: Ladder = try .init(gpa, 1, 2, options);
    defer ladder.deinit(gpa);
    var state: newton.State = try .init(gpa, 1, options.itl1);
    defer state.deinit(gpa);
    var x = [_]f64{ 0, 0 };
    try testing.expect(end(&ladder, &state, &x, .failed, 100, 7));
    try testing.expectEqualSlices(f64, &.{ 0, 0 }, &x);
    try testing.expectEqual(@as(f64, 0.001), ladder.diagonal[0]);
    try testing.expectEqual(options.itl2, state.limits[0]);
    const Step = struct { verdict: newton.Verdict, iterations: u16, diagonal: f64, factor: f64, x: f64 };
    const steps = [_]Step{
        .{ .verdict = .converged, .iterations = 20, .diagonal = 0.0001, .factor = 10.0, .x = 1 },
        .{ .verdict = .converged, .iterations = 40, .diagonal = 4e-05, .factor = 2.5, .x = 2 },
        .{ .verdict = .failed, .iterations = 50, .diagonal = 7.952707287670506e-05, .factor = 1.2574334296829355, .x = 2 },
        .{ .verdict = .converged, .iterations = 5, .diagonal = 5.6401089662064175e-05, .factor = 1.4100272415516044, .x = 4 },
        .{ .verdict = .converged, .iterations = 20, .diagonal = 4e-05, .factor = 1.4100272415516042, .x = 5 },
    };
    for (steps, 1..) |rung, marker| {
        const moved = end(&ladder, &state, &x, rung.verdict, rung.iterations, @floatFromInt(marker));
        try testing.expectEqual(rung.verdict == .failed, moved);
        try testing.expectEqual(rung.diagonal, ladder.diagonal[0]);
        try testing.expectEqual(rung.factor, ladder.step[0]);
        try testing.expectEqualSlices(f64, &.{ rung.x, rung.x }, &x);
        try testing.expectEqual(newton.Verdict.active, state.verdicts[0]);
    }
    // At the target: the last solve, with no diagonal and itl1 iterations, then the end.
    try testing.expect(!end(&ladder, &state, &x, .converged, 3, 6));
    try testing.expectEqual(@as(f64, 0), ladder.diagonal[0]);
    try testing.expectEqual(options.itl1, state.limits[0]);
    try testing.expect(!ladder.loading());
    _ = end(&ladder, &state, &x, .converged, 4, 7);
    try testing.expectEqual(newton.Verdict.converged, state.verdicts[0]);
    const record = ladder.records[0];
    try testing.expectEqual(@as(?Rung, .gmin), record.converged_on);
    try testing.expectEqual(@as(u32, 100), record.iterations.get(.plain));
    try testing.expectEqual(@as(u32, 20 + 40 + 50 + 5 + 20 + 3 + 4), record.iterations.get(.gmin));
}

test "the devices' own gmin steps by cktop.c's new_gmin: a hard rung's factor is 3 at the least; then the last solve on their cards" {
    // Oracle: `new_gmin` of ngspice 45.2's cktop.c, transcribed by hand into Python and run
    // on this sequence of rung outcomes (itl2 50, gminfactor 10, gmin 4e-6); each printed
    // value typed below. The lane leaves its batch when diagonal gmin has failed, and
    // nothing is loaded into the matrix while the devices' own is stepped.
    const gpa = testing.allocator;
    var options: Options = .of(.{ .gmin = 4e-6 });
    options.srcsteps = 0;
    options.device_gmin = true;
    var ladder: Ladder = try .init(gpa, 1, 2, options);
    defer ladder.deinit(gpa);
    var state: newton.State = try .init(gpa, 1, options.itl1);
    defer state.deinit(gpa);
    var x = [_]f64{ 0, 0 };
    _ = end(&ladder, &state, &x, .failed, 100, 7);
    while (!ladder.waits(0)) _ = end(&ladder, &state, &x, .failed, 50, 7);
    try testing.expectEqual(newton.Verdict.failed, state.verdicts[0]);
    @memset(&x, 0);
    state.restart(0, ladder.startDeviceGmin(0));
    try testing.expectEqual(@as(f64, 0.001), ladder.device_gmin[0]);
    const Step = struct { verdict: newton.Verdict, iterations: u16, gmin: f64, factor: f64, x: f64 };
    const steps = [_]Step{
        .{ .verdict = .converged, .iterations = 40, .gmin = 0.00031622776601683794, .factor = 3.1622776601683795, .x = 1 },
        .{ .verdict = .converged, .iterations = 40, .gmin = 0.00010540925533894598, .factor = 3, .x = 2 },
        .{ .verdict = .failed, .iterations = 50, .gmin = 0.00024028114141347545, .factor = 1.3160740129524924, .x = 2 },
        .{ .verdict = .converged, .iterations = 5, .gmin = 0.00015914727829399543, .factor = 1.509803648477105, .x = 4 },
        .{ .verdict = .converged, .iterations = 20, .gmin = 0.00010540925533894601, .factor = 1.509803648477105, .x = 5 },
        .{ .verdict = .converged, .iterations = 5, .gmin = 5.681958265949359e-05, .factor = 1.8551571554236665, .x = 6 },
        .{ .verdict = .converged, .iterations = 5, .gmin = 2.2486764976611242e-05, .factor = 2.5268011080558868, .x = 7 },
        .{ .verdict = .converged, .iterations = 5, .gmin = 5.5984833742364136e-06, .factor = 4.016581540653097, .x = 8 },
        .{ .verdict = .converged, .iterations = 3, .gmin = 4e-06, .factor = 1.3996208435591035, .x = 9 },
    };
    for (steps, 1..) |step, marker| {
        const moved = end(&ladder, &state, &x, step.verdict, step.iterations, @floatFromInt(marker));
        try testing.expectEqual(step.verdict == .failed, moved);
        try testing.expectEqual(step.gmin, ladder.device_gmin[0]);
        try testing.expectEqual(step.factor, ladder.step[0]);
        try testing.expectEqualSlices(f64, &.{ step.x, step.x }, &x);
        try testing.expect(!ladder.loading());
    }
    _ = end(&ladder, &state, &x, .converged, 3, 10);
    try testing.expectEqual(@as(f64, 0), ladder.device_gmin[0]);
    try testing.expectEqual(options.itl1, state.limits[0]);
    _ = end(&ladder, &state, &x, .converged, 4, 11);
    try testing.expectEqual(@as(?Rung, .device_gmin), ladder.records[0].converged_on);
    // Where that fails too and no source is stepped, the climb has failed, and Newton from rest is the last.
    ladder.phases[0] = .device_gmin_final;
    ladder.records[0] = .{};
    state.verdicts[0] = .active;
    _ = end(&ladder, &state, &x, .failed, 100, 9);
    try testing.expectEqual(newton.Verdict.failed, state.verdicts[0]);
    state.restart(0, ladder.startSettled(0));
    _ = end(&ladder, &state, &x, .converged, 5, 10);
    try testing.expectEqual(@as(?Rung, .transient), ladder.records[0].converged_on);
}

test "a start near the answer has itl4 iterations, then the lane climbs from zero as if it had none" {
    // Oracle: by hand, from ngspice's limits: itl4 is a solve's from a prediction (10), itl1
    // a cold one's (100), and `CKTop` begins at zero. The third outcome is plain Newton's
    // own failure, which starts gmin stepping. A lane with nodesets takes no near start.
    const gpa = testing.allocator;
    const options: Options = .of(.{});
    var ladder: Ladder = try .init(gpa, 2, 1, options);
    defer ladder.deinit(gpa);
    ladder.hold(1);
    try testing.expectEqual(@as(?u16, null), ladder.nearStart(1));
    try testing.expectEqual(@as(?u16, 10), ladder.nearStart(0));
    var state: newton.State = try .init(gpa, 2, 10);
    defer state.deinit(gpa);
    var x = [_]f64{ 3, 3 };
    try testing.expect(end(&ladder, &state, &x, .failed, 10, 3));
    try testing.expectEqualSlices(f64, &.{ 0, 3 }, &x);
    try testing.expectEqual(@as(u16, 100), state.limits[0]);
    try testing.expect(end(&ladder, &state, &x, .failed, 100, 3));
    try testing.expectEqual(@as(f64, 0.001), ladder.diagonal[0]);
    try testing.expectEqual(@as(u32, 110), ladder.records[0].iterations.get(.plain));
}

test "Gillespie's source stepping follows cktop.c's schedule and ends at every source in full" {
    // Oracle: `gillespie_src` of ngspice 45.2's cktop.c, transcribed by hand into Python
    // and run on this sequence (itl2 50): the raise grows by 1.5 after an easy solve and
    // halves after a hard one; a failure divides it by 10 and re-solves the last
    // converged share from its unknowns; 22 easy solves after the last row reach 1.
    const gpa = testing.allocator;
    var options: Options = .of(.{});
    options.gminsteps = 0;
    var ladder: Ladder = try .init(gpa, 1, 1, options);
    defer ladder.deinit(gpa);
    var state: newton.State = try .init(gpa, 1, options.itl1);
    defer state.deinit(gpa);
    var x = [_]f64{0};
    try testing.expect(end(&ladder, &state, &x, .failed, 100, 9));
    try testing.expectEqual(@as(f64, 0), ladder.scale[0]);
    try testing.expectEqual(@as(f64, 0), x[0]);
    try testing.expect(!end(&ladder, &state, &x, .converged, 2, 1));
    const Solve = struct { verdict: newton.Verdict, iterations: u16, scale: f64, good: f64, raise: f64, x: f64 };
    const solves = [_]Solve{
        .{ .verdict = .converged, .iterations = 5, .scale = 0.002, .good = 0.001, .raise = 0.0015, .x = 2 },
        .{ .verdict = .converged, .iterations = 40, .scale = 0.0035, .good = 0.002, .raise = 0.00075, .x = 3 },
        .{ .verdict = .failed, .iterations = 50, .scale = 0.002, .good = 0.002, .raise = 7.500000000000001e-05, .x = 3 },
        .{ .verdict = .converged, .iterations = 2, .scale = 0.002075, .good = 0.002, .raise = 0.00011250000000000001, .x = 5 },
    };
    try testing.expectEqual(@as(f64, 0.001), ladder.scale[0]);
    for (solves, 2..) |solve, marker| {
        _ = end(&ladder, &state, &x, solve.verdict, solve.iterations, @floatFromInt(marker));
        try testing.expectEqual(solve.scale, ladder.scale[0]);
        try testing.expectEqual(solve.good, ladder.good[0]);
        try testing.expectEqual(solve.raise, ladder.step[0]);
        try testing.expectEqual(solve.x, x[0]);
    }
    for (0..21) |_| {
        _ = end(&ladder, &state, &x, .converged, 2, 6);
        try testing.expectEqual(newton.Verdict.active, state.verdicts[0]);
    }
    try testing.expectEqual(@as(f64, 1), ladder.scale[0]);
    _ = end(&ladder, &state, &x, .converged, 2, 6);
    try testing.expectEqual(newton.Verdict.converged, state.verdicts[0]);
    try testing.expectEqual(@as(?Rung, .source), ladder.records[0].converged_on);
    try testing.expectEqual(@as(u32, 0), ladder.records[0].iterations.get(.gmin));
}

test "a lane holds its nodesets until it first passes, then plain Newton goes on with what is left of itl1" {
    // Oracle: ngspice's niiter.c: the nodesets are loaded in INITJCT and INITFIX, the
    // first passing iterate switches to INITFLOAT with `ipass` forcing one more
    // iteration, and all of it is one NIiter call bounded by itl1.
    const gpa = testing.allocator;
    const options: Options = .of(.{});
    var ladder: Ladder = try .init(gpa, 2, 1, options);
    defer ladder.deinit(gpa);
    var state: newton.State = try .init(gpa, 2, options.itl1);
    defer state.deinit(gpa);
    ladder.hold(1);
    try testing.expect(ladder.loading());
    var x = [_]f64{ 0.5, 0.5 };
    state.verdicts[1] = .converged;
    state.iterations[1] = 30;
    try testing.expect(!ladder.advance(&state, &x));
    try testing.expect(!ladder.held[1]);
    try testing.expect(!ladder.loading());
    try testing.expectEqual(newton.Verdict.active, state.verdicts[1]);
    try testing.expectEqual(@as(u16, 70), state.limits[1]);
    try testing.expectEqual(@as(u16, 0), state.iterations[1]);
    try testing.expectEqualSlices(f64, &.{ 0.5, 0.5 }, &x);
    state.verdicts[1] = .converged;
    state.iterations[1] = 3;
    _ = ladder.advance(&state, &x);
    try testing.expectEqual(@as(?Rung, .plain), ladder.records[1].converged_on);
    try testing.expectEqual(@as(u32, 33), ladder.records[1].iterations.get(.plain));
    // Lane 0, still active, is untouched.
    try testing.expectEqual(newton.Verdict.active, state.verdicts[0]);
    try testing.expectEqual(@as(?Rung, null), ladder.records[0].converged_on);
}

test "a climb holds its nodesets to its end, solves once more without them, and where that is in vain climbs as if it had none" {
    // Oracle: the rule by hand (DECISIONS C22) on two lanes that end alike, of which lane 0 has nodesets. Plain Newton fails; the target of dynamic gmin is its
    // first rung, so its second solve is the last. The device rung is climbed alone, held again from its beginning.
    const gpa = testing.allocator;
    var options: Options = .of(.{ .gmin = 1e-3, .srcsteps = 0 });
    options.device_gmin = true;
    var ladder: Ladder = try .init(gpa, 2, 1, options);
    defer ladder.deinit(gpa);
    var state: newton.State = try .init(gpa, 2, options.itl1);
    defer state.deinit(gpa);
    ladder.hold(0);
    const Ends = struct { verdicts: [2]newton.Verdict, held: bool, diagonal: f64, active: [2]bool };
    const ends = [_]Ends{
        .{ .verdicts = .{ .failed, .failed }, .held = true, .diagonal = 1e-3, .active = .{ true, true } },
        .{ .verdicts = .{ .converged, .converged }, .held = true, .diagonal = 0, .active = .{ true, true } },
        // Lane 1 has its point; lane 0 lets go, from where it stands.
        .{ .verdicts = .{ .converged, .converged }, .held = false, .diagonal = 0, .active = .{ true, false } },
        // In vain: once more, without.
        .{ .verdicts = .{ .failed, .converged }, .held = false, .diagonal = 1e-3, .active = .{ true, false } },
        .{ .verdicts = .{ .converged, .converged }, .held = false, .diagonal = 0, .active = .{ true, false } },
        .{ .verdicts = .{ .converged, .converged }, .held = false, .diagonal = 0, .active = .{ false, false } },
    };
    var x = [_]f64{ 0, 0 };
    for (ends) |due| {
        for (&x) |*value| value.* = 7;
        for (state.verdicts, due.verdicts) |*verdict, ended| verdict.* = ended;
        _ = ladder.advance(&state, &x);
        try testing.expectEqualSlices(bool, &.{ due.held, false }, ladder.held);
        try testing.expectEqual(due.diagonal, ladder.diagonal[0]);
        for (state.verdicts, due.active) |verdict, active| try testing.expectEqual(active, verdict == .active);
        try testing.expectEqual(due.held or due.diagonal != 0, ladder.loading());
        try testing.expectEqual(@as(f64, if (due.diagonal != 0) 0 else 7), x[0]);
    }
    for (ladder.records) |record| try testing.expectEqual(@as(?Rung, .gmin), record.converged_on);

    var alone: Ladder = try .init(gpa, 1, 1, options);
    defer alone.deinit(gpa);
    var one: newton.State = try .init(gpa, 1, options.itl1);
    defer one.deinit(gpa);
    alone.hold(0);
    var y = [_]f64{0};
    while (!alone.waits(0)) _ = end(&alone, &one, &y, .failed, 9, 1);
    try testing.expect(!alone.loading());
    one.restart(0, alone.startDeviceGmin(0));
    for ([_]bool{ true, true, false }) |held| {
        try testing.expectEqual(held, alone.held[0]);
        try testing.expectEqual(held, alone.loading());
        _ = end(&alone, &one, &y, .converged, 3, 1);
    }
    try testing.expectEqual(@as(?Rung, .device_gmin), alone.records[0].converged_on);
}

test "the most iterations a lane can take is finite under every step count" {
    // Oracle: the rules' own bounds (`Options.iterationsMax`'s comment); plain Newton
    // alone is `itl1`, and every ladder adds to it.
    const plain: Options = .of(.{ .gminsteps = 0, .srcsteps = 0 });
    try testing.expectEqual(@as(u64, 100), plain.iterationsMax());
    const fixed: Options = .of(.{ .gminsteps = 5, .srcsteps = 0 });
    try testing.expectEqual(@as(u64, 100 + 6 * 50 + 100), fixed.iterationsMax());
    const full: Options = .of(.{});
    try testing.expect(full.iterationsMax() > fixed.iterationsMax());
    try testing.expect(full.iterationsMax() < std.math.maxInt(u64) / 2);
}
