//! Bit-equal bypass applied to one batch of a Newton iteration (P1 and P2,
//! registered item 6): a batch whose iterate is gathered in; its staging
//! cells (and a limiting model's new point) out, bitwise what evaluating
//! every element gives, with only the elements of distinct changed keys
//! evaluated. An element is an instance in one lane. P1 keeps the outputs
//! of an element whose unknowns (each plane entry it reads, compared once
//! per entry, `observe`) and held inputs (a limiting model's previous
//! point, its committed state) equal the ones its cells were evaluated at;
//! fields change only through `Stage.setField`, which forgets the batch.
//! P2 keys the rest on their unknowns, held inputs and their
//! instance class (fields bit-equal, the circuit's classes), or on every
//! field once a lane set one of its own. The first element of each
//! distinct key is evaluated in place, in a few ranges of the batch split
//! at its widest stretches of elements that need nothing, and its outputs
//! are copied to the others. Every element is computed alone by its
//! kernel, so a range stages each element's own bits, and an element a
//! range covers without needing it is evaluated at its own unchanged
//! inputs and stages the bits it already holds.
//! The selection is `solver.nonlinear.bypass`'s; this file owns where the
//! columns are. Only `root.zig` imports it.
//! Cites: build brief 2.5 item 6 and 4.2 (instance classes); round 3
//! `prelayout/p1_dedup.py` (its exact-bits rows).
//!
//! Contents:
//! - `pub fn observe(planes: *Remembered, plane: ValuePlane, x: []const f64) void`
//! - `pub fn linearize(planes: *Remembered, index: usize, batch: Batch, offsets: Offsets, entries: []const u32, stage: *Stage, pool: *exec.Pool, width: exec.Width) u64`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const solver = @import("solver");
const layout = @import("stage.zig");
const run = @import("run.zig");
const kernel = @import("kernel");
const select = solver.nonlinear.bypass;
const staging = device.staging;
const Batch = core.circuit.Batch;
const ValuePlane = core.circuit.ValuePlane;
const Offsets = layout.Offsets;
const Stage = layout.Stage;
const Remembered = layout.Remembered;

/// The most ranges one batch is evaluated in per iteration: each is one
/// pool run, so a few wide skips are kept and narrow ones are evaluated.
const ranges_max = 8;

/// Marks every entry of the unknown plane `x` whose bits differ from the
/// plane `plane` was last linearized at, and makes `x` that plane. Call it
/// once per `linearize` of `plane`, before its batches. Allocates nothing.
/// Asserts that `x` is the stage's unknown plane.
pub fn observe(planes: *Remembered, plane: ValuePlane, x: []const f64) void {
    const last = planes.x_last[@intFromEnum(plane)];
    assert(x.len == last.len);
    assert(planes.moved.len == last.len);
    for (x, last, planes.moved) |now, *then, *moved| {
        moved.* = @as(u64, @bitCast(now)) != @as(u64, @bitCast(then.*));
        then.* = now;
    }
}

/// Linearizes batch `index` of the circuit (`batch`, at `offsets`, its
/// unknowns gathered through the tape `entries`) at the iterate its
/// columns of `stage.unknowns` hold, as `run.linearize` does, evaluating
/// only the elements whose inputs changed since its cells were last
/// written here (`observe` ran for this call), each distinct key once, and
/// the elements its ranges cover. Returns how many elements were
/// evaluated. Allocates nothing.
/// Asserts that `planes` was sized for this stage's circuit.
pub fn linearize(planes: *Remembered, index: usize, batch: Batch, offsets: Offsets, entries: []const u32, stage: *Stage, pool: *exec.Pool, width: exec.Width) u64 {
    const lanes = stage.lane_count;
    const elements: u32 = offsets.instance_count * lanes;
    assert(index < planes.remembered.len);
    assert(elements <= planes.differ.len);
    const record = device.layoutOf(device.kindOf(batch));
    const n = record.unknown_count;
    const held = Remembered.heldCount(batch);
    const keys = planes.keys;
    for (keys[0..n], 0..) |*key, unknown| key.* = stage.unknowns[(offsets.first_unknown + unknown * offsets.instance_count) * lanes ..][0..elements];
    heldColumns(planes, index, batch, offsets, stage.*, keys[n..][0..held], planes.lasts[0..held]);

    // P1: the elements whose inputs moved, every element when nothing is remembered.
    const pending_count: u32 = if (planes.remembered[index]) moved: {
        const differ = planes.differ[0..elements];
        movedUnknowns(planes.moved, entries[offsets.first_unknown..][0 .. n * offsets.instance_count], offsets.instance_count, lanes, differ);
        break :moved select.changed(keys[n..][0..held], planes.lasts[0..held], differ, planes.pending);
    } else all: {
        for (keys[n..][0..held], planes.lasts[0..held]) |key, last| @memcpy(last, key);
        for (planes.pending[0..elements], 0..) |*element, position| element.* = @intCast(position);
        break :all elements;
    };
    planes.remembered[index] = true;
    if (pending_count == 0) return 0;
    const pending = planes.pending[0..pending_count];
    const representative = planes.representative[0..pending_count];

    // P2: the first element of each distinct key. Elements can share a key only
    // across lanes or inside an instance class, so a batch of single-instance
    // classes on one lane skips the table.
    const distinct: u32 = if (lanes > 1 or batch.class_count < batch.instance_count) shared: {
        var key_count = n + held;
        if (planes.own_fields[index]) {
            for (0..batch.field_count) |field| keys[key_count + field] = stage.field(offsets, @intCast(field));
            key_count += batch.field_count;
        } else {
            keys[key_count] = planes.classes[planes.first_element[index]..][0..elements];
            key_count += 1;
        }
        break :shared select.representatives(keys[0..key_count], pending, planes.table[0..select.tableLength(pending_count)], representative);
    } else alone: {
        @memcpy(representative, pending);
        break :alone pending_count;
    };
    if (distinct == elements) {
        run.linearize(batch, offsets, stage, .{ .first = 0, .end = elements }, .nothing, pool, width);
        return elements;
    }
    // Always store, advance by the flag: the store past the last entry lands
    // inside the plane, which holds one entry per element.
    var count: u32 = 0;
    var member_count: u32 = 0;
    for (pending, representative) |element, chosen| {
        planes.evaluated[count] = element;
        count += @intFromBool(chosen == element);
        planes.members[member_count] = element;
        planes.sources[member_count] = chosen;
        member_count += @intFromBool(chosen != element);
    }
    assert(count == distinct);
    assert(count + member_count == pending_count);
    const evaluated = planes.evaluated[0..distinct];

    // The evaluated elements in place, in at most `ranges_max` ranges split at
    // the widest gaps worth a chunk of work; an element a range covers that
    // needs no evaluation is evaluated at its own inputs, which stages its own bits.
    const worth = kernel.library.elementsPerChunk(record.linearize_count);
    var splits: [ranges_max - 1]u32 = undefined;
    const split_count = widestGaps(evaluated, worth, &splits);
    var first: usize = evaluated[0];
    var covered: u64 = 0;
    for (splits[0..split_count]) |split| {
        run.linearize(batch, offsets, stage, .{ .first = first, .end = evaluated[split] + 1 }, .nothing, pool, width);
        covered += evaluated[split] + 1 - first;
        first = evaluated[split + 1];
    }
    run.linearize(batch, offsets, stage, .{ .first = first, .end = evaluated[distinct - 1] + 1 }, .nothing, pool, width);
    covered += evaluated[distinct - 1] + 1 - first;

    // Each member's outputs (and a limiting model's point) from its representative's.
    const members = planes.members[0..member_count];
    const sources = planes.sources[0..member_count];
    for (0..stage.staged[offsets.batch].outputs.len) |output| {
        const cells = staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, @intCast(output), lanes);
        for (members, sources) |member, source| cells[member] = cells[source];
    }
    if (record.limits) for (0..n) |unknown| {
        const point = stage.limited[(offsets.first_unknown + unknown * offsets.instance_count) * lanes ..][0..elements];
        for (members, sources) |member, source| point[member] = point[source];
    };
    assert(covered >= distinct);
    return covered;
}

// ---- private ----

/// Flags in `differ` every element (instance `i` in lane `l` at
/// `i * lanes + l`) that reads an entry `moved` flags, through the gather
/// tape `tape` (one column of `count` entries per unknown); clears the rest.
fn movedUnknowns(moved: []const bool, tape: []const u32, count: u32, lanes: u32, differ: []bool) void {
    assert(differ.len == @as(usize, count) * lanes);
    assert(tape.len % count == 0);
    @memset(differ, false);
    var column: usize = 0;
    while (column < tape.len) : (column += count) {
        for (tape[column..][0..count], 0..) |entry, instance| {
            for (differ[instance * lanes ..][0..lanes], moved[entry * lanes ..][0..lanes]) |*flag, entry_moved| flag.* = flag.* or entry_moved;
        }
    }
}

/// Points `keys` at the held columns of batch `index` in `stage` (a
/// limiting model's previous point, committed state) and `lasts` at their
/// remembered copies.
fn heldColumns(planes: *const Remembered, index: usize, batch: Batch, offsets: Offsets, stage: Stage, keys: [][]const f64, lasts: [][]f64) void {
    const lanes = stage.lane_count;
    const count = offsets.instance_count;
    const elements = @as(usize, count) * lanes;
    const record = device.layoutOf(device.kindOf(batch));
    var word: usize = 0;
    if (record.limits) for (0..record.unknown_count) |unknown| {
        keys[word] = stage.limited[(offsets.first_unknown + unknown * count) * lanes ..][0..elements];
        word += 1;
    };
    for (0..record.state_count) |state| {
        keys[word] = stage.stateColumn(stage.state.committed, offsets, @intCast(state));
        word += 1;
    }
    assert(word == keys.len);
    assert(lasts.len == keys.len);
    for (lasts, 0..) |*last, column| last.* = planes.last[planes.first_held[index] + column * elements ..][0..elements];
}

/// Writes into `splits`, ascending, the positions `k` of the at most
/// `ranges_max - 1` widest gaps between `evaluated[k]` and
/// `evaluated[k + 1]` that hold at least `worth` elements (the earlier
/// among equal widths), and returns how many. Allocates nothing.
fn widestGaps(evaluated: []const u32, worth: usize, splits: *[ranges_max - 1]u32) usize {
    assert(evaluated.len >= 1);
    assert(worth >= 1);
    var count: usize = 0;
    for (evaluated[0 .. evaluated.len - 1], evaluated[1..], 0..) |here, next, position| {
        const gap = next - here - 1;
        if (gap < worth) continue;
        // Keep the widest, the earlier among equals: when full, replace the
        // narrowest kept, the latest among equals, by a strictly wider gap.
        if (count < splits.len) {
            splits[count] = @intCast(position);
            count += 1;
            continue;
        }
        var narrowest: usize = 0;
        for (splits, 0..) |kept, at| {
            const width = gapAt(evaluated, kept);
            const least = gapAt(evaluated, splits[narrowest]);
            if (width < least or (width == least and kept > splits[narrowest])) narrowest = at;
        }
        if (gap > gapAt(evaluated, splits[narrowest])) splits[narrowest] = @intCast(position);
    }
    std.mem.sort(u32, splits[0..count], {}, std.sort.asc(u32));
    assert(count <= splits.len);
    return count;
}

/// The elements between `evaluated[position]` and the next.
fn gapAt(evaluated: []const u32, position: u32) u32 {
    return evaluated[position + 1] - evaluated[position] - 1;
}

// ---- tests ----

const testing = std.testing;

test "widestGaps keeps the widest gaps worth a chunk, at most seven, in position order" {
    // Oracle: every gap at least `worth` wide, sorted by width (widest first, the
    // earlier first among equals), the first seven kept and put back in position order;
    // a hand case, then random sets dense enough to have more gaps than that.
    var splits: [ranges_max - 1]u32 = undefined;
    const hand = [_]u32{ 0, 1, 50, 51, 200, 1000 };
    const found = widestGaps(&hand, 10, &splits);
    try testing.expectEqualSlices(u32, &.{ 1, 3, 4 }, splits[0..found]);
    var prng: std.Random.DefaultPrng = .init(0x6a57);
    const random = prng.random();
    for (0..50) |_| {
        var evaluated: [40]u32 = undefined;
        var at: u32 = 0;
        for (&evaluated) |*element| {
            at += 1 + random.uintLessThan(u32, 30);
            element.* = at;
        }
        const worth = 1 + random.uintLessThan(usize, 20);
        var order: [39]u32 = undefined;
        var wide: usize = 0;
        for (0..evaluated.len - 1) |position| if (gapAt(&evaluated, @intCast(position)) >= worth) {
            order[wide] = @intCast(position);
            wide += 1;
        };
        const Wider = struct {
            fn lessThan(elements: []const u32, a: u32, b: u32) bool {
                const left = gapAt(elements, a);
                const right = gapAt(elements, b);
                return left > right or (left == right and a < b);
            }
        };
        std.mem.sort(u32, order[0..wide], @as([]const u32, &evaluated), Wider.lessThan);
        const kept = @min(wide, splits.len);
        std.mem.sort(u32, order[0..kept], {}, std.sort.asc(u32));
        const count = widestGaps(&evaluated, worth, &splits);
        try testing.expectEqualSlices(u32, order[0..kept], splits[0..count]);
    }
}
