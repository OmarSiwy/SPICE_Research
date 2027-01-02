//! The layout and the planes of the device stage: a circuit in; where
//! each batch's unknown, field, state and cell columns sit (`Layout`, once
//! per topology), and the planes one lane batch evaluates through
//! (`Stage`). Every plane holds the lanes of one entry
//! adjacent. Only `root.zig` and its siblings import this file.
//! Cites: build brief 4.2 and 4.3; docs/DECISIONS.md D14 and D18.
//!
//! Contents:
//! - `pub const Offsets = struct`: where one batch sits in the layout.
//! - `pub const Asked = struct`, `pub const Shared = struct`: the run shared out over batches, kept between iterations.
//! - `pub const Own = struct`: what one lane batch has of its own.
//! - `pub const Layout = struct`: the offsets of every batch and the gather tape.
//!     - `pub const unblocked`: a batch without blocks.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Layout`
//!     - `pub fn with(layout: Layout, own: *const Own) Layout`
//!     - `pub fn withCards(layout: Layout, memory: Allocator, circuit: *const Circuit) Allocator.Error!Layout`
//!     - `pub fn closeInner(layout: *Layout, circuit: *const Circuit, replays: bool) Allocator.Error!void`
//!     - `pub fn opened(layout: Layout) Layout`
//!     - `pub fn closedOf(layout: Layout, index: usize) ?*const Blocked`
//!     - `pub fn dropBlocks(layout: *Layout) void`
//!     - `pub fn deinit(layout: *Layout, gpa: Allocator) void`
//!     - `pub fn widthOf(layout: Layout, index: usize, call: exec.Width) exec.Width`
//!     - `pub fn stagedBy(layout: Layout, cell_: u32) struct { batch: u32, instance: u32 }`: whose evaluation stages a cell.
//!     - `pub fn cell(layout: Layout, batch: BatchId, output: u32, instance: u32) u32`
//! - `pub const Stage = struct`: the planes of one lane batch.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32, bypass: Bypass) Allocator.Error!Stage`
//!     - `pub fn deinit(stage: *Stage, gpa: Allocator) void`
//!     - `pub fn padded(stage: Stage) []f64`
//!     - `pub fn expect(stage: *Stage, weights: []const f64, history: []const f64) void`
//!     - `pub fn replay(stage: *Stage, gpa: Allocator, circuit: *const Circuit, layout: Layout, rule: nonlinear.budget.Rule, worker_count: u32) Allocator.Error!void`
//!     - `pub fn outputOf(stage: *const Stage, layout: Layout, index: usize, output: usize) struct { plane: []const f64, first: usize, step: usize }`
//!     - `pub fn field(stage: Stage, offsets: Offsets, index: u8) []f64`
//!     - `pub fn setField(stage: *Stage, offsets: Offsets, index: u8, element: usize, value: f64) void`
//!     - `pub fn leaveRest(stage: *Stage, circuit: *const Circuit, layout: Layout) void`
//!     - `pub fn stand(stage: *Stage, circuit: *const Circuit, layout: Layout, still: f64) bool`
//!     - `pub fn tellTime(stage: *Stage, layout: Layout, times: []const f64) void`
//!     - `pub fn stateColumn(stage: Stage, plane: []f64, offsets: Offsets, index: u32) []f64`
//! - `pub const Bypass = enum`: whether a lane batch's `linearize` evaluates every instance.
//! - `pub fn stateCount(batch: Batch) u32`: the committed state fields of one instance of a batch.
//! - `pub fn columnsNeeded(batch: Batch) usize`: the column pointers a production batch's calls take.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const events = @import("events");
const device = @import("device");
const nonlinear = @import("nonlinear");
const exec = @import("exec");
const kernel = @import("kernel");
const Foretold = @import("foretold.zig").Foretold;
const staged_file = @import("staged.zig");
const Staged = staged_file.Staged;
const Kept = @import("replay.zig").Kept;
const blocks = @import("blocks.zig");
const Blocked = blocks.Blocked;
const Shape = @import("kept_shape.zig").Shape;
const staging = device.staging;
const Circuit = core.circuit.Circuit;
const Batch = core.circuit.Batch;
const BatchId = core.circuit.BatchId;

/// What a shared run is made for. Nothing else moves what is in its shares, but for who puts another card into a batch
/// of the same circuit: they take `Shared.asked` back (`operating_point/late.zig`).
pub const Asked = struct { circuit: *const Circuit, plane: core.circuit.ValuePlane, starting: bool, static: bool, replays: bool, width: exec.Width };

/// The run `linearize` shares out over batches: how many, their elements,
/// the entries `first .. end` that gather them, and whether batches of the plane go by themselves.
pub const Shared = struct { asked: ?Asked = null, count: usize = 0, elements: u64 = 0, first: usize = 0, end: usize = 0, others: bool = false };

/// Where one batch sits in the layout, in columns of `instance_count`
/// entries: its unknown columns, its field columns, its committed state
/// columns and its staging cells; which batch it is, and how many instances are in those before it.
pub const Offsets = struct { first_unknown: u32, first_field: u32, first_state: u32, first_cell: u32, instance_count: u32, batch: u32, first_instance: u32 };

/// What one lane batch has of its own. `widths`: the SIMD width each batch of devices is evaluated at, in their order, where a plan gives them; empty, and
/// every one takes the width of the call. The cells do not depend on it. `within`: the analysis that its stages tell the models which ask (`$analysis`).
pub const Own = struct { widths: []const exec.Width = &.{}, within: device.abi.Analysis = .dc };

/// The offsets of every batch and the gather tape, built once per topology.
/// Cells are laid out for `linearize`.
pub const Layout = struct {
    /// One row per batch, in batch order.
    offsets: []const Offsets,
    /// The plane entry each instance reads for each of its unknowns: one
    /// array per unknown of a batch, at `Offsets.first_unknown`. A ground
    /// terminal names entry `entry_count - 1`, which the plane keeps at zero.
    entries: []const u32,
    /// Entries of the unknown plane: the circuit's unknowns, then ground.
    entry_count: u32,
    /// What each batch stages, in batch order; the lists it made live in `arena`.
    staged: []const Staged,
    /// The batches whose instances' blocks an assembly reads in place of their partials (`blocks.zig`),
    /// their entries numbered on from cell `cell_count + 1`: those that replay, then, asked for (`closeInner`), those
    /// whose inner nodes leave the matrix inside each instance (`inner.zig`), whose blocks every assembly reads; in `arena`.
    blocked: []const Blocked,
    /// Per batch its place in `blocked`, or `unblocked`; in `arena`.
    blocked_of: []u32,
    /// The committed state that is a position (`device.holdsPosition`), first entry and count of each batch that has one; in `arena`.
    positions: []const [2]u32,
    /// The instance fields that are the time (`device.timeField`), first entry and count of each batch that has one; in `arena`.
    clocks: []const [2]u32,
    /// Whether some batch is closed over its inner nodes.
    closed: bool = false,
    /// The entries of all blocks together.
    block_cell_count: u32,
    /// Cells behind those, which whoever pulls a stage fills: what devices with several nodes on a wire give it (`technique`, `mna/wires.zig`). Of a layout without blocks.
    share_cell_count: u32 = 0,
    /// What one lane batch has of its own, behind a pointer, for a layout is handed from call to call by its value.
    own: *const Own = &.{},
    arena: std.heap.ArenaAllocator,
    /// Instance field values of all batches together.
    field_count: u32,
    /// Committed state values of all batches together.
    state_count: u32,
    /// Staging cells of all batches together.
    cell_count: u32,
    /// The least emission coefficient of any junction, 1 at the most (`device.leastEmission`).
    emission: f64,

    /// A batch without blocks.
    pub const unblocked = std.math.maxInt(u32);

    /// Lays out `circuit`: unknown `u` reads plane entry `u`, as the
    /// circuit numbers its unknowns. Caller owns the layout and must
    /// `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Layout {
        const offsets = try gpa.alloc(Offsets, circuit.batches.len);
        errdefer gpa.free(offsets);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const staged = try arena.allocator().alloc(Staged, circuit.batches.len);
        var instances: u32 = 0;
        var unknowns: u64 = 0;
        var fields: u64 = 0;
        var states: u64 = 0;
        var cells: u64 = 0;
        var emission: f64 = 1;
        for (circuit.batches, offsets, staged, 0..) |batch, *row, *stages, index| {
            stages.* = try staged_file.of(arena.allocator(), batch);
            emission = @min(emission, device.leastEmission(batch));
            row.* = .{
                .first_unknown = @intCast(unknowns),
                .first_field = @intCast(fields),
                .first_state = @intCast(states),
                .first_cell = @intCast(cells),
                .instance_count = batch.instance_count,
                .batch = @intCast(index),
                .first_instance = instances,
            };
            instances += batch.instance_count;
            unknowns += @as(u64, batch.terminal_count + batch.internal_count) * batch.instance_count;
            fields += @as(u64, batch.field_count) * batch.instance_count;
            states += @as(u64, stateCount(batch)) * batch.instance_count;
            cells += @as(u64, stages.outputs.len) * batch.instance_count;
            assert(cells <= staging.cell_max);
        }
        var positions: std.ArrayList([2]u32) = .empty;
        for (circuit.batches, offsets) |batch, row| if (device.holdsPosition(batch)) try positions.append(arena.allocator(), .{ row.first_state, stateCount(batch) * batch.instance_count });
        var clocks: std.ArrayList([2]u32) = .empty;
        for (circuit.batches, offsets) |batch, row| if (device.timeField(device.kindOf(batch))) |field| try clocks.append(arena.allocator(), .{ row.first_field + field * batch.instance_count, batch.instance_count });
        const blocked_of = try arena.allocator().alloc(u32, circuit.batches.len);
        @memset(blocked_of, unblocked);
        var blocked: std.ArrayList(Blocked) = try .initCapacity(arena.allocator(), circuit.batches.len);
        // The cell past the last holds zero.
        var block_cells = cells + 1;
        for (circuit.batches, offsets, staged, blocked_of) |batch, row, stages, *place| {
            const shape = Shape.of(batch) orelse continue;
            if (shape.node_count > 0 or !shape.judged(batch)) continue;
            place.* = @intCast(blocked.items.len);
            const own: Blocked = .init(shape, row, stages.outputs.len, @intCast(block_cells), 0);
            blocked.appendAssumeCapacity(own);
            block_cells += @as(u64, own.column_count) * batch.instance_count;
            assert(block_cells <= staging.cell_max);
        }

        const entries = try gpa.alloc(u32, @intCast(unknowns));
        errdefer gpa.free(entries);
        for (circuit.batches, offsets) |batch, row| {
            const count = batch.instance_count;
            for (0..batch.terminal_count) |terminal| {
                const column = entries[row.first_unknown + terminal * count ..][0..count];
                for (column, batch.terminal(@intCast(terminal))) |*source, node| {
                    source.* = if (node == core.circuit.ground) circuit.unknown_count else node.index();
                }
            }
            for (0..batch.internal_count) |internal| {
                const column = entries[row.first_unknown + (batch.terminal_count + internal) * count ..][0..count];
                for (column, 0..) |*source, instance| {
                    const unknown = batch.unknownOf(@intCast(batch.terminal_count + internal), @intCast(instance));
                    source.* = if (unknown == .none) circuit.unknown_count else unknown.index();
                }
            }
        }
        // The gather reads `entries` with no bound of its own: every entry names the plane.
        if (std.debug.runtime_safety) for (entries) |source| assert(source <= circuit.unknown_count);
        return .{
            .offsets = offsets,
            .entries = entries,
            .entry_count = circuit.unknown_count + 1,
            .staged = staged,
            .blocked = blocked.items,
            .blocked_of = blocked_of,
            .positions = positions.items,
            .clocks = clocks.items,
            .block_cell_count = @intCast(block_cells - cells - 1),
            .arena = arena,
            .field_count = @intCast(fields),
            .state_count = @intCast(states),
            .cell_count = @intCast(cells),
            .emission = emission,
        };
    }

    /// The layout for one lane batch, which has `own`. That outlives it, and all else is the layout's.
    pub fn with(layout: Layout, own: *const Own) Layout {
        var other = layout;
        other.own = own;
        return other;
    }

    /// The layout for `circuit`, which has other cards than its own and the same shape (`run.Kept.holds`): what its batches of several cards
    /// differ in is made anew. That lives in `memory`, all else is the layout's, which must outlive it; it is never to be freed by `deinit`.
    pub fn withCards(layout: Layout, memory: Allocator, circuit: *const Circuit) Allocator.Error!Layout {
        assert(circuit.batches.len == layout.staged.len);
        var other = layout;
        const staged = try memory.dupe(Staged, layout.staged);
        for (staged, circuit.batches) |*own, batch| if (own.mixture != null) {
            own.mixture = try staged_file.mixtureOf(memory, batch);
        };
        other.staged = staged;
        return other;
    }

    /// Has every batch of `closed_least` or more whose kernel has inner nodes closed over them, and of any size whose model
    /// replays where the session's transients do (`replays`), for a
    /// session whose assemblies all read the matrix without them: its stages
    /// then hold their entries. The layout's own batches are `circuit`'s.
    pub fn closeInner(layout: *Layout, circuit: *const Circuit, replays: bool) Allocator.Error!void {
        const memory = layout.arena.allocator();
        var blocked: std.ArrayList(Blocked) = try .initCapacity(memory, circuit.batches.len);
        blocked.appendSliceAssumeCapacity(layout.blocked);
        for (circuit.batches, layout.offsets, layout.staged, layout.blocked_of) |batch, row, stages, *place| {
            const shape = Shape.of(batch) orelse continue;
            const least: u32 = if (replays and shape.judged(batch)) 1 else closed_least;
            if (shape.node_count == 0 or batch.instance_count < least) continue;
            place.* = @intCast(blocked.items.len);
            const own: Blocked = .init(shape, row, stages.outputs.len, layout.cell_count + 1 + layout.block_cell_count, batch.internal(0, 0).index());
            blocked.appendAssumeCapacity(own);
            layout.block_cell_count += own.column_count * batch.instance_count;
            assert(layout.cell_count + 1 + layout.block_cell_count <= staging.cell_max);
            layout.closed = true;
        }
        layout.blocked = blocked.items;
    }

    /// The same layout with no batch closed: for a system of the whole matrix
    /// beside a closed one. Borrows it. Its cells lie where the other's do.
    pub fn opened(layout: Layout) Layout {
        var open = layout;
        while (open.blocked.len > 0 and open.blocked[open.blocked.len - 1].shape.node_count > 0) open.blocked.len -= 1;
        open.closed = false;
        return open;
    }

    /// The blocks of batch `index` where it is closed over its inner nodes, else null.
    pub fn closedOf(layout: Layout, index: usize) ?*const Blocked {
        if (!layout.closed or layout.blocked_of[index] == unblocked) return null;
        const blocked = &layout.blocked[layout.blocked_of[index]];
        return if (blocked.shape.node_count > 0) blocked else null;
    }

    /// Leaves the transistors' blocks out, for a session whose assemblies
    /// read none: its stages then hold no plane for them. Asserts that none is closed over inner nodes, whose block every assembly reads.
    pub fn dropBlocks(layout: *Layout) void {
        assert(!layout.closed);
        layout.blocked = &.{};
        layout.block_cell_count = 0;
    }

    /// Frees the layout with the `gpa` it was built from.
    pub fn deinit(layout: *Layout, gpa: Allocator) void {
        gpa.free(layout.offsets);
        gpa.free(layout.entries);
        layout.arena.deinit();
        layout.* = undefined;
    }

    /// The SIMD width batch `index` is evaluated at: its own where the
    /// layout carries one, else the call's.
    pub fn widthOf(layout: Layout, index: usize, call: exec.Width) exec.Width {
        if (layout.own.widths.len == 0) return call;
        return layout.own.widths[index];
    }

    /// The batch whose evaluation stages `cell`, and which of its instances: the offsets ascend in `first_cell`.
    /// Asserts a cell of a batch.
    pub fn stagedBy(layout: Layout, cell_: u32) struct { batch: u32, instance: u32 } {
        assert(cell_ < layout.cell_count);
        var low: usize = 0;
        var high: usize = layout.offsets.len;
        // The last batch whose first cell is at most `cell_`.
        while (high - low > 1) {
            const middle = (low + high) / 2;
            if (layout.offsets[middle].first_cell <= cell_) low = middle else high = middle;
        }
        const offsets = layout.offsets[low];
        assert(offsets.first_cell <= cell_);
        return .{ .batch = @intCast(low), .instance = (cell_ - offsets.first_cell) % offsets.instance_count };
    }

    /// The staging cell of output `output` of instance `instance` of
    /// `batch`. `output` counts in the order of the mode being staged
    /// (`staged`, for `linearize`).
    /// Asserts that the batch and the instance exist.
    pub fn cell(layout: Layout, batch: BatchId, output: u32, instance: u32) u32 {
        const row = layout.offsets[batch.index()];
        const result = staging.cellOf(row.first_cell, row.instance_count, output, instance);
        assert(result < layout.cell_count);
        return result;
    }
};

/// The planes of one lane batch, each with the lanes of one entry adjacent.
pub const Stage = struct {
    lane_count: u32,
    /// The layout's `staged`, which outlives the stage.
    staged: []const Staged,
    /// The gathered unknowns: what the evaluation kernels read, but of the batches that replay (`replay.zig`).
    unknowns: []f64,
    /// The instance fields per lane: a sweep or a sample writes its own
    /// parameter values here before it evaluates.
    fields: []f64,
    /// The staged outputs: what the evaluation kernels write and the pull maps read.
    cells: []f64,
    /// `cells`, one that holds zero, then with `.budget` the blocks: what `padded` returns.
    pulled: []f64,
    /// The layout's `blocked`, which outlives the stage, and each lane's weight in the
    /// blocks, a NaN where they do not stand.
    blocked: []const Blocked,
    block_weights: []f64,
    /// Each lane's weight in the next assembly, as far as `expect` was told; a NaN where not, and no block is formed.
    expected_weights: []f64,
    /// The past of every row's charge in that assembly, as `expect` was told, and whether the lines of the batches closed over
    /// their inner nodes were formed with it.
    expected_history: []const f64 = &.{},
    history_stands: bool = false,
    /// Whether the staged currents and charges of the batches that replay are of an earlier iterate, the row entries in their place at this one.
    cells_behind: bool = false,
    /// The unknowns each limiting batch was last evaluated at by
    /// `linearize`: the previous point its next `limit` reads; in a batch that replays only of those that `limit` moved (`Kept.last`). Laid out as
    /// `unknowns`; the columns of a batch that does not limit are not read.
    limited: []f64,
    /// The layout's `positions`, which outlives the stage.
    positions: []const [2]u32,
    /// The committed state every evaluation of a stateful batch reads, and
    /// the pending state `accept` writes: one entry per state field and
    /// instance, laid out as `fields`. Starts at each model's defaults.
    state: events.state.Planes,
    /// Whether that pending state is of the point an attempt has reached (`assembly.look`).
    looked: bool = false,
    /// The column pointers of a production batch's library calls, inputs
    /// then outputs (`columnsNeeded`): scratch for a call of one batch, and
    /// one batch behind the other those of `shares`.
    columns: [][*]f64,
    share_columns: [][*]f64,
    /// What each part of a batch runs of the last shared run, and whose run that was.
    shares: []kernel.library.Run,
    shared: Shared = .{},
    /// Replay's planes, when the lane batch keeps linear models on a budget (`replay`).
    kept: ?Kept = null,
    /// The lanes the next `linearize` starts cold (`assembly.seedJunctions`):
    /// every limiting batch at its model's cold-start point, unlimited.
    junction_lanes: []bool,
    /// Whether each lane had a branch voltage moved, or a NaN iterate, in
    /// the last `linearize`; what it says only while `moved_known`.
    moved_lanes: []bool,
    moved_known: enum { no, but_for_rejected, yes } = .no,
    /// Whether the model of some batch may say that an iterate is no solution (`abi.Layout.rejects`).
    rejects: bool = false,
    /// Whether `linearize` takes `limited` as the points to evaluate at, not
    /// as the previous ones: set only while a cold start is evaluated.
    unlimited: bool = false,
    /// Whether the system being solved has no `dq/dt`: a production batch
    /// then stages no charge and no capacitance (`linearize_static`), and
    /// those cells hold nothing until the next evaluation with it false.
    static: bool = false,
    /// What it staged an iteration ago, where a solve near its last one asked for that.
    foretold: Foretold = .{},

    /// Allocates the planes for `lane_count` lanes and copies every
    /// instance field of `circuit` to every lane. With `.budget` it also has room for the blocks that `replay` forms. Caller owns
    /// the stage and must `deinit` it with `gpa`.
    /// Asserts that `lane_count >= 1`.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32, bypass: Bypass) Allocator.Error!Stage {
        assert(lane_count >= 1);
        assert(layout.offsets.len == circuit.batches.len);
        assert(layout.share_cell_count == 0 or bypass == .none and layout.block_cell_count == 0);
        const unknowns = try gpa.alloc(f64, layout.entries.len * lane_count);
        errdefer gpa.free(unknowns);
        const fields = try gpa.alloc(f64, @as(usize, layout.field_count) * lane_count);
        errdefer gpa.free(fields);
        const every_cell = try gpa.alloc(f64, (@as(usize, layout.cell_count) + 1 + if (bypass == .budget or layout.closed) layout.block_cell_count else layout.share_cell_count) * lane_count);
        errdefer gpa.free(every_cell);
        const cells = every_cell[0 .. @as(usize, layout.cell_count) * lane_count];
        @memset(every_cell[cells.len..][0..lane_count], 0);
        const block_weights = try gpa.alloc(f64, lane_count);
        errdefer gpa.free(block_weights);
        @memset(block_weights, std.math.nan(f64));
        const expected_weights = try gpa.dupe(f64, block_weights);
        errdefer gpa.free(expected_weights);
        const limited = try gpa.alloc(f64, unknowns.len);
        errdefer gpa.free(limited);
        var state: events.state.Planes = try .init(gpa, layout.state_count, lane_count);
        errdefer state.deinit(gpa);
        var most: usize = 0;
        var needed: usize = 0;
        for (circuit.batches) |batch| {
            most = @max(most, columnsNeeded(batch));
            needed += columnsNeeded(batch) * batch.parts.len;
        }
        const columns = try gpa.alloc([*]f64, most);
        errdefer gpa.free(columns);
        const share_columns = try gpa.alloc([*]f64, needed);
        errdefer gpa.free(share_columns);
        const shares = try gpa.alloc(kernel.library.Run, circuit.parts.len);
        errdefer gpa.free(shares);
        const junction_lanes = try gpa.alloc(bool, lane_count);
        errdefer gpa.free(junction_lanes);
        @memset(junction_lanes, false);
        const moved_lanes = try gpa.alloc(bool, lane_count);
        errdefer gpa.free(moved_lanes);
        @memset(moved_lanes, false);
        for (circuit.batches, layout.offsets) |batch, row| {
            const lanes = fields[@as(usize, row.first_field) * lane_count ..][0 .. batch.values.len * lane_count];
            for (batch.values, 0..) |value, entry| @memset(lanes[entry * lane_count ..][0..lane_count], value);
        }
        var stage: Stage = .{ .lane_count = lane_count, .staged = layout.staged, .positions = layout.positions, .unknowns = unknowns, .fields = fields, .cells = cells, .pulled = every_cell, .blocked = layout.blocked, .block_weights = block_weights, .expected_weights = expected_weights, .limited = limited, .state = state, .columns = columns, .share_columns = share_columns, .shares = shares, .junction_lanes = junction_lanes, .moved_lanes = moved_lanes };
        for (circuit.batches, layout.offsets) |batch, row| {
            const record = device.layoutOf(device.kindOf(batch));
            stage.rejects = stage.rejects or record.rejects;
            for (record.state_defaults[0..record.state_count], 0..) |default, index| {
                @memset(stage.stateColumn(state.committed, row, @intCast(index)), default);
                @memset(stage.stateColumn(state.pending, row, @intCast(index)), default);
            }
        }
        if (layout.own.within != .dc) _ = stage.tell(circuit, layout, "$analysis", @floatFromInt(@backingInt(layout.own.within)));
        return stage;
    }

    /// Frees the planes with the `gpa` they were allocated from.
    pub fn deinit(stage: *Stage, gpa: Allocator) void {
        gpa.free(stage.unknowns);
        gpa.free(stage.fields);
        gpa.free(stage.pulled);
        gpa.free(stage.block_weights);
        gpa.free(stage.expected_weights);
        gpa.free(stage.limited);
        gpa.free(stage.columns);
        gpa.free(stage.share_columns);
        gpa.free(stage.shares);
        gpa.free(stage.junction_lanes);
        gpa.free(stage.moved_lanes);
        gpa.free(stage.foretold.kept);
        stage.state.deinit(gpa);
        if (stage.kept) |*kept| kept.deinit(gpa);
        stage.* = undefined;
    }

    /// `cells`; one more, number `Layout.cell_count`, which holds zero in
    /// every lane: what a list of terms is padded with; then the blocks of a stage that replays.
    pub fn padded(stage: Stage) []f64 {
        return stage.pulled;
    }

    /// Says which weight of `dq/dt` each lane's next assemblies will have, and
    /// that they read the transistors' blocks: an evaluation that has their partials at
    /// hand then forms them there and leaves the staged currents and charges
    /// behind. With no weights, that the next assembly is another, which reads those.
    /// `history` is the past of every row's charge there, a view that is read, once written, by the evaluations until the next call.
    /// Asserts one weight a lane, or none.
    pub fn expect(stage: *Stage, weights: []const f64, history: []const f64) void {
        assert(weights.len == 0 or weights.len == stage.lane_count);
        stage.expected_history = history;
        stage.history_stands = false;
        if (weights.len == 0) @memset(stage.expected_weights, std.math.nan(f64)) else @memcpy(stage.expected_weights, weights);
    }

    /// From here on `linearize` evaluates only the transistors that `rule`
    /// wakes (`replay.zig`), for a run on a pool of `worker_count` workers.
    /// `circuit` and `layout` are the stage's. The planes are freed with the
    /// stage. Asserts that it has none yet.
    pub fn replay(stage: *Stage, gpa: Allocator, circuit: *const Circuit, layout: Layout, rule: nonlinear.budget.Rule, worker_count: u32) Allocator.Error!void {
        assert(stage.kept == null);
        stage.kept = try .init(gpa, circuit, layout, stage.lane_count, worker_count);
        stage.kept.?.rule = rule;
    }

    /// Output `output` of batch `index` as `linearize` left it: the staged one, or of a batch closed over its inner
    /// nodes that replays the one its elements keep. Of element `element` it is number `first + element * step` of `plane`.
    pub fn outputOf(stage: *const Stage, layout: Layout, index: usize, output: usize) struct { plane: []const f64, first: usize, step: usize } {
        if (stage.kept) |*kept| if (kept.replays(index) and kept.record_len[index] > 0) {
            return .{ .plane = kept.records, .first = kept.first_record[index] + output, .step = kept.record_len[index] };
        };
        return .{ .plane = stage.cells, .first = @as(usize, layout.cell(.from(index), @intCast(output), 0)) * stage.lane_count, .step = 1 };
    }

    /// Instance field `index` of the batch at `offsets`: one value per
    /// instance and lane. Its values are written through `setField`.
    /// Asserts that the column lies inside the field plane.
    pub fn field(stage: Stage, offsets: Offsets, index: u8) []f64 {
        const first = (@as(usize, offsets.first_field) + @as(usize, index) * offsets.instance_count) * stage.lane_count;
        const len = @as(usize, offsets.instance_count) * stage.lane_count;
        assert(first + len <= stage.fields.len);
        return stage.fields[first..][0..len];
    }

    /// Sets field `index` of element `element` (an instance in one lane,
    /// `laneIndex(instance, lane, lane_count)`) of the batch at `offsets` to
    /// `value`: a sweep's point or a sample.
    /// Asserts that the element lies inside the batch.
    pub fn setField(stage: *Stage, offsets: Offsets, index: u8, element: usize, value: f64) void {
        const column = stage.field(offsets, index);
        assert(element < column.len);
        assert(stage.kept == null); // a kept model is of the fields it was made with
        column[element] = value;
    }

    /// From the next evaluation on time moves for the models that ask whether it does (a field `$static`, 1 from the start): an `idt(x, ic)`
    /// of theirs is `ic` at rest, and integrates `x` in a transient, a small signal and a period. The other models have no such field.
    pub fn leaveRest(stage: *Stage, circuit: *const Circuit, layout: Layout) void {
        _ = stage.stand(circuit, layout, 0);
    }

    /// From the next evaluation on those models stand at rest, for `still` at 1, or move, at 0; whether there is one.
    pub fn stand(stage: *Stage, circuit: *const Circuit, layout: Layout, still: f64) bool {
        return stage.tell(circuit, layout, "$static", still);
    }

    /// From the next evaluation on lane `k` stands at `times[k]` for the modules that ask for the time.
    /// Asserts a time a lane.
    pub fn tellTime(stage: *Stage, layout: Layout, times: []const f64) void {
        assert(times.len == stage.lane_count);
        for (layout.clocks) |clock| for (stage.fields[clock[0] * times.len ..][0 .. clock[1] * times.len], 0..) |*value, element| {
            value.* = times[element % times.len];
        };
    }

    /// Writes `value` into the field `name`, one of the simulator's own, of every model that has it; whether there is one.
    fn tell(stage: *Stage, circuit: *const Circuit, layout: Layout, name: [:0]const u8, value: f64) bool {
        var has = false;
        for (circuit.batches, layout.offsets) |batch, offsets| if (device.fieldOf(device.kindOf(batch), name)) |index| {
            @memset(stage.field(offsets, index), value);
            has = true;
        };
        return has;
    }

    /// State field `index` of the batch at `offsets` in `plane`, the
    /// committed or the pending one of `state`: one value per instance and lane.
    /// Asserts that the column lies inside the plane.
    pub fn stateColumn(stage: Stage, plane: []f64, offsets: Offsets, index: u32) []f64 {
        const first = (@as(usize, offsets.first_state) + @as(usize, index) * offsets.instance_count) * stage.lane_count;
        const len = @as(usize, offsets.instance_count) * stage.lane_count;
        assert(plane.len == stage.state.committed.len);
        assert(first + len <= plane.len);
        return plane[first..][0..len];
    }
};

/// Whether a lane batch's `linearize` evaluates every instance (`none`) or
/// keeps linear models on a budget (`budget`, once `Stage.replay` gave it
/// one); `plan.Bypass` names the same choice.
pub const Bypass = enum { none, budget };

/// Transistors of one batch from which closing them over their inner nodes
/// is no slower than leaving those in the matrix: four are closed side by
/// side, and fewer pay for four (DECISIONS DN4).
const closed_least = 3;

/// How many committed state fields one instance of `batch` holds: its
/// model's `State` fields, or none.
pub fn stateCount(batch: Batch) u32 {
    return device.layoutOf(device.kindOf(batch)).state_count;
}

/// The column pointers a production batch's library calls take at most
/// (`run.zig`'s `Pointers`): the iterate and the point, the fields and the
/// state, then the outputs. None for a hand-written model.
pub fn columnsNeeded(batch: Batch) usize {
    const kind = device.kindOf(batch);
    if (device.handWrittenOf(kind) != null) return 0;
    const record = device.layoutOf(kind);
    return 2 * @as(usize, record.unknown_count) + record.field_count + record.state_count + @max(record.linearize_count, record.state_count);
}

comptime {
    assert(@sizeOf(Offsets) == 28);
}
