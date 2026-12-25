//! What the lines without loss of a circuit remember in a transient: each lane's accepted points in; the wave that reaches
//! every end at a later time, and where a corner of one comes out, out. A wave is `v + Z0 i` of an end, and at the other end one
//! delay later. Between accepted points it is the parabola through three of them, and where a slope has changed the moment
//! one delay after that point is a breakpoint, as in ngspice. Its other rule, that the next step ends there at the latest, never
//! binds where no step is longer than half a delay (`longestStep`).
//! Cites: ngspice 47 `traload.c`, `tratrunc.c`, `traacct.c`, `cktsetbk.c`; docs/DECISIONS.md T17.
//!
//! Contents:
//! - `pub const Delay = struct`: what an end reads of the other, which turns with the frequency.
//! - `pub const Lines = struct`: one lane batch's.
//!     - `pub fn init(arena: Allocator, circuit: *const Circuit, layout: root.Layout, stage: *root.Stage, vntol: f64) Allocator.Error!Lines`
//!     - `pub fn start(lines: *Lines, arena: Allocator, x: []const f64, given: []const bool, clock: *Clock) Allocator.Error!void`
//!     - `pub fn arrive(lines: *const Lines, times: []const f64, base: []const f64, offset: []f64) void`
//!     - `pub fn accept(lines: *Lines, arena: Allocator, x: []const f64, clock: *Clock, results: []const integrate.clock.Result) Allocator.Error!void`
//! - `pub fn setMoving(circuit: *const Circuit, layout: root.Layout, stage: *root.Stage) void`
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

/// What an end's equation reads of the other end in `slot`, at rest `share`, or all that is there: at a frequency `exp(-j w seconds)` of that,
/// in time nothing. Whether the end has something of its `own` there: the ends of a line may share a node.
pub const Delay = struct { slot: u32, seconds: f64, share: ?f64, own: bool };

/// The lines of one lane batch and what they remember: no more than the points the run itself keeps.
pub const Lines = struct {
    lane_count: u32,
    all: []Line,
    /// Per lane its accepted times; at each, two a line, the waves that leave its ends; and all its breakpoints.
    times: []std.ArrayList(f64),
    waves: []std.ArrayList(f64),
    corners: []std.ArrayList(f64),

    /// The lines of `circuit`, which move from here on in `stage`: to be called before its first evaluation, with the arena of the batch.
    /// A corner left out moves the wave by a sixteenth of its change of slope times the delay at most, for no step is over half a delay:
    /// where the card does not say from which change on it counts, it is from `vntol`.
    pub fn init(arena: Allocator, circuit: *const Circuit, layout: root.Layout, stage: *root.Stage, vntol: f64) Allocator.Error!Lines {
        const lanes = stage.lane_count;
        setMoving(circuit, layout, stage);
        var all: std.ArrayList(Line) = .empty;
        for (circuit.batches, 0..) |batch, index| if (device.kindOf(batch) == .line) {
            for (0..batch.instance_count) |instance| try all.append(arena, .of(layout, index, &batch, instance));
            for (all.items[all.items.len - batch.instance_count ..]) |*line| if (line.card.absolute < 0) {
                line.card.absolute = 16 * vntol / line.card.seconds;
            };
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

/// Sets the lines of `circuit` moving in `stage`: from its next evaluation on an end reads nothing of the other.
pub fn setMoving(circuit: *const Circuit, layout: root.Layout, stage: *root.Stage) void {
    for (circuit.batches, layout.offsets) |batch, offsets| if (device.kindOf(batch) == .line) @memset(stage.field(offsets, std.meta.fieldIndex(Instance, "moving").?), 1);
}

/// The longest step that may be taken on `circuit`: half its shortest delay. ngspice has no such bound: its rule for the step after a turned
/// wave leaves nothing of a step near one delay, and past a delay an end reads what is not known yet, where rounding grows from echo to echo.
pub fn longestStep(circuit: *const Circuit) f64 {
    var shortest = std.math.inf(f64);
    for (circuit.batches) |batch| if (device.kindOf(batch) == .line and batch.instance_count > 0) {
        shortest = @min(shortest, std.mem.min(f64, batch.field(std.meta.fieldIndex(Instance, "seconds").?)));
    };
    return 0.5 * shortest;
}

/// Of every line of `circuit` what each end's equation reads of the other end, in slots of `pattern`. The caller owns them.
pub fn delaysOf(gpa: Allocator, circuit: *const Circuit, layout: root.Layout, pattern: core.pattern.Pattern) Allocator.Error![]Delay {
    var delays: std.ArrayList(Delay) = .empty;
    errdefer delays.deinit(gpa);
    for (circuit.batches, 0..) |batch, index| if (device.kindOf(batch) == .line) for (0..batch.instance_count) |instance| {
        const line: Line = .of(layout, index, &batch, instance);
        for ([6]struct { u8, u8, ?f64 }{ .{ 0, 2, -1 }, .{ 0, 3, 1 }, .{ 0, 5, null }, .{ 1, 0, -1 }, .{ 1, 1, 1 }, .{ 1, 4, null } }) |entry| {
            const end, const read, const share = entry;
            const column = line.unknowns[read];
            if (column == circuit.unknown_count) continue; // ground
            const own = column == line.unknowns[2 * end] or column == line.unknowns[2 * end + 1];
            for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                if (pattern.row_of[slot].index() == line.unknowns[4 + end]) try delays.append(gpa, .{ .slot = @intCast(slot), .seconds = line.card.seconds, .share = share, .own = own });
            }
        }
    };
    return delays.toOwnedSlice(gpa);
}
