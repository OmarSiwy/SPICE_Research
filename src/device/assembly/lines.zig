//! What the lines without loss of a circuit remember in a transient: each lane's accepted points in; the wave that reaches
//! every end at a later time, and where a corner of one will arrive, out. A wave is `v + Z0 i` of an end, and is at
//! the other end one delay later. Between accepted points it is the parabola through three of them, as in ngspice, whose rules for
//! the step these are too: where a slope has changed, the next step ends no later than one delay after the last point,
//! and that point's time and the delay are a breakpoint. Its tests of a new point take the step before the one that led there, and so do these.
//! Cites: ngspice 47 `traload.c`, `tratrunc.c`, `traacct.c`; docs/DECISIONS.md T17.
//!
//! Contents:
//! - `pub const Delay = struct`: a slot of the matrix that turns with the frequency.
//! - `pub const Lines = struct`: one lane batch's.
//!     - `pub fn init(arena: Allocator, circuit: *const Circuit, layout: root.Layout, stage: *root.Stage) Allocator.Error!Lines`
//!     - `pub fn deinit(lines: *Lines, gpa: Allocator) void`
//!     - `pub fn start(lines: *Lines, gpa: Allocator, x: []const f64, given: []const bool, clock: *Clock) Allocator.Error!void`
//!     - `pub fn arrive(lines: *const Lines, times: []const f64, base: []const f64, offset: []f64) void`
//!     - `pub fn bound(lines: *const Lines, x: []const f64, clock: Clock, bounds: [2][]f64) void`
//!     - `pub fn accept(lines: *Lines, gpa: Allocator, x: []const f64, clock: *Clock, results: []const integrate.clock.Result) Allocator.Error!void`
//! - `pub fn delaysOf(gpa: Allocator, circuit: *const Circuit, layout: root.Layout, pattern: core.pattern.Pattern) Allocator.Error![]Delay`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const integrate = @import("solver").integrate;
const root = @import("root.zig");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const Clock = integrate.clock.Clock;
const Instance = device.Device(.line).Instance;

/// A slot of the matrix that at a frequency is what it is at rest times `exp(-j w seconds)`.
pub const Delay = struct { slot: u32, seconds: f64 };

/// The lines of one lane batch and what they remember.
pub const Lines = struct {
    lane_count: u32,
    all: []Line,
    /// The longest delay: what is older than it by some points is dropped.
    reach: f64,
    /// Per lane its accepted times; at each, two a line, the waves that leave its ends; and the lane's breakpoints, those of its lines among them.
    times: []std.ArrayList(f64),
    waves: []std.ArrayList(f64),
    corners: []std.ArrayList(f64),

    /// The lines of `circuit`, which move from here on in `stage`: to be called before its first evaluation, with the arena of the batch.
    pub fn init(arena: Allocator, circuit: *const Circuit, layout: root.Layout, stage: *root.Stage) Allocator.Error!Lines {
        const lanes = stage.lane_count;
        var all: std.ArrayList(Line) = .empty;
        var reach: f64 = 0;
        for (circuit.batches, layout.offsets, 0..) |batch, offsets, index| if (device.kindOf(batch) == .line) for (0..batch.instance_count) |instance| {
            var line: Line = undefined;
            inline for (@typeInfo(Instance).@"struct".field_names, 0..) |name, field| @field(line.card, name) = batch.field(field)[instance];
            for (&line.ends, [2][3]u8{ .{ 0, 1, 4 }, .{ 2, 3, 5 } }) |*end, unknowns| for (end, unknowns) |*at, unknown| {
                at.* = layout.entries[offsets.first_unknown + @as(usize, unknown) * offsets.instance_count + instance];
            };
            for (0..lanes) |lane| stage.setField(.from(index), offsets, std.meta.fieldIndex(Instance, "moving").?, laneIndex(instance, lane, lanes), 1);
            reach = @max(reach, line.card.seconds);
            try all.append(arena, line);
        };
        const lists = try arena.alloc(std.ArrayList(f64), if (all.items.len > 0) 3 * @as(usize, lanes) else 0);
        @memset(lists, .empty);
        const each = lists.len / 3;
        return .{ .lane_count = lanes, .all = all.items, .reach = reach, .times = lists[0..each], .waves = lists[each..][0..each], .corners = lists[2 * each ..] };
    }

    /// Frees what a run's points took, with the `gpa` that `start` and `accept` had.
    pub fn deinit(lines: *Lines, gpa: Allocator) void {
        for ([_][]std.ArrayList(f64){ lines.times, lines.waves, lines.corners }) |lists| for (lists) |*list| list.deinit(gpa);
    }

    /// Every lane's past before its start at `x` (its unknowns, then ground), as if it had stood there, or at what the cards say in a lane that is
    /// `given`; and its breakpoints from `clock`, which from here on has them of the lines.
    pub fn start(lines: *Lines, gpa: Allocator, x: []const f64, given: []const bool, clock: *Clock) Allocator.Error!void {
        for (lines.times, lines.waves, lines.corners, given, 0..) |*times, *waves, *corners, from_card, lane| {
            try corners.appendSlice(gpa, clock.breakpointsOf(lane));
            for ([3]f64{ -2, -1, 0 }) |before| {
                try times.append(gpa, before * lines.reach);
                for (lines.all) |line| for (line.ends, [2]f64{ line.card.volts_1, line.card.volts_2 }, [2]f64{ line.card.amperes_1, line.card.amperes_2 }) |end, volts, amperes| {
                    try waves.append(gpa, if (from_card) volts + line.card.ohms * amperes else lines.waveOf(line, end, x, lane));
                };
            }
        }
        clock.growing = lines.corners;
    }

    /// Writes the constant part of each end's equation into `offset`: what `base` has, less the wave that arrives there at `times[lane]`.
    pub fn arrive(lines: *const Lines, times: []const f64, base: []const f64, offset: []f64) void {
        for (lines.times, lines.waves, times[0..lines.times.len], 0..) |known, waves, now, lane| for (lines.all, 0..) |line, index| {
            const time = now - line.card.seconds;
            var last: usize = @max(2, std.sort.partitionPoint(f64, known.items, time, reached));
            last = @min(last, known.items.len - 1);
            const t = known.items[last - 2 ..][0..3];
            const shares = [3]f64{
                (time - t[1]) * (time - t[2]) / ((t[0] - t[1]) * (t[0] - t[2])),
                (time - t[0]) * (time - t[2]) / ((t[1] - t[0]) * (t[1] - t[2])),
                (time - t[0]) * (time - t[1]) / ((t[2] - t[0]) * (t[2] - t[1])),
            };
            for (line.ends, 0..) |end, to| {
                var wave: f64 = 0;
                for (shares, last - 2..) |share, point| wave += share * waves.items[point * 2 * lines.all.len + 2 * index + (1 - to)];
                const row = laneIndex(end[2], lane, lines.lane_count);
                offset[row] = base[row] - wave;
            }
        };
    }

    /// Holds each lane's `bounds` on its next step, at either order, to where a slope that has changed at the attempt's end `x` comes out.
    pub fn bound(lines: *const Lines, x: []const f64, clock: Clock, bounds: [2][]f64) void {
        for (lines.times, 0..) |times, lane| for (lines.all, 0..) |line, index| {
            if (!lines.turns(line, index, x, lane, .{ clock.column(.taken)[lane], clock.column(.taken_before)[lane] })) continue;
            const least = times.items[times.items.len - 1] + line.card.seconds - clock.column(.target)[lane];
            for (bounds) |all| all[lane] = @min(all[lane], least);
        };
    }

    /// Keeps the point `x` of every lane that `clock` has just accepted, and gives the lane a breakpoint where the point before it will be felt as a corner.
    pub fn accept(lines: *Lines, gpa: Allocator, x: []const f64, clock: *Clock, results: []const integrate.clock.Result) Allocator.Error!void {
        const stride = 2 * lines.all.len;
        for (lines.times, lines.waves, lines.corners, results[0..lines.times.len], 0..) |*times, *waves, *corners, result, lane| {
            const time = clock.column(.time)[lane];
            const before = times.items[times.items.len - 1];
            const merge = clock.lanes[lane].grid.merge;
            if (result != .accepted or time - before <= merge) continue;
            for (lines.all, 0..) |line, index| {
                const when = before + line.card.seconds;
                if (when <= time or !lines.turns(line, index, x, lane, .{ clock.column(.taken)[lane], clock.column(.taken_before)[lane] })) continue;
                // As `cktsetbk.c`: of two within `merge` the earlier.
                const at = std.sort.partitionPoint(f64, corners.items, when, reached);
                if (at < corners.items.len and corners.items[at] - when <= merge) corners.items[at] = when else if (at == 0 or when - corners.items[at - 1] > merge) try corners.insert(gpa, at, when);
            }
            clock.grew(lane);
            // Half the table at a time, so that a point is moved once on average.
            const old = std.sort.partitionPoint(f64, times.items, time - lines.reach, reached) -| 3;
            if (2 * old > times.items.len) {
                times.replaceRangeAssumeCapacity(0, old, &.{});
                waves.replaceRangeAssumeCapacity(0, old * stride, &.{});
            }
            try times.append(gpa, time);
            for (lines.all) |line| for (line.ends) |end| try waves.append(gpa, lines.waveOf(line, end, x, lane));
        }
    }

    // ---- private ----

    fn reached(time: f64, known: f64) bool {
        return known <= time;
    }

    /// What leaves `end` of `line` at `x`: its volts and `Z0` times the current into it.
    fn waveOf(lines: *const Lines, line: Line, end: [3]u32, x: []const f64, lane: usize) f64 {
        return x[laneIndex(end[0], lane, lines.lane_count)] - x[laneIndex(end[1], lane, lines.lane_count)] + line.card.ohms * x[laneIndex(end[2], lane, lines.lane_count)];
    }

    /// Whether a wave of line `index` leaves with another slope at `x` than between the two last points kept, by the card's measure.
    fn turns(lines: *const Lines, line: Line, index: usize, x: []const f64, lane: usize, steps: [2]f64) bool {
        const waves = lines.waves[lane].items;
        const stride = 2 * lines.all.len;
        return for (line.ends, 0..) |end, of| {
            const last = waves[waves.len - stride + 2 * index + of];
            const now = (lines.waveOf(line, end, x, lane) - last) / steps[0];
            const then = (last - waves[waves.len - 2 * stride + 2 * index + of]) / steps[1];
            if (@abs(now - then) >= line.card.relative * @max(@abs(now), @abs(then)) + line.card.absolute) break true;
        } else false;
    }
};

/// Those of `circuit`'s lines in `pattern`: what each end's equation reads of the other end. The caller owns them.
pub fn delaysOf(gpa: Allocator, circuit: *const Circuit, layout: root.Layout, pattern: core.pattern.Pattern) Allocator.Error![]Delay {
    var delays: std.ArrayList(Delay) = .empty;
    errdefer delays.deinit(gpa);
    for (circuit.batches, layout.offsets) |batch, offsets| if (device.kindOf(batch) == .line) for (0..batch.instance_count) |instance| {
        for ([6][2]u8{ .{ 4, 2 }, .{ 4, 3 }, .{ 4, 5 }, .{ 5, 0 }, .{ 5, 1 }, .{ 5, 4 } }) |entry| {
            const row, const column = .{ layout.entries[offsets.first_unknown + @as(usize, entry[0]) * offsets.instance_count + instance], layout.entries[offsets.first_unknown + @as(usize, entry[1]) * offsets.instance_count + instance] };
            if (column == circuit.unknown_count) continue;
            const slot = for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                if (pattern.row_of[slot].index() == row) break slot;
            } else unreachable;
            try delays.append(gpa, .{ .slot = @intCast(slot), .seconds = batch.field(1)[instance] });
        }
    };
    return delays.toOwnedSlice(gpa);
}

// ---- private ----

/// One line: per end its unknowns, plus, minus and current, ground after the last, and what its card says.
const Line = struct { ends: [2][3]u32, card: Instance };

comptime {
    assert(@typeInfo(device.Device(.line).Unknown).@"enum".field_names.len == 6);
}
