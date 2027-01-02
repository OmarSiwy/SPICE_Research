//! The kernels of one batch: a stage whose unknown columns hold the
//! batch's gathered iterate in; its staging cells (an evaluation), its
//! limited point (a limiting model in `linearize`) or its pending state
//! (`accept`) out. Every run reads only the columns of the batch at the
//! `Offsets` it is given; `linearize` runs any range of the batch's
//! elements.
//! Dispatch on the device kind is one switch per batch. A limiting model
//! is evaluated at the point its `limit` hook gives from the iterate and
//! its previous point (`Stage.limited`, which then holds the new point),
//! and its staged `f` is carried back to the iterate along its staged `g`
//! (`kernel.limit`).
//! Cites: build brief 4.3 and 4.4; ngspice `niiter.c` (limiting inside the
//! load) through the `spice-engine` skill's NUMERICS.md; docs/DECISIONS.md D8.
//!
//! Contents:
//! - `pub fn gather(n: usize, plane: []f64, offsets: Offsets, layout: Layout, lane_count: u32, x: []const f64, pool: *exec.Pool) void`
//! - `pub const Range = struct`: elements of a batch's columns.
//!     - `pub fn within(range: Range, own: Part, lane_count: u32) ?Range`
//! - `pub const Report = enum`: whether a linearize reports the lanes it moved.
//! - `pub fn partsOf(batch: Batch, staged: *const Staged, width: exec.Width, lanes: u32) []const Part`
//! - `pub fn mixedOf(staged: *const Staged, own: *const Part, first: usize, elements: ?[*]const u32, lanes: u32) kernel.library.Mixed`
//! - `pub fn linearize(batch: Batch, offsets: Offsets, stage: *Stage, range: Range, report: Report, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn shareOf(scratch: [][*]f64, batch: Batch, own: *const Part, offsets: Offsets, stage: *Stage, range: Range, report: Report, width: exec.Width) kernel.library.Run`
//! - `pub fn accept(batch: Batch, offsets: Offsets, stage: *Stage, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn stopped(circuit: *const core.circuit.Circuit, layout: Layout, stage: *const Stage, lane: usize) u32`
//! - `pub fn rejected(circuit: *const core.circuit.Circuit, layout: Layout, stage: *const Stage, lanes: []bool) void`
//! - `pub fn seed(batch: Batch, offsets: Offsets, stage: *Stage) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const planes = @import("stage.zig");
const staging = device.staging;
const contract = device.contract;
const Batch = core.circuit.Batch;
const Part = core.circuit.Part;
const Offsets = planes.Offsets;
const Layout = planes.Layout;
const Stage = planes.Stage;
const Staged = @import("staged.zig").Staged;

/// Elements `first .. end` of a batch's columns: instances times lanes,
/// element `laneIndex(instance, lane, lane_count)`.
pub const Range = struct {
    first: usize,
    end: usize,

    /// Those of the instances of `own`, a part of the batch; null for none.
    pub fn within(range: Range, own: Part, lane_count: u32) ?Range {
        const first = @max(range.first, @as(usize, own.first) * lane_count);
        const end = @min(range.end, @as(usize, own.first + own.count) * lane_count);
        return if (first < end) .{ .first = first, .end = end } else null;
    }
};

/// Whether a `linearize` says which lanes its limited points left the iterate in.
pub const Report = enum { nothing, moved };

/// The most columns one evaluation of a model takes or writes.
const columns_max = 1024;

/// The column pointers of one production batch's calls, in the stage's
/// scratch: the iterate (`stage.unknowns`), the point the batch is
/// evaluated at, the instance fields, the committed state, then the
/// outputs. The point, fields and state are contiguous, which is the input
/// order of an evaluation; the iterate, point and fields are `limit`'s.
const Pointers = struct {
    pointers: [][*]f64,
    unknown_count: usize,
    first_output: usize,

    /// Fills `pointers`, its part of the scratch, for `record`'s batch at `offsets`, each column
    /// starting at element `first`: the point from `plane`, the state from
    /// `state_plane`, and the first `output_count` staging columns.
    fn fill(pointers: [][*]f64, record: *const device.abi.Layout, stage: Stage, offsets: Offsets, first: usize, plane: []f64, state_plane: []f64, output_count: u32) Pointers {
        const n: usize = record.unknown_count;
        const first_output = 2 * n + record.field_count + record.state_count;
        assert(first_output + @max(output_count, record.state_count) <= pointers.len);
        assert(first < @as(usize, offsets.instance_count) * stage.lane_count);
        const count = offsets.instance_count;
        for (0..n) |unknown| {
            const at = (offsets.first_unknown + unknown * count) * stage.lane_count + first;
            pointers[unknown] = stage.unknowns[at..].ptr;
            pointers[n + unknown] = plane[at..].ptr;
        }
        for (0..record.field_count) |index| pointers[2 * n + index] = stage.field(offsets, @intCast(index))[first..].ptr;
        for (0..record.state_count) |index| pointers[2 * n + record.field_count + index] = stage.stateColumn(state_plane, offsets, @intCast(index))[first..].ptr;
        for (0..output_count) |output| {
            pointers[first_output + output] = staging.column(f64, stage.cells, offsets.first_cell, count, @intCast(output), stage.lane_count)[first..].ptr;
        }
        return .{ .pointers = pointers, .unknown_count = n, .first_output = first_output };
    }

    /// The iterate, and behind it the point and the fields, which is what `limit` reads.
    fn iterate(columns: Pointers) [*]const [*]const f64 {
        return @ptrCast(columns.pointers.ptr);
    }

    fn point(columns: Pointers) [*]const [*]f64 {
        return columns.pointers[columns.unknown_count..].ptr;
    }

    /// The fields alone.
    fn fields(columns: Pointers) [*]const [*]const f64 {
        return @ptrCast(columns.pointers[2 * columns.unknown_count ..].ptr);
    }

    /// The point, the fields and the state.
    fn evaluation(columns: Pointers) [*]const [*]const f64 {
        return @ptrCast(columns.pointers[columns.unknown_count..].ptr);
    }

    fn outputs(columns: Pointers) [*]const [*]f64 {
        return columns.pointers[columns.first_output..].ptr;
    }
};

/// One device evaluated once more, alone, for the word of flags of a call is of all its elements. Its room.
const Again = struct {
    pointers: [columns_max][*]f64,
    card: [core.circuit.held_words_max]f64,
    values: [columns_max]f64,
    outputs: [columns_max][*]f64,

    /// What the model of `instance` in `lane`, a production model, says at the point where `stage` evaluated it last.
    fn ask(again: *Again, batch: Batch, offsets: Offsets, stage: *const Stage, instance: usize, lane: usize) device.abi.Flags {
        const kind = device.kindOf(batch);
        const record = device.layoutOf(kind);
        assert(record.linearize_count <= columns_max);
        for (again.outputs[0..record.linearize_count], again.values[0..record.linearize_count]) |*pointer, *value| pointer.* = value[0..1];
        const columns: Pointers = .fill(&again.pointers, record, stage.*, offsets, instance * stage.lane_count + lane, if (record.limits) stage.limited else stage.unknowns, stage.state.committed, 0);
        var flags = device.entriesOf(kind).linearize(&.{ .inputs = columns.evaluation(), .outputs = &again.outputs, .card = batch.cardOf(@intCast(instance), &again.card).ptr, .first = 0, .end = 1 });
        // A module of the deck's own that makes of numbers what is none has no value there either.
        if (device.isBrought(kind)) flags.fatal = flags.fatal or !areNumbers(@ptrCast(&again.outputs), record.linearize_count) and areNumbers(columns.evaluation(), record.unknown_count);
        return flags;
    }
};

/// Gathers the `n` unknowns of the batch at `offsets` from `x` into their
/// columns of `plane` (`stage.unknowns` or `stage.limited`). One pool run:
/// a batch's unknown columns and their tape entries are each one
/// contiguous range. Allocates nothing.
/// Asserts that the columns lie inside `plane`.
pub fn gather(n: usize, plane: []f64, offsets: Offsets, layout: Layout, lane_count: u32, x: []const f64, pool: *exec.Pool) void {
    const count = offsets.instance_count;
    assert(n <= contract.unknowns_max);
    assert((@as(usize, offsets.first_unknown) + n * count) * lane_count <= plane.len);
    const first = offsets.first_unknown;
    const entries = n * @as(usize, count);
    kernel.gather.run(pool, x, lane_count, layout.entries[first..][0..entries], plane[@as(usize, first) * lane_count ..][0 .. entries * lane_count]);
}

/// Evaluates elements `range` (instances times lanes, `instance *
/// lane_count + lane`) of the batch at `offsets` in `linearize` for one
/// Newton iteration at its gathered iterate: a model that declares `limit`
/// is limited against `stage.limited`, evaluated there and shifted back,
/// and `stage.limited` keeps the new point. Every element is computed
/// alone, so a range stages the bits the whole batch stages there. With
/// `report`, the lanes whose point left the iterate are set in
/// `stage.moved_lanes` (`kernel.moved`).
/// Allocates nothing.
/// Asserts that the batch has the model's unknowns and that the range lies inside it.
pub fn linearize(batch: Batch, offsets: Offsets, stage: *Stage, range: Range, report: Report, pool: *exec.Pool, width: exec.Width) void {
    const kind = device.kindOf(batch);
    const record = device.layoutOf(kind);
    assert(batch.terminal_count + batch.internal_count == record.unknown_count);
    assert(range.first < range.end);
    assert(range.end <= @as(usize, offsets.instance_count) * stage.lane_count);
    if (stage.unlimited) assert(record.limits);
    if (device.handWrittenOf(kind)) |hand| switch (hand) {
        inline else => |model| linearizeBatch(model, batch, offsets, stage, range, report, pool, width),
    } else for (partsOf(batch, &stage.staged[offsets.batch], width, stage.lane_count)) |*own| if (range.within(own.*, stage.lane_count)) |part| {
        kernel.library.run(pool, &.{shareOf(stage.columns, batch, own, offsets, stage, part, report, width)});
    };
}

/// The instances of `batch`, which stages `staged`, that go through its library together: all of them, where the constants of its cards
/// are at hand and vectors hold elements of several, or where cards are held as others' and no kernel can read one; else those of one
/// card after the other, as at width 1, the wider ones' oracle, and where the `lanes` of one instance fill the vectors.
pub fn partsOf(batch: Batch, staged: *const Staged, width: exec.Width, lanes: u32) []const Part {
    const mixture = staged.mixture orelse return batch.parts;
    const is_shared = mixture.has_held or width.lanes() >= kernel.mixture.width and lanes % kernel.mixture.width != 0;
    if (is_shared and mixture.serves(batch)) return &mixture.whole;
    // One after the other a kernel reads each behind its `card`.
    if (std.debug.runtime_safety) for (batch.parts) |part| assert(part.moved.which.len == 0);
    return batch.parts;
}

/// Which card each element of `own`, one of `partsOf`, has, from element `first` of the batch on or at `elements`; nothing where all have `own.card`.
pub fn mixedOf(staged: *const Staged, own: *const Part, first: usize, elements: ?[*]const u32, lanes: u32) kernel.library.Mixed {
    const mixture = staged.mixture orelse return .{};
    return if (own == &mixture.whole[0]) .{ .mixture = mixture, .first = first, .elements = elements, .lanes = lanes } else .{};
}

/// What `linearize` runs of `range` of the production batch at `offsets`, whose instances there are `own`, as
/// its share of a run over many (`kernel.library.run`), its column pointers
/// in `scratch`. For a model that limits, per chunk: its library's `limit`
/// from the iterate and the previous point in `stage.limited` (which then
/// holds the new point; at a junction start it is the point already), and
/// its `linearize` there, which carries its `f` back to the iterate along
/// its `g` (`abi.Chunk.iterate`), as `kernel.limit.Shift` does for a
/// hand-written model. Asserts that `scratch` holds `columnsNeeded`.
pub fn shareOf(scratch: [][*]f64, batch: Batch, own: *const Part, offsets: Offsets, stage: *Stage, range: Range, report: Report, width: exec.Width) kernel.library.Run {
    const kind = device.kindOf(batch);
    const record = device.layoutOf(kind);
    if (!record.limits) return evaluationShare(scratch, batch, own, offsets, stage, range, width);
    const entries = device.entriesOf(kind);
    const staged = &stage.staged[offsets.batch];
    const columns: Pointers = .fill(scratch, record, stage.*, offsets, range.first, stage.limited, stage.state.committed, @intCast(staged.outputs.len));
    return .{
        .limit = if (stage.unlimited) null else .{ .call = entries.limit, .inputs = columns.iterate(), .outputs = columns.point() },
        .evaluate = .{ .call = linearization(entries, stage.*), .inputs = columns.evaluation(), .outputs = columns.outputs() },
        .iterate = columns.iterate(),
        .moved = if (report == .moved) flagsOf(stage, range, record.unknown_count) else null,
        .places = if (staged.places.len == 0) null else staged.places.ptr,
        .card = own.card.ptr,
        .mixed = mixedOf(staged, own, range.first, null, stage.lane_count),
        .count = range.end - range.first,
        .width = width,
        .outputs = record.linearize_count,
    };
}

/// The first device, counted through the batches in their order, whose model stops at the point where `stage` evaluated it last in `lane`: it calls
/// `$fatal` there or cannot be evaluated (`abi.Flags`), or, a module of the deck's own, makes of numbers what is none. `maxInt` where none does. For a lane that failed: each device is evaluated once more, alone.
pub fn stopped(circuit: *const core.circuit.Circuit, layout: Layout, stage: *const Stage, lane: usize) u32 {
    @branchHint(.cold); // a call and never a part of the iteration that asks: its room is 90 KB
    var again: Again = undefined;
    assert(lane < stage.lane_count);
    var before: u32 = 0;
    for (circuit.batches, layout.offsets) |batch, offsets| {
        defer before += batch.instance_count;
        const kind = device.kindOf(batch);
        if (device.productionOf(kind) == null) continue;
        for (0..batch.instance_count) |instance| if (again.ask(batch, offsets, stage, instance, lane).fatal) return before + @as(u32, @intCast(instance));
    }
    return std.math.maxInt(u32);
}

/// Sets the flag of every lane in which some device says that the point where `stage` evaluated it last is no solution (`abi.Layout.rejects`).
// ponytail: twice the evaluations for such a model, and serial: its word is one a chunk, and no run of the build's models has one. Where one is in a hot run,
// `kernel.library` can evaluate its elements one by one and hand the word out.
pub fn rejected(circuit: *const core.circuit.Circuit, layout: Layout, stage: *const Stage, lanes: []bool) void {
    assert(lanes.len == stage.lane_count);
    var again: Again = undefined;
    for (circuit.batches, layout.offsets) |batch, offsets| if (device.layoutOf(device.kindOf(batch)).rejects) for (lanes, 0..) |*lane, at| {
        for (0..batch.instance_count) |instance| lane.* = lane.* or again.ask(batch, offsets, stage, instance, at).limited;
    };
}

/// Writes the cold-start point of the batch at `offsets` into its columns
/// of `stage.limited`, for the lanes of `stage.junction_lanes`: the gathered
/// iterate, and on the unknowns its model seeds (`seeds`, SPICE's
/// `MODEINITJCT`) the model's values. Runs once per cold start, so one point
/// at a time. Allocates nothing.
/// Asserts that the model limits.
pub fn seed(batch: Batch, offsets: Offsets, stage: *Stage) void {
    const kind = device.kindOf(batch);
    const record = device.layoutOf(kind);
    assert(record.limits);
    const lanes: usize = stage.lane_count;
    const count = @as(usize, offsets.instance_count) * lanes;
    const first = offsets.first_unknown * lanes;
    for (stage.unknowns[first..][0 .. record.unknown_count * count], stage.limited[first..][0 .. record.unknown_count * count], 0..) |iterate, *point, at| {
        if (stage.junction_lanes[at % lanes]) point.* = iterate;
    }
    if (record.seeds == 0) return;
    if (device.handWrittenOf(kind)) |hand| switch (hand) {
        inline else => |model| {
            const D = device.Device(model);
            if (comptime contract.seeds(D) == 0) unreachable;
            const F = @import("core").lanes.Lanes(f64, 1);
            const card = device.modelOf(model, batch);
            const point = columnsOf(model, stage.limited, offsets, stage.lane_count, .{ .first = 0, .end = count });
            for (0..count) |element| {
                if (!stage.junction_lanes[element % lanes]) continue;
                var instance: contract.Lanes(D.Instance, f64) = undefined;
                inline for (@typeInfo(D.Instance).@"struct".field_names, 0..) |field, index| {
                    @field(instance, field) = stage.field(offsets, index)[element];
                }
                const values = D.seed(F, card, instance);
                inline for (values, 0..) |value, unknown| {
                    if (comptime contract.seeds(D) & (@as(contract.Mask, 1) << unknown) != 0) point[unknown][element] = value;
                }
            }
        },
    } else {
        const columns: Pointers = .fill(stage.columns, record, stage.*, offsets, 0, stage.limited, stage.state.committed, 0);
        for (0..count) |element| if (stage.junction_lanes[element % lanes]) {
            const part = batch.partOf(@intCast(element / lanes));
            if (part.moved.which.len > 0) seedHeld(kind, part, &columns, element) else _ = device.entriesOf(kind).seed(&.{ .inputs = columns.fields(), .outputs = columns.point(), .card = part.card.ptr, .first = element, .end = element + 1 });
        };
    }
}

/// Writes into the pending state plane the state the batch at `offsets`
/// leaves at its gathered unknowns (its model's `accept`). Allocates nothing.
/// Asserts that the model declares state.
pub fn accept(batch: Batch, offsets: Offsets, stage: *Stage, pool: *exec.Pool, width: exec.Width) void {
    const kind = device.kindOf(batch);
    assert(device.layoutOf(kind).state_count > 0);
    if (device.handWrittenOf(kind)) |hand| switch (hand) {
        inline else => |model| acceptBatch(model, batch, offsets, stage, pool, width),
    } else acceptLibrary(kind, batch, offsets, stage, pool, width);
}

// ---- private ----

/// Whether the first of each of the first `count` columns is finite.
fn areNumbers(columns: [*]const [*]const f64, count: usize) bool {
    return for (columns[0..count]) |column| {
        if (!std.math.isFinite(column[0])) break false;
    } else true;
}

/// `linearize` of a hand-written model.
fn linearizeBatch(comptime kind: device.HandWritten, batch: Batch, offsets: Offsets, stage: *Stage, range: Range, report: Report, pool: *exec.Pool, width: exec.Width) void {
    const D = device.Device(kind);
    const iterate = columnsOf(kind, stage.unknowns, offsets, stage.lane_count, range);
    if (comptime !contract.declares(D, .limit)) return runEvaluation(kind, batch, offsets, stage, range, iterate, pool, width);
    const n = contract.unknownCount(D);
    const lane_count = stage.lane_count;
    const count = offsets.instance_count;
    assert(@as(usize, count) * lane_count * n <= stage.limited.len);
    const point = columnsOf(kind, stage.limited, offsets, lane_count, range);

    const Limit = kernel.limit.Limit(D);
    var limit: exec.HostArgs(Limit) = undefined;
    limit.inputs[0..n].* = iterate;
    limit.inputs[n..][0..n].* = point;
    inline for (2 * n..Limit.input_count) |input| limit.inputs[input] = stage.field(offsets, @intCast(input - 2 * n))[range.first..range.end];
    limit.outputs = point;
    limit.params = device.modelOf(kind, batch);
    // A cold start evaluates at the point `seed` left.
    if (!stage.unlimited) exec.map(Limit, pool, width, limit);
    if (report == .moved) {
        var at: [n][*]const f64 = undefined;
        var evaluated: [n][*]const f64 = undefined;
        inline for (iterate, point, &at, &evaluated) |from, to, *x, *p| {
            x.* = from.ptr;
            p.* = to.ptr;
        }
        _ = kernel.moved.mark(flagsOf(stage, range, n), &at, &evaluated, 0, range.end - range.first);
    }

    runEvaluation(kind, batch, offsets, stage, range, point, pool, width);

    const Shift = kernel.limit.Shift(D);
    var shift: exec.HostArgs(Shift) = undefined;
    shift.inputs[0..n].* = iterate;
    shift.inputs[n..][0..n].* = point;
    inline for (2 * n..Shift.input_count) |input| {
        shift.inputs[input] = staging.column(f64, stage.cells, offsets.first_cell, count, input - 2 * n, lane_count)[range.first..range.end];
    }
    inline for (&shift.outputs, 0..) |*column, output| {
        column.* = staging.column(f64, stage.cells, offsets.first_cell, count, output, lane_count)[range.first..range.end];
    }
    shift.params = .{};
    exec.map(Shift, pool, width, shift);
}

/// `accept` of a hand-written model.
fn acceptBatch(comptime kind: device.HandWritten, batch: Batch, offsets: Offsets, stage: *Stage, pool: *exec.Pool, width: exec.Width) void {
    const D = device.Device(kind);
    if (comptime !contract.declares(D, .State)) unreachable;
    const whole: Range = .{ .first = 0, .end = @as(usize, offsets.instance_count) * stage.lane_count };
    const columns = columnsOf(kind, stage.unknowns, offsets, stage.lane_count, whole);
    const K = kernel.accept.Accept(D);
    var args: exec.HostArgs(K) = undefined;
    inputColumns(D, &args.inputs, offsets, stage.*, whole, columns);
    inline for (&args.outputs, 0..) |*column, index| column.* = stage.stateColumn(stage.state.pending, offsets, index);
    args.params = device.modelOf(kind, batch);
    exec.map(K, pool, width, args);
}

/// The input columns every kernel of `D` that evaluates it reads, over
/// `range`: the unknown columns `columns`, the instance fields, then the
/// committed state.
fn inputColumns(comptime D: type, inputs: [][]const f64, offsets: Offsets, stage: Stage, range: Range, columns: [contract.unknownCount(D)][]f64) void {
    const unknown_count = columns.len;
    const field_count = @typeInfo(D.Instance).@"struct".field_names.len;
    const state_count = comptime kernel.evaluate.stateNames(D).len;
    assert(inputs.len == unknown_count + field_count + state_count);
    for (columns) |column| assert(column.len == range.end - range.first);
    inline for (columns, 0..) |column, unknown| inputs[unknown] = column;
    inline for (0..field_count) |index| inputs[unknown_count + index] = stage.field(offsets, index)[range.first..range.end];
    inline for (0..state_count) |index| {
        inputs[unknown_count + field_count + index] = stage.stateColumn(stage.state.committed, offsets, index)[range.first..range.end];
    }
}

/// The unknown columns of the hand-written batch at `offsets` in `plane`, over `range`.
fn columnsOf(comptime kind: device.HandWritten, plane: []f64, offsets: Offsets, lane_count: u32, range: Range) [contract.unknownCount(device.Device(kind))][]f64 {
    const count = offsets.instance_count;
    assert(range.end <= @as(usize, count) * lane_count);
    var columns: [contract.unknownCount(device.Device(kind))][]f64 = undefined;
    inline for (&columns, 0..) |*column, unknown| {
        const first = offsets.first_unknown + unknown * count;
        column.* = plane[@as(usize, first) * lane_count ..][range.first..range.end];
    }
    return columns;
}

/// Runs the evaluation kernel of one batch on the unknown columns `columns`.
fn runEvaluation(
    comptime kind: device.HandWritten,
    batch: Batch,
    offsets: Offsets,
    stage: *Stage,
    range: Range,
    columns: [contract.unknownCount(device.Device(kind))][]f64,
    pool: *exec.Pool,
    width: exec.Width,
) void {
    const D = device.Device(kind);
    const K = kernel.evaluate.Evaluate(D);
    var args: exec.HostArgs(K) = undefined;
    inputColumns(D, &args.inputs, offsets, stage.*, range, columns);
    inline for (&args.outputs, 0..) |*column, output| {
        column.* = staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, output, stage.lane_count)[range.first..range.end];
    }
    args.params = device.modelOf(kind, batch);
    exec.map(K, pool, width, args);
}

/// One production batch's library evaluation over `range` into its
/// staging cells, as its share of a run, its column pointers in `scratch`.
fn evaluationShare(scratch: [][*]f64, batch: Batch, own: *const Part, offsets: Offsets, stage: *Stage, range: Range, width: exec.Width) kernel.library.Run {
    const kind = device.kindOf(batch);
    const record = device.layoutOf(kind);
    const entries = device.entriesOf(kind);
    const staged = &stage.staged[offsets.batch];
    const columns: Pointers = .fill(scratch, record, stage.*, offsets, range.first, stage.unknowns, stage.state.committed, @intCast(staged.outputs.len));
    return .{
        .evaluate = .{ .call = linearization(entries, stage.*), .inputs = columns.evaluation(), .outputs = columns.outputs() },
        .places = if (staged.places.len == 0) null else staged.places.ptr,
        .card = own.card.ptr,
        .mixed = mixedOf(staged, own, range.first, null, stage.lane_count),
        .count = range.end - range.first,
        .width = width,
        .outputs = record.linearize_count,
    };
}

/// Where the elements of `range`, which is whole instances where anybody asks, report the lanes they were moved in.
fn flagsOf(stage: *Stage, range: Range, unknown_count: u8) kernel.moved.Flags {
    assert(range.first % stage.lane_count == 0);
    return .{ .lanes = stage.moved_lanes, .unknown_count = unknown_count };
}

/// The entry a `linearize` runs: without charges while `stage` asks for a static system.
fn linearization(entries: *const device.abi.Evaluations, stage: Stage) kernel.library.Entry {
    return if (stage.static) entries.linearize_static else entries.linearize;
}

/// The library's `seed` of `element`, whose card is held as another's. Apart, so that no other frame has its room.
noinline fn seedHeld(kind: device.Kind, part: *const Part, columns: *const Pointers, element: usize) void {
    var room: [core.circuit.held_words_max]f64 = undefined;
    _ = device.entriesOf(kind).seed(&.{ .inputs = columns.fields(), .outputs = columns.point(), .card = part.words(&room).ptr, .first = element, .end = element + 1 });
}

/// Runs one stateful production batch's library `accept` into the pending state plane.
fn acceptLibrary(kind: device.Kind, batch: Batch, offsets: Offsets, stage: *Stage, pool: *exec.Pool, width: exec.Width) void {
    // One card, as nearly every batch has: nothing is looked up. An accept is short, and a small circuit makes one a batch and step.
    if (batch.parts.len == 1) return acceptPart(kind, batch.card, .{}, 0, batch.instance_count, offsets, stage, pool, width);
    const staged = &stage.staged[offsets.batch];
    for (partsOf(batch, staged, width, stage.lane_count)) |*own| {
        const first = @as(usize, own.first) * stage.lane_count;
        if (own.count > 0) acceptPart(kind, own.card, mixedOf(staged, own, first, null, stage.lane_count), first, own.count, offsets, stage, pool, width);
    }
}

/// `count` instances from element `first` on, of `card` or of the cards `mixed` says.
inline fn acceptPart(kind: device.Kind, card: []const f64, mixed: kernel.library.Mixed, first: usize, count: u32, offsets: Offsets, stage: *Stage, pool: *exec.Pool, width: exec.Width) void {
    const record = device.layoutOf(kind);
    var columns: Pointers = .fill(stage.columns, record, stage.*, offsets, first, stage.unknowns, stage.state.committed, 0);
    for (columns.pointers[columns.first_output..][0..record.state_count], 0..) |*column, index| {
        column.* = stage.stateColumn(stage.state.pending, offsets, @intCast(index))[first..].ptr;
    }
    kernel.library.run(pool, &.{.{
        .evaluate = .{ .call = device.entriesOf(kind).accept, .inputs = columns.evaluation(), .outputs = columns.outputs() },
        .card = card.ptr,
        .mixed = mixed,
        .count = @as(usize, count) * stage.lane_count,
        .width = width,
        .outputs = record.linearize_count,
    }});
}
