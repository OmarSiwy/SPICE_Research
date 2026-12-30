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
//! A batch replays when the rule has been judged for its model: BSIM4 or
//! BSIM-CMG as a kernel, four terminals, the source its reference, and no
//! memory from step to step. Any other batch is evaluated whole, as without replay. One with inner nodes replays where
//! they left the matrix, as the four-terminal device it is then (`closed_replay.zig`).
//! Cites: docs/DECISIONS.md RB1 to RB4; the testbed's `ideas/a-timed.cpp`
//! (`test`, `evaluate`, `learn`); docs/research/verdicts/10c, `r5-eval-freeze`
//! (packing: 22 to 28 ns an element moved).
//!
//! Contents:
//! - `pub const Kept`: what replay keeps for one lane batch (`replayed.zig`).
//! - `pub const Volts`: the potentials of a block's elements.
//! - `pub fn canReplay(batch: Batch) bool`
//! - `pub noinline fn seedLimits(layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool) void`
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
const run = @import("run.zig");
const Shape = @import("kept_shape.zig").Shape;
const state = @import("replayed.zig");
const budget = solver.nonlinear.budget;
const blocks = @import("blocks.zig");
const inner = @import("inner.zig");
const Four = inner.Four;
const Transistors = @import("closed_replay.zig").Transistors;
const sides_max = @import("kept_shape.zig").sides_max;
const nodes_max = @import("kept_shape.zig").nodes_max;
const Elements = @import("made.zig").Elements;
const Made = @import("made.zig").Made;
const Reads = @import("made.zig").Reads;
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
const Awake = state.Awake;

/// What replay keeps for one lane batch.
pub const Kept = state.Kept;

/// The potentials of a block's elements, a column an unknown of theirs: the worker's own, 8 KB of them for four terminals.
pub const Volts = [rows + nodes_max][block_len]f64;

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
            .plane = pass.plane,
            .entries = pass.layout.entries[offsets.first_unknown..],
            .stage = pass.stage,
            .width = pass.layout.widthOf(index, pass.width),
            .reforms = pass.reforms,
        };
    }

    fn look(pass: *const Pass, index: u32, _: u32) void {
        const at = pass.kept.blocks[index];
        const task = pass.taskOf(at.batch);
        var volts: Volts align(64) = undefined;
        task.gather(at, &volts, .iterate);
        if (task.closed()) |own| if (pass.told and (pass.reforms or !pass.stage.history_stands)) own.form(at.from, at.end);
        const awake = &pass.kept.standing[index];
        awake.* = task.awakeOf(&volts, at.from, at.end, pass.told);
        const lanes = pass.stage.lane_count;
        const found = pass.kept.found[index * lanes ..][0..lanes];
        @memset(found, 0);
        for (awake, 0..) |which, k| if (lanes == 1) {
            found[0] += @popCount(which);
        } else for (0..pack) |next| {
            found[(at.from + pack * k + next) % lanes] += @intCast(which >> @intCast(next) & 1);
        };
        // Where all are awake, their evaluation writes all of it.
        if (!std.mem.allEqual(u64, awake, std.math.maxInt(u64))) task.carryAsleep(if (pass.told) .blocks else .partials, &volts, at.from, at.end);
        pass.kept.list(index);
    }

    fn evaluate(pass: *const Pass, index: u32, worker: u32) void {
        const at = pass.kept.packs[index];
        const task = pass.taskOf(at.batch);
        // Whole vectors: the last one filled with copies of the last element, which is computed alone all the same.
        var elements: [pack]u32 = undefined;
        const count = at.end - at.from;
        // Unlike cards go by fours at any width (`kernel.mixture`).
        const is_mixed = run.partsOf(task.batch, &pass.stage.staged[at.batch], task.width, pass.stage.lane_count).len < task.batch.parts.len;
        const padded = std.mem.alignForward(usize, count, if (is_mixed) kernel.mixture.width else @max(4, task.width.lanes()));
        if (at.whole) {
            for (&elements, at.from..) |*element, own| element.* = @intCast(own);
        } else {
            @memcpy(elements[0..count], pass.kept.awake[task.first + at.from ..][0..count]);
            @memset(elements[count..padded], elements[count - 1]);
        }
        const listed: Elements = .{ .at = elements[0..padded], .whole = at.whole };
        // Compiled apart, so that where no assembly reads blocks no transistor pays for them.
        if (pass.told) task.evaluate(.blocks, listed, worker) else task.evaluate(.partials, listed, worker);
    }

    fn moveCharges(pass: *const Pass, index: u32, _: u32) void {
        const at = pass.kept.blocks[index];
        const task = pass.taskOf(at.batch);
        var volts: Volts align(64) = undefined;
        task.gather(at, &volts, .moved);
        if (task.closed()) |own| own.charges(&volts, at.from, at.end) else task.carry(&volts, at.from, at.end, .charges);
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
    /// The pass's plane, and which of its entries each instance reads, a column an unknown.
    plane: []const f64,
    entries: []const u32,
    stage: *Stage,
    width: exec.Width,
    reforms: bool,

    /// The potentials of block `at`: the plane's, the iterate, or that plus the plane, a step from the last iterate.
    fn gather(task: *const Task, at: Block, volts: *Volts, comptime how: enum { iterate, moved }) void {
        const lanes: usize = task.stage.lane_count;
        const count = at.end - at.from;
        for (volts[0..rows], 0..) |*column, terminal| {
            const tape = task.entries[terminal * task.offsets.instance_count ..][0..task.offsets.instance_count];
            // By fours where they lie side by side: half the instructions of one after the other.
            const fours = if (lanes == 1) std.mem.alignBackward(usize, count, 4) else 0;
            var next: usize = 0;
            while (next < fours) : (next += 4) {
                const read = inner.gathered(task.plane, tape[at.from + next ..][0..4]);
                column[next..][0..4].* = if (how == .iterate) read else inner.gathered(task.kept.last, tape[at.from + next ..][0..4]) + read;
            }
            for (column[fours..count], at.from + fours..) |*value, element| {
                const entry = task.entryOf(terminal, element);
                value.* = if (how == .iterate) task.plane[entry] else task.kept.last[entry] + task.plane[entry];
            }
        }
        for (volts[rows..][0..task.shape.node_count], rows..) |*column, node| {
            // The batch's own, one instance after the other.
            const first = task.entryOf(node, 0) + at.from;
            @memcpy(column[0..count], task.plane[first..][0..count]);
            if (how == .moved) for (column[0..count], task.kept.last[first..][0..count]) |*value, before| {
                value.* += before;
            };
        }
    }

    /// The entry of the plane that unknown `at` of element `element` is.
    inline fn entryOf(task: *const Task, at: usize, element: usize) usize {
        const lanes: usize = task.stage.lane_count;
        const tape = task.entries[at * task.offsets.instance_count ..];
        return if (lanes == 1) tape[element] else core.lanes.laneIndex(tape[element / lanes], element % lanes, lanes);
    }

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

    /// Which of the elements `from .. end` must be evaluated: of a batch closed over its inner nodes all where no step was `told`, whose
    /// past their inner nodes stand by.
    fn awakeOf(task: *const Task, volts: *const Volts, from: usize, end: usize, told: bool) Awake {
        var awake: Awake = @splat(0);
        if (task.shape.node_count > 0 and !told) {
            for (0..end - from) |at| awake[at / pack] |= @as(u64, 1) << @intCast(at % pack);
        } else switch (task.width.built()) {
            inline else => |width| task.testAt(comptime width.lanes(), volts, from, end, &awake),
        }
        return awake;
    }

    /// Elements `from .. end` along their own partials to the iterate `volts`.
    fn carryAsleep(task: *const Task, reads: Reads, volts: *const Volts, from: usize, end: usize) void {
        if (reads == .blocks) {
            if (task.closed()) |transistors| transistors.alongRows(volts, from, end) else task.carryRows(volts, from, end);
        } else if (task.closed() == null) task.carry(volts, from, end, .all);
    }

    /// Sets the bits of the elements `from .. end` that must be evaluated.
    fn testAt(task: *const Task, comptime W: usize, volts: *const Volts, from: usize, end: usize, awake: *Awake) void {
        comptime assert(pack % W == 0);
        var iterate: [rows][]const f64 = undefined;
        for (&iterate, task.shape.unknown[0..rows]) |*column, at| column.* = &volts[at];
        const lag: ?[]const f64 = if (task.shape.node_count > 0) task.own(.lag) else null;
        var held: [3][directions][]const f64 = undefined;
        inline for (.{ "at", "weight", "travelled" }, &held) |name, *columns| for (columns, 0..) |*column, k| {
            column.* = task.own(.of(name, k));
        };
        var element = from;
        while (element + W <= end) : (element += W) task.testLanes(W, element, iterate, held, lag, from, awake);
        while (element < end) : (element += 1) task.testLanes(1, element, iterate, held, lag, from, awake);
    }

    inline fn testLanes(task: *const Task, comptime W: usize, element: usize, iterate: [rows][]const f64, held: [3][directions][]const f64, lag: ?[]const f64, from: usize, into: *Awake) void {
        const F = core.lanes.Lanes(f64, W);
        const reference = F.load(iterate[directions], element - from);
        var move: [directions]F.V = undefined;
        var weight: [directions]F.V = undefined;
        var travelled: [directions]F.V = undefined;
        var crossed: F.Mask = F.none;
        inline for (0..directions) |k| {
            const now = F.load(iterate[k], element - from) - reference;
            const at = F.load(held[0][k], element);
            move[k] = now - at;
            // What an inner node does beside following the terminals may enter along any of them.
            if (lag) |column| move[k] = @abs(move[k]) + F.load(column, element);
            weight[k] = F.load(held[1][k], element);
            travelled[k] = F.load(held[2][k], element);
            // The drain, a MOS model's first terminal: at the source's voltage the two change roles.
            if (k == 0) crossed = F.cmp(.neq, F.select(F.cmp(.gte, now, F.splat(0)), F.splat(1), F.splat(0)), F.select(F.cmp(.gte, at, F.splat(0)), F.splat(1), F.splat(0)));
        }
        const awake = budget.awake(F, task.rule, move, crossed, weight, travelled);
        const bits: @Int(.unsigned, W) = if (W == 1) @intFromBool(awake) else awake;
        into[(element - from) / pack] |= @as(u64, bits) << @intCast((element - from) % pack);
    }

    /// The currents and charges of elements `from .. end` at `potentials`, along each element's own partials; with `.charges` those alone.
    fn carry(task: *const Task, potentials: *const Volts, from: usize, end: usize, comptime what: enum { all, charges }) void {
        var volts: [directions][block_len]f64 = undefined;
        const reference = &potentials[task.shape.unknown[directions]];
        for (&volts, task.shape.unknown[0..directions]) |*column, at| {
            // Whole vectors, past the end too: a block's columns are as long.
            for (0..@divCeil(end - from, 4)) |four| Four.store(column, 4 * four, Four.load(&potentials[at], 4 * four) - Four.load(reference, 4 * four));
        }
        for (0..directions) |r| {
            if (what == .all) task.carryRow(from, end, &volts, task.shape.current[r], .of("current", r), task.shape.conductance[r][0..directions].*);
            task.carryRow(from, end, &volts, task.shape.charge[r], .of("charge", r), task.shape.capacitance[r][0..directions].*);
        }
    }

    /// The row entries of elements `from .. end` at the iterate `volts`, off each one's block and line. The staged currents and charges stay behind: nobody reads them before `moveCharges` writes the charges.
    fn carryRows(task: *const Task, volts: *const Volts, from: usize, end: usize) void {
        const stage = task.stage;
        const blocked = task.blocked.?;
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
        for (&at, task.shape.unknown[0..rows]) |*column, unknown_| column.* = &volts[unknown_];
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

    /// Limits and evaluates `elements` in the columns
    /// of `worker`; keeps what they show, their partials and the lines of
    /// their currents and charges, and what the assembly reads of them at the
    /// iterate; makes their points where they were evaluated and sets the lanes a limiter moved one in.
    fn evaluate(task: *const Task, comptime reads: Reads, elements: Elements, worker: u32) void {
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
        const made = &kept.made[worker];
        if (task.shape.node_count == 0) task.place(made, pointers, outputs);

        // The iterate, the previous point and the instance fields, copied together. Without a limiter the point is the iterate.
        const before = if (record.limits) kept.last else task.plane;
        for (0..n) |at| {
            var first: usize = 0;
            while (first < elements.at.len) : (first += 4) {
                var four: [4]u32 = undefined;
                inline for (&four, 0..) |*entry, k| entry.* = @intCast(task.entryOf(at, elements.at[first + k]));
                pointers[at][first..][0..4].* = inner.gathered(task.plane, &four);
                pointers[n + at][first..][0..4].* = inner.gathered(before, &four);
            }
        }
        if (kept.any_moved) for (elements.at, 0..) |element, k| if (kept.moved[1][(task.first + element) / 64] >> @intCast((task.first + element) % 64) & 1 != 0) {
            for (0..n) |at| pointers[n + at][k] = task.unknown(stage.limited, at)[element];
        };
        for (0..record.field_count) |field| elements.take(pointers[2 * n + field], stage.field(task.offsets, @intCast(field)));
        const staged = &stage.staged[task.offsets.batch];
        const parts = run.partsOf(task.batch, staged, task.width, stage.lane_count);
        var first: usize = 0;
        while (first < elements.at.len) {
            const part = if (parts.len == 1) &parts[0] else task.batch.partOf(@intCast(elements.at[first] / stage.lane_count));
            const past = (part.first + part.count) * stage.lane_count;
            // The elements ascend, so those of one card lie together.
            const end = if (elements.at[elements.at.len - 1] < past) elements.at.len else for (elements.at[first..], first..) |element, at| {
                if (element >= past) break at;
            } else unreachable;
            kernel.library.chunk(&.{
                .limit = if (record.limits) .{ .call = entries.limit, .inputs = @ptrCast(pointers.ptr), .outputs = pointers[n..].ptr } else null,
                .evaluate = .{ .call = entries.linearize, .inputs = @ptrCast(pointers[n..].ptr), .outputs = pointers[outputs..].ptr },
                .card = part.card.ptr,
                .mixed = run.mixedOf(staged, part, elements.at[0], if (elements.whole) null else elements.at.ptr, stage.lane_count),
                .count = end,
                .width = task.width,
                .outputs = record.linearize_count,
            }, first, end);
            first = end;
        }
        if (task.closed()) |transistors| transistors.keep(reads == .blocks, elements.at, pointers[0..n], pointers[n..][0..n], pointers[outputs..]) else task.keep(reads, elements, made);
        if (kernel.moved.mark(.{ .lanes = stage.moved_lanes, .elements = elements.at, .unknown_count = n }, @ptrCast(pointers.ptr), @ptrCast(pointers[n..].ptr), 0, elements.at.len)) {
            for (0..n) |at| elements.give(task.unknown(stage.limited, at), pointers[n + at]);
            for (elements.at) |element| _ = @atomicRmw(u64, &kept.moved[0][(task.first + element) / 64], .Or, @as(u64, 1) << @intCast((task.first + element) % 64), .monotonic);
        }
        // Not told, one closed over its inner nodes is closed again by the assembly (`inner.close`), at the iterate.
        if (reads == .partials and task.shape.node_count > 0) for (0..n) |at| elements.give(task.unknown(stage.unknowns, at), pointers[at]);
    }

    /// Makes the columns of `made` those that a library's calls read the iterate and the points from and write the outputs, from
    /// `outputs` on, into.
    fn place(task: *const Task, made: *Made, pointers: [][*]f64, outputs: usize) void {
        const shape = task.shape;
        for (shape.unknown[0..rows], &made.iterate, &made.point) |unknown_, *iterate, *point| {
            pointers[unknown_] = iterate;
            pointers[rows + unknown_] = point;
        }
        for ([2]*const [directions]u8{ shape.current[0..directions], shape.charge[0..directions] }, [2][]const [sides_max]u8{ shape.conductance[0..directions], shape.capacitance[0..directions] }, &made.value, &made.slope) |values, partials, *into, *slopes| {
            for (values, partials, into, slopes) |value, along_, *column, *columns| {
                if (value != Shape.absent) pointers[outputs + value] = column else @memset(column, 0);
                for (along_[0..directions], columns) |partial, *slope| {
                    if (partial != Shape.absent) pointers[outputs + partial] = slope else @memset(slope, 0);
                }
            }
        }
    }

    /// Learns from `elements`, whose evaluation is in `made`, and carries what they keep to the batch, a column after the other.
    fn keep(task: *const Task, comptime reads: Reads, elements: Elements, made: *Made) void {
        const shape = task.shape;
        for (0..directions) |k| {
            elements.take(&made.at[k], task.own(.of("at", k)));
            elements.take(&made.travelled[k], task.own(.of("travelled", k)));
        }
        for ([2][]const [sides_max]u8{ shape.conductance[0..directions], shape.capacitance[0..directions] }, &made.slope, &made.before) |partials, *slopes, *befores| {
            for (partials, slopes, befores) |along_, *columns, *old| for (along_[0..directions], columns, old) |partial, *slope, *before| {
                const staged = task.cells(partial) orelse {
                    @memset(before, 0);
                    continue;
                };
                elements.take(before, staged);
                elements.give(staged, slope);
            };
        }
        made.learn(reads, task.rule, task.stage.expected_weights, task.kept.shown[task.first..][0..task.elements], task.kept.grounded[task.first..][0..task.elements], elements.at);
        inline for (.{ "at", "weight", "travelled" }) |name| for (&@field(made, name), 0..) |*column, k| elements.give(task.own(.of(name, k)), column);
        inline for (.{ "current", "charge" }, 0..) |name, plane| for (0..directions) |r| {
            elements.give(task.own(.of(name, r)), &made.value[plane][r]);
            if (reads == .partials) if (task.cells(@field(shape, name)[r])) |staged| elements.give(staged, &made.staged[plane][r]);
        };
        if (reads == .partials) return;
        const blocked = task.blocked.?;
        for (&blocked.column, &made.block) |*columns, *of| for (columns, of) |which, *column| task.giveEntry(elements, which, column);
        for (blocked.line_column, &made.line) |which, *column| task.giveEntry(elements, which, column);
        for (blocked.row_column, &made.row) |which, *column| task.giveEntry(elements, which, column);
    }

    /// `values` into column `which` of the batch's blocks at `elements`, if there is one.
    fn giveEntry(task: *const Task, elements: Elements, which: u8, values: [*]const f64) void {
        if (task.blocked.?.entries(task.stage, which, 0)) |column| elements.give(column[0..task.elements], values);
    }
};

/// Linearizes every batch that replays at the unknowns `x`, their previous
/// points in `kept.last` and, of those a limiter moved, in `stage.limited`: evaluates the elements the rule wakes and
/// stages every element's currents and charges at the iterate along its own
/// partials, or, told that a step reads the blocks, its row entries alone (`Stage.cells_behind`). `stage.limited` then holds the point of those
/// it moved (`Kept.moved`), and `stage.moved_lanes` the lanes a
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
    std.mem.swap([]u64, &kept.moved[0], &kept.moved[1]);
    @memset(kept.moved[0], 0);
    kept.any_moved = !std.mem.allEqual(u64, kept.moved[1], 0);
    pool.run(@intCast(kept.blocks.len), &pass, Pass.look);
    pool.run(kept.collect(), &pass, Pass.evaluate);
    exec.copy(pool, x, kept.last);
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

/// Makes `x` the previous point of every element that replays, and of every other batch.
pub noinline fn seedLimits(layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool) void {
    const kept = &stage.kept.?;
    exec.copy(pool, x, kept.last);
    @memset(kept.moved[0], 0);
    for (layout.offsets, 0..) |offsets, index| if (!kept.replays(index)) {
        const end = if (index + 1 < layout.offsets.len) layout.offsets[index + 1].first_unknown else layout.entries.len;
        kernel.gather.run(pool, x, stage.lane_count, layout.entries[offsets.first_unknown..end], stage.limited[offsets.first_unknown * stage.lane_count .. end * stage.lane_count]);
    };
}

/// Moves the staged charges of every batch that replays to the point `step`
/// away from the iterate of the last `linearize`, a displacement of the unknowns
/// laid out as `linearize`'s `x`: each element's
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
