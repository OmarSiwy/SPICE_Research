//! Devices that bend next to nothing along the last axis of a box: one evaluation for all its phases there, at the mean wave of that axis, and from there along
//! each device's own slopes. Which do is seen once, at the first round that evaluates: what a device's current leaves of a straight line as the phases of that axis go by,
//! and its charge as fast as they go, against the largest of any device. A device of a clock's buffer or of the bias does not feel a mixer's weak input.
//! A sleeping device's slopes stay its own, `G_rc` of row `r` by column `c` of each: a row's product reads every one of them by itself, and they are in no matrix.
//! Cites: docs/DECISIONS.md P36.
//!
//! Contents:
//! - `pub const Bends = struct`: what each device bends, as the phases are evaluated.
//! - `pub const Asleep = struct`: the devices that sleep, and what they give.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const device = @import("device");
const assembly = @import("assembly");
const Box = @import("steady").box.Box;
const PullMap = device.staging.PullMap;
const laneIndex = core.lanes.laneIndex;

/// A device sleeps whose bend is under this share of the largest: at a thousandth one drawn circuit of sixty was spoiled, here none.
const share = 1e-4;

/// The phases of all axes but the last.
fn othersOf(box: *const Box) usize {
    return box.all / box.phases[box.count - 1];
}

/// The mean along the last axis of the wave at all phases, `[unknown * P + phase]`, into `out`, `[unknown * P / N + phase]`.
fn meanOf(box: *const Box, values: []const f64, out: []f64) void {
    const all, const each = .{ @as(usize, box.all), othersOf(box) };
    const count: f64 = @floatFromInt(box.phases[box.count - 1]);
    @memset(out, 0);
    for (values, 0..) |value, at| out[at / all * each + at % all % each] += value / count;
}

/// What each device bends along the last axis, its largest over the phases: its slopes there less those at the axis's first phase, times how far its volts are from their mean.
pub const Bends = struct {
    memory: []f64,
    mean: []f64,
    /// What the devices staged at the first phase of the axis.
    first: []f64,
    bend: []f64,
    rate: f64,

    /// Room for a look at a circuit of `n` unknowns at the phases of `box`. Caller owns it.
    pub fn init(gpa: Allocator, circuit: *const core.circuit.Circuit, layout: assembly.Layout, box: *const Box, n: usize) Allocator.Error!Bends {
        var devices: usize = 0;
        for (circuit.batches) |batch| devices += batch.instance_count;
        const waves = n * othersOf(box);
        const memory = try gpa.alloc(f64, waves + @as(usize, layout.cell_count) * othersOf(box) + devices);
        var rest = memory;
        return .{ .memory = memory, .mean = take(&rest, waves), .first = take(&rest, @as(usize, layout.cell_count) * othersOf(box)), .bend = rest, .rate = 2 * std.math.pi * box.axes[box.count - 1].hertz };
    }

    /// Takes the wave `values`, which is then looked at row by row.
    pub fn begin(bends: *Bends, box: *const Box, values: []const f64) void {
        meanOf(box, values, bends.mean);
        @memset(bends.bend, 0);
    }

    pub fn deinit(bends: *Bends, gpa: Allocator) void {
        gpa.free(bends.memory);
        bends.* = undefined;
    }

    /// Looks at row `row` of the box's phases, at which `stage` holds what the devices staged and the unknowns they read.
    pub fn look(bends: *Bends, circuit: *const core.circuit.Circuit, layout: assembly.Layout, stage: *const assembly.Stage, box: *const Box, row: usize) void {
        const lanes: usize = stage.lane_count;
        const each = othersOf(box);
        const at = row * lanes % each;
        const cells = stage.cells[0 .. layout.cell_count * lanes];
        if (row * lanes < each) {
            for (0..layout.cell_count) |cell| @memcpy(bends.first[cell * each + at ..][0..lanes], cells[cell * lanes ..][0..lanes]);
            return;
        }
        for (circuit.batches, layout.offsets, layout.staged) |batch, offsets, staged| {
            if (batch.plane != .iteration) continue;
            const count: usize = batch.instance_count;
            for (0..count) |instance| for (0..lanes) |lane| {
                var currents: [64]f64 = @splat(0);
                var charges: [64]f64 = @splat(0);
                for (staged.outputs, 0..) |output, nth| {
                    if (output.plane != .g and output.plane != .c) continue;
                    const cell = device.staging.cellOf(offsets.first_cell, batch.instance_count, @intCast(nth), @intCast(instance));
                    const entry = layout.entries[offsets.first_unknown + output.column * count + instance];
                    const ground = layout.entry_count - 1;
                    const mean = if (entry == ground) 0 else bends.mean[entry * each + at + lane];
                    const volts = stage.unknowns[laneIndex(offsets.first_unknown + output.column * count + instance, lane, lanes)];
                    const part = (cells[laneIndex(cell, lane, lanes)] - bends.first[cell * each + at + lane]) * (volts - mean);
                    if (output.plane == .g) currents[output.row] += part else charges[output.row] += bends.rate * part;
                }
                const own = &bends.bend[offsets.first_instance + instance];
                for (currents, charges) |current, charge| own.* = @max(own.*, @max(@abs(current), @abs(charge)));
            };
        }
    }
};

/// Instances `first .. end` of a batch.
const Range = struct { batch: u32, first: u32, end: u32 };

/// An entry of a row that one sleeping device gives: the kept value, its sign, and the unknown whose volts it is times.
const Entry = struct { kept: u32, column: u32, sign: f64 };

/// Entries by rows: those of row `r` are `starts[r] .. starts[r + 1]`.
const Lists = struct { starts: []u32, entries: []Entry };

/// The sleeping devices of a circuit at the phases of a box.
pub const Asleep = struct {
    arena: std.heap.ArenaAllocator,
    awake: []const Range,
    sleeping: []const Range,
    /// The devices evaluated at every phase, and how many there are.
    devices: [2]usize,
    each: usize,
    stage: assembly.Stage,
    point: []f64,
    mean: []f64,
    /// The cells that sleeping devices stage, and their values at each phase of the other axes.
    cells: []const u32,
    kept: []f64,
    /// Of the currents and of the charges: each row's slopes, and its values at the mean.
    slopes: [2]Lists,
    values: [2]Lists,

    /// Puts to sleep the devices of `circuit` whose bend in `bends` is small, and clears what they staged in `awake_stage`, where nobody writes it again. Null where there is none to gain. Caller owns it.
    pub fn init(gpa: Allocator, circuit: *const core.circuit.Circuit, layout: assembly.Layout, system: anytype, box: *const Box, bends: *const Bends, awake_stage: *assembly.Stage, rows: anytype) Allocator.Error!?Asleep {
        var asleep: Asleep = undefined;
        asleep.arena = .init(gpa);
        errdefer asleep.arena.deinit();
        const arena = asleep.arena.allocator();
        asleep.each = othersOf(box);
        const largest = std.mem.max(f64, bends.bend);
        var ranges: [2]std.ArrayList(Range) = @splat(.empty);
        asleep.devices = .{ 0, 0 };
        for (circuit.batches, layout.offsets, 0..) |batch, offsets, index| {
            if (batch.plane != .iteration) continue;
            for (0..batch.instance_count) |instance| {
                const which = @intFromBool(bends.bend[offsets.first_instance + instance] < share * largest);
                asleep.devices[which] += 1;
                const list = &ranges[which];
                const last = if (list.items.len > 0) &list.items[list.items.len - 1] else null;
                if (last != null and last.?.batch == index and last.?.end == instance) last.?.end += 1 else try list.append(arena, .{ .batch = @intCast(index), .first = @intCast(instance), .end = @intCast(instance + 1) });
            }
        }
        if (asleep.devices[1] == 0) {
            asleep.arena.deinit();
            return null;
        }
        asleep.awake, asleep.sleeping = .{ ranges[0].items, ranges[1].items };
        const none = std.math.maxInt(u32);
        const kept_of = try arena.alloc(u32, layout.cell_count);
        @memset(kept_of, none);
        var cells: std.ArrayList(u32) = .empty;
        const lanes: usize = box.phases[0];
        for (asleep.sleeping) |range| for (range.first..range.end) |instance| for (0..layout.staged[range.batch].outputs.len) |output| {
            const cell = layout.cell(.from(range.batch), @intCast(output), @intCast(instance));
            kept_of[cell] = @intCast(cells.items.len);
            try cells.append(arena, cell);
            @memset(awake_stage.cells[cell * lanes ..][0..lanes], 0);
        };
        asleep.cells = cells.items;
        asleep.kept = try arena.alloc(f64, cells.items.len * asleep.each);
        const n = system.unknown_count;
        asleep.point = try arena.alloc(f64, (n + 1) * lanes);
        @memset(asleep.point, 0);
        asleep.mean = try arena.alloc(f64, n * asleep.each);
        // The slopes of `G` and `C` by rows, term by term.
        const conductance_of = try arena.alloc(u32, system.conductance.pattern.slotCount());
        @memset(conductance_of, none);
        for (system.jacobian.slots, 0..) |slot, at| conductance_of[slot] = @intCast(at);
        for (&asleep.slopes, rows, 0..) |*lists, list, part| {
            const map: PullMap = if (part == 0) system.jacobian.conductance else system.capacitance_iteration;
            var entries: std.ArrayList(Entry) = .empty;
            const starts = try arena.alloc(u32, n + 1);
            for (0..n) |row| {
                starts[row] = @intCast(entries.items.len);
                for (list.slots[list.starts[row]..list.starts[row + 1]], list.columns[list.starts[row]..list.starts[row + 1]]) |slot, column| {
                    const segment = if (part == 0) conductance_of[slot] else slot;
                    if (segment == none) continue;
                    for (map.terms[map.segment_starts[segment]..map.segment_starts[segment + 1]]) |term| if (kept_of[term.cell] != none) {
                        try entries.append(arena, .{ .kept = kept_of[term.cell], .column = column, .sign = if (term.negate) -1 else 1 });
                    };
                }
            }
            starts[n] = @intCast(entries.items.len);
            lists.* = .{ .starts = starts, .entries = entries.items };
        }
        for (&asleep.values, [2]PullMap{ system.currents.iteration, system.charges.iteration }) |*lists, map| {
            var entries: std.ArrayList(Entry) = .empty;
            const starts = try arena.alloc(u32, n + 1);
            for (0..n) |row| {
                starts[row] = @intCast(entries.items.len);
                for (map.terms[map.segment_starts[row]..map.segment_starts[row + 1]]) |term| if (kept_of[term.cell] != none) {
                    try entries.append(arena, .{ .kept = kept_of[term.cell], .column = 0, .sign = if (term.negate) -1 else 1 });
                };
            }
            starts[n] = @intCast(entries.items.len);
            lists.* = .{ .starts = starts, .entries = entries.items };
        }
        asleep.stage = try .init(gpa, circuit, layout, @intCast(lanes), .none);
        asleep.stage.leaveRest(circuit, layout);
        return asleep;
    }

    /// Frees it with the `gpa` that `init` used.
    pub fn deinit(asleep: *Asleep, gpa: Allocator) void {
        asleep.stage.deinit(gpa);
        asleep.arena.deinit();
        asleep.* = undefined;
    }

    /// Evaluates the sleeping devices at the mean along the last axis of the wave `values`.
    pub fn evaluate(asleep: *Asleep, context: anytype, box: *const Box, values: []const f64) void {
        meanOf(box, values, asleep.mean);
        const lanes: usize = box.phases[0];
        var at: usize = 0;
        while (at < asleep.each) : (at += lanes) {
            for (0..asleep.mean.len / asleep.each) |unknown| @memcpy(asleep.point[unknown * lanes ..][0..lanes], asleep.mean[unknown * asleep.each + at ..][0..lanes]);
            // Limited from where they stand, which is not at all: their wave is the strong tone's, whose orbit was there before.
            assembly.seedLimits(context.circuit, context.layout, &asleep.stage, asleep.point, context.pool);
            for (asleep.sleeping) |range| assembly.linearizeInstances(context.circuit, context.layout, &asleep.stage, asleep.point, range.batch, range.first, range.end, context.pool, context.width, context.site);
            for (asleep.cells, 0..) |cell, kept| @memcpy(asleep.kept[kept * asleep.each + at ..][0..lanes], asleep.stage.cells[cell * lanes ..][0..lanes]);
        }
    }

    /// Evaluates the others at `point`, whose limits are seeded.
    pub fn linearize(asleep: *const Asleep, context: anytype, stage: *assembly.Stage, point: []const f64) void {
        // One that sleeps was not limited here: it reads where its limit stands.
        @memcpy(stage.unknowns, stage.limited);
        for (asleep.awake) |range| assembly.linearizeInstances(context.circuit, context.layout, stage, point, range.batch, range.first, range.end, context.pool, context.width, context.site);
    }

    /// Adds to `made`, row `row` at every phase, what the sleeping devices' slopes make of the wave `wave`, in currents (`part` 0) or in charges (1).
    pub fn add(asleep: *const Asleep, part: usize, row: usize, wave: []const f64, made: []f64) void {
        const lists = asleep.slopes[part];
        for (lists.entries[lists.starts[row]..lists.starts[row + 1]]) |entry| {
            const slopes = asleep.kept[entry.kept * asleep.each ..][0..asleep.each];
            const own = wave[entry.column * made.len ..][0..made.len];
            var first: usize = 0;
            while (first < made.len) : (first += asleep.each) {
                for (made[first..][0..asleep.each], slopes, own[first..][0..asleep.each]) |*sum, slope, value| sum.* += entry.sign * slope * value;
            }
        }
    }

    /// Adds to `made` what the sleeping devices give of themselves: their currents or charges at the mean, and from there along their slopes to the wave `values`.
    pub fn addValues(asleep: *const Asleep, part: usize, row: usize, values: []const f64, made: []f64) void {
        const each = asleep.each;
        const lists = asleep.values[part];
        for (lists.entries[lists.starts[row]..lists.starts[row + 1]]) |entry| for (made, 0..) |*sum, at| {
            sum.* += entry.sign * asleep.kept[entry.kept * each + at % each];
        };
        asleep.add(part, row, values, made);
        const slopes = asleep.slopes[part];
        for (slopes.entries[slopes.starts[row]..slopes.starts[row + 1]]) |entry| for (made, 0..) |*sum, at| {
            sum.* -= entry.sign * asleep.kept[entry.kept * each + at % each] * asleep.mean[entry.column * each + at % each];
        };
    }
};
