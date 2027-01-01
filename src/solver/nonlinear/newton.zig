//! Newton's acceptance and update, per lane: the iterate, the Newton step
//! and the lanes a device limited in; the next iterate and each lane's
//! verdict out. The test is ngspice's, with SPICE's own tolerances and
//! nothing of this core's: a lane converges at iteration `k` when no device
//! limited it in that iteration's load, `k` is not the first, and every
//! unknown moved by at most `reltol * max(|new|, |old|)` plus `vntol` on a
//! voltage or `abstol` on a current, NaN failing. A converged lane stops
//! changing: at the point it was linearised at, as ngspice publishes it, or
//! after its last step where the caller asks (`Options.keeps_last_step`, as
//! an operating point does); the others take the step, scaled as a whole by `scale` (the
//! step-scale hook, 1 for plain Newton). Each lane runs its own solve with
//! its own iteration limit, so lanes of one batch may be on different
//! solves (rungs of the continuation ladder); the first iteration of a solve
//! is never accepted. Each lane is decided on its own, so a lane's bytes do
//! not depend on the width, the workers or its neighbours; a lane alone goes
//! through vectors of its unknowns, split over the workers.
//! Cites: ngspice `niiter.c` (the first iteration and a limited load force
//! another iteration) and `niconv.c` (the row test) through the
//! `spice-engine` skill's NUMERICS.md; ESpice `main` `src/solver/converger.zig`
//! at 9578555 (`updateAndNorm`, publishing the linearisation point, the
//! per-lane masks of `newtonLanes`) (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const Options = struct`: the tolerances and the step scale.
//!     - `pub const linear: Options`: of a solve that one step ends.
//!     - `pub fn of(accuracy: core.Accuracy) Options`
//! - `pub const Verdict = enum(u8)`: where a lane stands.
//! - `pub const State = struct`: the verdict, iteration count, limit and limiting of every lane.
//!     - `pub fn init(gpa: Allocator, lane_count: u32, limit: u16) Allocator.Error!State`
//!     - `pub fn deinit(state: *State, gpa: Allocator) void`
//!     - `pub fn running(state: State) bool`
//!     - `pub fn restart(state: *State, lane: usize, limit: u16) void`
//!     - `pub fn fail(state: *State, lanes: []const bool) void`
//!     - `pub fn refuse(state: *State, lane: usize) void`
//! - `pub fn accept(state: *State, x: []f64, step: []const f64, voltage: []const bool, options: Options, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn bound(step: []f64, voltage: []const bool, most: f64) void`
//! - `pub fn choosePoints(state: *const State, chooses: []const bool, x: []const f64, step: []const f64, voltage: []const bool, options: Options, published: []Published) void`
//! - `pub fn stands(comptime which: enum { volts, all }, x: []const f64, step: []const f64, voltage: []const bool, options: Options, lane: usize, lanes: u32) bool`
//! - `pub inline fn rowWithin(comptime F: type, old: F.V, new: F.V, floor: F.V, reltol: f64) F.Mask`: the row test of one unknown.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const exec = @import("exec");
const groups = @import("matrix").groups;
const elements = @import("integrate").elements;
const Published = @import("integrate").published.Published;

/// What one Newton solve is tested with: SPICE's tolerances and the step
/// scale. The iteration limit is each lane's own (`State.limits`).
pub const Options = struct {
    reltol: f64,
    abstol: f64,
    vntol: f64,
    /// Every lane's step is multiplied by this before it is taken: the hook
    /// a deflation or damping scheme sets. 1 is plain Newton.
    scale: f64 = 1,
    /// Whether a lane takes the step it converges on. The step is there, and
    /// the point after it errs by its square where the point before errs by
    /// it (DECISIONS SC8). False where the caller moves more than the
    /// unknowns with it, as a transient does its charges, or wants ngspice's point.
    keeps_last_step: bool = false,
    /// Whether the first iteration of a solve may be the last. ngspice's never is.
    first_counts: bool = false,

    /// The options of a solve whose equations are linear, on a factor known
    /// good: its one step lands on the solution, so it is taken and accepted
    /// whatever its length, as long as it is a number (DECISIONS SC16).
    /// `reltol` is zero and not small: times an infinite step it is a NaN, which fails.
    pub const linear: Options = .{ .reltol = 0, .abstol = std.math.floatMax(f64), .vntol = std.math.floatMax(f64), .keeps_last_step = true, .first_counts = true };

    /// The options of a solve under `accuracy`.
    /// Asserts that the tolerances are positive.
    pub fn of(accuracy: core.Accuracy) Options {
        assert(accuracy.reltol > 0);
        assert(accuracy.vntol > 0);
        return .{ .reltol = accuracy.reltol, .abstol = accuracy.abstol, .vntol = accuracy.vntol };
    }
};

/// Where one lane stands.
pub const Verdict = enum(u8) {
    /// Still iterating.
    active,
    /// Accepted; its unknowns no longer change.
    converged,
    /// Its factor was singular, or it did not converge within its limit.
    failed,
};

/// The per-lane bookkeeping of the Newton solves of a lane batch: each
/// lane's current solve, its verdict, the iterations it has taken and the
/// most it may take.
pub const State = struct {
    /// Every lane's verdict on its current solve.
    verdicts: []Verdict,
    /// Iterations each lane's current solve ran: through its accepting
    /// one, or all of them.
    iterations: []u16,
    /// The iteration limit of each lane's current solve: `itl1`, or `itl2`
    /// on a rung of the continuation ladder.
    limits: []u16,
    /// Lanes some device limited in the current iteration's load; the
    /// device stage writes it before `accept`.
    limited: []bool,

    /// Allocates the arrays of `lane_count` lanes, every lane active on a
    /// solve of at most `limit` iterations and none limited. Caller owns
    /// the result and must `deinit` it with `gpa`.
    /// Asserts that `lane_count >= 1` and `limit >= 1`.
    pub fn init(gpa: Allocator, lane_count: u32, limit: u16) Allocator.Error!State {
        assert(lane_count >= 1);
        assert(limit >= 1);
        const verdicts = try gpa.alloc(Verdict, lane_count);
        errdefer gpa.free(verdicts);
        const iterations = try gpa.alloc(u16, lane_count);
        errdefer gpa.free(iterations);
        const limits = try gpa.alloc(u16, lane_count);
        errdefer gpa.free(limits);
        const limited = try gpa.alloc(bool, lane_count);
        @memset(verdicts, .active);
        @memset(iterations, 0);
        @memset(limits, limit);
        @memset(limited, false);
        return .{ .verdicts = verdicts, .iterations = iterations, .limits = limits, .limited = limited };
    }

    /// Frees the arrays with the `gpa` that `init` allocated them from.
    pub fn deinit(state: *State, gpa: Allocator) void {
        gpa.free(state.verdicts);
        gpa.free(state.iterations);
        gpa.free(state.limits);
        gpa.free(state.limited);
        state.* = undefined;
    }

    /// Whether some lane is still active.
    pub fn running(state: State) bool {
        return std.mem.findScalar(Verdict, state.verdicts, .active) != null;
    }

    /// Starts a new solve of at most `limit` iterations on `lane`, whose
    /// last one has ended: the lane is active again with no iteration
    /// taken, so its next iteration is the first of the solve.
    /// Asserts that the lane's last solve ended and that `limit >= 1`.
    pub fn restart(state: *State, lane: usize, limit: u16) void {
        assert(state.verdicts[lane] != .active);
        assert(limit >= 1);
        state.verdicts[lane] = .active;
        state.iterations[lane] = 0;
        state.limits[lane] = limit;
    }

    /// Marks every active lane flagged in `lanes` failed, its iteration
    /// counted: a singular factor.
    /// Asserts one flag per lane.
    pub fn fail(state: *State, lanes: []const bool) void {
        assert(lanes.len == state.verdicts.len);
        for (state.verdicts, state.iterations, lanes) |*verdict, *iterations, flagged| {
            if (!flagged or verdict.* != .active) continue;
            verdict.* = .failed;
            iterations.* += 1;
        }
    }

    /// Takes back the acceptance of `lane`, whose point does not hold: it
    /// goes on from where it stands, or fails if that was its last iteration.
    /// Asserts a lane that has just converged.
    pub fn refuse(state: *State, lane: usize) void {
        assert(state.verdicts[lane] == .converged);
        assert(state.iterations[lane] >= 1);
        state.verdicts[lane] = if (state.iterations[lane] == state.limits[lane]) .failed else .active;
    }

    // ---- private ----

    /// Counts the iteration of `lane`, if it is active, and gives its
    /// verdict: accepted, out of iterations, or active still.
    fn count(state: *State, lane: usize, converged: bool) void {
        if (state.verdicts[lane] != .active) return;
        state.iterations[lane] += 1;
        assert(state.iterations[lane] <= state.limits[lane]);
        if (converged) {
            state.verdicts[lane] = .converged;
        } else if (state.iterations[lane] == state.limits[lane]) {
            state.verdicts[lane] = .failed;
        }
    }
};

/// The share of its tolerances up to which a time step's last update is left out (`choosePoints`).
const left_out = 0.3;

/// Unknowns of a lone lane in a chunk of its test: at a cycle or two each,
/// fewer are tested in the time that waking a second worker takes.
const alone_chunk = 4 * exec.chunk_len;

/// The converge stage of one Newton iteration: decides every active lane
/// from its iterate `x`, its Newton step `step` and `state.limited`, and
/// moves each lane that is still active to `x + options.scale * step`. A
/// lane limited, or on the first iteration of its solve unless
/// `options.first_counts`, is not accepted.
/// A lane that converges keeps `x`, or with `options.keeps_last_step` takes
/// its last step too; one still active once its solve has
/// taken its limit fails; each active lane counts the iteration. `voltage`
/// says, per unknown, whether its row is tested on `vntol` (true) or on
/// `abstol`. Allocates nothing.
/// Asserts the sizes of the planes.
pub fn accept(state: *State, x: []f64, step: []const f64, voltage: []const bool, options: Options, pool: *exec.Pool, width: exec.Width) void {
    const lane_count: u32 = @intCast(state.verdicts.len);
    assert(x.len == voltage.len * lane_count);
    assert(step.len == x.len);
    assert(options.reltol >= 0);
    const Context = struct { state: *State, x: []f64, step: []const f64, voltage: []const bool, options: Options };
    if (lane_count == 1) return acceptAlone(state, x, step, voltage, options, pool, width);
    const context: Context = .{ .state = state, .x = x, .step = step, .voltage = voltage, .options = options };
    groups.run(pool, width, lane_count, &context, struct {
        fn group(comptime F: type, shared: *const Context, first: usize) void {
            const lanes = shared.state.verdicts.len;
            var active = F.none;
            var refused = F.none;
            for (0..F.width) |lane| {
                const at = first + lane;
                active = F.either(active, maskOf(F, lane, shared.state.verdicts[at] == .active));
                // ngspice's `noncon`: a limited load, or the first iteration of a solve.
                refused = F.either(refused, maskOf(F, lane, shared.state.limited[at] or (shared.state.iterations[at] == 0 and !shared.options.first_counts)));
            }
            const converged = update(F, shared.x.ptr, shared.step.ptr, shared.voltage, lanes, first, active, refused, shared.options);
            for (0..F.width) |lane| shared.state.count(first + lane, bitOf(F, converged, lane));
        }
    }.group);
}

/// Cuts the voltages' steps of every lane to `most` volts either way. A step that is cut is far over its test, so nobody accepts its iteration; one that is no
/// number stays none. Asserts the sizes of the planes.
pub fn bound(step: []f64, voltage: []const bool, most: f64) void {
    const lanes = @divExact(step.len, voltage.len);
    for (voltage, 0..) |is_voltage, unknown| for (step[unknown * lanes ..][0..lanes]) |*by| {
        by.* = if (is_voltage and @abs(by.*) > most) std.math.copysign(most, by.*) else by.*;
    };
}

/// The point that each lane flagged in `chooses` publishes of the time step it has converged on, into `published`: the one after Newton's last update, which errs by
/// that update's square, or where no unknown moved by over `left_out` of its tolerance the one before, for then moving the charges costs more than it mends. What
/// the test lets pass is up to `reltol` of a node, and a junction's charge moves by a factor of e for 26 mV (docs/DECISIONS.md SC28).
/// Asserts the sizes of the planes.
pub fn choosePoints(state: *const State, chooses: []const bool, x: []const f64, step: []const f64, voltage: []const bool, options: Options, published: []Published) void {
    const lanes: u32 = @intCast(state.verdicts.len);
    assert(chooses.len == lanes and published.len == lanes);
    var smaller = options;
    inline for (.{ "reltol", "abstol", "vntol" }) |name| @field(smaller, name) *= left_out;
    for (chooses, state.verdicts, published, 0..) |chooses_now, verdict, *point, lane| if (chooses_now and verdict == .converged) {
        point.* = if (stands(.all, x, step, voltage, smaller, lane, lanes)) .linearised else .updated;
    };
}

/// Whether every voltage of `lane`, or every unknown, passes its test for the step `step` from `x`: of the voltages alone it says that
/// what still refuses is a current. Asserts the sizes of the planes.
pub fn stands(comptime which: enum { volts, all }, x: []const f64, step: []const f64, voltage: []const bool, options: Options, lane: usize, lanes: u32) bool {
    assert(x.len == voltage.len * lanes and step.len == x.len);
    const F = core.lanes.Lanes(f64, 1);
    return for (voltage, 0..) |is_voltage, unknown| {
        const at = laneIndex(unknown, lane, lanes);
        if (which == .volts and !is_voltage) continue;
        if (!rowWithin(F, x[at], x[at] + options.scale * step[at], if (is_voltage) options.vntol else options.abstol, options.reltol)) break false;
    } else true;
}

/// SPICE's test on one unknown moving from `old` to `new`: true per lane
/// where `|new - old| <= reltol * max(|new|, |old|) + floor`, `floor` being
/// `vntol` on a voltage and `abstol` on a current; false on NaN. The one
/// form of the test: Newton's lanes, the periodic solvers' updates and the
/// wave-order pass all call it (the `spice-engine` skill, step 3: one
/// acceptance function for every solver path).
pub inline fn rowWithin(comptime F: type, old: F.V, new: F.V, floor: F.V, reltol: f64) F.Mask {
    const tolerance = F.splat(reltol) * @max(@abs(new), @abs(old)) + floor;
    // `<=` is false on NaN, so a NaN anywhere fails the lane.
    return F.cmp(.lte, @abs(new - old), tolerance);
}

// ---- private ----

/// `accept` of a batch of one lane: its unknowns go through whole vectors,
/// in chunks across the pool. A lane that cannot be accepted is not tested.
fn acceptAlone(state: *State, x: []f64, step: []const f64, voltage: []const bool, options: Options, pool: *exec.Pool, width: exec.Width) void {
    assert(state.verdicts.len == 1);
    if (state.verdicts[0] != .active) return;
    const Context = struct { x: []f64, step: []const f64, voltage: []const bool, options: Options, moved: *std.atomic.Value(bool) };
    var moved: std.atomic.Value(bool) = .init(state.limited[0] or (state.iterations[0] == 0 and !options.first_counts));
    const context: Context = .{ .x = x, .step = step, .voltage = voltage, .options = options, .moved = &moved };
    if (!moved.load(.monotonic)) elements.runIn(alone_chunk, pool, width, 1, x.len, &context, struct {
        fn pass(comptime G: type, of: *const Context, _: usize, first: usize, end: usize) void {
            const F = G.F;
            var beyond = F.none;
            var unknown = first;
            while (unknown < end) : (unknown += F.width) {
                const old = F.load(of.x, unknown);
                const new = old + F.splat(of.options.scale) * F.load(of.step, unknown);
                const on_volts = if (F.width == 1) of.voltage[unknown] else @as(F.Mask, @bitCast(@as(@Vector(F.width, bool), of.voltage[unknown..][0..F.width].*)));
                const floor = F.select(on_volts, F.splat(of.options.vntol), F.splat(of.options.abstol));
                beyond = F.either(beyond, F.not(rowWithin(F, old, new, floor, of.options.reltol)));
            }
            // Several workers may raise it; none lowers it.
            if (F.any(beyond)) of.moved.store(true, .monotonic);
        }
    }.pass);
    const converged = !moved.load(.monotonic);
    // Where the caller keeps the last step a converged lane takes it too, as in `update`.
    if (!converged or options.keeps_last_step) elements.runIn(alone_chunk, pool, width, 1, x.len, &context, struct {
        fn pass(comptime G: type, of: *const Context, _: usize, first: usize, end: usize) void {
            var unknown = first;
            while (unknown < end) : (unknown += G.step) {
                G.F.store(of.x, unknown, G.F.load(of.x, unknown) + G.F.splat(of.options.scale) * G.F.load(of.step, unknown));
            }
        }
    }.pass);
    state.count(0, converged);
}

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
    refused: F.Mask,
    options: Options,
) F.Mask {
    var within = F.every;
    for (voltage, 0..) |is_voltage, unknown| {
        const index = laneIndex(unknown, first, lane_count);
        const old = F.load(x, index);
        const new = old + F.splat(options.scale) * F.load(step, index);
        const on_volts = if (@TypeOf(is_voltage) == bool) is_voltage else is_voltage != 0;
        const floor = F.splat(if (on_volts) options.vntol else options.abstol);
        within = F.both(within, rowWithin(F, old, new, floor, options.reltol));
    }
    const eligible = F.both(active, F.not(refused));
    const converged = F.both(eligible, within);
    const moving = if (options.keeps_last_step) active else F.both(active, F.not(converged));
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

// ---- tests ----

test "a lane alone gets ngspice's verdict and moves as one unknown after another would" {
    // Oracle: `niconv.c` written as one scalar loop: every unknown that moved by more than
    // `reltol max(|new|, |old|) + floor` refuses the lane, a NaN too; a refused lane takes its
    // step, an accepted one keeps its point, or takes its last step where the caller asks. The row that refuses lies in a vector, past the
    // last vector, in the last chunk, or is only refused by its own floor (a current's).
    const gpa = std.testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xacc);
    const random = prng.random();
    for ([_]bool{ false, true }) |keeps| for ([_]usize{ 1, 9, 2 * alone_chunk + 3 }) |count| for (0..7) |case| for ([_]u32{ 1, 3 }) |workers| for (std.enums.values(exec.Width)) |width| {
        const options: Options = .{ .reltol = 1e-3, .abstol = 1e-12, .vntol = 1e-6, .keeps_last_step = keeps };
        const memory = try gpa.alloc(f64, 4 * count);
        defer gpa.free(memory);
        const x, const step, const want, const got = .{ memory[0..count], memory[count..][0..count], memory[2 * count ..][0..count], memory[3 * count ..][0..count] };
        const voltage = try gpa.alloc(bool, count);
        defer gpa.free(voltage);
        for (x, step, voltage) |*value, *by, *is_voltage| {
            is_voltage.* = random.boolean();
            value.* = if (is_voltage.*) random.float(f64) else 0;
            by.* = if (is_voltage.*) 0.9e-3 * value.* else 0.9e-12;
        }
        const odd = random.uintLessThan(usize, count);
        switch (case) {
            0 => {},
            1 => step[odd] = 0.1,
            2 => step[count - 1] = std.math.nan(f64),
            3 => {
                // Within a voltage's floor, not within a current's.
                voltage[odd] = false;
                x[odd] = 0;
                step[odd] = 5e-7;
            },
            4 => step[0] = -0.1,
            else => {},
        }
        var state: State = try .init(gpa, 1, 9);
        defer state.deinit(gpa);
        state.iterations[0] = if (case == 5) 0 else if (case == 4) 8 else 3;
        state.limited[0] = case == 6;
        var within = case != 5 and case != 6;
        for (x, step, voltage, want) |old, by, is_voltage, *new| {
            new.* = old + by;
            within = within and @abs(new.* - old) <= options.reltol * @max(@abs(new.*), @abs(old)) + if (is_voltage) options.vntol else options.abstol;
        }
        if (within and !keeps) @memcpy(want, x);
        var pool: exec.Pool = try .init(gpa, std.testing.io, workers);
        defer pool.deinit(gpa);
        const before = state.iterations[0];
        @memcpy(got, x);
        accept(&state, got, step, voltage, options, &pool, width);
        try std.testing.expectEqual(case == 0, within);
        try std.testing.expectEqual(@as(Verdict, if (within) .converged else if (case == 4) .failed else .active), state.verdicts[0]);
        try std.testing.expectEqual(before + 1, state.iterations[0]);
        try std.testing.expectEqualSlices(u64, @ptrCast(want), @ptrCast(got));
    };
}

test choosePoints {
    // Oracle: the rule by hand (docs/DECISIONS.md SC28). Of 2 V the test lets 2.001 mV pass and of 1 mA 1.001 uA, so three tenths of it are 0.6003 mV and 0.3003 uA: a
    // lane under both publishes the point before its last update, one over either, or with an update that is no number, the one after it. A lane that has not converged
    // and one that does not choose keep what they have.
    var verdicts = [_]Verdict{ .converged, .converged, .converged, .converged, .failed, .converged };
    var counts: [6]u16 = @splat(2);
    var limited: [6]bool = @splat(false);
    const state: State = .{ .verdicts = &verdicts, .iterations = &counts, .limits = &counts, .limited = &limited };
    const x = [_]f64{ 2, 2, 2, 2, 2, 2, 1e-3, 1e-3, 1e-3, 1e-3, 1e-3, 1e-3 };
    const step = [_]f64{ 6e-4, 6.01e-4, 0, std.math.nan(f64), 1, 1 } ++ [_]f64{ -3e-7, 0, 3.01e-7, 0, 1, 1 };
    var points: [6]Published = .{ .updated, .linearised, .linearised, .linearised, .linearised, .linearised };
    choosePoints(&state, &.{ true, true, true, true, true, false }, &x, &step, &.{ true, false }, .of(.{}), &points);
    try std.testing.expectEqualSlices(Published, &.{ .linearised, .updated, .updated, .updated, .linearised, .linearised }, &points);
}

test bound {
    // Oracle: by hand. Two lanes of a voltage, a current and a voltage: over half a volt a voltage is cut, a current and what is no number stay.
    const inf = std.math.inf(f64);
    var step = [_]f64{ 9, -0.6, 9, -9, -inf, std.math.nan(f64) };
    bound(&step, &.{ true, false, true }, 0.5);
    try std.testing.expectEqualSlices(f64, &.{ 0.5, -0.5, 9, -9, -0.5 }, step[0..5]);
    try std.testing.expect(std.math.isNan(step[5]));
}

test "a lane takes the step it converges on where the caller asks, and is then off by its square" {
    // Oracle: x^2 = 2 by Newton from 1.5. The error after a step from error e is
    // e^2 / (2 x); at reltol 2e-3 the iteration accepts a step of 2.5e-3, so the point
    // before it is off by 2.5e-3 and the point after it by 2.1e-6. A lane limited in the
    // same iteration goes on, and moves alike either way.
    const testing = std.testing;
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const root = @sqrt(2.0);
    var after: [2][2]f64 = undefined;
    for ([_]bool{ false, true }, &after) |keeps, *x| {
        var state: State = try .init(gpa, 2, 10);
        defer state.deinit(gpa);
        x.* = @splat(1.5);
        const options: Options = .{ .reltol = 2e-3, .abstol = 1e-12, .vntol = 1e-6, .keeps_last_step = keeps };
        for ([_]Verdict{ .active, .converged }) |wanted| {
            var step: [2]f64 = undefined;
            for (&step, x) |*entry, at| entry.* = -(at * at - 2) / (2 * at);
            state.limited[1] = state.iterations[1] == 1;
            accept(&state, x, &step, &.{true}, options, &pool, .w1);
            try testing.expectEqual(wanted, state.verdicts[0]);
            try testing.expectEqual(Verdict.active, state.verdicts[1]);
        }
    }
    try testing.expectApproxEqRel(2.453e-3, after[0][0] - root, 1e-3);
    try testing.expectApproxEqRel(2.124e-6, after[1][0] - root, 1e-3);
    try testing.expectEqual(after[0][1], after[1][1]);
    try testing.expectEqual(after[1][0], after[1][1]);
}

test "a linear solve is accepted at its first step, however long, and never on one that is no number" {
    // Oracle: a linear system's first Newton step is its solution, so the lane stands at
    // x + step; a step that is infinite or a NaN solves nothing. Alone and among lanes.
    const testing = std.testing;
    var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
    defer pool.deinit(testing.allocator);
    for ([_]f64{ 1e30, 0, std.math.inf(f64), -std.math.inf(f64), std.math.nan(f64) }) |long| for ([_]u32{ 1, 4 }) |lanes| for (std.enums.values(exec.Width)) |width| {
        if (width.lanes() > lanes and lanes > 1) continue;
        var state: State = try .init(testing.allocator, lanes, 10);
        defer state.deinit(testing.allocator);
        var x: [12]f64 = @splat(2);
        var step: [12]f64 = @splat(-1);
        // The last unknown of the first lane.
        step[2 * lanes] = long;
        accept(&state, x[0 .. 3 * lanes], step[0 .. 3 * lanes], &.{ true, false, true }, .linear, &pool, width);
        try testing.expectEqual(@as(Verdict, if (std.math.isFinite(long)) .converged else .active), state.verdicts[0]);
        try testing.expectEqual(@as(f64, 1), x[0]);
        if (std.math.isFinite(long)) try testing.expectEqual(2 + long, x[2 * lanes]);
        for (state.verdicts[1..], x[1..lanes]) |verdict, at| {
            try testing.expectEqual(Verdict.converged, verdict);
            try testing.expectEqual(@as(f64, 1), at);
        }
    };
}
