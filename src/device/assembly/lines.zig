//! What the lines of a circuit remember in a transient: each lane's accepted points in; the wave that reaches
//! every end at a later time, and how far the next step may go, out. A wave is `v + Z0 i` of an end, and at the other end one
//! delay later. Between two accepted points it is the parabola through one more, on the side where it bends less.
//! What arrives is known for a delay ahead, and that bounds the step (`straight`): it goes as far as the known wave stays within SPICE's
//! tolerance of a straight line, and ends on one of its points. So a corner that leaves one end ends a step at the other, one that is worth
//! nothing does not, and a bend is followed as closely as it was sent. ngspice asks how much a slope has changed instead, for each point alone.
//! A line with loss: what an end admits and what a wave loses are sums of exponentials by formula (`termsOf`), each moved on by one product a
//! step, exactly for a voltage and a wave that are straight over it. An end is then `v = Z i + E` with a `Z` of the step's length,
//! and what leaves it `2 Z0 i + W`, where `W` is what arrived and was not lost: without loss the same as `v + Z0 i`.
//! Cites: ngspice 47 `traload.c` (the equations); docs/DECISIONS.md T17, T18.
//!
//! Contents:
//! - `pub const Delay = struct`: what an end reads of the other, which turns with the frequency.
//!     - `pub fn at(delay: Delay, resting: f64, omega: f64) std.math.Complex(f64)`
//! - `pub const Lines = struct`: one lane batch's.
//!     - `pub fn init(arena: Allocator, circuit: *const Circuit, layout: root.Layout, stage: *root.Stage, pattern: core.pattern.Pattern, accuracy: core.Accuracy) Allocator.Error!Lines`
//!     - `pub fn start(lines: *Lines, arena: Allocator, x: []const f64, given: []const bool) Allocator.Error!void`
//!     - `pub fn arrive(lines: *const Lines, times: []const f64, base: []const f64, offset: []f64, jacobian_step: []f64) bool`
//!     - `pub fn accept(lines: *Lines, arena: Allocator, x: []const f64, clock: *Clock, results: []const integrate.clock.Result) Allocator.Error!void`
//! - `pub fn setMoving(circuit: *const Circuit, layout: root.Layout, stage: *root.Stage) void`
//! - `pub fn longestStep(circuit: *const Circuit, row: anytype) struct { f64, ?[2]u32 }`
//! - `pub fn delaysOf(gpa: Allocator, circuit: *const Circuit, layout: root.Layout, pattern: core.pattern.Pattern) Allocator.Error![]Delay`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const integrate = @import("integrate");
const root = @import("root.zig");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const Clock = integrate.clock.Clock;

/// What an end's equation reads of the other end in `slot`: at a frequency `exp(-j w seconds)` of what it is at rest, with loss by the telegraph equation,
/// which gives the end's own current another factor too; in time nothing.
pub const Delay = struct {
    slot: u32,
    card: Instance,
    reads: enum { volts, current, itself },
    /// Of volts, what the other end's are at rest: the slot may hold the end's `own` besides, for the ends of a line may share a node.
    sign: f64,
    own: bool,

    /// The slot at `omega` where it is `resting` at rest; `omega` is over 0 where the line has loss.
    pub fn at(delay: Delay, resting: f64, omega: f64) std.math.Complex(f64) {
        const card = delay.card;
        const share = if (delay.reads == .volts) delay.sign else resting;
        if (card.loss == 0) return .init(resting - share + share * @cos(omega * card.seconds), -share * @sin(omega * card.seconds));
        const Complex = std.math.Complex(f64);
        const s: Complex = .init(0, omega);
        const fading = s.add(.init(card.loss / card.seconds, 0));
        const here: Complex = if (delay.reads == .volts) .init(share, 0) else std.math.complex.sqrt(fading.div(s)).mul(.init(-card.ohms, 0));
        const turned = if (delay.reads == .itself) here else here.mul(std.math.complex.exp(std.math.complex.sqrt(s.mul(fading)).mul(.init(-card.seconds, 0))));
        return turned.add(.init(resting - share, 0));
    }
};

/// The lines of one lane batch and what they remember: some twice the longest delay.
pub const Lines = struct {
    lane_count: u32,
    all: []Line,
    /// Per lane its accepted times; at each, two a line, the waves that leave its ends; per lane and line the largest of them so far; and what its lines with loss keep (`keptOf`).
    times: []std.ArrayList(f64),
    waves: []std.ArrayList(f64),
    largest: []f64,
    kept: []f64,
    /// The longest delay of all: what is older than it, no end reads.
    longest: f64,
    accuracy: core.Accuracy,

    /// The lines of `circuit`, whose matrix has `pattern`, which move from here on in `stage`: to be called before its first evaluation, with the arena of the batch.
    pub fn init(arena: Allocator, circuit: *const Circuit, layout: root.Layout, stage: *root.Stage, pattern: core.pattern.Pattern, accuracy: core.Accuracy) Allocator.Error!Lines {
        const lanes = stage.lane_count;
        setMoving(circuit, layout, stage);
        var all: std.ArrayList(Line) = .empty;
        var kept: u32 = 0;
        var longest: f64 = 0;
        for (circuit.batches, 0..) |batch, index| if (device.kindOf(batch) == .line) {
            for (0..batch.instance_count) |instance| try all.append(arena, .of(layout, index, &batch, instance));
            for (all.items[all.items.len - batch.instance_count ..]) |*line| {
                longest = @max(longest, line.card.seconds);
                if (line.card.loss == 0) continue;
                line.terms = try termsOf(arena, line.card);
                line.kept = kept;
                kept += @intCast(4 * line.terms.len + 6);
                for (&line.diagonals, line.unknowns[4..6]) |*slot, own| slot.* = slotOf(pattern, own, own).?;
            }
        };
        const each = if (all.items.len > 0) lanes else 0;
        const lists = try arena.alloc(std.ArrayList(f64), 2 * @as(usize, each));
        @memset(lists, .empty);
        const largest = try arena.alloc(f64, all.items.len * lanes);
        @memset(largest, 0);
        return .{ .lane_count = lanes, .all = all.items, .times = lists[0..each], .waves = lists[each..], .largest = largest, .kept = try arena.alloc(f64, @as(usize, kept) * lanes), .longest = longest, .accuracy = accuracy };
    }

    /// Every lane's past before its start at `x` (its unknowns, then ground), as if it had stood there, or at what the cards say in a lane that is `given`.
    pub fn start(lines: *Lines, arena: Allocator, x: []const f64, given: []const bool) Allocator.Error!void {
        for (lines.times, lines.waves, 0..) |*times, *waves, lane| {
            for ([3]f64{ -2, -1, 0 }) |before| {
                try times.append(arena, before * lines.all[0].card.seconds);
                for (lines.all) |line| for (0..2) |end| {
                    const said: [2]f64 = if (end == 0) .{ line.card.volts_1, line.card.amperes_1 } else .{ line.card.volts_2, line.card.amperes_2 };
                    const volts, const amperes = if (given[lane]) said else lines.endOf(line, end, x, lane);
                    const carried = line.card.ohms * amperes;
                    if (line.terms.len > 0) {
                        // As if it had stood so for ever: the terms are at what drives them, and what arrives is the current itself.
                        const kept = lines.keptOf(line, end, lane);
                        kept[0..3].* = .{ volts, -carried, -carried };
                        @memset(kept[3..][0..line.terms.len], volts);
                        @memset(kept[3 + line.terms.len ..], -carried);
                    }
                    try waves.append(arena, if (line.terms.len > 0) carried else volts + carried);
                };
            }
        }
    }

    /// Writes the constant part of each end's equation into `offset`: what `base` has, less its `E` at `times[lane]`; and with loss its `Z` into `jacobian_step`: returns whether there was one.
    pub fn arrive(lines: *const Lines, times: []const f64, base: []const f64, offset: []f64, jacobian_step: []f64) bool {
        var sloped = false;
        for (0..lines.times.len) |lane| for (lines.all, 0..) |line, index| for (0..2) |end| {
            const impedance, const volts = lines.over(line, index, end, lane, times[lane], null);
            const row = laneIndex(line.unknowns[4 + end], lane, lines.lane_count);
            offset[row] = base[row] - volts;
            if (line.terms.len == 0) continue;
            sloped = true;
            jacobian_step[laneIndex(line.diagonals[end], lane, lines.lane_count)] = -line.card.ohms * impedance;
        };
        return sloped;
    }

    /// Keeps the point `x` of every lane that `clock` has just accepted, and bounds its next step by what arrives.
    pub fn accept(lines: *Lines, arena: Allocator, x: []const f64, clock: *Clock, results: []const integrate.clock.Result) Allocator.Error!void {
        for (lines.times, lines.waves, results[0..lines.times.len], 0..) |*times, *waves, result, lane| {
            const time = clock.column(.time)[lane];
            const merge = @min(clock.lanes[lane].grid.merge, digits * time);
            if (result != .accepted or time - times.items[times.items.len - 1] <= merge) continue;
            for (lines.all, 0..) |line, index| if (line.terms.len > 0) for (0..2) |end| {
                _ = lines.over(line, index, end, lane, time, lines.endOf(line, end, x, lane)[0]);
            };
            try times.append(arena, time);
            const proposed = &clock.column(.proposed)[lane];
            for (lines.all, lines.largest[lane * lines.all.len ..][0..lines.all.len], 0..) |line, *largest, index| for (0..2) |end| {
                const wave = lines.waveOf(line, end, x, lane);
                try waves.append(arena, wave);
                largest.* = @max(largest.*, @abs(wave));
                proposed.* = @min(proposed.*, lines.straight(line, index, 1 - end, lane, time, proposed.*, merge));
            };
            // What no end reads any more goes, half the table at a time.
            const half = times.items.len / 2;
            if (half < 32 or times.items[half + 2] >= time - lines.longest) continue;
            try times.replaceRange(arena, 0, half, &.{});
            try waves.replaceRange(arena, 0, half * 2 * lines.all.len, &.{});
        }
    }

    // ---- private ----

    fn reached(time: f64, known: f64) bool {
        return known <= time;
    }

    /// The volts across `end` of `line` at `x`, and the amperes into it.
    fn endOf(lines: *const Lines, line: Line, end: usize, x: []const f64, lane: usize) [2]f64 {
        const lanes = lines.lane_count;
        return .{ x[laneIndex(line.unknowns[2 * end], lane, lanes)] - x[laneIndex(line.unknowns[2 * end + 1], lane, lanes)], x[laneIndex(line.unknowns[4 + end], lane, lanes)] };
    }

    /// What leaves `end` of `line` at `x`: its volts and `Z0` times the current into it; with loss, once `x` is kept, twice the second and what arrived.
    fn waveOf(lines: *const Lines, line: Line, end: usize, x: []const f64, lane: usize) f64 {
        const volts, const amperes = lines.endOf(line, end, x, lane);
        return if (line.terms.len == 0) volts + line.card.ohms * amperes else 2 * line.card.ohms * amperes + lines.keptOf(line, end, lane)[2];
    }

    /// What `end` of a line with loss keeps: at the last point its volts, the wave that came in and what was left of it; then per term where
    /// what it admits stands, and what it loses.
    fn keptOf(lines: *const Lines, line: Line, end: usize, lane: usize) []f64 {
        const count = 3 + 2 * line.terms.len;
        return lines.kept[lane * lines.kept.len / lines.lane_count + line.kept + end * count ..][0..count];
    }

    /// `end` of line `index` over the step from the lane's last point to `time`: its `Z` over `Z0`, and its `E`. With the volts there the step is kept.
    fn over(lines: *const Lines, line: Line, index: usize, end: usize, lane: usize, time: f64, volts: ?f64) [2]f64 {
        const wave = lines.arriving(index, end, lane, time - line.card.seconds);
        if (line.terms.len == 0) return .{ 1, wave };
        const kept = lines.keptOf(line, end, lane);
        const step = time - lines.times[lane].getLast();
        var admits: f64 = 1;
        var admitted: f64 = 0;
        var left = @exp(-0.5 * line.card.loss) * wave;
        for (line.terms, kept[3..][0..line.terms.len], kept[3 + line.terms.len ..]) |term, *stands, *lost| {
            const gone = -std.math.expm1(-term.rate * step);
            const ramp = 1 - gone / (term.rate * step);
            const resting = stands.* + gone * (kept[0] - stands.*);
            const arrived = lost.* + gone * (kept[1] - lost.*) + ramp * (wave - kept[1]);
            admits -= term.admits * ramp;
            admitted += term.admits * (resting - ramp * kept[0]);
            left += term.loses * arrived;
            if (volts) |now| {
                stands.* = resting + ramp * (now - kept[0]);
                lost.* = arrived;
            }
        }
        if (volts) |now| kept[0..3].* = .{ now, wave, left };
        return .{ 1 / admits, (admitted + left) / admits };
    }

    /// The step from `time` on over which what arrives at `end` of line `index` is a straight line, `horizon` at most: to the last of its known
    /// points before one from which a line to here passes another by more than the tolerance.
    fn straight(lines: *const Lines, line: Line, index: usize, end: usize, lane: usize, time: f64, horizon: f64, merge: f64) f64 {
        const known = lines.times[lane].items;
        const then = time - line.card.seconds;
        const here = lines.arriving(index, end, lane, then);
        const tolerance = lines.accuracy.vntol + 0.1 * lines.accuracy.reltol * lines.largest[lane * lines.all.len + index];
        var slopes = [2]f64{ -std.math.inf(f64), std.math.inf(f64) };
        var reach: f64 = 0;
        for (std.sort.partitionPoint(f64, known, then + merge, reached)..known.len) |at| {
            // The end of the step is asked as the points before it are: a bend may be the last of them.
            const step = @min(known[at] - then, horizon);
            const rise = lines.arriving(index, end, lane, then + step) - here;
            if (rise < slopes[0] * step or rise > slopes[1] * step) return reach;
            if (step == horizon) break;
            slopes = .{ @max(slopes[0], (rise - tolerance) / step), @min(slopes[1], (rise + tolerance) / step) };
            reach = step;
        }
        return horizon;
    }

    /// The wave that reached `end` of line `index` when it left the other at `then`: between the two points about it the parabola through one more,
    /// before or behind them, whichever bends less. So no parabola lies over a bend, which is a point of its own.
    fn arriving(lines: *const Lines, index: usize, end: usize, lane: usize, then: f64) f64 {
        const known = lines.times[lane].items;
        const waves = lines.waves[lane].items[2 * index + 1 - end ..];
        const stride = 2 * lines.all.len;
        const last = @min(@max(2, std.sort.partitionPoint(f64, known, then, reached)), known.len - 1);
        // One rounding past a corner is the corner: what has begun there would stand for the whole step that ends here, and behind a long rest that step is long.
        if (then >= known[last - 1] and then - known[last - 1] <= digits * (then + lines.longest)) return waves[(last - 1) * stride];
        var slopes: [3]f64 = undefined;
        for (&slopes, last - 1..) |*slope, at| slope.* = if (at < known.len) (waves[at * stride] - waves[(at - 1) * stride]) / (known[at] - known[at - 1]) else 0;
        const before = (slopes[1] - slopes[0]) / (known[last] - known[last - 2]);
        const behind = if (last + 1 < known.len) (slopes[2] - slopes[1]) / (known[last + 1] - known[last - 1]) else before;
        const bend = if (@abs(behind) < @abs(before)) behind else before;
        return waves[(last - 1) * stride] + (then - known[last - 1]) * (slopes[1] + bend * (then - known[last]));
    }
};

const Instance = device.Device(.line).Instance;

/// Two times are one where they differ by this much of themselves or less, some two to four spacings of numbers: nearer no step fits between two points, and a delay taken off a time rounds by as much (docs/DECISIONS.md SC23, SC26).
const digits = 4e-16;

/// One line: its unknowns in the model's order, ground after the last, and what its card says; with loss its terms, where
/// what it keeps begins in a lane's, and the slots by which its ends read their own currents.
const Line = struct {
    unknowns: [6]u32 = undefined,
    card: Instance = undefined,
    terms: []const Term = &.{},
    kept: u32 = 0,
    diagonals: [2]u32 = undefined,

    fn of(layout: root.Layout, index: usize, batch: *const core.circuit.Batch, instance: usize) Line {
        const offsets = layout.offsets[index];
        var line: Line = .{};
        for (&line.unknowns, 0..) |*at, unknown| at.* = layout.entries[offsets.first_unknown + unknown * offsets.instance_count + instance];
        inline for (@typeInfo(Instance).@"struct".field_names, 0..) |name, field| @field(line.card, name) = batch.field(field)[instance];
        return line;
    }
};

/// One exponential of a line with loss: its rate in 1/s, and its shares in what an end admits and in what a wave loses beside its delay.
const Term = struct { rate: f64, admits: f64, loses: f64 };

/// Sets the lines of `circuit` moving in `stage`: from its next evaluation on an end reads nothing of the other.
pub fn setMoving(circuit: *const Circuit, layout: root.Layout, stage: *root.Stage) void {
    for (circuit.batches, layout.offsets) |batch, offsets| if (device.kindOf(batch) == .line) @memset(stage.field(offsets, std.meta.fieldIndex(Instance, "moving").?), 1);
}

/// The longest step that the transient `row` (`analyses.tran.Params`) may take on `circuit`, and the line, by batch and instance, that
/// bounds it, if one does: what the row asks for, and at most half the shortest delay. ngspice has no such bound: its rule for the step after a turned
/// wave leaves nothing of a step near one delay, and past a delay an end reads what is not known yet, where rounding grows from echo to echo.
pub fn longestStep(circuit: *const Circuit, row: anytype) struct { f64, ?[2]u32 } {
    if (row.grid == .fixed) return .{ row.print_step, null };
    var longest = integrate.policy.stepMax(row.step_max, row.print_step, row.end);
    var line: ?[2]u32 = null;
    for (circuit.batches, 0..) |batch, index| if (device.kindOf(batch) == .line) {
        for (batch.field(std.meta.fieldIndex(Instance, "seconds").?), 0..) |seconds, instance| if (0.5 * seconds < longest) {
            longest = 0.5 * seconds;
            line = .{ @intCast(index), @intCast(instance) };
        };
    };
    return .{ longest, line };
}

/// Of every line of `circuit` what each end's equation reads of the other end, and with loss of its own current, in slots of `pattern`. The caller owns them.
pub fn delaysOf(gpa: Allocator, circuit: *const Circuit, layout: root.Layout, pattern: core.pattern.Pattern) Allocator.Error![]Delay {
    var delays: std.ArrayList(Delay) = .empty;
    errdefer delays.deinit(gpa);
    for (circuit.batches, 0..) |batch, index| if (device.kindOf(batch) == .line) for (0..batch.instance_count) |instance| {
        const line: Line = .of(layout, index, &batch, instance);
        for (0..2) |end| for ([4]usize{ 2 - 2 * end, 3 - 2 * end, 5 - end, 4 + end }, 0..) |read, k| {
            if (k == 3 and line.card.loss == 0) continue;
            const column = line.unknowns[read];
            const slot = slotOf(pattern, line.unknowns[4 + end], column) orelse continue; // ground
            const own = k == 3 or column == line.unknowns[2 * end] or column == line.unknowns[2 * end + 1];
            try delays.append(gpa, .{ .slot = slot, .card = line.card, .reads = if (k < 2) .volts else if (k == 2) .current else .itself, .sign = if (k == 0) -1 else 1, .own = own });
        };
    };
    return delays.toOwnedSlice(gpa);
}

// ---- private ----

/// The terms of `card`: its admittance over `1/Z0`, `sqrt(s / (s + a))` with `a` the loss over the delay, and `exp(-T (sqrt(s (s + a)) - s))` are integrals over the cut
/// from `-a` to 0; at `x = sech^2 v` of `a`, in equal steps of `v`, the weights are
/// these. Within 1.2e-4 of any division of volts for a hundred thousand times `1/a`, then 2.3e-4 at three neper (`research/lines/loss.py`).
fn termsOf(arena: Allocator, card: Instance) Allocator.Error![]const Term {
    const terms = try arena.alloc(Term, 12 + @as(usize, @intFromFloat(3 * @sqrt(card.loss) + 0.5)));
    const step = 7.6 / @as(f64, @floatFromInt(terms.len));
    var admits: f64 = 1;
    var loses = 1 - @exp(-0.5 * card.loss);
    for (terms, 0..) |*term, k| {
        const v = step * (@as(f64, @floatFromInt(k)) + 0.5);
        const s, const t = .{ 1 / std.math.cosh(v), std.math.tanh(v) };
        const each = 2.0 / std.math.pi * step;
        term.* = .{ .rate = s * s * card.loss / card.seconds, .admits = each * s, .loses = each * t * @exp(-card.loss * s * s) * @sin(card.loss * s * t) };
        admits -= term.admits;
        loses -= term.loses;
    }
    // The slowest term brings what the shares lack of 1, and of what a front loses: so a line at rest stands still.
    terms[terms.len - 1].admits += admits;
    terms[terms.len - 1].loses += loses;
    return terms;
}

/// The slot of `pattern` in `row` and `column`, or null for ground.
fn slotOf(pattern: core.pattern.Pattern, row: u32, column: u32) ?u32 {
    if (column == pattern.unknownCount()) return null;
    return for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        if (pattern.row_of[slot].index() == row) break @intCast(slot);
    } else null;
}
