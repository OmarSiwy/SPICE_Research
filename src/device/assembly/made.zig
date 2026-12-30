//! What a pack of evaluated transistors shows (`replay.zig`): the point each was evaluated at, its iterate, its
//! outputs, and what it kept of its last evaluation in, a column of the pack each; what it keeps now and
//! what the assembly reads of it at the iterate out, in columns too, and its curvature in place. The
//! columns lie at places known when this is compiled, so that no register holds where one is, and are carried to
//! and from the batch one after the other (`Elements`): a pack of neighbours that are all awake by whole vectors.
//! Cites: docs/DECISIONS.md RB1, RB8 and RB10.
//!
//! Contents:
//! - `pub const Elements = struct`: the elements of a pack.
//!     - `pub fn take(elements: Elements, into: [*]f64, column: []const f64) void`
//!     - `pub fn give(elements: Elements, column: []f64, values: [*]const f64) void`
//! - `pub const Reads = enum`: what the next assembly reads of a transistor.
//! - `pub const Made = struct`: the columns of one pack.
//!     - `pub fn learn(made: *Made, comptime reads: Reads, rule: budget.Rule, weights: []const f64, shown: []Shown, grounded: []const u8, elements: []const u32) void`
//! - `pub inline fn learned(rule: budget.Rule, shown: []state.Shown, grounded: []const u8, elements: *const [4]u32, move: [directions]Four.V, volts: [rows]Four.V, travelled: *[directions]Four.V, now: budget.Partials(Four.V), before: budget.Partials(Four.V)) [directions]Four.V`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const solver = @import("solver");
const blocks = @import("blocks.zig");
const state = @import("replayed.zig");
const turned = @import("turned.zig").turned;
const budget = solver.nonlinear.budget;
const Four = @import("inner.zig").Four;
const directions = budget.directions;
const rows = budget.rows;

/// What the next assembly reads of a transistor: its partials alone, or its block and row entries too.
pub const Reads = enum { partials, blocks };

/// The elements of a pack, whole fours of them: anywhere in their batch, or a `whole` pack side by side.
pub const Elements = struct {
    at: []const u32,
    whole: bool,

    /// `column` at the elements.
    pub fn take(elements: Elements, into: [*]f64, column: []const f64) void {
        if (elements.whole) return copy(into, column[elements.at[0]..][0..state.pack]);
        var first: usize = 0;
        while (first < elements.at.len) : (first += 4) inline for (0..4) |k| {
            into[first + k] = column[elements.at[first + k]];
        };
    }

    /// `values` into `column` at the elements.
    pub fn give(elements: Elements, column: []f64, values: [*]const f64) void {
        if (elements.whole) return copy(column[elements.at[0]..][0..state.pack], values);
        var first: usize = 0;
        while (first < elements.at.len) : (first += 4) inline for (0..4) |k| {
            column[elements.at[first + k]] = values[first + k];
        };
    }

    /// A pack's numbers, vector by vector: of so few the call of a `memcpy` costs as much again.
    inline fn copy(into: [*]f64, from: [*]const f64) void {
        inline for (0..state.pack / 8) |k| into[8 * k ..][0..8].* = @as(@Vector(8, f64), from[8 * k ..][0..8].*);
    }
};

/// The columns of one pack. Of each pair the first is the currents and conductances, the second the charges and
/// capacitances; a terminal's are in the order of `Shape.unknown`, the reference's last.
pub const Made = struct {
    /// The potentials of the iterate, and those the pack was evaluated at.
    iterate: [rows]Column align(64),
    point: [rows]Column,
    /// Its outputs, zero for one the card makes zero; `learn` leaves what they are at zero volts.
    value: [2][directions]Column,
    slope: [2][directions][directions]Column,
    /// Of its last evaluation: the partials, then, and here `learn` leaves this one's, the voltages and the travel.
    before: [2][directions][directions]Column,
    at: [directions]Column,
    travelled: [directions]Column,
    weight: [directions]Column,
    /// At the iterate: its staged currents and charges, or its block, its lines and its row entries.
    staged: [2][directions]Column,
    block: [rows][rows]Column,
    line: [directions]Column,
    row: [rows]Column,

    /// Learns what the pack's `elements`, whole fours of them, show, into `shown` of their batch, `grounded` as `Kept` has it, and the columns here; with
    /// `.blocks` at the `weights` of `dq/dt`, one a lane.
    pub fn learn(made: *Made, comptime reads: Reads, rule: budget.Rule, weights: []const f64, shown: []state.Shown, grounded: []const u8, elements: []const u32) void {
        assert(elements.len % 4 == 0 and elements.len <= state.pack);
        var first: usize = 0;
        while (first < elements.len) : (first += 4) made.learnFour(reads, rule, weights, shown, grounded, first, elements[first..][0..4]);
    }

    // ---- private ----

    inline fn learnFour(made: *Made, comptime reads: Reads, rule: budget.Rule, weights: []const f64, shown: []state.Shown, grounded: []const u8, first: usize, elements: *const [4]u32) void {
        @setEvalBranchQuota(20_000);
        const F = Four;
        var volts: [rows]F.V = undefined;
        inline for (&volts, &made.point) |*volt, *column| volt.* = F.load(column, first);
        const base = F.load(&made.iterate[directions], first);
        var here: [directions]F.V = undefined;
        var iterate: [directions]F.V = undefined;
        var move: [directions]F.V = undefined;
        inline for (0..directions) |k| {
            here[k] = volts[k] - volts[directions];
            iterate[k] = F.load(&made.iterate[k], first) - base;
            move[k] = here[k] - F.load(&made.at[k], first);
            F.store(&made.at[k], first, here[k]);
        }
        var now: [2][directions][directions]F.V = undefined;
        var before: [2][directions][directions]F.V = undefined;
        var zero: [2][directions]F.V = undefined;
        inline for (0..2) |plane| inline for (0..directions) |r| {
            zero[plane][r] = F.load(&made.value[plane][r], first);
            inline for (0..directions) |k| {
                now[plane][r][k] = F.load(&made.slope[plane][r][k], first);
                before[plane][r][k] = F.load(&made.before[plane][r][k], first);
                zero[plane][r] -= now[plane][r][k] * here[k];
            }
            F.store(&made.value[plane][r], first, zero[plane][r]);
            if (reads == .partials) {
                var there = zero[plane][r];
                inline for (0..directions) |k| there += now[plane][r][k] * iterate[k];
                F.store(&made.staged[plane][r], first, there);
            }
        };
        if (reads == .blocks) {
            const weight = if (weights.len == 1) F.splat(weights[0]) else F.V{ weights[elements[0] % weights.len], weights[elements[1] % weights.len], weights[elements[2] % weights.len], weights[elements[3] % weights.len] };
            const block = blocks.of(F, now[0], now[1], weight);
            inline for (&made.block, block) |*columns, entries| inline for (columns, entries) |*column, entry| F.store(column, first, entry);
            var line: [directions]F.V = undefined;
            inline for (&line, &made.line, zero[0], zero[1]) |*at_zero, *column, current, charge| {
                at_zero.* = current + weight * charge;
                F.store(column, first, at_zero.*);
            }
            const slopes = [directions][directions]F.V{ block[0][0..directions].*, block[1][0..directions].*, block[2][0..directions].* };
            inline for (&made.row, blocks.along(F, line, slopes, iterate)) |*column, entry| F.store(column, first, entry);
        }

        var travelled: [directions]F.V = undefined;
        inline for (&travelled, &made.travelled) |*of, *column| of.* = F.load(column, first);
        const weight = learned(rule, shown, grounded, elements, move, volts, &travelled, .{ .g = now[0], .c = now[1] }, .{ .g = before[0], .c = before[1] });
        inline for (0..directions) |k| {
            F.store(&made.weight[k], first, weight[k]);
            F.store(&made.travelled[k], first, travelled[k]);
        }
    }
};

/// A number an element of the pack.
const Column = [state.pack]f64;

/// `budget.learn` on four `elements`, whose curvature is in `shown` of their batch, in single precision, and is kept there; updates
/// how far they `travelled` and returns their weights. A row whose terminal is `grounded` has no budget, by the wiring and not by its volts: another node may stand at zero too.
pub inline fn learned(rule: budget.Rule, shown: []state.Shown, grounded: []const u8, elements: *const [4]u32, move: [directions]Four.V, volts: [rows]Four.V, travelled: *[directions]Four.V, now: budget.Partials(Four.V), before: budget.Partials(Four.V)) [directions]Four.V {
    var known: budget.Known(Four.V) = undefined;
    known.travelled = travelled.*;
    inline for (0..directions) |k| {
        var held: [4]@Vector(2 * rows, f32) = undefined;
        inline for (&held, elements) |*of, element| of.* = shown[element][k];
        const lanes = turned(4, 2 * rows, held);
        inline for (0..rows) |r| {
            known.current[k][r] = @floatCast(lanes[r]);
            known.charge[k][r] = @floatCast(lanes[rows + r]);
        }
    }
    var potentials = volts;
    const bits: @Vector(4, u8) = .{ grounded[elements[0]], grounded[elements[1]], grounded[elements[2]], grounded[elements[3]] };
    inline for (&potentials, 0..) |*volt, r| volt.* = @select(f64, bits & @as(@Vector(4, u8), @splat(1 << r)) != @as(@Vector(4, u8), @splat(0)), Four.splat(std.math.inf(f64)), volt.*);
    const weight = budget.learn(Four, rule, &known, move, potentials, now, before);
    travelled.* = known.travelled;
    inline for (0..directions) |k| {
        var lanes: [2 * rows]@Vector(4, f32) = undefined;
        inline for (0..rows) |r| {
            lanes[r] = @floatCast(known.current[k][r]);
            lanes[rows + r] = @floatCast(known.charge[k][r]);
        }
        inline for (elements, turned(2 * rows, 4, lanes)) |element, of| shown[element][k] = of;
    }
    return weight;
}
