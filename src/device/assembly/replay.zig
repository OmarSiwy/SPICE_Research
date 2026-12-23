//! Replay on a budget applied to one batch of a Newton iteration
//! (`solver.nonlinear.budget`): a batch whose iterate is gathered in; its
//! staged currents and charges at that iterate and its partials out, with
//! only the transistors evaluated whose terminals left their budget. An
//! element is an instance in one lane.
//!
//! One pass tests every element; the awake ones are copied together, `pack`
//! at a time, limited, evaluated at full width and copied back with what
//! they show of their curvature; then every element's own staged partials
//! carry its currents and charges from the point it was evaluated at to the
//! iterate. So the cells hold what each reader of them asks for (the pulls,
//! the step's charges, `moveCharges`), every element's own, read again each
//! iteration and never summed ahead over those that replay; and the
//! reference, the model at zero volts of its line, has a plane of its own
//! that nothing but an evaluation writes.
//!
//! A batch replays when the rule has been judged for its model: BSIM4 as a
//! kernel, four terminals and the source its reference. Any other batch is
//! evaluated whole, as without replay.
//! Cites: docs/DECISIONS.md RB1 to RB4; the testbed's `ideas/a-timed.cpp`
//! (`test`, `evaluate`, `learn`); docs/research/verdicts/10c, `r5-eval-freeze`
//! (packing: 22 to 28 ns an element moved).
//!
//! Contents:
//! - `pub const Kept = struct`: what replay keeps for one lane batch.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32, worker_count: u32) Allocator.Error!Kept`
//!     - `pub fn deinit(kept: *Kept, gpa: Allocator) void`
//!     - `pub fn replays(kept: Kept, index: usize) bool`
//! - `pub fn linearize(kept: *Kept, index: usize, batch: Batch, offsets: Offsets, stage: *Stage, pool: *exec.Pool, width: exec.Width) u64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const solver = @import("solver");
const planes = @import("stage.zig");
const budget = solver.nonlinear.budget;
const staging = device.staging;
const Circuit = core.circuit.Circuit;
const Batch = core.circuit.Batch;
const Layout = planes.Layout;
const Offsets = planes.Offsets;
const Stage = planes.Stage;
const directions = budget.directions;
const rows = budget.rows;

/// What replay keeps for one lane batch. A replaying batch has its elements
/// at `first[batch]..` of every plane here.
pub const Kept = struct {
    /// The run's tolerances; set before the first `linearize`.
    rule: ?budget.Rule = null,
    /// Per batch: where its elements start, or `none` for one evaluated whole.
    first: []u32,
    shapes: []Shape,
    /// Elements of all replaying batches together: the length of a column.
    count: u32,
    /// Per element, a column a quantity (`Column`): what the test and the carry read.
    hot: []f64,
    /// Per element what it has shown of its curvature, read and written only
    /// with its evaluation.
    shown: []Shown,
    /// The elements to evaluate, ascending: a chunk's from where its elements start, then all together.
    awake: []u32,
    /// Awake elements of each chunk of the test.
    found: []u32,
    /// The points of awake elements a limiter moved, in the order of `awake`: `rows` a point.
    points: [][planes_unknowns]f64,
    /// Whether some element of a lane stood off its iterate in the last `linearize`.
    limited_lanes: []bool,
    /// Per worker, the columns of one pack.
    scratch: []align(64) f64,
    pointers: [][*]f64,
    columns_max: usize,
    /// Elements evaluated since the planes were made.
    evaluations: u64 = 0,

    /// Allocates the planes for `circuit` at `lane_count` lanes, no element
    /// evaluated yet. Caller owns them and must `deinit` them with `gpa`.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32, worker_count: u32) Allocator.Error!Kept {
        assert(lane_count >= 1);
        assert(worker_count >= 1);
        var kept: Kept = undefined;
        kept.rule = null;
        kept.evaluations = 0;
        kept.first = try gpa.alloc(u32, circuit.batches.len);
        errdefer gpa.free(kept.first);
        kept.shapes = try gpa.alloc(Shape, circuit.batches.len);
        errdefer gpa.free(kept.shapes);
        var count: u32 = 0;
        var longest: u32 = 0;
        kept.columns_max = 0;
        for (circuit.batches, kept.first, kept.shapes) |batch, *first, *shape| {
            first.* = none;
            shape.* = Shape.of(batch) orelse continue;
            first.* = count;
            const elements = batch.instance_count * lane_count;
            count += elements;
            longest = @max(longest, elements);
            const record = device.layoutOf(device.kindOf(batch));
            kept.columns_max = @max(kept.columns_max, 2 * @as(usize, record.unknown_count) + record.field_count + record.state_count + record.linearize_count);
        }
        assert(layout.offsets.len == circuit.batches.len);
        kept.count = count;
        kept.hot = try gpa.alloc(f64, @as(usize, count) * @typeInfo(Column).@"enum".field_names.len);
        errdefer gpa.free(kept.hot);
        kept.shown = try gpa.alloc(Shown, count);
        errdefer gpa.free(kept.shown);
        kept.awake = try gpa.alloc(u32, longest);
        errdefer gpa.free(kept.awake);
        kept.found = try gpa.alloc(u32, @divCeil(longest, chunk_len));
        errdefer gpa.free(kept.found);
        kept.points = try gpa.alloc([planes_unknowns]f64, longest);
        errdefer gpa.free(kept.points);
        kept.limited_lanes = try gpa.alloc(bool, lane_count);
        errdefer gpa.free(kept.limited_lanes);
        kept.scratch = try gpa.alignedAlloc(f64, .@"64", kept.columns_max * pack * worker_count);
        errdefer gpa.free(kept.scratch);
        kept.pointers = try gpa.alloc([*]f64, kept.columns_max * worker_count);
        @memset(kept.limited_lanes, false);
        // Far from everywhere, so that the first test wakes every element, and its first evaluation teaches nothing.
        @memset(kept.hot, 0);
        for ([_]Column{ .at_0, .at_1, .at_2 }) |at| @memset(kept.column(at), 1e30);
        for ([_]Column{ .travelled_0, .travelled_1, .travelled_2 }) |travelled| @memset(kept.column(travelled), budget.unknown_travel);
        @memset(kept.shown, .{ .current = @splat(@splat(0)), .charge = @splat(@splat(0)) });
        return kept;
    }

    /// Frees the planes with the `gpa` they were allocated from.
    pub fn deinit(kept: *Kept, gpa: Allocator) void {
        inline for (.{ "first", "shapes", "hot", "shown", "awake", "found", "points", "limited_lanes", "scratch", "pointers" }) |name| gpa.free(@field(kept, name));
        kept.* = undefined;
    }

    /// Whether batch `index` replays; one that does not is evaluated whole.
    pub fn replays(kept: Kept, index: usize) bool {
        return kept.first[index] != none;
    }

    fn column(kept: Kept, of: Column) []f64 {
        return kept.hot[@as(usize, @backingInt(of)) * kept.count ..][0..kept.count];
    }
};

const none = std.math.maxInt(u32);
/// Elements of one chunk of the test and of the carry: their columns fit the first cache.
const chunk_len = 256;
/// Elements evaluated together: whole vectors of the widest width, their columns in the first two caches.
const pack = 128;
/// The unknowns of a replaying model: `rows` terminals.
const planes_unknowns = rows;

/// The columns of `Kept.hot`: the terminals' voltages against the reference
/// where the element was evaluated, the weight and the travel of each
/// direction, and the currents and charges of its lines at zero volts.
const Column = enum(u8) {
    at_0,
    at_1,
    at_2,
    weight_0,
    weight_1,
    weight_2,
    travelled_0,
    travelled_1,
    travelled_2,
    current_0,
    current_1,
    current_2,
    charge_0,
    charge_1,
    charge_2,

    fn of(comptime name: []const u8, k: usize) Column {
        const first: usize = @backingInt(@field(Column, name ++ "_0"));
        assert(k < directions);
        return @fromBackingInt(@intCast(first + k));
    }
};

/// What an element has shown of its curvature, in half the bits: 24 numbers
/// read and written together.
const Shown = struct { current: [directions][rows]f32, charge: [directions][rows]f32 };

/// Where a replaying model's outputs sit among its staged ones: per
/// direction its unknown; per row its current, its charge and their
/// partials, `absent` for one the card makes zero.
const Shape = struct {
    /// The unknown of each direction, then the reference.
    unknown: [rows]u8,
    current: [directions]u8,
    charge: [directions]u8,
    conductance: [directions][directions]u8,
    capacitance: [directions][directions]u8,

    const absent = std.math.maxInt(u8);

    /// The shape of `batch`, or null where the rule was not judged for its model.
    fn of(batch: Batch) ?Shape {
        const kind = device.kindOf(batch);
        if (device.handWrittenOf(kind) != null) return null;
        const record = device.layoutOf(kind);
        if (!std.mem.startsWith(u8, std.mem.span(record.name), "bsim4va")) return null;
        if (!record.limits or record.unknown_count != rows or record.terminal_count != rows or record.floating != (1 << rows) - 1) return null;
        for (batch.merges, 0..) |root, unknown| if (root != unknown) return null;
        var shape: Shape = .{ .unknown = undefined, .current = @splat(absent), .charge = @splat(absent), .conductance = @splat(@splat(absent)), .capacitance = @splat(@splat(absent)) };
        shape.unknown[directions] = record.reference;
        var next: usize = 0;
        for (0..rows) |unknown| if (unknown != record.reference) {
            shape.unknown[next] = @intCast(unknown);
            next += 1;
        };
        for (record.outputs[0..record.linearize_count], 0..) |output, at| {
            // A charge's row is the one its site is stamped into; it returns to the reference.
            const row = if (output.plane == .q or output.plane == .c) for (record.q_stamps[0..record.q_stamp_count]) |stamp| {
                if (stamp.site == output.row and !stamp.minus) break stamp.row;
            } else return null else output.row;
            const r = shape.directionOf(row) orelse return null;
            const place: u8 = @intCast(at);
            switch (output.plane) {
                .f => shape.current[r] = place,
                .q => shape.charge[r] = place,
                .g => shape.conductance[r][shape.directionOf(output.column) orelse return null] = place,
                .c => shape.capacitance[r][shape.directionOf(output.column) orelse return null] = place,
            }
        }
        return shape;
    }

    fn directionOf(shape: Shape, unknown: u8) ?usize {
        return std.mem.findScalar(u8, shape.unknown[0..directions], unknown);
    }
};

/// One `linearize` of one batch, shared by its workers.
const Task = struct {
    kept: *Kept,
    shape: *const Shape,
    rule: budget.Rule,
    /// Where the batch's elements start in the kept planes, and how many they are.
    first: usize,
    elements: usize,
    batch: Batch,
    offsets: Offsets,
    stage: *Stage,
    width: exec.Width,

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

    /// Writes the elements of chunk `chunk` that must be evaluated into the list, from the chunk's first place on.
    fn testChunk(task: *const Task, chunk: u32, _: u32) void {
        const from = @as(usize, chunk) * chunk_len;
        const end = @min(task.elements, from + chunk_len);
        task.kept.found[chunk] = switch (task.width) {
            inline else => |width| task.testAt(comptime width.lanes(), from, end),
        };
    }

    fn testAt(task: *const Task, comptime W: usize, from: usize, end: usize) u32 {
        var iterate: [rows][]const f64 = undefined;
        for (&iterate, task.shape.unknown) |*column, at| column.* = task.unknown(task.stage.unknowns, at);
        var held: [3][directions][]const f64 = undefined;
        inline for (.{ "at", "weight", "travelled" }, &held) |name, *columns| for (columns, 0..) |*column, k| {
            column.* = task.own(.of(name, k));
        };
        const out = task.kept.awake[from..end];
        var count: u32 = 0;
        var element = from;
        while (element + W <= end) : (element += W) count = task.testLanes(W, element, iterate, held, out, count);
        while (element < end) : (element += 1) count = task.testLanes(1, element, iterate, held, out, count);
        return count;
    }

    inline fn testLanes(task: *const Task, comptime W: usize, element: usize, iterate: [rows][]const f64, held: [3][directions][]const f64, out: []u32, before: u32) u32 {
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

    /// The currents and charges of chunk `chunk` at the iterate, along each element's own partials, and the iterate as its point.
    fn carryChunk(task: *const Task, chunk: u32, _: u32) void {
        const from = @as(usize, chunk) * chunk_len;
        const end = @min(task.elements, from + chunk_len);
        for (0..rows) |at| @memcpy(task.unknown(task.stage.limited, at)[from..end], task.unknown(task.stage.unknowns, at)[from..end]);
        var volts: [directions][chunk_len]f64 = undefined;
        const reference = task.unknown(task.stage.unknowns, task.shape.unknown[directions])[from..end];
        for (&volts, task.shape.unknown[0..directions]) |*column, at| {
            for (column[0..reference.len], task.unknown(task.stage.unknowns, at)[from..end], reference) |*volt, value, base| volt.* = value - base;
        }
        for (0..directions) |r| {
            task.carryRow(from, end, &volts, task.shape.current[r], .of("current", r), task.shape.conductance[r]);
            task.carryRow(from, end, &volts, task.shape.charge[r], .of("charge", r), task.shape.capacitance[r]);
        }
    }

    fn carryRow(task: *const Task, from: usize, end: usize, volts: *const [directions][chunk_len]f64, output: u8, base: Column, partials: [directions]u8) void {
        const out = (task.cells(output) orelse return)[from..end];
        const still: [chunk_len]f64 = @splat(0);
        var columns: [directions][]const f64 = undefined;
        for (&columns, partials) |*column, partial| column.* = if (task.cells(partial)) |cell| cell[from..end] else still[0..out.len];
        const zero = task.own(base)[from..end];
        switch (task.width) {
            inline else => |width| {
                const W = comptime width.lanes();
                var at: usize = 0;
                while (at + W <= out.len) : (at += W) carryLanes(W, at, out, zero, columns, volts);
                while (at < out.len) : (at += 1) carryLanes(1, at, out, zero, columns, volts);
            },
        }
    }

    inline fn carryLanes(comptime W: usize, at: usize, out: []f64, zero: []const f64, partials: [directions][]const f64, volts: *const [directions][chunk_len]f64) void {
        const F = core.lanes.Lanes(f64, W);
        var sum = F.load(zero, at);
        for (partials, volts) |partial, *volt| sum += F.load(partial, at) * F.load(volt, at);
        F.store(out, at, sum);
    }
};

/// The awake elements of one `linearize`, evaluated `pack` at a time.
const Packs = struct {
    task: *const Task,
    awake: []const u32,

    fn evaluate(packs: *const Packs, index: u32, worker: u32) void {
        const task = packs.task;
        const kept = task.kept;
        const stage = task.stage;
        const from = @as(usize, index) * pack;
        const elements = packs.awake[from..@min(packs.awake.len, from + pack)];
        const kind = device.kindOf(task.batch);
        const record = device.layoutOf(kind);
        const entries = device.entriesOf(kind);
        const fixed = @as(usize, record.field_count) + record.state_count;
        const outputs = 2 * @as(usize, rows) + fixed;
        const scratch = kept.scratch[kept.columns_max * pack * worker ..][0 .. kept.columns_max * pack];
        const pointers = kept.pointers[kept.columns_max * worker ..][0..kept.columns_max];
        for (pointers, 0..) |*pointer, column| pointer.* = scratch[column * pack ..].ptr;

        // The iterate, the previous point, the instance fields and the committed state, copied together.
        for (0..rows) |unknown| {
            take(pointers[unknown], task.unknown(stage.unknowns, unknown), elements);
            take(pointers[rows + unknown], task.unknown(stage.limited, unknown), elements);
        }
        for (0..record.field_count) |field| take(pointers[2 * rows + field], stage.field(task.offsets, @intCast(field)), elements);
        for (0..record.state_count) |state| take(pointers[2 * rows + record.field_count + state], stage.stateColumn(stage.state.committed, task.offsets, @intCast(state)), elements);
        const width: u32 = task.width.lanes();
        entries.limit(&.{ .inputs = @ptrCast(pointers.ptr), .outputs = pointers[rows..].ptr, .card = task.batch.card.ptr, .first = 0, .end = elements.len, .width = width });
        entries.linearize(&.{ .inputs = @ptrCast(pointers[rows..].ptr), .outputs = pointers[outputs..].ptr, .card = task.batch.card.ptr, .first = 0, .end = elements.len, .width = width });
        for (0..rows) |unknown| for (kept.points[from..][0..elements.len], pointers[rows + unknown][0..elements.len]) |*point, volts| {
            point[unknown] = volts;
        };

        const made: Made = .{ .task = task, .elements = elements, .point = pointers[rows..][0..rows], .outputs = pointers[outputs..] };
        switch (task.width) {
            inline else => |lanes| {
                const W = comptime lanes.lanes();
                var at: usize = 0;
                while (at + W <= elements.len) : (at += W) made.keep(W, at);
                while (at < elements.len) : (at += 1) made.keep(1, at);
            },
        }
    }

    fn take(into: [*]f64, column: []const f64, elements: []const u32) void {
        for (into[0..elements.len], elements) |*value, element| value.* = column[element];
    }
};

/// One pack evaluated: its elements, the points they stand at and their outputs.
const Made = struct {
    task: *const Task,
    elements: []const u32,
    point: []const [*]f64,
    outputs: []const [*]f64,

    /// Learns from elements `at .. at + W` of the pack and writes them back.
    inline fn keep(made: Made, comptime W: usize, at: usize) void {
        const F = core.lanes.Lanes(f64, W);
        const task = made.task;
        const shape = task.shape;
        const elements = made.elements[at..][0..W];
        var volts: [rows]F.V = undefined;
        for (&volts, shape.unknown) |*value, unknown| value.* = F.load(made.point[unknown], at);
        var known: budget.Known(F.V) = undefined;
        var move: [directions]F.V = undefined;
        var now: budget.Partials(F.V) = undefined;
        var before: budget.Partials(F.V) = undefined;
        for (0..directions) |k| {
            const here = volts[k] - volts[directions];
            move[k] = here - gathered(F, task.own(.of("at", k)), elements);
            scatter(F, task.own(.of("at", k)), elements, here);
            known.travelled[k] = gathered(F, task.own(.of("travelled", k)), elements);
            for (0..rows) |r| {
                known.current[k][r] = made.shown(F, .current, k, r, elements);
                known.charge[k][r] = made.shown(F, .charge, k, r, elements);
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
        }
        const weight = budget.learn(F, task.rule, &known, move, volts, now, before);
        for (0..directions) |k| {
            scatter(F, task.own(.of("weight", k)), elements, weight[k]);
            scatter(F, task.own(.of("travelled", k)), elements, known.travelled[k]);
            for (0..rows) |r| for (elements, 0..) |element, lane| {
                const into = &task.kept.shown[task.first + element];
                into.current[k][r] = @floatCast(F.lane(known.current[k][r], lane));
                into.charge[k][r] = @floatCast(F.lane(known.charge[k][r], lane));
            };
        }
    }

    /// Output `output` of elements `at ..`; zero for one the card makes zero.
    inline fn output(made: Made, comptime F: type, which: u8, at: usize) F.V {
        return if (which == Shape.absent) F.splat(0) else F.load(made.outputs[which], at);
    }

    /// The staged partial `which` of `elements` before, with `value` in its place.
    inline fn exchange(made: Made, comptime F: type, which: u8, elements: []const u32, value: F.V) F.V {
        const column = made.task.cells(which) orelse return F.splat(0);
        const before = gathered(F, column, elements);
        scatter(F, column, elements, value);
        return before;
    }

    inline fn shown(made: Made, comptime F: type, comptime of: enum { current, charge }, k: usize, r: usize, elements: []const u32) F.V {
        var values: [F.width]f64 = undefined;
        for (&values, elements) |*value, element| value.* = @field(made.task.kept.shown[made.task.first + element], @tagName(of))[k][r];
        return F.load(&values, 0);
    }
};

/// Linearizes batch `index` (`batch`, at `offsets`, its iterate gathered in
/// `stage.unknowns`, its previous points in `stage.limited`): evaluates the
/// elements the rule wakes and stages every element's currents and charges
/// at the iterate along its own partials. `stage.limited` then holds each
/// element's point: the limiter's of an evaluated one, else the iterate.
/// Returns how many elements were evaluated. Allocates nothing. The staged
/// bytes do not depend on the worker count, nor on `width`.
/// Asserts that the batch replays and that the rule is set.
pub fn linearize(kept: *Kept, index: usize, batch: Batch, offsets: Offsets, stage: *Stage, pool: *exec.Pool, width: exec.Width) u64 {
    assert(kept.replays(index));
    assert(!stage.unlimited);
    const elements = @as(usize, offsets.instance_count) * stage.lane_count;
    const task: Task = .{
        .kept = kept,
        .shape = &kept.shapes[index],
        .rule = kept.rule.?,
        .first = kept.first[index],
        .elements = elements,
        .batch = batch,
        .offsets = offsets,
        .stage = stage,
        .width = width,
    };
    const chunk_count: u32 = @intCast(@divCeil(elements, chunk_len));
    pool.run(chunk_count, &task, Task.testChunk);
    // Each chunk's awake elements moved up against those before.
    var count: u32 = 0;
    for (kept.found[0..chunk_count], 0..) |found, chunk| {
        std.mem.copyForwards(u32, kept.awake[count..][0..found], kept.awake[chunk * chunk_len ..][0..found]);
        count += found;
    }
    const awake = kept.awake[0..count];
    pool.run(@intCast(@divCeil(count, pack)), &(Packs{ .task = &task, .awake = awake }), Packs.evaluate);
    pool.run(chunk_count, &task, Task.carryChunk);
    // The limiter's points over the iterates the carry left.
    const lanes = stage.lane_count;
    for (awake, kept.points[0..count]) |element, point| {
        var moved: u32 = 0;
        for (point, 0..) |volts, unknown| {
            const into = &task.unknown(stage.limited, unknown)[element];
            moved |= @as(u32, @intFromBool(into.* != volts)) << @intCast(unknown);
            into.* = volts;
        }
        if (moved == 0) continue;
        const lane = &kept.limited_lanes[element % lanes];
        for (0..rows) |unknown| if (moved >> @intCast(unknown) & 1 != 0) {
            lane.* = lane.* or !planes.rebuilt(stage.*, offsets.first_unknown * lanes, elements, rows, unknown * elements + element);
        };
    }
    kept.evaluations += count;
    return count;
}

// ---- private ----

/// The values of `column` at `elements`, one a lane.
inline fn gathered(comptime F: type, column: []const f64, elements: []const u32) F.V {
    var values: [F.width]f64 = undefined;
    for (&values, elements) |*value, element| value.* = column[element];
    return F.load(&values, 0);
}

inline fn scatter(comptime F: type, column: []f64, elements: []const u32, values: F.V) void {
    for (elements, 0..) |element, lane| column[element] = F.lane(values, lane);
}

comptime {
    assert(@sizeOf(Shown) == 96);
    assert(pack % 8 == 0 and chunk_len % 8 == 0);
}
