//! Newton's acceptance and update, per lane: the iterate, the Newton step
//! and the lanes a device limited in; the next iterate and each lane's
//! verdict out. The test is ngspice's, with SPICE's own tolerances and
//! nothing of this core's: a lane converges at iteration `k` when no device
//! limited it in that iteration's load, `k` is not the first, and every
//! unknown moved by at most `reltol * max(|new|, |old|)` plus `vntol` on a
//! voltage or `abstol` on a current, NaN failing. A converged lane keeps
//! the point it was linearised at, as ngspice publishes it, and stops
//! changing; the others take the step, scaled as a whole by `scale` (the
//! step-scale hook, 1 for plain Newton). Iterations are bounded by the
//! caller's limit. Each lane is decided on its own, so a lane's bytes do
//! not depend on the width, the workers or its neighbours.
//! Cites: ngspice `niiter.c` (the first iteration and a limited load force
//! another iteration) and `niconv.c` (the row test) through the
//! `spice-engine` skill's NUMERICS.md; ESpice `main` `src/solver/converger.zig`
//! at 9578555 (`updateAndNorm`, publishing the linearisation point, the
//! per-lane masks of `newtonLanes`) (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const Options = struct`: the tolerances, the iteration limit and the step scale.
//!     - `pub fn of(accuracy: core.Accuracy, iterations_max: u16) Options`
//! - `pub const Verdict = enum(u8)`: where a lane stands.
//! - `pub const State = struct`: the verdict, iteration count and limiting of every lane.
//!     - `pub fn init(gpa: Allocator, lane_count: u32) Allocator.Error!State`
//!     - `pub fn deinit(state: *State, gpa: Allocator) void`
//!     - `pub fn running(state: State) bool`
//!     - `pub fn fail(state: *State, lanes: []const bool) void`
//! - `pub fn accept(state: *State, x: []f64, step: []const f64, voltage: []const bool, iteration: u16, options: Options, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn newton_update(...)`: the width-1 GPU entry of `accept`'s kernel, one thread per lane.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const exec = @import("exec");
const groups = @import("../groups.zig");
const Lanes = core.lanes.Lanes;

/// What one Newton solve is allowed: SPICE's tolerances, the iteration
/// limit of the analysis (`itl1` for an operating point) and the step scale.
pub const Options = struct {
    reltol: f64,
    abstol: f64,
    vntol: f64,
    iterations_max: u16,
    /// Every lane's step is multiplied by this before it is taken: the hook
    /// a deflation or damping scheme sets. 1 is plain Newton.
    scale: f64 = 1,

    /// The options of a solve under `accuracy` with `iterations_max` iterations.
    /// Asserts that `iterations_max >= 1`.
    pub fn of(accuracy: core.Accuracy, iterations_max: u16) Options {
        assert(iterations_max >= 1);
        assert(accuracy.reltol > 0);
        assert(accuracy.vntol > 0);
        return .{ .reltol = accuracy.reltol, .abstol = accuracy.abstol, .vntol = accuracy.vntol, .iterations_max = iterations_max };
    }
};

/// Where one lane stands.
pub const Verdict = enum(u8) {
    /// Still iterating.
    active,
    /// Accepted; its unknowns no longer change.
    converged,
    /// Its factor was singular, or it did not converge within the limit.
    failed,
};

/// The per-lane bookkeeping of one Newton solve over a lane batch.
pub const State = struct {
    /// Every lane's verdict.
    verdicts: []Verdict,
    /// Iterations each lane ran: through its accepting one, or all of them.
    iterations: []u16,
    /// Lanes some device limited in the current iteration's load; the
    /// device stage writes it before `accept`.
    limited: []bool,

    /// Allocates the arrays of `lane_count` lanes, every lane active and
    /// none limited. Caller owns the result and must `deinit` it with `gpa`.
    /// Asserts that `lane_count >= 1`.
    pub fn init(gpa: Allocator, lane_count: u32) Allocator.Error!State {
        assert(lane_count >= 1);
        const verdicts = try gpa.alloc(Verdict, lane_count);
        errdefer gpa.free(verdicts);
        const iterations = try gpa.alloc(u16, lane_count);
        errdefer gpa.free(iterations);
        const limited = try gpa.alloc(bool, lane_count);
        @memset(verdicts, .active);
        @memset(iterations, 0);
        @memset(limited, false);
        return .{ .verdicts = verdicts, .iterations = iterations, .limited = limited };
    }

    /// Frees the arrays with the `gpa` that `init` allocated them from.
    pub fn deinit(state: *State, gpa: Allocator) void {
        gpa.free(state.verdicts);
        gpa.free(state.iterations);
        gpa.free(state.limited);
        state.* = undefined;
    }

    /// Whether some lane is still active.
    pub fn running(state: State) bool {
        return std.mem.findScalar(Verdict, state.verdicts, .active) != null;
    }

    /// Marks every active lane flagged in `lanes` failed: a singular factor.
    /// Asserts one flag per lane.
    pub fn fail(state: *State, lanes: []const bool) void {
        assert(lanes.len == state.verdicts.len);
        for (state.verdicts, lanes) |*verdict, flagged| {
            if (flagged and verdict.* == .active) verdict.* = .failed;
        }
    }
};

/// The converge stage of iteration `iteration` (0 is the first): decides
/// every active lane from its iterate `x`, its Newton step `step` and
/// `state.limited`, and moves each lane that is still active to
/// `x + options.scale * step`. A lane that converges keeps `x` and records
/// `iteration + 1` iterations; a lane still active after the last allowed
/// iteration fails. `voltage` says, per unknown, whether its row is tested
/// on `vntol` (true) or on `abstol`. Allocates nothing.
/// Asserts the sizes of the planes and that `iteration` is below the limit.
pub fn accept(state: *State, x: []f64, step: []const f64, voltage: []const bool, iteration: u16, options: Options, pool: *exec.Pool, width: exec.Width) void {
    const lane_count: u32 = @intCast(state.verdicts.len);
    assert(x.len == voltage.len * lane_count);
    assert(step.len == x.len);
    assert(iteration < options.iterations_max);
    assert(options.reltol > 0);
    const Context = struct { state: *State, x: []f64, step: []const f64, voltage: []const bool, iteration: u16, options: Options };
    const context: Context = .{ .state = state, .x = x, .step = step, .voltage = voltage, .iteration = iteration, .options = options };
    groups.run(pool, width, lane_count, &context, struct {
        fn group(comptime F: type, shared: *const Context, first: usize) void {
            const lanes = shared.state.verdicts.len;
            var active = F.none;
            var limited = F.none;
            for (0..F.width) |lane| {
                active = F.either(active, maskOf(F, lane, shared.state.verdicts[first + lane] == .active));
                limited = F.either(limited, maskOf(F, lane, shared.state.limited[first + lane]));
            }
            const converged = update(F, shared.x.ptr, shared.step.ptr, shared.voltage, lanes, first, active, limited, shared.iteration == 0, shared.options);
            const last = shared.iteration + 1 == shared.options.iterations_max;
            for (0..F.width) |lane| {
                const verdict = &shared.state.verdicts[first + lane];
                if (verdict.* != .active) continue;
                shared.state.iterations[first + lane] = shared.iteration + 1;
                if (bitOf(F, converged, lane)) verdict.* = .converged else if (last) verdict.* = .failed;
            }
        }
    }.group);
}

/// The GPU entry of `accept`'s kernel: one thread per lane, at width 1.
/// `active` and `limited` hold 1 or 0 per lane; `converged` receives 1 or 0.
pub fn newton_update(
    x: exec.device.Global(f64),
    step: exec.device.Global(f64),
    voltage: exec.device.Global(u32),
    active: exec.device.Global(u32),
    limited: exec.device.Global(u32),
    converged: exec.device.Global(u32),
    count: u64,
    n: u64,
    first_iteration: u32,
    reltol: f64,
    abstol: f64,
    vntol: f64,
    scale: f64,
) callconv(exec.device.entry_callconv) void {
    const lane = exec.device.globalIndex();
    if (lane >= count) return;
    const options: Options = .{ .reltol = reltol, .abstol = abstol, .vntol = vntol, .iterations_max = std.math.maxInt(u16), .scale = scale };
    const flags = voltage[0..n];
    const accepted = update(Lanes(f64, 1), x, step, flags, count, lane, active[lane] != 0, limited[lane] != 0, first_iteration != 0, options);
    converged[lane] = @intFromBool(accepted);
}

// ---- private ----

/// The test and the update for lanes `first .. first + F.width`. Returns
/// the lanes that converged; moves the lanes that are active and did not.
/// GPU entries call it, so it holds no assertion: a GPU image has no panic
/// path; `accept` asserts the sizes on the host.
fn update(
    comptime F: type,
    x: anytype,
    step: anytype,
    voltage: anytype,
    lane_count: usize,
    first: usize,
    active: F.Mask,
    limited: F.Mask,
    first_iteration: bool,
    options: Options,
) F.Mask {
    var within = F.every;
    for (voltage, 0..) |is_voltage, unknown| {
        const index = laneIndex(unknown, first, lane_count);
        const old = F.load(x, index);
        const new = old + F.splat(options.scale) * F.load(step, index);
        const on_volts = if (@TypeOf(is_voltage) == bool) is_voltage else is_voltage != 0;
        const floor = F.splat(if (on_volts) options.vntol else options.abstol);
        const tolerance = F.splat(options.reltol) * @max(@abs(new), @abs(old)) + floor;
        // `<=` is false on NaN, so a NaN anywhere fails the lane.
        within = F.both(within, F.cmp(.lte, @abs(new - old), tolerance));
    }
    const eligible = if (first_iteration) F.none else F.both(active, F.not(limited));
    const converged = F.both(eligible, within);
    const moving = F.both(active, F.not(converged));
    for (0..voltage.len) |unknown| {
        const index = laneIndex(unknown, first, lane_count);
        const old = F.load(x, index);
        F.store(x, index, F.select(moving, old + F.splat(options.scale) * F.load(step, index), old));
    }
    return converged;
}

/// The mask with lane `lane` set to `flag` alone.
inline fn maskOf(comptime F: type, lane: usize, flag: bool) F.Mask {
    if (F.width == 1) return flag;
    return @as(F.Mask, @intFromBool(flag)) << @intCast(lane);
}

/// Lane `lane` of `mask`.
inline fn bitOf(comptime F: type, mask: F.Mask, lane: usize) bool {
    if (F.width == 1) return mask;
    return (mask >> @intCast(lane)) & 1 != 0;
}

comptime {
    assert(@sizeOf(Verdict) == 1);
}
