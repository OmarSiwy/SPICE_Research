//! The device stage of the spine: a circuit and an unknown plane in, every
//! batch evaluated into the staging plane and a destination plane pulled
//! out of it. This is where the device kernels are driven, so it is also
//! where the `evaluate` and `assemble` regions open: once per batch and
//! once per destination plane, never per element. The layout (where each
//! batch's columns and cells sit, and which plane entry each terminal
//! reads) lives as long as the topology; the stage (the gathered columns,
//! the per-lane instance fields and the staged cells) as long as one lane
//! batch. Dispatch on the device kind is one switch per batch.
//! Root of the `assembly` module: imports `core`, `probe`, `exec`, `device`
//! and `kernel`. It sits above `kernel`, which is why it is not part of
//! the `device` module beside it.
//! Cites: build brief 4.2, 4.3 and 4.11; docs/ARCHITECTURE.md section 3
//! (stages 7 and 8).
//!
//! Contents:
//! - `pub const Mode`: `linearize` or `residual`, from the contract.
//! - `pub const Site = struct`: where a region is recorded.
//! - `pub const Offsets = struct`: where one batch sits in the layout.
//! - `pub const Layout = struct`: the offsets of every batch and the gather tape.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Layout`
//!     - `pub fn deinit(layout: *Layout, gpa: Allocator) void`
//!     - `pub fn cell(layout: Layout, batch: BatchId, output: u32, instance: u32) u32`
//! - `pub const Stage = struct`: the planes of one lane batch.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32) Allocator.Error!Stage`
//!     - `pub fn deinit(stage: *Stage, gpa: Allocator) void`
//!     - `pub fn field(stage: Stage, offsets: Offsets, index: u8) []f64`
//! - `pub fn evaluate(mode: Mode, circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site) void`
//! - `pub fn assemble(map: PullMap, stage: Stage, plane: []f64, pool: *exec.Pool, width: exec.Width, site: Site) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const staging = device.staging;
const contract = device.contract;
const Circuit = core.circuit.Circuit;
const Batch = core.circuit.Batch;
const BatchId = core.circuit.BatchId;
const PullMap = staging.PullMap;

/// `linearize` or `residual`: which planes an evaluation fills.
pub const Mode = contract.Mode;

/// Where a region is recorded: the clock, the ledger, and the worker and
/// query it is charged to. The thread that calls `evaluate` or `assemble`
/// must be `worker`.
pub const Site = struct { io: std.Io, ledger: *probe.Ledger, worker: u32, query: core.QueryId };

/// Where one batch sits in the layout, in columns of `instance_count`
/// entries: its unknown columns, its field columns and its staging cells.
pub const Offsets = struct { first_unknown: u32, first_field: u32, first_cell: u32, instance_count: u32 };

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
        var cells: u64 = 0;
        for (circuit.batches, offsets) |batch, *row| {
            row.* = .{
                .first_unknown = @intCast(unknowns),
                .first_field = @intCast(fields),
                .first_cell = @intCast(cells),
                .instance_count = batch.instance_count,
            };
            unknowns += @as(u64, batch.terminal_count + batch.internal_count) * batch.instance_count;
            fields += @as(u64, batch.field_count) * batch.instance_count;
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
                    source.* = batch.internal(@intCast(internal), @intCast(instance)).index();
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
        for (circuit.batches, layout.offsets) |batch, row| {
            const lanes = fields[@as(usize, row.first_field) * lane_count ..][0 .. batch.values.len * lane_count];
            for (batch.values, 0..) |value, entry| @memset(lanes[entry * lane_count ..][0..lane_count], value);
        }
        return .{ .lane_count = lane_count, .unknowns = unknowns, .fields = fields, .cells = cells };
    }

    /// Frees the planes with the `gpa` they were allocated from.
    pub fn deinit(stage: *Stage, gpa: Allocator) void {
        gpa.free(stage.unknowns);
        gpa.free(stage.fields);
        gpa.free(stage.cells);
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
};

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

comptime {
    assert(@sizeOf(Offsets) == 16);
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
    const K = kernel.evaluate.Evaluate(D, mode);
    const unknown_count = contract.unknownCount(D);
    const lane_count = stage.lane_count;
    const count = offsets.instance_count;
    assert(batch.instance_count == count);
    assert(batch.terminal_count + batch.internal_count == unknown_count);

    var args: exec.HostArgs(K) = undefined;
    // ponytail: one pool run per unknown column. Gather a batch's columns in
    // one run when the bench's schedule region shows the wake-ups.
    inline for (0..unknown_count) |unknown| {
        const first = offsets.first_unknown + unknown * count;
        const column = stage.unknowns[@as(usize, first) * lane_count ..][0 .. @as(usize, count) * lane_count];
        kernel.gather.run(pool, x, lane_count, layout.entries[first..][0..count], column);
        args.inputs[unknown] = column;
    }
    inline for (unknown_count..K.input_count) |input| {
        args.inputs[input] = stage.field(offsets, @intCast(input - unknown_count));
    }
    inline for (&args.outputs, 0..) |*column, output| {
        column.* = staging.column(f64, stage.cells, offsets.first_cell, count, output, lane_count);
    }
    args.params = device.modelOf(kind, batch);
    exec.map(K, pool, width, args);
}
