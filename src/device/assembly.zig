//! The device stage of the spine: a circuit and an unknown plane in, every
//! batch evaluated into the staging plane and a destination plane pulled
//! out of it. This is where the device kernels are driven, so it is also
//! where the `evaluate` and `assemble` regions open: once per batch and
//! once per destination plane, never per element. The layout (where each
//! batch's columns and cells sit, and which plane entry each terminal
//! reads) lives as long as the topology; the stage (the gathered columns,
//! the per-lane instance fields and the staged cells) as long as one lane
//! batch. Dispatch on the device kind is one switch per batch.
//! For a Newton iteration, `linearize` evaluates the batches of one value
//! plane, and a batch whose model declares `limit` is evaluated at its
//! unknowns limited against the point it was last evaluated at, with its
//! currents carried back to the iterate along its own Jacobian
//! (`kernel.limit`); the limited point is kept in the stage for the next
//! iteration. A stateful model reads its committed state plane while it is
//! evaluated; `accept` writes the pending plane from a point, and the
//! caller commits, snapshots and restores through `Stage.state`
//! (`events.state.Planes`).
//! Root of the `assembly` module: imports `core`, `probe`, `exec`, `events`,
//! `device` and `kernel`. It sits above `kernel`, which is why it is not part of
//! the `device` module beside it.
//! Cites: build brief 4.2, 4.3 and 4.11; docs/ARCHITECTURE.md section 3
//! (stages 7 and 8); ngspice `niiter.c` (limiting inside the load) through
//! the `spice-engine` skill's NUMERICS.md; build brief 4.4 and 4.7 (the
//! state protocol); docs/DECISIONS.md D8.
//!
//! Contents:
//! - `pub const Mode`: `linearize` or `residual`, from the contract.
//! - `pub const Site = struct`: where a region is recorded.
//! - `pub const Offsets = struct`: where one batch sits in the layout.
//! - `pub fn stateCount(batch: Batch) u32`: the committed state fields of one instance of a batch.
//! - `pub const Layout = struct`: the offsets of every batch and the gather tape.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Layout`
//!     - `pub fn deinit(layout: *Layout, gpa: Allocator) void`
//!     - `pub fn cell(layout: Layout, batch: BatchId, output: u32, instance: u32) u32`
//! - `pub const Stage = struct`: the planes of one lane batch.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32) Allocator.Error!Stage`
//!     - `pub fn deinit(stage: *Stage, gpa: Allocator) void`
//!     - `pub fn field(stage: Stage, offsets: Offsets, index: u8) []f64`
//!     - `pub fn stateColumn(stage: Stage, plane: []f64, offsets: Offsets, index: u32) []f64`
//! - `pub fn evaluate(mode: Mode, circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site) void`
//! - `pub fn seedLimits(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool) void`
//! - `pub fn linearize(plane: ValuePlane, circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site) void`
//! - `pub fn limitedLanes(circuit: *const Circuit, layout: Layout, stage: Stage, limited: []bool) void`
//! - `pub fn accept(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn assemble(map: PullMap, stage: Stage, plane: []f64, pool: *exec.Pool, width: exec.Width, site: Site) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const events = @import("events");
const device = @import("device");
const kernel = @import("kernel");
const staging = device.staging;
const contract = device.contract;
const Circuit = core.circuit.Circuit;
const Batch = core.circuit.Batch;
const BatchId = core.circuit.BatchId;
const ValuePlane = core.circuit.ValuePlane;
const PullMap = staging.PullMap;

/// `linearize` or `residual`: which planes an evaluation fills.
pub const Mode = contract.Mode;

/// Where a region is recorded: the clock, the ledger, and the worker and
/// query it is charged to. The thread that calls `evaluate` or `assemble`
/// must be `worker`.
pub const Site = struct { io: std.Io, ledger: *probe.Ledger, worker: u32, query: core.QueryId };

/// Where one batch sits in the layout, in columns of `instance_count`
/// entries: its unknown columns, its field columns, its committed state
/// columns and its staging cells.
pub const Offsets = struct { first_unknown: u32, first_field: u32, first_state: u32, first_cell: u32, instance_count: u32 };

/// The offsets of every batch and the gather tape, built once per topology.
/// Cells are laid out for `linearize`; `residual` stages into the first
/// cells of the same range.
pub const Layout = struct {
    /// One row per batch, in batch order.
    offsets: []const Offsets,
    /// The plane entry each instance reads for each of its unknowns: one
    /// array per unknown of a batch, at `Offsets.first_unknown`. A ground
    /// terminal names entry `entry_count - 1`, which the plane keeps at zero.
    entries: []const u32,
    /// Entries of the unknown plane: the circuit's unknowns, then ground.
    entry_count: u32,
    /// Instance field values of all batches together.
    field_count: u32,
    /// Committed state values of all batches together.
    state_count: u32,
    /// Staging cells of all batches together.
    cell_count: u32,

    /// Lays out `circuit`: unknown `u` reads plane entry `u`, as the
    /// circuit numbers its unknowns. Caller owns the layout and must
    /// `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Layout {
        const offsets = try gpa.alloc(Offsets, circuit.batches.len);
        errdefer gpa.free(offsets);
        var unknowns: u64 = 0;
        var fields: u64 = 0;
        var states: u64 = 0;
        var cells: u64 = 0;
        for (circuit.batches, offsets) |batch, *row| {
            row.* = .{
                .first_unknown = @intCast(unknowns),
                .first_field = @intCast(fields),
                .first_state = @intCast(states),
                .first_cell = @intCast(cells),
                .instance_count = batch.instance_count,
            };
            unknowns += @as(u64, batch.terminal_count + batch.internal_count) * batch.instance_count;
            fields += @as(u64, batch.field_count) * batch.instance_count;
            states += @as(u64, stateCount(batch)) * batch.instance_count;
            cells += @as(u64, outputCount(batch)) * batch.instance_count;
            assert(cells <= staging.cell_max);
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
        for (entries) |source| assert(source <= circuit.unknown_count);
        return .{
            .offsets = offsets,
            .entries = entries,
            .entry_count = circuit.unknown_count + 1,
            .field_count = @intCast(fields),
            .state_count = @intCast(states),
            .cell_count = @intCast(cells),
        };
    }

    /// Frees the layout with the `gpa` it was built from.
    pub fn deinit(layout: *Layout, gpa: Allocator) void {
        gpa.free(layout.offsets);
        gpa.free(layout.entries);
        layout.* = undefined;
    }

    /// The staging cell of output `output` of instance `instance` of
    /// `batch`. `output` counts in the order of the mode being staged.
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
    /// The gathered unknowns: what the evaluation kernels read.
    unknowns: []f64,
    /// The instance fields per lane: a sweep or a sample writes its own
    /// parameter values here before it evaluates.
    fields: []f64,
    /// The staged outputs: what the evaluation kernels write and the pull maps read.
    cells: []f64,
    /// The unknowns each limiting batch was last evaluated at by
    /// `linearize`: the previous point its next `limit` reads. Laid out as
    /// `unknowns`; the columns of a batch that does not limit are never
    /// touched (ponytail: one offset serves both planes; size it per
    /// limiting batch if a large model set makes it matter).
    limited: []f64,
    /// The committed state every evaluation of a stateful batch reads, and
    /// the pending state `accept` writes: one entry per state field and
    /// instance, laid out as `fields`. Starts at each model's defaults.
    state: events.state.Planes,

    /// Allocates the planes for `lane_count` lanes and copies every
    /// instance field of `circuit` to every lane. Caller owns the stage and
    /// must `deinit` it with `gpa`.
    /// Asserts that `lane_count >= 1`.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32) Allocator.Error!Stage {
        assert(lane_count >= 1);
        assert(layout.offsets.len == circuit.batches.len);
        const unknowns = try gpa.alloc(f64, layout.entries.len * lane_count);
        errdefer gpa.free(unknowns);
        const fields = try gpa.alloc(f64, @as(usize, layout.field_count) * lane_count);
        errdefer gpa.free(fields);
        const cells = try gpa.alloc(f64, @as(usize, layout.cell_count) * lane_count);
        errdefer gpa.free(cells);
        const limited = try gpa.alloc(f64, unknowns.len);
        errdefer gpa.free(limited);
        var state: events.state.Planes = try .init(gpa, layout.state_count, lane_count);
        errdefer state.deinit(gpa);
        for (circuit.batches, layout.offsets) |batch, row| {
            const lanes = fields[@as(usize, row.first_field) * lane_count ..][0 .. batch.values.len * lane_count];
            for (batch.values, 0..) |value, entry| @memset(lanes[entry * lane_count ..][0..lane_count], value);
        }
        var stage: Stage = .{ .lane_count = lane_count, .unknowns = unknowns, .fields = fields, .cells = cells, .limited = limited, .state = state };
        for (circuit.batches, layout.offsets) |batch, row| switch (device.kindOf(batch)) {
            inline else => |kind| {
                const D = device.Device(kind);
                inline for (comptime kernel.evaluate.stateNames(D), 0..) |name, index| {
                    const default = @field(D.State{}, name);
                    @memset(stage.stateColumn(state.committed, row, index), default);
                    @memset(stage.stateColumn(state.pending, row, index), default);
                }
            },
        };
        return stage;
    }

    /// Frees the planes with the `gpa` they were allocated from.
    pub fn deinit(stage: *Stage, gpa: Allocator) void {
        gpa.free(stage.unknowns);
        gpa.free(stage.fields);
        gpa.free(stage.cells);
        gpa.free(stage.limited);
        stage.state.deinit(gpa);
        stage.* = undefined;
    }

    /// Instance field `index` of the batch at `offsets`: one value per
    /// instance and lane.
    /// Asserts that the column lies inside the field plane.
    pub fn field(stage: Stage, offsets: Offsets, index: u8) []f64 {
        const first = (@as(usize, offsets.first_field) + @as(usize, index) * offsets.instance_count) * stage.lane_count;
        const len = @as(usize, offsets.instance_count) * stage.lane_count;
        assert(first + len <= stage.fields.len);
        return stage.fields[first..][0..len];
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

/// How many committed state fields one instance of `batch` holds: its
/// model's `State` fields, or none.
pub fn stateCount(batch: Batch) u32 {
    return switch (device.kindOf(batch)) {
        inline else => |kind| comptime @intCast(kernel.evaluate.stateNames(device.Device(kind)).len),
    };
}

/// Evaluates every batch of `circuit` at the unknowns `x` into the staging
/// cells of `stage`, in `mode`. `x` holds `layout.entry_count` entries of
/// `stage.lane_count` lanes; its last entry is ground. Opens one
/// `evaluate` region per batch, with the batch's instances times lanes as
/// items. The staged bytes do not depend on the pool's worker count, nor on
/// `width`. Allocates nothing.
/// Asserts the size of `x` and that its ground entry is zero in every lane.
pub fn evaluate(
    mode: Mode,
    circuit: *const Circuit,
    layout: Layout,
    stage: *Stage,
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
    site: Site,
) void {
    const lane_count = stage.lane_count;
    assert(x.len == @as(usize, layout.entry_count) * lane_count);
    for (x[x.len - lane_count ..]) |ground| assert(ground == 0);
    for (circuit.batches, layout.offsets) |batch, offsets| {
        const scope = probe.begin(site.io);
        switch (device.kindOf(batch)) {
            inline else => |kind| switch (mode) {
                inline else => |m| evaluateBatch(kind, m, batch, offsets, layout, stage, x, pool, width),
            },
        }
        const items = @as(u64, batch.instance_count) * lane_count;
        probe.end(scope, site.io, site.ledger, site.worker, site.query, .evaluate, items);
    }
}

/// Makes `x` the previous point of every limiting batch, so that the first
/// `linearize` of a Newton solve evaluates each at its own unknowns. Call
/// it once before the first iteration. Allocates nothing.
/// Asserts the size of `x`.
pub fn seedLimits(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool) void {
    assert(x.len == @as(usize, layout.entry_count) * stage.lane_count);
    for (circuit.batches, layout.offsets) |batch, offsets| switch (device.kindOf(batch)) {
        inline else => |kind| if (comptime contract.declares(device.Device(kind), .limit)) {
            _ = gather(contract.unknownCount(device.Device(kind)), stage.limited, offsets, layout, stage.lane_count, x, pool);
        },
    };
}

/// Evaluates, for one Newton iteration at the unknowns `x`, every batch of
/// `circuit` that stamps `plane`, in `linearize`. A batch whose model
/// declares `limit` is evaluated at the point its `limit` hook gives from
/// `x` and from its previous point in `stage.limited`, and its staged `f`
/// is then carried back to `x` along its staged `g`; `stage.limited` keeps
/// that point for the next iteration. Every other batch is evaluated as
/// `evaluate` evaluates it. Opens one `evaluate` region per batch, with the
/// batch's instances times lanes as items; the limiting kernels run inside
/// it. The staged bytes do not depend on the worker count, nor on `width`.
/// Allocates nothing.
/// Asserts the size of `x` and that its ground entry is zero in every lane.
pub fn linearize(
    plane: ValuePlane,
    circuit: *const Circuit,
    layout: Layout,
    stage: *Stage,
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
    site: Site,
) void {
    const lane_count = stage.lane_count;
    assert(x.len == @as(usize, layout.entry_count) * lane_count);
    for (x[x.len - lane_count ..]) |ground| assert(ground == 0);
    for (circuit.batches, layout.offsets) |batch, offsets| {
        if (batch.plane != plane) continue;
        const scope = probe.begin(site.io);
        switch (device.kindOf(batch)) {
            inline else => |kind| linearizeBatch(kind, batch, offsets, layout, stage, x, pool, width),
        }
        const items = @as(u64, batch.instance_count) * lane_count;
        probe.end(scope, site.io, site.ledger, site.worker, site.query, .evaluate, items);
    }
}

/// Writes into `limited` whether each lane had some instance evaluated away
/// from its iterate by the last `linearize`: the lanes a limit hook
/// changed, and the lanes whose iterate is NaN. A Newton step on such a
/// lane is not accepted. Allocates nothing.
/// Asserts that `limited` holds one flag per lane.
pub fn limitedLanes(circuit: *const Circuit, layout: Layout, stage: Stage, limited: []bool) void {
    const lane_count = stage.lane_count;
    assert(limited.len == lane_count);
    @memset(limited, false);
    for (circuit.batches, layout.offsets) |batch, offsets| switch (device.kindOf(batch)) {
        inline else => |kind| if (comptime contract.declares(device.Device(kind), .limit)) {
            const first = @as(usize, offsets.first_unknown) * lane_count;
            const entries = @as(usize, contract.unknownCount(device.Device(kind))) * offsets.instance_count;
            for (0..entries) |entry| {
                const at = first + entry * lane_count;
                for (limited, stage.unknowns[at..][0..lane_count], stage.limited[at..][0..lane_count]) |*flag, iterate, point| {
                    flag.* = flag.* or iterate != point;
                }
            }
        },
    };
}

/// Pulls one destination plane out of the staged cells: every slot of
/// `map` becomes the signed sum of its terms, in term order. Opens one
/// `assemble` region with the slots times lanes as items, as `evaluate`
/// counts instances times lanes. Allocates nothing.
/// Asserts that `plane` holds the map's slots at the stage's lane count.
pub fn assemble(map: PullMap, stage: Stage, plane: []f64, pool: *exec.Pool, width: exec.Width, site: Site) void {
    assert(plane.len == @as(usize, map.slotCount()) * stage.lane_count);
    const scope = probe.begin(site.io);
    kernel.reduce.run(pool, width, map, stage.cells, plane, stage.lane_count);
    const items = @as(u64, map.slotCount()) * stage.lane_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .assemble, items);
}

/// Writes into the pending state plane, for every batch whose model
/// declares `State`, the state its `accept` gives at the unknowns `x`: what
/// an accepted point leaves. The caller then commits it
/// (`stage.state.commit`) or drops it (`discard`). Opens one `evaluate`
/// region per such batch, with its instances times lanes as items. The
/// pending bytes do not depend on the worker count, nor on `width`.
/// Allocates nothing.
/// Asserts the size of `x` and that its ground entry is zero in every lane.
pub fn accept(
    circuit: *const Circuit,
    layout: Layout,
    stage: *Stage,
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
    site: Site,
) void {
    const lane_count = stage.lane_count;
    assert(x.len == @as(usize, layout.entry_count) * lane_count);
    for (x[x.len - lane_count ..]) |ground| assert(ground == 0);
    for (circuit.batches, layout.offsets) |batch, offsets| switch (device.kindOf(batch)) {
        inline else => |kind| if (comptime contract.declares(device.Device(kind), .State)) {
            const scope = probe.begin(site.io);
            acceptBatch(kind, batch, offsets, layout, stage, x, pool, width);
            const items = @as(u64, batch.instance_count) * lane_count;
            probe.end(scope, site.io, site.ledger, site.worker, site.query, .evaluate, items);
        },
    };
}

comptime {
    assert(@sizeOf(Offsets) == 20);
}

// ---- private ----

/// Staging cells per instance of `batch`: its outputs in `linearize`, the
/// larger of the two modes.
fn outputCount(batch: Batch) u32 {
    return switch (device.kindOf(batch)) {
        inline else => |kind| contract.outputCount(device.Device(kind), .linearize),
    };
}

/// Gathers the unknowns of one batch and runs its evaluation kernel.
fn evaluateBatch(
    comptime kind: device.Kind,
    comptime mode: Mode,
    batch: Batch,
    offsets: Offsets,
    layout: Layout,
    stage: *Stage,
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
) void {
    const D = device.Device(kind);
    assert(batch.instance_count == offsets.instance_count);
    assert(batch.terminal_count + batch.internal_count == contract.unknownCount(D));
    const columns = gather(contract.unknownCount(D), stage.unknowns, offsets, layout, stage.lane_count, x, pool);
    runEvaluation(kind, mode, batch, offsets, stage, columns, pool, width);
}

/// `evaluateBatch` in `linearize` for a Newton iteration: a model that
/// declares `limit` is limited, evaluated at its point and shifted back.
fn linearizeBatch(
    comptime kind: device.Kind,
    batch: Batch,
    offsets: Offsets,
    layout: Layout,
    stage: *Stage,
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
) void {
    const D = device.Device(kind);
    if (comptime !contract.declares(D, .limit)) return evaluateBatch(kind, .linearize, batch, offsets, layout, stage, x, pool, width);
    const n = contract.unknownCount(D);
    const lane_count = stage.lane_count;
    const count = offsets.instance_count;
    assert(batch.instance_count == count);
    const iterate = gather(n, stage.unknowns, offsets, layout, lane_count, x, pool);
    const point = columnsOf(n, stage.limited, offsets, lane_count);

    const Limit = kernel.limit.Limit(D);
    var limit: exec.HostArgs(Limit) = undefined;
    limit.inputs[0..n].* = iterate;
    limit.inputs[n..][0..n].* = point;
    inline for (2 * n..Limit.input_count) |input| limit.inputs[input] = stage.field(offsets, @intCast(input - 2 * n));
    limit.outputs = point;
    limit.params = device.modelOf(kind, batch);
    exec.map(Limit, pool, width, limit);

    runEvaluation(kind, .linearize, batch, offsets, stage, point, pool, width);

    const Shift = kernel.limit.Shift(D);
    var shift: exec.HostArgs(Shift) = undefined;
    shift.inputs[0..n].* = iterate;
    shift.inputs[n..][0..n].* = point;
    inline for (2 * n..Shift.input_count) |input| {
        shift.inputs[input] = staging.column(f64, stage.cells, offsets.first_cell, count, input - 2 * n, lane_count);
    }
    inline for (&shift.outputs, 0..) |*column, output| {
        column.* = staging.column(f64, stage.cells, offsets.first_cell, count, output, lane_count);
    }
    shift.params = .{};
    exec.map(Shift, pool, width, shift);
}

/// Gathers the `n` unknowns of the batch at `offsets` from `x` into their
/// columns of `plane` (`stage.unknowns` or `stage.limited`), and returns the columns.
fn gather(
    comptime n: comptime_int,
    plane: []f64,
    offsets: Offsets,
    layout: Layout,
    lane_count: u32,
    x: []const f64,
    pool: *exec.Pool,
) [n][]f64 {
    const columns = columnsOf(n, plane, offsets, lane_count);
    const count = offsets.instance_count;
    // ponytail: one pool run per unknown column. Gather a batch's columns in
    // one run when the bench's schedule region shows the wake-ups.
    inline for (columns, 0..) |column, unknown| {
        const first = offsets.first_unknown + unknown * count;
        kernel.gather.run(pool, x, lane_count, layout.entries[first..][0..count], column);
    }
    return columns;
}

/// Gathers the unknowns of one stateful batch and runs its accept kernel
/// into the pending state plane.
fn acceptBatch(
    comptime kind: device.Kind,
    batch: Batch,
    offsets: Offsets,
    layout: Layout,
    stage: *Stage,
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
) void {
    const D = device.Device(kind);
    assert(batch.instance_count == offsets.instance_count);
    const columns = gather(contract.unknownCount(D), stage.unknowns, offsets, layout, stage.lane_count, x, pool);
    const K = kernel.accept.Accept(D);
    var args: exec.HostArgs(K) = undefined;
    inputColumns(D, &args.inputs, offsets, stage.*, columns);
    inline for (&args.outputs, 0..) |*column, index| column.* = stage.stateColumn(stage.state.pending, offsets, index);
    args.params = device.modelOf(kind, batch);
    exec.map(K, pool, width, args);
}

/// The input columns every kernel of `D` that evaluates it reads: the
/// unknown columns `columns`, the instance fields, then the committed state.
fn inputColumns(comptime D: type, inputs: [][]const f64, offsets: Offsets, stage: Stage, columns: [contract.unknownCount(D)][]f64) void {
    const unknown_count = columns.len;
    const field_count = @typeInfo(D.Instance).@"struct".field_names.len;
    const state_count = comptime kernel.evaluate.stateNames(D).len;
    assert(inputs.len == unknown_count + field_count + state_count);
    inline for (columns, 0..) |column, unknown| inputs[unknown] = column;
    inline for (0..field_count) |index| inputs[unknown_count + index] = stage.field(offsets, index);
    inline for (0..state_count) |index| {
        inputs[unknown_count + field_count + index] = stage.stateColumn(stage.state.committed, offsets, index);
    }
}

/// The `n` unknown columns of the batch at `offsets` in `plane`.
fn columnsOf(comptime n: comptime_int, plane: []f64, offsets: Offsets, lane_count: u32) [n][]f64 {
    const count = offsets.instance_count;
    var columns: [n][]f64 = undefined;
    inline for (&columns, 0..) |*column, unknown| {
        const first = offsets.first_unknown + unknown * count;
        column.* = plane[@as(usize, first) * lane_count ..][0 .. @as(usize, count) * lane_count];
    }
    return columns;
}

/// Runs the evaluation kernel of one batch on the unknown columns `columns`.
fn runEvaluation(
    comptime kind: device.Kind,
    comptime mode: Mode,
    batch: Batch,
    offsets: Offsets,
    stage: *Stage,
    columns: [contract.unknownCount(device.Device(kind))][]f64,
    pool: *exec.Pool,
    width: exec.Width,
) void {
    const D = device.Device(kind);
    const K = kernel.evaluate.Evaluate(D, mode);
    var args: exec.HostArgs(K) = undefined;
    inputColumns(D, &args.inputs, offsets, stage.*, columns);
    inline for (&args.outputs, 0..) |*column, output| {
        column.* = staging.column(f64, stage.cells, offsets.first_cell, offsets.instance_count, output, stage.lane_count);
    }
    args.params = device.modelOf(kind, batch);
    exec.map(K, pool, width, args);
}
