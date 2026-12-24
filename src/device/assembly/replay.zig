//! Replay on a budget applied to one batch of a Newton iteration
//! (`solver.nonlinear.budget`): a batch whose iterate is gathered in; its
//! staged currents and charges at that iterate and its partials out, with
//! only the transistors evaluated whose terminals left their budget. An
//! element is an instance in one lane.
//!
//! Two parallel runs over every replaying batch together, since a circuit of
//! many cards has small batches. In the first, block by block: the iterate is
//! gathered, every element is tested, and its own staged partials carry its
//! currents and charges from the point it was evaluated at to the iterate.
//! Those that are awake lie together in a few blocks; so they are collected,
//! and the second run deals them out evenly, `pack` at a time: copied
//! together, limited, evaluated at full width and copied back, at the
//! iterate too, with what they show of their curvature.
//! So the cells hold what each reader of them asks for (the pulls,
//! the step's charges, `moveCharges`), every element's own, read again each
//! iteration and never summed ahead over those that replay; and the
//! reference, the model at zero volts of its line, has a plane of its own
//! that nothing but an evaluation writes.
//!
//! A batch replays when the rule has been judged for its model: BSIM4 as a
//! kernel, four terminals, the source its reference, and no memory from step
//! to step. Any other batch is evaluated whole, as without replay. One with inner nodes replays where
//! they left the matrix, as the four-terminal device it is then (`closed_replay.zig`).
//! Cites: docs/DECISIONS.md RB1 to RB4; the testbed's `ideas/a-timed.cpp`
//! (`test`, `evaluate`, `learn`); docs/research/verdicts/10c, `r5-eval-freeze`
//! (packing: 22 to 28 ns an element moved).
//!
//! Contents:
//! - `pub const Kept`: what replay keeps for one lane batch (`replayed.zig`).
//! - `pub fn canReplay(batch: Batch) bool`
//! - `pub fn moveCharges(circuit: *const Circuit, layout: Layout, stage: *Stage, step: []const f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn linearize(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width) u64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const solver = @import("solver");
const planes = @import("stage.zig");
const Shape = @import("kept_shape.zig").Shape;
const state = @import("replayed.zig");
const budget = solver.nonlinear.budget;
const blocks = @import("blocks.zig");
const Transistors = @import("closed_replay.zig").Transistors;
const nodes_max = @import("kept_shape.zig").nodes_max;
const turned = @import("turned.zig").turned;
const staging = device.staging;
const Circuit = core.circuit.Circuit;
const Batch = core.circuit.Batch;
const Layout = planes.Layout;
const Offsets = planes.Offsets;
const Stage = planes.Stage;
const directions = budget.directions;
const rows = budget.rows;
const Block = state.Block;
const Column = state.Column;
const block_len = state.block_len;
const pack = state.pack;

/// What replay keeps for one lane batch.
pub const Kept = state.Kept;

/// What the next assembly reads of a transistor: its partials alone, or its block and row entries too.
const Reads = enum { partials, blocks };

/// One pass over every block, shared by the workers: of `linearize`, whose
/// `plane` is the iterate, or of `moveCharges`, whose `plane` is the step.
const Pass = struct {
    kept: *Kept,
    circuit: *const Circuit,
    layout: Layout,
    stage: *Stage,
    plane: []const f64,
    width: exec.Width,
    /// Whether the assembly reads blocks, at the weights the stage expects, and whether every element's is formed anew.
    told: bool = false,
    reforms: bool = false,

    fn taskOf(pass: *const Pass, index: usize) Task {
        const offsets = pass.layout.offsets[index];
        return .{
            .kept = pass.kept,
            .shape = &pass.kept.shapes[index],
            .blocked = if (pass.layout.blocked_of[index] < pass.layout.blocked.len) &pass.layout.blocked[pass.layout.blocked_of[index]] else null,
            .rule = pass.kept.rule.?,
            .first = pass.kept.first[index],
            .elements = @as(usize, offsets.instance_count) * pass.stage.lane_count,
            .batch = pass.circuit.batches[index],
            .offsets = offsets,
            .stage = pass.stage,
            .width = pass.layout.widthOf(index, pass.width),
            .reforms = pass.reforms,
        };
    }

    fn look(pass: *const Pass, index: u32, _: u32) void {
        const at = pass.kept.blocks[index];
        const task = pass.taskOf(at.batch);
        pass.gather(&task, at, .set);
        if (task.closed()) |own| if (pass.told and (pass.reforms or !pass.stage.history_stands)) own.form(at.from, at.end);
        const awake = task.awakeOf(at.from, at.end, pass.told);
        const lanes = pass.stage.lane_count;
        const found = pass.kept.found[index * lanes ..][0..lanes];
        @memset(found, 0);
        if (lanes == 1) found[0] = @intCast(awake.len) else for (awake) |element| found[element % lanes] += 1;
        task.carryAsleep(if (pass.told) .blocks else .partials, at.from, at.end, awake);
    }

    fn evaluate(pass: *const Pass, index: u32, worker: u32) void {
        const at = pass.kept.packs[index];
        const task = pass.taskOf(at.batch);
        // Whole vectors: the last one filled with copies of the last element, which is computed alone all the same.
        var elements: [pack]u32 = undefined;
        const count = at.end - at.from;
        const padded = std.mem.alignForward(usize, count, if (task.closed() != null) @max(4, task.width.lanes()) else task.width.lanes());
        @memcpy(elements[0..count], pass.kept.awake[task.first + at.from ..][0..count]);
        @memset(elements[count..padded], elements[count - 1]);
        // Compiled apart, so that where no assembly reads blocks no transistor pays for them.
        if (pass.told) task.evaluate(.blocks, elements[0..padded], worker) else task.evaluate(.partials, elements[0..padded], worker);
    }

    fn moveCharges(pass: *const Pass, index: u32, _: u32) void {
        const at = pass.kept.blocks[index];
        const task = pass.taskOf(at.batch);
        pass.gather(&task, at, .add);
        if (task.closed()) |own| own.charges(at.from, at.end) else task.carry(at.from, at.end, .charges);
    }

    /// The plane at the unknowns of the block's elements, into their gathered iterate or onto it.
    fn gather(pass: *const Pass, task: *const Task, at: Block, comptime how: enum { set, add }) void {
        const lanes: usize = pass.stage.lane_count;
        for (0..rows) |terminal| {
            const tape = pass.layout.entries[task.offsets.first_unknown + terminal * task.offsets.instance_count ..][0..task.offsets.instance_count];
            const column = task.unknown(pass.stage.unknowns, terminal)[at.from..at.end];
            for (column, at.from..) |*value, element| {
                const read = pass.plane[if (lanes == 1) tape[element] else core.lanes.laneIndex(tape[element / lanes], element % lanes, lanes)];
                value.* = if (how == .set) read else value.* + read;
            }
        }
        for (rows..rows + task.shape.node_count) |node| {
            // The batch's own, one instance after the other.
            const read = pass.plane[pass.layout.entries[task.offsets.first_unknown + node * task.offsets.instance_count] * lanes ..][at.from..at.end];
            const column = task.unknown(pass.stage.unknowns, node)[at.from..at.end];
            if (how == .set) @memcpy(column, read) else for (column, read) |*value, moved| value.* += moved;
        }
    }
};

/// One batch of a pass.
const Task = struct {
    kept: *Kept,
    shape: *const Shape,
    /// Its blocks; null where the session reads none.
    blocked: ?*const blocks.Blocked,
    rule: budget.Rule,
    /// Where the batch's elements start in the kept planes, and how many they are.
    first: usize,
    elements: usize,
    batch: Batch,
    offsets: Offsets,
    stage: *Stage,
    width: exec.Width,
    reforms: bool,

    /// The batch's column of a kept plane.
    fn own(task: Task, of: Column) []f64 {
        return task.kept.column(of)[task.first..][0..task.elements];
    }

    /// Unknown `at` of the batch in `plane`, `stage.unknowns` or `stage.limited`.
    fn unknown(task: *const Task, plane: []f64, at: usize) []f64 {
        return plane[(task.offsets.first_unknown + at * task.offsets.instance_count) * task.stage.lane_count ..][0..task.elements];
    }

    /// The staged column of output `output`; null for an absent one.
    fn cells(task: *const Task, output: u8) ?[]f64 {
        if (output == Shape.absent) return null;
        return staging.column(f64, task.stage.cells, task.offsets.first_cell, task.offsets.instance_count, output, task.stage.lane_count);
    }

    /// What replay does otherwise for a batch closed over its inner nodes; null for another.
    fn closed(task: *const Task) ?Transistors {
        if (task.shape.node_count == 0) return null;
        return .{ .kept = task.kept, .stage = task.stage, .blocked = task.blocked.?, .first = task.first, .elements = task.elements };
    }

    /// The elements `from .. end` that must be evaluated, ascending: of a batch closed over its inner nodes all where no step was `told`, whose
    /// past their inner nodes stand by.
    fn awakeOf(task: *const Task, from: usize, end: usize, told: bool) []u32 {
        const awake = task.kept.awake[task.first + from ..][0 .. end - from];
        if (task.shape.node_count > 0 and !told) {
            for (awake, from..) |*element, at| element.* = @intCast(at);
            return awake;
        }
        return awake[0..switch (task.width.built()) {
            inline else => |width| task.testAt(comptime width.lanes(), from, end, awake),
        }];
    }

    /// Elements `from .. end` along their own partials to the iterate. The `awake` ones keep their last point, which a limiter reads.
    fn carryAsleep(task: *const Task, reads: Reads, from: usize, end: usize, awake: []const u32) void {
        const n = rows + task.shape.node_count;
        var last: [block_len][rows + nodes_max]f64 = undefined;
        for (0..n) |at| {
            const points = task.unknown(task.stage.limited, at);
            for (last[0..awake.len], awake) |*point, element| point[at] = points[element];
        }
        if (task.closed()) |transistors| {
            for (0..n) |at| @memcpy(task.unknown(task.stage.limited, at)[from..end], task.unknown(task.stage.unknowns, at)[from..end]);
            if (reads == .blocks) transistors.alongRows(from, end);
        } else if (reads == .blocks) task.carryRows(from, end) else task.carry(from, end, .all);
        for (0..n) |at| {
            const points = task.unknown(task.stage.limited, at);
            for (last[0..awake.len], awake) |point, element| points[element] = point[at];
        }
    }

    /// Writes the elements `from .. end` that must be evaluated into `out`, ascending, and returns how many.
    fn testAt(task: *const Task, comptime W: usize, from: usize, end: usize, out: []u32) u32 {
        var iterate: [rows][]const f64 = undefined;
        for (&iterate, task.shape.unknown[0..rows]) |*column, at| column.* = task.unknown(task.stage.unknowns, at);
        const lag: ?[]const f64 = if (task.shape.node_count > 0) task.own(.lag) else null;
        var held: [3][directions][]const f64 = undefined;
        inline for (.{ "at", "weight", "travelled" }, &held) |name, *columns| for (columns, 0..) |*column, k| {
            column.* = task.own(.of(name, k));
        };
        var count: u32 = 0;
        var element = from;
        while (element + W <= end) : (element += W) count = task.testLanes(W, element, iterate, held, lag, out, count);
        while (element < end) : (element += 1) count = task.testLanes(1, element, iterate, held, lag, out, count);
        return count;
    }

    inline fn testLanes(task: *const Task, comptime W: usize, element: usize, iterate: [rows][]const f64, held: [3][directions][]const f64, lag: ?[]const f64, out: []u32, before: u32) u32 {
        const F = core.lanes.Lanes(f64, W);
        const reference = F.load(iterate[directions], element);
        var move: [directions]F.V = undefined;
        var weight: [directions]F.V = undefined;
        var travelled: [directions]F.V = undefined;
        var crossed: F.Mask = F.none;
        for (0..directions) |k| {
            const now = F.load(iterate[k], element) - reference;
            const at = F.load(held[0][k], element);
            move[k] = now - at;
            // What an inner node does beside following the terminals may enter along any of them.
            if (lag) |column| move[k] = @abs(move[k]) + F.load(column, element);
            weight[k] = F.load(held[1][k], element);
            travelled[k] = F.load(held[2][k], element);
            // The drain, a MOS model's first terminal: at the source's voltage the two change roles.
            if (k == 0) crossed = F.cmp(.neq, F.select(F.cmp(.gte, now, F.splat(0)), F.splat(1), F.splat(0)), F.select(F.cmp(.gte, at, F.splat(0)), F.splat(1), F.splat(0)));
        }
        var count = before;
        var awake = F.each(budget.awake(F, task.rule, move, crossed, weight, travelled));
        while (awake.next()) |lane| {
            out[count] = @intCast(element + lane);
            count += 1;
        }
        return count;
    }

    /// The currents and charges of elements `from .. end` at the iterate, along each element's own partials, and the
    /// iterate as its point; with `.charges` those alone.
    fn carry(task: *const Task, from: usize, end: usize, comptime what: enum { all, charges }) void {
        if (what == .all) for (0..rows) |at| @memcpy(task.unknown(task.stage.limited, at)[from..end], task.unknown(task.stage.unknowns, at)[from..end]);
        var volts: [directions][block_len]f64 = undefined;
        const reference = task.unknown(task.stage.unknowns, task.shape.unknown[directions])[from..end];
        for (&volts, task.shape.unknown[0..directions]) |*column, at| {
            for (column[0..reference.len], task.unknown(task.stage.unknowns, at)[from..end], reference) |*volt, value, base| volt.* = value - base;
        }
        for (0..directions) |r| {
            if (what == .all) task.carryRow(from, end, &volts, task.shape.current[r], .of("current", r), task.shape.conductance[r][0..directions].*);
            task.carryRow(from, end, &volts, task.shape.charge[r], .of("charge", r), task.shape.capacitance[r][0..directions].*);
        }
    }

    /// The row entries of elements `from .. end` at the iterate, off each one's block and line, and the iterate as
    /// its point. The staged currents and charges stay behind: nobody reads them before `moveCharges` writes the charges.
    fn carryRows(task: *const Task, from: usize, end: usize) void {
        const stage = task.stage;
        const blocked = task.blocked.?;
        for (0..rows) |at| @memcpy(task.unknown(stage.limited, at)[from..end], task.unknown(stage.unknowns, at)[from..end]);
        if (task.reforms) {
            blocks.formRange(stage, blocked, from, end, stage.expected_weights, task.width);
            var zero: [2][directions][]const f64 = undefined;
            for (0..directions) |r| {
                zero[0][r] = task.own(.of("current", r));
                zero[1][r] = task.own(.of("charge", r));
            }
            blocks.formLines(stage, blocked, &zero, from, end, stage.expected_weights);
        }
        var at: [rows][*]const f64 = undefined;
        for (&at, task.shape.unknown[0..rows]) |*column, unknown_| column.* = task.unknown(stage.unknowns, unknown_)[from..].ptr;
        blocks.formRowsAlong(stage, blocked, &at, from, end, task.width);
    }

    fn carryRow(task: *const Task, from: usize, end: usize, volts: *const [directions][block_len]f64, output: u8, base: Column, partials: [directions]u8) void {
        const out = (task.cells(output) orelse return)[from..end];
        const still: [block_len]f64 = @splat(0);
        var columns: [directions][]const f64 = undefined;
        for (&columns, partials) |*column, partial| column.* = if (task.cells(partial)) |cell| cell[from..end] else still[0..out.len];
        const zero = task.own(base)[from..end];
        switch (task.width.built()) {
            inline else => |width| {
                const W = comptime width.lanes();
                var at: usize = 0;
                while (at + W <= out.len) : (at += W) carryLanes(W, at, out, zero, columns, volts);
                while (at < out.len) : (at += 1) carryLanes(1, at, out, zero, columns, volts);
            },
        }
    }

    inline fn carryLanes(comptime W: usize, at: usize, out: []f64, zero: []const f64, partials: [directions][]const f64, volts: *const [directions][block_len]f64) void {
        const F = core.lanes.Lanes(f64, W);
        var slopes: [directions]F.V = undefined;
        var moved: [directions]F.V = undefined;
        for (&slopes, &moved, partials, volts) |*slope, *move, partial, *volt| {
            slope.* = F.load(partial, at);
            move.* = F.load(volt, at);
        }
        F.store(out, at, along(F, F.load(zero, at), slopes, moved));
    }

    /// Limits and evaluates `elements`, whole vectors of them, in the columns
    /// of `worker`; keeps what they show, their partials and the lines of
    /// their currents and charges, and what the assembly reads of them at the
    /// iterate; makes their points where they were evaluated and sets the lanes a limiter moved one in.
    fn evaluate(task: *const Task, comptime reads: Reads, elements: []const u32, worker: u32) void {
        // `Made.keep` is unrolled over its lanes and rows at each of four widths.
        @setEvalBranchQuota(50_000);
        const kept = task.kept;
        const stage = task.stage;
        const kind = device.kindOf(task.batch);
        const record = device.layoutOf(kind);
        const entries = device.entriesOf(kind);
        const n = rows + task.shape.node_count;
        const outputs = 2 * @as(usize, n) + record.field_count;
        const scratch = kept.scratch[kept.columns_max * pack * worker ..][0 .. kept.columns_max * pack];
        const pointers = kept.pointers[kept.columns_max * worker ..][0..kept.columns_max];
        for (pointers, 0..) |*pointer, column| pointer.* = scratch[column * pack ..].ptr;

        // The iterate, the previous point and the instance fields, copied together.
        for (0..n) |at| {
            take(pointers[at], task.unknown(stage.unknowns, at), elements);
            take(pointers[n + at], task.unknown(stage.limited, at), elements);
        }
        for (0..record.field_count) |field| take(pointers[2 * n + field], stage.field(task.offsets, @intCast(field)), elements);
        const width: u32 = task.width.lanes();
        entries.limit(&.{ .inputs = @ptrCast(pointers.ptr), .outputs = pointers[n..].ptr, .card = task.batch.card.ptr, .first = 0, .end = elements.len, .width = width });
        entries.linearize(&.{ .inputs = @ptrCast(pointers[n..].ptr), .outputs = pointers[outputs..].ptr, .card = task.batch.card.ptr, .first = 0, .end = elements.len, .width = width });
        if (task.closed()) |transistors| transistors.keep(reads == .blocks, elements, pointers[0..n], pointers[n..][0..n], pointers[outputs..]) else task.keepAll(reads, elements, pointers, outputs);
        for (0..n) |at| {
            const points = task.unknown(stage.limited, at);
            for (elements, pointers[n + at]) |element, volts| points[element] = volts;
        }
        kernel.moved.mark(.{ .lanes = stage.moved_lanes, .elements = elements, .unknown_count = n }, @ptrCast(pointers.ptr), @ptrCast(pointers[n..].ptr), 0, elements.len);
    }

    /// Keeps what `elements` show, whose iterate, points and outputs lie in `pointers`, the last from column `outputs` on.
    fn keepAll(task: *const Task, comptime reads: Reads, elements: []const u32, pointers: []const [*]f64, outputs: usize) void {
        // `Made.keep` is unrolled over its lanes and rows at each of four widths.
        @setEvalBranchQuota(50_000);
        const made: Made = .{ .task = task, .iterate = pointers[0..rows], .point = pointers[rows..][0..rows], .outputs = pointers[outputs..] };
        switch (task.width.built()) {
            inline else => |lanes| {
                const W = comptime lanes.lanes();
                var at: usize = 0;
                while (at < elements.len) : (at += W) made.keep(W, reads, at, elements[at..][0..W]);
            },
        }
    }

    /// Writes the blocks of `elements` from their partials, their lines from their currents and charges at zero volts, and their row entries at `volts`.
    inline fn keepBlock(task: *const Task, comptime F: type, elements: *const [F.width]u32, now: budget.Partials(F.V), zero: *const [2][directions]F.V, volts: [directions]F.V) void {
        const stage = task.stage;
        const blocked = task.blocked.?;
        const lanes: usize = stage.lane_count;
        var weights: [F.width]f64 = undefined;
        inline for (&weights, elements) |*weight, element| weight.* = stage.expected_weights[element % lanes];
        const weight = F.load(&weights, 0);
        const block = blocks.of(F, now.g, now.c, weight);
        inline for (0..rows) |r| inline for (0..rows) |k| {
            if (blocked.entries(stage, blocked.column[r][k], 0)) |column| scatter(F, column[0..task.elements], elements, block[r][k]);
        };
        var line: [directions]F.V = undefined;
        inline for (&line, blocked.line_column, zero[0], zero[1]) |*at_zero, which, current, charge| {
            at_zero.* = current + weight * charge;
            if (blocked.entries(stage, which, 0)) |column| scatter(F, column[0..task.elements], elements, at_zero.*);
        }
        const slopes = [directions][directions]F.V{ block[0][0..directions].*, block[1][0..directions].*, block[2][0..directions].* };
        inline for (blocked.row_column, blocks.along(F, line, slopes, volts)) |which, entry| {
            if (blocked.entries(stage, which, 0)) |column| scatter(F, column[0..task.elements], elements, entry);
        }
    }

    fn take(into: [*]f64, column: []const f64, elements: []const u32) void {
        for (into[0..elements.len], elements) |*value, element| value.* = column[element];
    }
};

/// One pack evaluated: the iterate, the points it stands at and its outputs.
const Made = struct {
    task: *const Task,
    iterate: []const [*]f64,
    point: []const [*]f64,
    outputs: []const [*]f64,

    /// Learns from `elements`, which lie at `at ..` of the pack, and writes them back.
    inline fn keep(made: Made, comptime W: usize, comptime reads: Reads, at: usize, elements: *const [W]u32) void {
        const F = core.lanes.Lanes(f64, W);
        const task = made.task;
        const shape = task.shape;
        const shown = task.kept.shown[task.first..][0..task.elements];
        var volts: [rows]F.V = undefined;
        for (&volts, shape.unknown[0..rows]) |*value, unknown| value.* = F.load(made.point[unknown], at);
        var iterate: [directions]F.V = undefined;
        for (&iterate, shape.unknown[0..directions]) |*value, unknown| value.* = F.load(made.iterate[unknown], at) - F.load(made.iterate[shape.unknown[directions]], at);
        var known: budget.Known(F.V) = undefined;
        var move: [directions]F.V = undefined;
        var now: budget.Partials(F.V) = undefined;
        var before: budget.Partials(F.V) = undefined;
        var zero: [2][directions]F.V = undefined;
        for (0..directions) |k| {
            const here = volts[k] - volts[directions];
            move[k] = here - gathered(F, task.own(.of("at", k)), elements);
            scatter(F, task.own(.of("at", k)), elements, here);
            known.travelled[k] = gathered(F, task.own(.of("travelled", k)), elements);
            var held: [W]@Vector(2 * rows, f32) = undefined;
            inline for (&held, elements) |*of, element| of.* = shown[element][k];
            const lanes = turned(W, 2 * rows, held);
            inline for (0..rows) |r| {
                known.current[k][r] = @floatCast(@as(core.lanes.Lanes(f32, W).V, if (W == 1) lanes[r][0] else lanes[r]));
                known.charge[k][r] = @floatCast(@as(core.lanes.Lanes(f32, W).V, if (W == 1) lanes[rows + r][0] else lanes[rows + r]));
            }
        }
        for (0..directions) |r| {
            var current = made.output(F, shape.current[r], at);
            var charge = made.output(F, shape.charge[r], at);
            for (0..directions) |k| {
                const here = volts[k] - volts[directions];
                now.g[r][k] = made.output(F, shape.conductance[r][k], at);
                now.c[r][k] = made.output(F, shape.capacitance[r][k], at);
                before.g[r][k] = made.exchange(F, shape.conductance[r][k], elements, now.g[r][k]);
                before.c[r][k] = made.exchange(F, shape.capacitance[r][k], elements, now.c[r][k]);
                current -= now.g[r][k] * here;
                charge -= now.c[r][k] * here;
            }
            scatter(F, task.own(.of("current", r)), elements, current);
            scatter(F, task.own(.of("charge", r)), elements, charge);
            zero[0][r] = current;
            zero[1][r] = charge;
        }
        if (reads == .blocks) task.keepBlock(F, elements, now, &zero, iterate) else for (0..directions) |r| {
            if (task.cells(shape.current[r])) |column| scatter(F, column, elements, along(F, zero[0][r], now.g[r], iterate));
            if (task.cells(shape.charge[r])) |column| scatter(F, column, elements, along(F, zero[1][r], now.c[r], iterate));
        }
        const weight = budget.learn(F, task.rule, &known, move, volts, now, before);
        for (0..directions) |k| {
            scatter(F, task.own(.of("weight", k)), elements, weight[k]);
            scatter(F, task.own(.of("travelled", k)), elements, known.travelled[k]);
            var lanes: [2 * rows]@Vector(W, f32) = undefined;
            inline for (0..rows) |r| {
                lanes[r] = narrowed(W, known.current[k][r]);
                lanes[rows + r] = narrowed(W, known.charge[k][r]);
            }
            const held = turned(2 * rows, W, lanes);
            inline for (elements, held) |element, of| shown[element][k] = of;
        }
    }

    /// Output `output` of elements `at ..`; zero for one the card makes zero.
    inline fn output(made: Made, comptime F: type, which: u8, at: usize) F.V {
        return if (which == Shape.absent) F.splat(0) else F.load(made.outputs[which], at);
    }

    /// The staged partial `which` of `elements` before, with `value` in its place.
    inline fn exchange(made: Made, comptime F: type, which: u8, elements: *const [F.width]u32, value: F.V) F.V {
        const column = made.task.cells(which) orelse return F.splat(0);
        const before = gathered(F, column, elements);
        scatter(F, column, elements, value);
        return before;
    }
};

/// Linearizes every batch that replays at the unknowns `x`, their previous
/// points in `stage.limited`: evaluates the elements the rule wakes and
/// stages every element's currents and charges at the iterate along its own
/// partials, or, told that a step reads the blocks, its row entries alone (`Stage.cells_behind`). `stage.limited` then holds each element's point, the limiter's
/// of an evaluated one, else the iterate, and `stage.moved_lanes` the lanes a
/// limiter moved one in. Returns how many were evaluated. Allocates nothing.
/// The staged bytes do not depend on the worker count, nor on `width`.
/// Asserts that the rule is set.
pub fn linearize(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width) u64 {
    const kept = &stage.kept.?;
    assert(!stage.unlimited);
    assert(x.len == @as(usize, layout.entry_count) * stage.lane_count);
    // A NaN is no weight, and equals none.
    const told = std.mem.eql(f64, stage.expected_weights, stage.expected_weights);
    const reforms = told and !std.mem.eql(f64, stage.expected_weights, stage.block_weights);
    const pass: Pass = .{ .kept = kept, .circuit = circuit, .layout = layout, .stage = stage, .plane = x, .width = width, .told = told, .reforms = reforms };
    pool.run(@intCast(kept.blocks.len), &pass, Pass.look);
    pool.run(kept.collect(stage.lane_count), &pass, Pass.evaluate);
    stage.cells_behind = told;
    // Not told, the blocks of those evaluated are behind.
    if (told) @memcpy(stage.block_weights, stage.expected_weights) else @memset(stage.block_weights, std.math.nan(f64));
    stage.history_stands = told;
    var count: u64 = 0;
    for (kept.found, 0..) |found, at| {
        kept.evaluations[at % kept.evaluations.len] += found;
        count += found;
    }
    return count;
}

/// Whether replay takes `batch`, one with inner nodes where they left the matrix; one of another model is evaluated whole.
pub fn canReplay(batch: Batch) bool {
    const shape = Shape.of(batch) orelse return false;
    return shape.judged(batch);
}

/// Moves the staged charges of every batch that replays to the point `step`
/// away from the iterate its columns hold, a displacement of the unknowns
/// laid out as `linearize`'s `x`, and the columns with them: each element's
/// charges read off its own line there, whose reference stays. Allocates nothing.
pub fn moveCharges(circuit: *const Circuit, layout: Layout, stage: *Stage, step: []const f64, pool: *exec.Pool, width: exec.Width) void {
    const kept = &stage.kept.?;
    assert(step.len == @as(usize, layout.entry_count) * stage.lane_count);
    pool.run(@intCast(kept.blocks.len), &(Pass{ .kept = kept, .circuit = circuit, .layout = layout, .stage = stage, .plane = step, .width = width }), Pass.moveCharges);
}

// ---- private ----

/// What a line gives `volts` along its `slopes` from `zero`.
inline fn along(comptime F: type, zero: F.V, slopes: [directions]F.V, volts: [directions]F.V) F.V {
    var sum = zero;
    for (slopes, volts) |slope, volt| sum += slope * volt;
    return sum;
}

inline fn narrowed(comptime W: usize, values: core.lanes.Lanes(f64, W).V) @Vector(W, f32) {
    const single: core.lanes.Lanes(f32, W).V = @floatCast(values);
    return if (W == 1) @splat(single) else single;
}

/// The values of `column` at `elements`, one a lane.
inline fn gathered(comptime F: type, column: []const f64, elements: *const [F.width]u32) F.V {
    var values: [F.width]f64 = undefined;
    inline for (&values, elements) |*value, element| value.* = column[element];
    return F.load(&values, 0);
}

inline fn scatter(comptime F: type, column: []f64, elements: *const [F.width]u32, values: F.V) void {
    inline for (elements, 0..) |element, lane| column[element] = F.lane(values, lane);
}

