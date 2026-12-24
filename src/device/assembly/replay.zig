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
//! to step. Any other batch is evaluated whole, as without replay. One with
//! nodes inside replays where they leave the matrix (`inner.zig`): the rule reads the partials its terminals
//! show, a sleeping one's inner nodes follow from its terminals along its own line, exactly, and what they do beside that,
//! as their charges' past moves, counts as a move of every terminal.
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
const inner = @import("inner.zig");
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
const Quantity = state.Quantity;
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
    /// Whether the assembly reads blocks, at the weights the stage expects, and whether those have moved.
    told: bool = false,
    reforms: bool = false,

    fn taskOf(pass: *const Pass, index: usize) Task {
        const offsets = pass.layout.offsets[index];
        const blocked = if (pass.told and pass.layout.blocked_of[index] < pass.layout.blocked.len) &pass.layout.blocked[pass.layout.blocked_of[index]] else null;
        return .{
            .kept = pass.kept,
            .shape = &pass.kept.shapes[index],
            .blocked = blocked,
            .rule = pass.kept.rule.?,
            .first = pass.kept.first[index],
            .elements = @as(usize, offsets.instance_count) * pass.stage.lane_count,
            .batch = pass.circuit.batches[index],
            .offsets = offsets,
            .stage = pass.stage,
            .width = pass.layout.widthOf(index, pass.width),
            .reforms = pass.reforms or (blocked != null and blocked.?.shape.node_count > 0 and !pass.stage.history_stands),
        };
    }

    fn look(pass: *const Pass, index: u32, _: u32) void {
        const at = pass.kept.blocks[index];
        const task = pass.taskOf(at.batch);
        const found = pass.kept.found[index * pass.stage.lane_count ..][0..pass.stage.lane_count];
        switch (task.shape.node_count) {
            inline 0...nodes_max => |nodes| {
                pass.gather(nodes, &task, at, .set);
                if (task.reforms) task.reform(nodes, at.from, at.end);
                const awake = task.awakeOf(nodes, at.from, at.end);
                @memset(found, 0);
                if (found.len == 1) found[0] = @intCast(awake.len) else for (awake) |element| found[element % found.len] += 1;
                task.carryAsleep(nodes, at.from, at.end, awake);
            },
            else => unreachable,
        }
    }

    fn evaluate(pass: *const Pass, index: u32, worker: u32) void {
        const at = pass.kept.packs[index];
        const task = pass.taskOf(at.batch);
        // Whole vectors: the last one filled with copies of the last element, which is computed alone all the same.
        var elements: [pack]u32 = undefined;
        const count = at.end - at.from;
        const padded = std.mem.alignForward(usize, count, task.width.lanes());
        @memcpy(elements[0..count], pass.kept.awake[task.first + at.from ..][0..count]);
        @memset(elements[count..padded], elements[count - 1]);
        switch (task.shape.node_count) {
            // Compiled apart, so that where no assembly reads blocks no transistor pays for them.
            inline 0...nodes_max => |nodes| if (task.blocked != null) task.evaluate(nodes, .blocks, elements[0..padded], worker) else task.evaluate(nodes, .partials, elements[0..padded], worker),
            else => unreachable,
        }
    }

    fn moveCharges(pass: *const Pass, index: u32, _: u32) void {
        const at = pass.kept.blocks[index];
        const task = pass.taskOf(at.batch);
        switch (task.shape.node_count) {
            inline 0...nodes_max => |nodes| {
                pass.gather(nodes, &task, at, .add);
                task.carry(nodes, at.from, at.end, .charges);
            },
            else => unreachable,
        }
    }

    /// The plane at the unknowns of the block's elements, into their gathered iterate or onto it.
    fn gather(pass: *const Pass, comptime nodes: usize, task: *const Task, at: Block, comptime how: enum { set, add }) void {
        const lanes: usize = pass.stage.lane_count;
        for (0..rows + nodes) |unknown| {
            const tape = pass.layout.entries[task.offsets.first_unknown + unknown * task.offsets.instance_count ..][0..task.offsets.instance_count];
            const column = task.unknown(pass.stage.unknowns, unknown)[at.from..at.end];
            if (unknown >= rows) {
                // The batch's own, one instance after the other.
                const own = pass.plane[tape[0] * lanes ..][at.from..at.end];
                if (how == .set) @memcpy(column, own) else for (column, own) |*value, read| value.* += read;
            } else for (column, at.from..) |*value, element| {
                const read = pass.plane[if (lanes == 1) tape[element] else core.lanes.laneIndex(tape[element / lanes], element % lanes, lanes)];
                value.* = if (how == .set) read else value.* + read;
            }
        }
    }
};

/// One batch of a pass.
const Task = struct {
    kept: *Kept,
    shape: *const Shape,
    /// Its blocks; null where the next assembly reads its partials.
    blocked: ?*const blocks.Blocked,
    rule: budget.Rule,
    /// Where the batch's elements start among those of all, and how many they are.
    first: usize,
    elements: usize,
    batch: Batch,
    offsets: Offsets,
    stage: *Stage,
    width: exec.Width,
    /// Whether every element's block or line is to be formed anew.
    reforms: bool,

    /// The batch's column `k` of a kept quantity.
    fn own(task: Task, of: Quantity, k: usize) []f64 {
        return task.kept.column(task.offsets.batch, task.elements, of, k);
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

    /// The elements `from .. end` that must be evaluated, ascending.
    fn awakeOf(task: *const Task, comptime nodes: usize, from: usize, end: usize) []u32 {
        const awake = task.kept.awake[task.first + from ..][0 .. end - from];
        return awake[0..switch (task.width.built()) {
            inline else => |width| task.testAt(comptime width.lanes(), nodes, from, end, awake),
        }];
    }

    /// Elements `from .. end` along their own partials to the iterate. The `awake` ones keep their last point, which a limiter reads.
    fn carryAsleep(task: *const Task, comptime nodes: usize, from: usize, end: usize, awake: []const u32) void {
        var last: [block_len][rows + nodes]f64 = undefined;
        for (0..rows + nodes) |at| {
            const points = task.unknown(task.stage.limited, at);
            for (last[0..awake.len], awake) |*point, element| point[at] = points[element];
        }
        if (task.blocked) |blocked| task.carryRows(nodes, blocked, from, end) else task.carry(nodes, from, end, .all);
        for (0..rows + nodes) |at| {
            const points = task.unknown(task.stage.limited, at);
            for (last[0..awake.len], awake) |point, element| points[element] = point[at];
        }
    }

    /// Writes the elements `from .. end` that must be evaluated into `out`, ascending, and returns how many.
    fn testAt(task: *const Task, comptime W: usize, comptime nodes: usize, from: usize, end: usize, out: []u32) u32 {
        // Its line not at hand, its inner nodes may be anywhere.
        if (nodes > 0 and task.blocked == null) {
            for (out, from..) |*element, at| element.* = @intCast(at);
            return @intCast(end - from);
        }
        const lag: []const f64 = if (nodes > 0) task.own(.lag, 0) else &.{};
        var iterate: [directions][]const f64 = undefined;
        for (&iterate, task.shape.unknown[0..directions]) |*column, at| column.* = task.unknown(task.stage.unknowns, at);
        const reference = task.unknown(task.stage.unknowns, task.shape.reference);
        var held: [3][directions][]const f64 = undefined;
        inline for (.{ .at, .weight, .travelled }, &held) |quantity, *columns| for (columns, 0..) |*column, k| {
            column.* = task.own(quantity, k);
        };
        var count: u32 = 0;
        var element = from;
        while (element + W <= end) : (element += W) count = task.testLanes(W, element, iterate, reference, held, lag, out, count);
        while (element < end) : (element += 1) count = task.testLanes(1, element, iterate, reference, held, lag, out, count);
        return count;
    }

    inline fn testLanes(task: *const Task, comptime W: usize, element: usize, iterate: [directions][]const f64, reference: []const f64, held: [3][directions][]const f64, lag: []const f64, out: []u32, before: u32) u32 {
        const F = core.lanes.Lanes(f64, W);
        const base = F.load(reference, element);
        var move: [directions]F.V = undefined;
        var weight: [directions]F.V = undefined;
        var travelled: [directions]F.V = undefined;
        var crossed: F.Mask = F.none;
        for (0..directions) |k| {
            const now = F.load(iterate[k], element) - base;
            const at = F.load(held[0][k], element);
            move[k] = now - at;
            // What an inner node does beside following the terminals may enter along any of them.
            if (lag.len > 0) move[k] = @abs(move[k]) + F.load(lag, element);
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
    fn carry(task: *const Task, comptime nodes: usize, from: usize, end: usize, comptime what: enum { all, charges }) void {
        const sides = directions + nodes;
        if (what == .all) for (0..rows + nodes) |at| @memcpy(task.unknown(task.stage.limited, at)[from..end], task.unknown(task.stage.unknowns, at)[from..end]);
        var volts: [sides][block_len]f64 = undefined;
        const reference = task.unknown(task.stage.unknowns, task.shape.reference)[from..end];
        for (&volts, task.shape.unknown[0..sides]) |*column, at| {
            for (column[0..reference.len], task.unknown(task.stage.unknowns, at)[from..end], reference) |*volt, value, base| volt.* = value - base;
        }
        for (0..sides) |r| {
            if (what == .all) task.carryRow(sides, from, end, &volts, task.shape.current[r], .current, r, task.shape.conductance[r][0..sides]);
            task.carryRow(sides, from, end, &volts, task.shape.charge[r], .charge, r, task.shape.capacitance[r][0..sides]);
        }
    }

    /// The row entries of elements `from .. end` at the iterate, off each one's block and line, and the iterate as
    /// its point. The staged currents and charges stay behind: nobody reads them before `moveCharges` writes the charges.
    fn carryRows(task: *const Task, comptime nodes: usize, blocked: *const blocks.Blocked, from: usize, end: usize) void {
        const stage = task.stage;
        for (0..rows + nodes) |at| @memcpy(task.unknown(stage.limited, at)[from..end], task.unknown(stage.unknowns, at)[from..end]);
        var at: [rows][*]const f64 = undefined;
        for (at[0..directions], task.shape.unknown[0..directions]) |*column, unknown_| column.* = task.unknown(stage.unknowns, unknown_)[from..].ptr;
        at[directions] = task.unknown(stage.unknowns, task.shape.reference)[from..].ptr;
        blocks.formRowsAlong(stage, blocked, &at, from, end, task.width);
    }

    /// Forms the blocks, the lines and what gives the inner nodes of elements `from .. end` anew, at the weights and with the past the stage expects.
    fn reform(task: *const Task, comptime nodes: usize, from: usize, end: usize) void {
        const blocked = task.blocked orelse return;
        var kept: inner.Kept = .{ .zero = @splat(@splat(&.{})), .at = @splat(&.{}), .lag = &.{} };
        for (0..directions + nodes) |r| {
            kept.zero[0][r] = task.own(.current, r);
            kept.zero[1][r] = task.own(.charge, r);
            kept.at[r] = task.own(.at, r);
        }
        if (nodes > 0) {
            kept.lag = task.own(.lag, 0);
            return inner.formRange(task.stage, blocked, &kept, from, end, task.width);
        }
        blocks.formRange(task.stage, blocked, from, end, task.stage.expected_weights, task.width);
        blocks.formLines(task.stage, blocked, &.{ kept.zero[0][0..directions].*, kept.zero[1][0..directions].* }, from, end, task.stage.expected_weights);
    }

    fn carryRow(task: *const Task, comptime sides: usize, from: usize, end: usize, volts: *const [sides][block_len]f64, output: u8, base: Quantity, row: usize, partials: *const [sides]u8) void {
        const out = (task.cells(output) orelse return)[from..end];
        const still: [block_len]f64 = @splat(0);
        var columns: [sides][]const f64 = undefined;
        for (&columns, partials) |*column, partial| column.* = if (task.cells(partial)) |cell| cell[from..end] else still[0..out.len];
        const zero = task.own(base, row)[from..end];
        switch (task.width.built()) {
            inline else => |width| {
                const W = comptime width.lanes();
                var at: usize = 0;
                while (at + W <= out.len) : (at += W) carryLanes(W, sides, at, out, zero, columns, volts);
                while (at < out.len) : (at += 1) carryLanes(1, sides, at, out, zero, columns, volts);
            },
        }
    }

    inline fn carryLanes(comptime W: usize, comptime sides: usize, at: usize, out: []f64, zero: []const f64, partials: [sides][]const f64, volts: *const [sides][block_len]f64) void {
        const F = core.lanes.Lanes(f64, W);
        var slopes: [sides]F.V = undefined;
        var moved: [sides]F.V = undefined;
        for (&slopes, &moved, partials, volts) |*slope, *move, partial, *volt| {
            slope.* = F.load(partial, at);
            move.* = F.load(volt, at);
        }
        F.store(out, at, along(F, sides, F.load(zero, at), slopes, moved));
    }

    /// Limits and evaluates `elements`, whole vectors of them, in the columns
    /// of `worker`; keeps what they show, their partials and the lines of
    /// their currents and charges, and what the assembly reads of them at the
    /// iterate; makes their points where they were evaluated and sets the lanes a limiter moved one in.
    fn evaluate(task: *const Task, comptime nodes: usize, comptime reads: Reads, elements: []const u32, worker: u32) void {
        // `Made.keep` is unrolled over its lanes and rows at each of four widths.
        @setEvalBranchQuota(1_000_000);
        const n = rows + nodes;
        const kept = task.kept;
        const stage = task.stage;
        const kind = device.kindOf(task.batch);
        const record = device.layoutOf(kind);
        const entries = device.entriesOf(kind);
        const outputs = 2 * n + record.field_count;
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
        const made: Made(nodes) = .{ .task = task, .iterate = pointers[0..n], .point = pointers[n..][0..n], .outputs = pointers[outputs..] };
        switch (task.width.built()) {
            inline else => |lanes| {
                const W = comptime lanes.lanes();
                var at: usize = 0;
                while (at < elements.len) : (at += W) made.keep(W, reads, at, elements[at..][0..W]);
            },
        }
        for (0..n) |at| {
            const points = task.unknown(stage.limited, at);
            for (elements, pointers[n + at]) |element, volts| points[element] = volts;
        }
        kernel.moved.mark(.{ .lanes = stage.moved_lanes, .elements = elements, .unknown_count = n }, @ptrCast(pointers.ptr), @ptrCast(pointers[n..].ptr), 0, elements.len);
    }

    /// Writes the blocks of `elements` from their partials, their lines from their currents and charges at zero volts, and their row entries at `volts`;
    /// `stood` are the potentials they were evaluated at.
    inline fn keepBlock(task: *const Task, comptime F: type, comptime nodes: usize, elements: *const [F.width]u32, g: *const [directions + nodes][directions + nodes]F.V, c: *const [directions + nodes][directions + nodes]F.V, zero: *const [2][directions + nodes]F.V, stood: [directions + nodes]F.V, volts: [directions]F.V) void {
        const sides = directions + nodes;
        const stage = task.stage;
        const blocked = task.blocked.?;
        const lanes: usize = stage.lane_count;
        var weights: [F.width]f64 = undefined;
        inline for (&weights, elements) |*weight, element| weight.* = stage.expected_weights[element % lanes];
        const weight = F.load(&weights, 0);
        var line: [sides]F.V = undefined;
        inline for (&line, zero[0], zero[1]) |*at_zero, current, charge| at_zero.* = current + weight * charge;
        var past = F.splat(0);
        const closed: inner.Closed(F.V, nodes) = if (nodes == 0) .{ .block = blocks.of(F, g.*, c.*, weight), .row = line, .past = past, .step = .{}, .slopes = .{} } else solved: {
            var whole: [sides][sides]F.V = undefined;
            inline for (0..sides) |r| inline for (0..sides) |k| {
                whole[r][k] = g[r][k] + weight * c[r][k];
            };
            inline for (0..nodes) |node| {
                const before = gathered(F, stage.expected_history[(blocked.first_node + node * blocked.instance_count) * lanes ..][0..task.elements], elements);
                line[directions + node] += before;
                past += before;
            }
            break :solved inner.solved(F, nodes, &whole, &line, past);
        };
        inline for (0..rows) |r| inline for (0..rows) |k| task.put(F, blocked.column[r][k], elements, closed.block[r][k]);
        inline for (blocked.line_column[0..directions], closed.row) |which, at_zero| task.put(F, which, elements, at_zero);
        const slopes = [directions][directions]F.V{ closed.block[0][0..directions].*, closed.block[1][0..directions].*, closed.block[2][0..directions].* };
        var entries = blocks.along(F, closed.row, slopes, volts);
        if (nodes > 0) {
            entries[directions] += past;
            scatter(F, task.own(.lag, 0), elements, closed.lag(F, stood));
            task.put(F, blocked.line_column[directions], elements, past);
            inline for (0..nodes) |node| {
                task.put(F, @intCast(blocked.node_column + node), elements, closed.step[node]);
                inline for (0..directions) |k| task.put(F, @intCast(blocked.node_column + nodes + directions * node + k), elements, closed.slopes[node][k]);
            }
        }
        inline for (blocked.row_column, entries) |which, entry| task.put(F, which, elements, entry);
    }

    /// Writes column `which` of the blocks of `elements`, unless it is absent.
    inline fn put(task: *const Task, comptime F: type, which: u8, elements: *const [F.width]u32, values: F.V) void {
        if (task.blocked.?.entries(task.stage, which, 0)) |column| scatter(F, column[0..task.elements], elements, values);
    }

    fn take(into: [*]f64, column: []const f64, elements: []const u32) void {
        for (into[0..elements.len], elements) |*value, element| value.* = column[element];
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

/// Whether replay takes `batch`; one of another model is evaluated whole.
pub fn canReplay(batch: Batch) bool {
    return Shape.of(batch) != null and Shape.judged(batch);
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

/// One pack evaluated: the iterate, the points it stands at and its outputs.
fn Made(comptime nodes: usize) type {
    return struct {
        task: *const Task,
        iterate: []const [*]f64,
        point: []const [*]f64,
        outputs: []const [*]f64,

        const sides = directions + nodes;

        /// Learns from `elements`, which lie at `at ..` of the pack, and writes them back.
        inline fn keep(made: @This(), comptime W: usize, comptime reads: Reads, at: usize, elements: *const [W]u32) void {
            const F = core.lanes.Lanes(f64, W);
            const task = made.task;
            const shape = task.shape;
            const shown = task.kept.shown[task.first..][0..task.elements];
            // The potentials of its terminals, the reference's last, and of all sides against it.
            var volts: [rows]F.V = undefined;
            for (volts[0..directions], shape.unknown[0..directions]) |*value, unknown| value.* = F.load(made.point[unknown], at);
            volts[directions] = F.load(made.point[shape.reference], at);
            var stood: [sides]F.V = undefined;
            for (&stood, shape.unknown[0..sides]) |*value, unknown| value.* = F.load(made.point[unknown], at) - volts[directions];
            var iterate: [sides]F.V = undefined;
            for (&iterate, shape.unknown[0..sides]) |*value, unknown| value.* = F.load(made.iterate[unknown], at) - F.load(made.iterate[shape.reference], at);
            var known: budget.Known(F.V) = undefined;
            var move: [directions]F.V = undefined;
            // Its partials now and before, row by side: the conductances, then the capacitances.
            var now: [2][sides][sides]F.V = undefined;
            var before: [2][sides][sides]F.V = undefined;
            var zero: [2][sides]F.V = undefined;
            for (0..directions) |k| {
                move[k] = stood[k] - gathered(F, task.own(.at, k), elements);
                known.travelled[k] = gathered(F, task.own(.travelled, k), elements);
                var held: [W]@Vector(2 * rows, f32) = undefined;
                inline for (&held, elements) |*of, element| of.* = shown[element][k];
                const lanes = turned(W, 2 * rows, held);
                inline for (0..rows) |r| {
                    known.current[k][r] = @floatCast(@as(core.lanes.Lanes(f32, W).V, if (W == 1) lanes[r][0] else lanes[r]));
                    known.charge[k][r] = @floatCast(@as(core.lanes.Lanes(f32, W).V, if (W == 1) lanes[rows + r][0] else lanes[rows + r]));
                }
            }
            for (0..sides) |k| scatter(F, task.own(.at, k), elements, stood[k]);
            for (0..sides) |r| {
                var current = made.output(F, shape.current[r], at);
                var charge = made.output(F, shape.charge[r], at);
                for (0..sides) |k| {
                    now[0][r][k] = made.output(F, shape.conductance[r][k], at);
                    now[1][r][k] = made.output(F, shape.capacitance[r][k], at);
                    before[0][r][k] = made.exchange(F, shape.conductance[r][k], elements, now[0][r][k]);
                    before[1][r][k] = made.exchange(F, shape.capacitance[r][k], elements, now[1][r][k]);
                    current -= now[0][r][k] * stood[k];
                    charge -= now[1][r][k] * stood[k];
                }
                scatter(F, task.own(.current, r), elements, current);
                scatter(F, task.own(.charge, r), elements, charge);
                zero[0][r] = current;
                zero[1][r] = charge;
            }
            if (reads == .blocks) task.keepBlock(F, nodes, elements, &now[0], &now[1], &zero, stood, iterate[0..directions].*) else for (0..sides) |r| {
                if (task.cells(shape.current[r])) |column| scatter(F, column, elements, along(F, sides, zero[0][r], now[0][r], iterate));
                if (task.cells(shape.charge[r])) |column| scatter(F, column, elements, along(F, sides, zero[1][r], now[1][r], iterate));
            }
            const weight = budget.learn(F, task.rule, &known, move, volts, made.shows(F, &now), made.shows(F, &before));
            for (0..directions) |k| {
                scatter(F, task.own(.weight, k), elements, weight[k]);
                scatter(F, task.own(.travelled, k), elements, known.travelled[k]);
                var lanes: [2 * rows]@Vector(W, f32) = undefined;
                inline for (0..rows) |r| {
                    lanes[r] = narrowed(W, known.current[k][r]);
                    lanes[rows + r] = narrowed(W, known.charge[k][r]);
                }
                const held = turned(2 * rows, W, lanes);
                inline for (elements, held) |element, of| shown[element][k] = of;
            }
        }

        /// The partials the rule reads: what the terminals show, its inner nodes solved for.
        inline fn shows(_: @This(), comptime F: type, partials: *const [2][sides][sides]F.V) budget.Partials(F.V) {
            const closed = if (nodes == 0) partials.* else inner.slopes(F, nodes, partials[0], partials[1]);
            return .{ .g = closed[0], .c = closed[1] };
        }

        /// Output `output` of elements `at ..`; zero for one the card makes zero.
        inline fn output(made: @This(), comptime F: type, which: u8, at: usize) F.V {
            return if (which == Shape.absent) F.splat(0) else F.load(made.outputs[which], at);
        }

        /// The staged partial `which` of `elements` before, with `value` in its place.
        inline fn exchange(made: @This(), comptime F: type, which: u8, elements: *const [F.width]u32, value: F.V) F.V {
            const column = made.task.cells(which) orelse return F.splat(0);
            const before = gathered(F, column, elements);
            scatter(F, column, elements, value);
            return before;
        }
    };
}

/// What a line gives `volts` along its `slopes` from `zero`.
inline fn along(comptime F: type, comptime sides: usize, zero: F.V, slopes: [sides]F.V, volts: [sides]F.V) F.V {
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

