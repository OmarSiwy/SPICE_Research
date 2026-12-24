//! `ce-budget`, replay on a budget per terminal: when a transistor may keep
//! the linear model of its last evaluation in place of a new one. Its
//! terminals' moves since then and what it has shown of its curvature in;
//! whether it must be evaluated, and after an evaluation what it shows
//! now, out. Bodies over the lane family: one value a transistor.
//!
//! What protects the answer is the bound at a node. ngspice calls a node
//! settled when its last update is under `t = reltol |V| + vntol`. A replayed
//! transistor may put into row `r` a current error of at most `theta t (g +
//! c / T)` and a charge error of at most `theta t c`, with `g` and `c` its own
//! diagonal entries and `T` the length of the run. The diagonals of all
//! transistors at a node add up to at most the node's, so any number of them
//! together keep the node's current and charge within `theta t` of it. The
//! remainder of a linear model over a move `d` is at most `sum_k H_k |d_k|
//! max|d|`, `H_k` the curvature along direction `k`: half the change of the
//! row's slopes over the last evaluations' move, when that went along `k`. It
//! is an estimate, so a transistor may pass its own share; in 41 million
//! audited replays ten did, and no node passed 0.46 of its budget.
//! A device's own inner nodes are directions and rows like its terminals: the same bound holds
//! at each, whose diagonal is the device's alone.
//! It says whether a transistor is evaluated, never whether Newton may stop,
//! and it is judged with the updated point published (`integrate.published`).
//!
//! Admitted (`plan.Item.replay_budget`) by a transient; fallback: every
//! instance evaluated. Oracle: the added error against the same grid solved
//! to convergence (`research/replay/`).
//! Cites: docs/research/verdicts/04a-steps-and-skipping.md, `ce-budget` (the
//! proof, the settings, the unseen circuits); the testbed's
//! `engine/budget.hpp` and `ideas/a-timed.cpp`; docs/DECISIONS.md RB1 to RB4.
//!
//! Contents:
//! - `pub const item`, `pub const class`, `pub const requires`: the registration.
//! - `pub const directions`, `pub const rows`: a transistor's shape in this file.
//! - `pub const unknown_travel`: the travel of a direction no evaluation measured.
//! - `pub const Rule = struct`: the tolerances of one run.
//!     - `pub fn of(accuracy: core.Accuracy, length: f64) Rule`
//! - `pub fn Known(comptime V: type, comptime sides: usize) type`: what a transistor has shown of its curvature.
//! - `pub fn Partials(comptime V: type, comptime sides: usize) type`: one evaluation's conductances and capacitances.
//! - `pub inline fn awake(comptime F: type, comptime sides: usize, rule: Rule, move: [sides]F.V, crossed: F.Mask, weight: [sides]F.V, travelled: [sides]F.V) F.Mask`
//! - `pub inline fn learn(comptime F: type, comptime sides: usize, rule: Rule, known: *Known(F.V, sides), move: [sides]F.V, volts: [sides + 1]F.V, now: Partials(F.V, sides), before: Partials(F.V, sides)) [sides]F.V`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");

/// The planner's tag for this item (`plan.Item`).
pub const item = .replay_budget;
/// Its class (`plan.Class`): the answer moves within a share of ngspice's tolerance.
pub const class = .tolerance;
/// The devices' own Jacobians, along which a kept model is read.
pub const requires: core.requirements.Set = .initMany(&.{.analytic_jacobians});

/// The terminals that move against the reference, and the rows with it: a
/// MOS transistor's drain, gate and bulk against its source, whose row is
/// the last.
pub const directions = 3;
pub const rows = directions + 1;

/// The volts a direction no evaluation has measured counts as travelled.
pub const unknown_travel = 1e9;

/// The tolerances of one run. The settings are the campaign's, found on 33
/// circuits and judged on twelve others.
pub const Rule = struct {
    /// ngspice's `reltol` and `vntol`.
    relative: f64,
    volt: f64,
    /// One over the length of the run, in 1/s.
    per_second: f64,
    /// The share of ngspice's voltage tolerance a node may be off by.
    theta: f64 = 0.03,
    /// No replay over this many volts, nor on a curvature measured further back than that.
    cap: f64 = 0.02,
    /// An exponential's growth within `cap`, `e^(20 mV / 35 mV)`, and a little.
    safety: f64 = 2,
    /// No curvature is believed under the slopes over this many volts.
    scale: f64 = 0.3,

    /// The rule of a run `length` seconds long. Asserts a positive length.
    pub fn of(accuracy: core.Accuracy, length: f64) Rule {
        assert(length > 0);
        return .{ .relative = accuracy.reltol, .volt = accuracy.vntol, .per_second = 1 / length };
    }
};

/// What a transistor has shown of its curvature: per direction and row the
/// remainder over `|d_k| max|d|`, and the volts it has travelled since that
/// direction was measured. `sides` directions, the terminals' and its inner nodes', and a row more, the reference's.
pub fn Known(comptime V: type, comptime sides: usize) type {
    return struct { current: [sides][sides + 1]V, charge: [sides][sides + 1]V, travelled: [sides]V };
}

/// The conductances and capacitances of one evaluation, row by direction;
/// the reference's row and column are minus the others' sums.
pub fn Partials(comptime V: type, comptime sides: usize) type {
    return struct { g: [sides][sides]V, c: [sides][sides]V };
}

/// Which transistors must be evaluated: their terminals moved by `move`
/// since their last evaluation, `crossed` says whose drain-source voltage
/// changed its sign (the charges have a corner there), `weight` is `learn`'s
/// and `travelled` the volts since each direction was measured. A direction
/// that moved less than `vntol` counts as still. A NaN move wakes.
pub inline fn awake(comptime F: type, comptime sides: usize, rule: Rule, move: [sides]F.V, crossed: F.Mask, weight: [sides]F.V, travelled: [sides]F.V) F.Mask {
    var size: [sides]F.V = undefined;
    for (&size, move) |*to, by| to.* = @abs(by);
    const most = greatest(F, sides, size);
    const cap = F.splat(rule.cap);
    const zero = F.splat(0);
    var used = zero;
    var far = F.none;
    for (size, weight, travelled) |moved, share, distance| {
        const counts = F.cmp(.gt, moved, F.splat(rule.volt));
        used += F.select(counts, share * moved, zero);
        // Each move on its own: the largest of several drops a NaN.
        far = F.either(far, F.either(F.not(F.cmp(.lte, moved, cap)), F.both(counts, F.cmp(.gt, distance + most, cap))));
    }
    return F.either(F.either(crossed, far), F.not(F.cmp(.lte, used * most, F.splat(1))));
}

/// What an evaluation shows: the terminals moved by `move` since the one
/// before, whose partials were `before` and are `now`; `volts` are the rows'
/// potentials. Updates `known` and returns the weights `awake` reads: per
/// direction the worst row's remainder over its budget. A move under a
/// microvolt or over ten caps teaches nothing.
pub inline fn learn(comptime F: type, comptime sides: usize, rule: Rule, known: *Known(F.V, sides), move: [sides]F.V, volts: [sides + 1]F.V, now: Partials(F.V, sides), before: Partials(F.V, sides)) [sides]F.V {
    var size: [sides]F.V = undefined;
    for (&size, move) |*to, by| to.* = @abs(by);
    const most = greatest(F, sides, size);
    const teaches = F.both(F.cmp(.gte, most, F.splat(1e-6)), F.cmp(.lte, most, F.splat(10 * rule.cap)));
    const per_move = F.splat(1) / F.select(teaches, most, F.splat(1));
    const slopes = [2][2][sides + 1]F.V{ .{ magnitudes(F, sides, now.g, null), magnitudes(F, sides, now.g, before.g) }, .{ magnitudes(F, sides, now.c, null), magnitudes(F, sides, now.c, before.c) } };
    const half = F.splat(0.5);
    for (0..sides) |k| {
        const along = F.both(teaches, F.cmp(.gte, size[k], F.splat(0.25) * most));
        known.travelled[k] = F.select(along, F.splat(0), known.travelled[k] + most);
        for ([2]*[sides + 1]F.V{ &known.current[k], &known.charge[k] }, slopes) |curvature, of| for (curvature, of[0], of[1]) |*held, whole, change| {
            held.* = F.select(along, half * @max(change * per_move, whole * F.splat(1 / rule.scale)), held.*);
        };
    }
    var weight: [sides]F.V = @splat(F.splat(0));
    const own = [2][sides + 1]F.V{ diagonal(F, sides, now.g), diagonal(F, sides, now.c) };
    const floor = F.splat(1e-300);
    for (0..sides + 1) |r| {
        const volt = F.splat(rule.theta) * (F.splat(rule.relative) * @abs(volts[r]) + F.splat(rule.volt));
        const for_current = F.splat(rule.safety) / (volt * (own[0][r] + own[1][r] * F.splat(rule.per_second)) + floor);
        const for_charge = F.splat(rule.safety) / (volt * own[1][r] + floor);
        for (&weight, known.current, known.charge) |*worst, current, charge| {
            worst.* = @max(worst.*, @max(current[r] * for_current, charge[r] * for_charge));
        }
    }
    return weight;
}

// ---- private ----

/// The greatest of `size`; a NaN among them is passed over.
inline fn greatest(comptime F: type, comptime sides: usize, size: [sides]F.V) F.V {
    var most = size[sides - 1];
    inline for (1..sides) |back| most = @max(size[sides - 1 - back], most);
    return most;
}

/// Per row the sum of the magnitudes of `now`, or of `now - before`, over
/// the row's columns, the reference's row and column included.
inline fn magnitudes(comptime F: type, comptime sides: usize, now: [sides][sides]F.V, before: ?[sides][sides]F.V) [sides + 1]F.V {
    var out: [sides + 1]F.V = @splat(F.splat(0));
    var last: [sides + 1]F.V = @splat(F.splat(0));
    for (0..sides) |r| {
        var sum = F.splat(0);
        for (0..sides) |k| {
            const value = if (before) |from| now[r][k] - from[r][k] else now[r][k];
            out[r] += @abs(value);
            sum += value;
            last[k] += value;
        }
        out[r] += @abs(sum);
        last[sides] += sum;
    }
    for (last) |value| out[sides] += @abs(value);
    return out;
}

/// The magnitude of each row's diagonal entry, the reference's the sum of all.
inline fn diagonal(comptime F: type, comptime sides: usize, of: [sides][sides]F.V) [sides + 1]F.V {
    var out: [sides + 1]F.V = undefined;
    var all = F.splat(0);
    for (of, 0..) |row, r| {
        out[r] = @abs(row[r]);
        for (row) |value| all += value;
    }
    out[sides] = @abs(all);
    return out;
}

// ---- tests ----

const testing = std.testing;

/// A made-up quadratic device of `sides` directions: `f_r = sum_k (g_rk v_k + h_rk v_k^2 / 2)`, charges 1e-12 of it.
fn Quadratic(comptime sides: usize) type {
    return struct {
        g: [sides][sides]f64,
        h: [sides][sides]f64,

        fn partials(device: @This(), v: [sides]f64) Partials(f64, sides) {
            var out: Partials(f64, sides) = undefined;
            for (0..sides) |r| for (0..sides) |k| {
                out.g[r][k] = device.g[r][k] + device.h[r][k] * v[k];
                out.c[r][k] = 1e-12 * out.g[r][k];
            };
            return out;
        }

        /// The current of row `r` at `to` less what the model made at `from` says there.
        fn remainder(device: @This(), from: [sides]f64, to: [sides]f64, r: usize) f64 {
            var sum: f64 = 0;
            for (device.h[r], from, to) |h, a, b| sum += h * (b - a) * (b - a) / 2;
            return sum;
        }
    };
}

/// The rule's bound over 20,000 made-up devices of `sides` directions, moved by up to half of `reach` volts.
fn expectWithinShare(comptime sides: usize, reach: f64) !void {
    var random_state: std.Random.DefaultPrng = .init(11);
    const random = random_state.random();
    const rule: Rule = .of(.{}, 1e-9);
    var slept: u32 = 0;
    for (0..20_000) |_| {
        var device: Quadratic(sides) = undefined;
        for (0..sides) |r| for (0..sides) |k| {
            device.g[r][k] = if (r == k) 1e-3 else 1e-4 * (random.float(f64) - 0.5);
            device.h[r][k] = 1e-2 * (random.float(f64) - 0.5);
        };
        const source = 0.3;
        var from: [sides]f64 = undefined;
        var at: [sides]f64 = undefined;
        var to: [sides]f64 = undefined;
        for (&from, &at, &to) |*a, *b, *c| {
            a.* = 0.5 + 0.1 * random.float(f64);
            b.* = a.* + 0.004 + 0.001 * random.float(f64);
            c.* = b.* + reach * (random.float(f64) - 0.5) * random.float(f64);
        }
        var known: Known(f64, sides) = .{ .current = @splat(@splat(0)), .charge = @splat(@splat(0)), .travelled = @splat(unknown_travel) };
        const F = core.lanes.Lanes(f64, 1);
        var move: [sides]f64 = undefined;
        for (&move, from, at) |*d, a, b| d.* = b - a;
        var volts: [sides + 1]f64 = @splat(source);
        for (volts[0..sides], at) |*volt, one| volt.* += one;
        const weight = learn(F, sides, rule, &known, move, volts, device.partials(at), device.partials(from));
        for (&move, at, to) |*d, a, b| d.* = b - a;
        if (awake(F, sides, rule, move, false, weight, known.travelled)) continue;
        slept += 1;
        const own = device.partials(at);
        var all: [2]f64 = @splat(0);
        for (0..sides) |r| for (0..sides) |k| {
            all[0] += own.g[r][k];
            all[1] += own.c[r][k];
        };
        var reference: f64 = 0;
        for (0..sides + 1) |r| {
            const off = if (r < sides) device.remainder(at, to, r) else reference;
            reference += if (r < sides) off else 0;
            const g = @abs(if (r < sides) own.g[r][r] else all[0]);
            const c = @abs(if (r < sides) own.c[r][r] else all[1]);
            const tolerance = 0.03 * (1e-3 * @abs(volts[r]) + 1e-6);
            // Directions under `vntol` count as still; what they add is second order in a microvolt.
            try testing.expect(@abs(off) <= tolerance * (g + c / 1e-9) + 1e-14);
        }
    }
    try testing.expect(slept > 1000);
}

test "a device that may sleep keeps every row's remainder inside its share, the reference's row included" {
    // Oracle: the remainder of a quadratic device in closed form, against the share of the
    // file's header worked out here from the device's own diagonal. Two evaluations teach the
    // curvature, exact for a quadratic along a move that goes in every direction. Four terminals, and with three nodes inside.
    // Six directions add up to more, so as many sleep over less.
    try expectWithinShare(directions, 0.01);
    try expectWithinShare(directions + 3, 0.003);
}

test "what wakes a device: an unmeasured direction, a long move, a changed sign, a NaN; what does not: vntol" {
    // Oracle: the rule's own sentences, one at a time.
    const F = core.lanes.Lanes(f64, 1);
    const rule: Rule = .of(.{}, 1e-9);
    const none: [directions]f64 = @splat(0);
    const measured: [directions]f64 = @splat(0);
    const unmeasured: [directions]f64 = .{ 0, unknown_travel, 0 };
    try testing.expect(!awake(F, directions, rule, .{ 1e-3, 0, 0 }, false, none, unmeasured));
    try testing.expect(awake(F, directions, rule, .{ 0, 2e-6, 0 }, false, none, unmeasured));
    try testing.expect(!awake(F, directions, rule, .{ 0, 0.9e-6, 0 }, false, none, unmeasured));
    try testing.expect(awake(F, directions, rule, .{ 0.021, 0, 0 }, false, none, measured));
    try testing.expect(awake(F, directions, rule, .{ 0.012, 0, 0 }, false, none, .{ 0.01, 0, 0 }));
    try testing.expect(awake(F, directions, rule, none, true, none, measured));
    try testing.expect(awake(F, directions, rule, .{ 0, 0, std.math.nan(f64) }, false, none, measured));
    // The budget itself: `weight |d| max|d|` over one.
    try testing.expect(awake(F, directions, rule, .{ 1e-2, 0, 0 }, false, .{ 1.1e4, 0, 0 }, measured));
    try testing.expect(!awake(F, directions, rule, .{ 1e-2, 0, 0 }, false, .{ 0.9e4, 0, 0 }, measured));
}

test "eight devices at once are eight alone, bit for bit" {
    // Oracle: the width-1 bodies.
    var random_state: std.Random.DefaultPrng = .init(3);
    const random = random_state.random();
    const rule: Rule = .of(.{}, 1e-9);
    const W = core.lanes.Lanes(f64, 8);
    const F = core.lanes.Lanes(f64, 1);
    var values: [250][8]f64 = undefined;
    inline for (.{ directions, directions + 3 }) |sides| for (0..50) |_| {
        for (&values) |*value| for (value) |*one| {
            one.* = 1e-2 * (random.float(f64) - 0.5);
        };
        const Pack = struct { known: Known(W.V, sides), move: [sides]W.V, volts: [sides + 1]W.V, now: Partials(W.V, sides), before: Partials(W.V, sides) };
        const One = struct { known: Known(f64, sides), move: [sides]f64, volts: [sides + 1]f64, now: Partials(f64, sides), before: Partials(f64, sides) };
        comptime assert(@sizeOf(Pack) == 8 * @sizeOf(One));
        var pack: Pack = undefined;
        const count = @sizeOf(One) / 8;
        for (@as(*[count]@Vector(8, f64), @ptrCast(&pack)), values[0..count]) |*to, from| to.* = from;
        const wide = learn(W, sides, rule, &pack.known, pack.move, pack.volts, pack.now, pack.before);
        const wide_awake = awake(W, sides, rule, pack.move, 0, wide, pack.known.travelled);
        for (0..8) |lane| {
            var one: One = undefined;
            for (@as(*[count]f64, @ptrCast(&one)), values[0..count]) |*to, from| to.* = from[lane];
            const narrow = learn(F, sides, rule, &one.known, one.move, one.volts, one.now, one.before);
            for (wide, narrow) |a, b| try testing.expectEqual(b, @as([8]f64, a)[lane]);
            for (@as(*[count]@Vector(8, f64), @ptrCast(&pack)), @as(*[count]f64, @ptrCast(&one))) |a, b| try testing.expectEqual(b, @as([8]f64, a)[lane]);
            try testing.expectEqual(awake(F, sides, rule, one.move, false, narrow, one.known.travelled), wide_awake >> @intCast(lane) & 1 != 0);
        }
    };
}
