//! What the lines without loss of a circuit remember in a transient: each lane's accepted points in; the wave that reaches
//! every end at a later time, and where a corner of one comes out, out. A wave is `v + Z0 i` of an end, and at the other end one
//! delay later. Between accepted points it is the parabola through three of them, and the rules for the step are ngspice's: where a slope
//! has changed the next step ends no later than one delay after the last point, and that moment is a breakpoint. Its test of a new
//! point divides by the steps before the one that led there, and so does this one, or the points would be others.
//! Cites: ngspice 47 `traload.c`, `tratrunc.c`, `traacct.c`, `cktsetbk.c`; docs/DECISIONS.md T17.
//!
//! Contents:
//! - `pub const Delay = struct`: a slot of the matrix that at a frequency is what it is at rest times `exp(-j w seconds)`.
//! - `pub const Lines = struct`: one lane batch's.
//!     - `pub fn init(arena: Allocator, circuit: *const Circuit, layout: root.Layout, stage: *root.Stage) Allocator.Error!Lines`
//!     - `pub fn start(lines: *Lines, arena: Allocator, x: []const f64, given: []const bool, clock: *Clock) Allocator.Error!void`
//!     - `pub fn arrive(lines: *const Lines, times: []const f64, base: []const f64, offset: []f64) void`
//!     - `pub fn bound(lines: *const Lines, x: []const f64, clock: Clock, bounds: [2][]f64) void`
//!     - `pub fn accept(lines: *Lines, arena: Allocator, x: []const f64, clock: *Clock, results: []const integrate.clock.Result) Allocator.Error!void`
//! - `pub fn longestStep(circuit: *const Circuit) f64`
//! - `pub fn delaysOf(gpa: Allocator, circuit: *const Circuit, layout: root.Layout, pattern: core.pattern.Pattern) Allocator.Error![]Delay`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const integrate = @import("solver").integrate;
const root = @import("root.zig");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const Clock = integrate.clock.Clock;

/// A slot of the matrix that at a frequency is what it is at rest times `exp(-j w seconds)`.
pub const Delay = struct { slot: u32, seconds: f64 };

/// The lines of one lane batch and what they remember: no more than the points the run itself keeps.
pub const Lines = struct {
    lane_count: u32,
    all: []Line,
    /// Per lane its accepted times; at each, two a line, the waves that leave its ends; and all its breakpoints.
    times: []std.ArrayList(f64),
    waves: []std.ArrayList(f64),
    corners: []std.ArrayList(f64),

    /// The lines of `circuit`, which move from here on in `stage`: to be called before its first evaluation, with the arena of the batch.
    pub fn init(arena: Allocator, circuit: *const Circuit, layout: root.Layout, stage: *root.Stage) Allocator.Error!Lines {
        const lanes = stage.lane_count;
        var all: std.ArrayList(Line) = .empty;
        for (circuit.batches, layout.offsets, 0..) |batch, offsets, index| if (device.kindOf(batch) == .line) {
            @memset(stage.field(offsets, std.meta.fieldIndex(Instance, "moving").?), 1);
            for (0..batch.instance_count) |instance| try all.append(arena, .of(layout, index, &batch, instance));
        };
        const each = if (all.items.len > 0) lanes else 0;
        const lists = try arena.alloc(std.ArrayList(f64), 3 * @as(usize, each));
        @memset(lists, .empty);
        return .{ .lane_count = lanes, .all = all.items, .times = lists[0..each], .waves = lists[each..][0..each], .corners = lists[2 * each ..] };
    }

    /// Every lane's past before its start at `x` (its unknowns, then ground), as if it had stood there, or at what the cards say in a lane
    /// that is `given`; and its breakpoints from `clock`, which from here on has them of the lines.
    pub fn start(lines: *Lines, arena: Allocator, x: []const f64, given: []const bool, clock: *Clock) Allocator.Error!void {
        for (lines.times, lines.waves, lines.corners, 0..) |*times, *waves, *corners, lane| {
            try corners.appendSlice(arena, clock.breakpointsOf(lane));
            for ([3]f64{ -2, -1, 0 }) |before| {
                try times.append(arena, before * lines.all[0].card.seconds);
                for (lines.all) |line| for ([2][2]f64{ .{ line.card.volts_1, line.card.amperes_1 }, .{ line.card.volts_2, line.card.amperes_2 } }, 0..) |said, end| {
                    try waves.append(arena, if (given[lane]) said[0] + line.card.ohms * said[1] else lines.waveOf(line, end, x, lane));
                };
            }
        }
        clock.growing = lines.corners;
    }

    /// Writes the constant part of each end's equation into `offset`: what `base` has, less the wave that arrives there at `times[lane]`.
    pub fn arrive(lines: *const Lines, times: []const f64, base: []const f64, offset: []f64) void {
        for (lines.times, lines.waves, times[0..lines.times.len], 0..) |known, waves, now, lane| for (lines.all, 0..) |line, index| {
            const time = now - line.card.seconds;
            const last = @min(@max(2, std.sort.partitionPoint(f64, known.items, time, reached)), known.items.len - 1);
            const t = known.items[last - 2 ..][0..3];
            for (0..2) |end| {
                var wave: f64 = 0;
                for (0..3) |k| {
                    const one, const other = .{ t[(k + 1) % 3], t[(k + 2) % 3] };
                    wave += (time - one) * (time - other) / ((t[k] - one) * (t[k] - other)) * waves.items[(last - 2 + k) * 2 * lines.all.len + 2 * index + 1 - end];
                }
                const row = laneIndex(line.unknowns[4 + end], lane, lines.lane_count);
                offset[row] = base[row] - wave;
            }
        };
    }

    /// Holds each lane's `bounds` on its next step, at either order, to where a slope that has changed at the attempt's end `x` comes out.
    pub fn bound(lines: *const Lines, x: []const f64, clock: Clock, bounds: [2][]f64) void {
        for (lines.times, 0..) |times, lane| for (lines.all, 0..) |line, index| if (lines.turns(line, index, x, lane, clock)) {
            for (bounds) |of| of[lane] = @min(of[lane], times.items[times.items.len - 1] + line.card.seconds - clock.column(.target)[lane]);
        };
    }

    /// Keeps the point `x` of every lane that `clock` has just accepted, and gives the lane a breakpoint where the point before it comes out as a corner.
    pub fn accept(lines: *Lines, arena: Allocator, x: []const f64, clock: *Clock, results: []const integrate.clock.Result) Allocator.Error!void {
        for (lines.times, lines.waves, lines.corners, results[0..lines.times.len], 0..) |*times, *waves, *corners, result, lane| {
            const time = clock.column(.time)[lane];
            const before = times.items[times.items.len - 1];
            const merge = clock.lanes[lane].grid.merge;
            if (result != .accepted or time - before <= merge) continue;
            for (lines.all, 0..) |line, index| {
                const when = before + line.card.seconds;
                if (when <= time or when >= clock.lanes[lane].end - merge or !lines.turns(line, index, x, lane, clock.*)) continue;
                // Of two within `merge` the earlier.
                const at = std.sort.partitionPoint(f64, corners.items, when, reached);
                if (corners.items[at] - when <= merge) corners.items[at] = when else if (at == 0 or when - corners.items[at - 1] > merge) try corners.insert(arena, at, when);
            }
            clock.grew(lane);
            try times.append(arena, time);
            for (lines.all) |line| for (0..2) |end| try waves.append(arena, lines.waveOf(line, end, x, lane));
        }
    }

    // ---- private ----

    fn reached(time: f64, known: f64) bool {
        return known <= time;
    }

    /// What leaves `end` of `line` at `x`: its volts and `Z0` times the current into it.
    fn waveOf(lines: *const Lines, line: Line, end: usize, x: []const f64, lane: usize) f64 {
        const lanes = lines.lane_count;
        return x[laneIndex(line.unknowns[2 * end], lane, lanes)] - x[laneIndex(line.unknowns[2 * end + 1], lane, lanes)] + line.card.ohms * x[laneIndex(line.unknowns[4 + end], lane, lanes)];
    }

    /// Whether a wave of line `index` leaves with another slope at `x` than between the two last points kept, by the card's measure.
    fn turns(lines: *const Lines, line: Line, index: usize, x: []const f64, lane: usize, clock: Clock) bool {
        const waves = lines.waves[lane].items;
        const stride = 2 * lines.all.len;
        return for (0..2) |end| {
            const last = waves[waves.len - stride + 2 * index + end];
            const now = (lines.waveOf(line, end, x, lane) - last) / clock.column(.taken)[lane];
            const then = (last - waves[waves.len - 2 * stride + 2 * index + end]) / clock.column(.taken_before)[lane];
            if (@abs(now - then) >= line.card.relative * @max(@abs(now), @abs(then)) + line.card.absolute) break true;
        } else false;
    }
};

const Instance = device.Device(.line).Instance;

/// One line: its unknowns in the model's order, ground after the last, and what its card says.
const Line = struct {
    unknowns: [6]u32,
    card: Instance,

    fn of(layout: root.Layout, index: usize, batch: *const core.circuit.Batch, instance: usize) Line {
        const offsets = layout.offsets[index];
        var line: Line = undefined;
        for (&line.unknowns, 0..) |*at, unknown| at.* = layout.entries[offsets.first_unknown + unknown * offsets.instance_count + instance];
        inline for (@typeInfo(Instance).@"struct".field_names, 0..) |name, field| @field(line.card, name) = batch.field(field)[instance];
        return line;
    }
};

/// The longest step that may be taken on `circuit`: half its shortest delay. ngspice's rule for the step after a turned wave leaves nothing
/// of a step near one delay, and past a delay an end reads what is not known yet, where rounding grows from echo to echo.
pub fn longestStep(circuit: *const Circuit) f64 {
    var shortest = std.math.inf(f64);
    for (circuit.batches) |batch| if (device.kindOf(batch) == .line and batch.instance_count > 0) {
        shortest = @min(shortest, std.mem.min(f64, batch.field(std.meta.fieldIndex(Instance, "seconds").?)));
    };
    return 0.5 * shortest;
}

/// Of every line of `circuit` the slots of `pattern` by which each end's equation reads the other end. The caller owns them.
pub fn delaysOf(gpa: Allocator, circuit: *const Circuit, layout: root.Layout, pattern: core.pattern.Pattern) Allocator.Error![]Delay {
    var delays: std.ArrayList(Delay) = .empty;
    errdefer delays.deinit(gpa);
    for (circuit.batches, 0..) |batch, index| if (device.kindOf(batch) == .line) for (0..batch.instance_count) |instance| {
        const line: Line = .of(layout, index, &batch, instance);
        for ([6][2]u8{ .{ 4, 2 }, .{ 4, 3 }, .{ 4, 5 }, .{ 5, 0 }, .{ 5, 1 }, .{ 5, 4 } }) |entry| {
            const column = line.unknowns[entry[1]];
            if (column == circuit.unknown_count) continue; // ground
            for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                if (pattern.row_of[slot].index() == line.unknowns[entry[0]]) try delays.append(gpa, .{ .slot = @intCast(slot), .seconds = line.card.seconds });
            }
        }
    };
    return delays.toOwnedSlice(gpa);
}
