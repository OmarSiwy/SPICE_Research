//! Charge/flux MNA, the f/q split: a circuit and its device layout in, the
//! system `f(x) + dq(x)/dt = 0` it is written as out. Unknowns are the
//! circuit's own (node voltages, one branch current per voltage source,
//! the devices' internal unknowns), so a device row lands in the unknown
//! its terminal or internal unknown names. Built once per topology: one
//! sparsity pattern for `G = df/dx` and one for `C = dq/dx`, each the union
//! of every contribution, and per value plane the pull map of the
//! contributions that plane stamps. The step-size plane (linear elements
//! and devices whose Jacobians are constant) is stamped once per step size;
//! the iteration plane (every other device) is pulled every Newton
//! iteration. Device values reach a plane only through the device stage's
//! staging cells and the fixed-order reduce; linear elements are stamped by
//! slot in table order, once per step size.
//! The Newton system at an iterate `x` is written in delta form: the
//! Jacobian `J = G_step + G_iteration`, the residual
//! `r = G_step x + offset + f_iteration`, where `offset` holds the
//! constant devices' currents at zero and minus each source's value on its
//! branch row, so the step `dx` solves `J dx = -r`.
//! Cites: circuit-sim-by-hand `formulations/03-charge-flux-mna-hub.md`
//! (the f/q split, sections 1 and 2) and `README.md` (the analysis-by-
//! formulation matrix this file's `provides` reproduces); Nagel 1975 eq.
//! 3.28 (the MNA block system) through the `spice-engine` skill, step 1;
//! build brief 4.2 ("Two value planes"), 4.3 and 4.5.
//!
//! Contents:
//! - `pub const name`, `pub const provides`: the technique's declarations.
//! - `pub const Pulls = struct`: the pull maps of one plane, one per value plane.
//! - `pub const Matrix = struct`: a matrix plane's pattern, pulls and linear stamps.
//! - `pub const System = struct`: the system of one topology.
//!     - `pub fn deinit(system: *System) void`
//! - `pub const Planes = struct`: the values of one lane batch.
//!     - `pub fn init(gpa: Allocator, system: *const System, lane_count: u32) Allocator.Error!Planes`
//!     - `pub fn deinit(planes: *Planes, gpa: Allocator) void`
//! - `pub fn unknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System`
//! - `pub fn stampLinear(system: *const System, circuit: *const Circuit, stage: assembly.Stage, planes: *Planes, volts: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//! - `pub fn assemble(system: *const System, stage: assembly.Stage, planes: *Planes, x: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//! - `pub fn capacitance(system: *const System, stage: assembly.Stage, planes: *Planes, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const probe = @import("probe");
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const assembly = @import("assembly");
const solver = @import("solver");
const contract = device.contract;
const Circuit = core.circuit.Circuit;
const Batch = core.circuit.Batch;
const UnknownId = core.UnknownId;
const Term = device.staging.Term;
const PullMap = device.staging.PullMap;

/// The registry's name of this technique.
pub const name = "charge_flux_mna";

/// The codes a formulation answers for, of R1 to R11: the f/q split (R1),
/// `G` and `C` exposed as the devices' own Jacobians (R2), index at most
/// one with a consistent start (R4; a CV loop or an LI cutset is a property
/// of the circuit, refused at its build), and ports, which are source
/// branches with a reference impedance (R11). R3 and R7 are the devices',
/// R5, R6, R8 and R9 the solvers'; R10 is needed by no analysis of the
/// matrix. With these, every analysis the matrix marks native for f/q MNA
/// has what it needs from the formulation (`tests/slice.zig`).
pub const provides: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one, .ports });

/// The pull map of each value plane over one plane's slots.
pub const Pulls = struct {
    /// Devices whose Jacobians are constant, pulled once per step size.
    step: PullMap,
    /// Every other device, pulled every Newton iteration.
    iteration: PullMap,
};

/// A matrix plane (`G` or `C`): its pattern, its pulls, and the stamps of
/// the linear elements, one slot and one value each, in table order.
pub const Matrix = struct {
    pattern: core.pattern.Pattern,
    pulls: Pulls,
    linear_slots: []const u32,
    linear_values: []const f64,
};

/// The charge/flux MNA system of one topology, shared by every lane batch
/// on it. Immutable; every slice lives in `arena`.
pub const System = struct {
    arena: std.heap.ArenaAllocator,
    /// The unknowns: the circuit's, in its order.
    unknown_count: u32,
    /// Per unknown, whether it is a node voltage (tested on `vntol`) or a
    /// current (`abstol`). An internal unknown of a device is taken for a
    /// current, as the only one the shipped models have is LRS's branch.
    voltage: []const bool,
    /// `G = df/dx`.
    conductance: Matrix,
    /// `C = dq/dx`.
    capacitance: Matrix,
    /// `f`, one slot per unknown.
    currents: Pulls,
    /// The branch row of each voltage source, in table order.
    source_rows: []const u32,

    /// Frees everything the system holds.
    pub fn deinit(system: *System) void {
        assert(system.voltage.len == system.unknown_count);
        system.arena.deinit();
        system.* = undefined;
    }
};

/// The values of one lane batch on one system, each with the lanes of an
/// entry adjacent. Owned by the caller of `init`.
pub const Planes = struct {
    lane_count: u32,
    /// The one allocation every plane below is a part of.
    memory: []f64,
    /// `G`'s step-size plane, one value per slot of `conductance`.
    conductance_step: []f64,
    /// `C`'s step-size plane, one value per slot of `capacitance`.
    capacitance_step: []f64,
    /// The residual's constant part, one value per unknown.
    offset: []f64,
    /// `J` at the iterate.
    jacobian: []f64,
    /// `C` at the last evaluation.
    capacitance: []f64,
    /// `r` at the iterate.
    residual: []f64,
    /// `G_step x`, then the devices' currents: `assemble`'s scratch.
    scratch: [2][]f64,

    /// Allocates the planes of `lane_count` lanes. Caller owns the result
    /// and must `deinit` it with `gpa`.
    /// Asserts that `lane_count >= 1`.
    pub fn init(gpa: Allocator, system: *const System, lane_count: u32) Allocator.Error!Planes {
        assert(lane_count >= 1);
        const g: usize = system.conductance.pattern.slotCount();
        const c: usize = system.capacitance.pattern.slotCount();
        const n: usize = system.unknown_count;
        const memory = try gpa.alloc(f64, (2 * g + 2 * c + 4 * n) * lane_count);
        var rest = memory;
        var planes: Planes = undefined;
        planes.lane_count = lane_count;
        planes.memory = memory;
        inline for (.{ "conductance_step", "jacobian" }) |field| @field(planes, field) = take(&rest, g * lane_count);
        inline for (.{ "capacitance_step", "capacitance" }) |field| @field(planes, field) = take(&rest, c * lane_count);
        inline for (.{ "offset", "residual" }) |field| @field(planes, field) = take(&rest, n * lane_count);
        for (&planes.scratch) |*plane| plane.* = take(&rest, n * lane_count);
        assert(rest.len == 0);
        return planes;
    }

    /// Frees the planes with the `gpa` that `init` allocated them from.
    pub fn deinit(planes: *Planes, gpa: Allocator) void {
        gpa.free(planes.memory);
        planes.* = undefined;
    }
};

/// A slot or row index that names nothing: a contribution to ground.
const none = std.math.maxInt(u32);

/// Which value plane a contribution belongs to.
const Kind = enum(u8) { step, iteration, linear };

/// A device row one output enters, and whether it enters negated.
const Stamp = struct { row: u8, negate: bool };

/// The contributions of one plane, one array per field. Device
/// contributions name a staging cell; linear ones carry their value.
const Contributions = struct {
    rows: []UnknownId,
    columns: []UnknownId,
    kinds: []Kind,
    terms: []Term,
    values: []f64,

    fn deinit(list: *Contributions, gpa: Allocator) void {
        gpa.free(list.rows);
        gpa.free(list.columns);
        gpa.free(list.kinds);
        gpa.free(list.terms);
        gpa.free(list.values);
    }
};

/// Builds the system of `circuit` on the device layout `layout`: the
/// unknown table, both patterns and every pull map. Allocates into the
/// system's own arena, with scratch from `gpa` freed before it returns.
/// Caller owns the result and must `deinit` it.
pub fn unknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const memory = arena.allocator();
    const n = circuit.unknown_count;
    const voltage = try memory.alloc(bool, n);
    for (voltage, 0..) |*is_voltage, unknown| is_voltage.* = unknown < circuit.nodeCount();
    const sources = circuit.voltage_sources;
    const source_rows = try memory.alloc(u32, sources.volts.len);
    for (source_rows, 0..) |*row, k| row.* = @intCast(sources.first_branch.index() + k);

    const conductance = try matrix(memory, gpa, circuit, layout, .g);
    const capacitance_matrix = try matrix(memory, gpa, circuit, layout, .c);
    var list = try contributions(gpa, circuit, layout, .f);
    defer list.deinit(gpa);
    const rows = try gpa.alloc(u32, list.rows.len);
    defer gpa.free(rows);
    for (rows, list.rows) |*slot, row| slot.* = if (row == .none) none else row.index();
    const currents: Pulls = .{
        .step = try pullOf(memory, n, rows, list, .step),
        .iteration = try pullOf(memory, n, rows, list, .iteration),
    };
    // Last: the arena is copied into the result, so nothing may allocate after it.
    return .{
        .arena = arena,
        .unknown_count = n,
        .voltage = voltage,
        .conductance = conductance,
        .capacitance = capacitance_matrix,
        .currents = currents,
        .source_rows = source_rows,
    };
}

/// The stamp-linear stage: fills the step-size planes of one lane batch
/// from the constant-Jacobian devices, which `stage` must hold evaluated at
/// zero (`assembly.linearize(.step_size, ...)`), and from the linear
/// elements; `volts` holds each voltage source's value per lane,
/// `volts[source * lane_count + lane]`. Opens one `stamp_linear` region,
/// with the slots and rows written times lanes as items. Allocates nothing.
/// Asserts the sizes of the planes.
pub fn stampLinear(
    system: *const System,
    circuit: *const Circuit,
    stage: assembly.Stage,
    planes: *Planes,
    volts: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
    site: assembly.Site,
) void {
    const lane_count = planes.lane_count;
    assert(stage.lane_count == lane_count);
    assert(volts.len == circuit.voltage_sources.volts.len * lane_count);
    const scope = probe.begin(site.io);
    kernel.reduce.run(pool, width, system.conductance.pulls.step, stage.cells, planes.conductance_step, lane_count);
    kernel.reduce.run(pool, width, system.capacitance.pulls.step, stage.cells, planes.capacitance_step, lane_count);
    kernel.reduce.run(pool, width, system.currents.step, stage.cells, planes.offset, lane_count);
    stampElements(system.conductance, planes.conductance_step, lane_count);
    stampElements(system.capacitance, planes.capacitance_step, lane_count);
    for (system.source_rows, 0..) |row, source| {
        for (0..lane_count) |lane| planes.offset[laneIndex(row, lane, lane_count)] -= volts[laneIndex(source, lane, lane_count)];
    }
    const slots = system.conductance.pattern.slotCount() + system.capacitance.pattern.slotCount() + system.unknown_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .stamp_linear, @as(u64, slots) * lane_count);
}

/// The assemble stage of one Newton iteration at the iterate `x`: pulls
/// the iteration plane out of `stage` (which must hold the iteration
/// batches linearised at `x`) and writes `planes.jacobian` and
/// `planes.residual`. Opens one `assemble` region with the slots and rows
/// written times lanes as items. Allocates nothing.
/// Asserts the sizes of `x` and of the planes.
pub fn assemble(
    system: *const System,
    stage: assembly.Stage,
    planes: *Planes,
    x: []const f64,
    pool: *exec.Pool,
    width: exec.Width,
    site: assembly.Site,
) void {
    const lane_count = planes.lane_count;
    assert(stage.lane_count == lane_count);
    assert(x.len == @as(usize, system.unknown_count) * lane_count);
    const scope = probe.begin(site.io);
    const Sum2 = kernel.sum.Sum(2);
    const Sum3 = kernel.sum.Sum(3);
    kernel.reduce.run(pool, width, system.conductance.pulls.iteration, stage.cells, planes.jacobian, lane_count);
    exec.map(Sum2, pool, width, .{ .inputs = .{ planes.conductance_step, planes.jacobian }, .outputs = .{planes.jacobian}, .params = .{} });
    solver.linear.apply(system.conductance.pattern, planes.conductance_step, x, planes.scratch[0], lane_count, pool, width);
    kernel.reduce.run(pool, width, system.currents.iteration, stage.cells, planes.scratch[1], lane_count);
    exec.map(Sum3, pool, width, .{ .inputs = .{ planes.scratch[0], planes.offset, planes.scratch[1] }, .outputs = .{planes.residual}, .params = .{} });
    const slots = system.conductance.pattern.slotCount() + system.unknown_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots) * lane_count);
}

/// Writes `C` at the point the iteration batches of `stage` were last
/// linearised at into `planes.capacitance`. Allocates nothing.
pub fn capacitance(system: *const System, stage: assembly.Stage, planes: *Planes, pool: *exec.Pool, width: exec.Width) void {
    const lane_count = planes.lane_count;
    assert(stage.lane_count == lane_count);
    kernel.reduce.run(pool, width, system.capacitance.pulls.iteration, stage.cells, planes.capacitance, lane_count);
    exec.map(kernel.sum.Sum(2), pool, width, .{ .inputs = .{ planes.capacitance_step, planes.capacitance }, .outputs = .{planes.capacitance}, .params = .{} });
}

comptime {
    assert(@sizeOf(Term) == 4);
}

// ---- private ----

/// Takes the first `len` values of `rest`.
fn take(rest: *[]f64, len: usize) []f64 {
    assert(rest.len >= len);
    const taken = rest.*[0..len];
    rest.* = rest.*[len..];
    return taken;
}

/// A matrix plane: its contributions, the union pattern, both pulls and
/// the linear stamps.
fn matrix(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, comptime plane: contract.Plane) Allocator.Error!Matrix {
    var list = try contributions(gpa, circuit, layout, plane);
    defer list.deinit(gpa);
    const assembled = try core.pattern.build(memory, circuit.unknown_count, list.rows, list.columns);
    const map = assembled.slot_map;
    const slot_of_position = try gpa.alloc(u32, map.cellCount());
    defer gpa.free(slot_of_position);
    @memset(slot_of_position, none);
    for (0..assembled.pattern.slotCount()) |slot| {
        for (map.segment_starts[slot]..map.segment_starts[slot + 1]) |position| slot_of_position[position] = @intCast(slot);
    }
    const slots = try gpa.alloc(u32, list.rows.len);
    defer gpa.free(slots);
    var linear_count: usize = 0;
    for (slots, map.cell_of, list.kinds) |*slot, position, kind| {
        slot.* = slot_of_position[position.index()];
        linear_count += @intFromBool(kind == .linear and slot.* != none);
    }
    const linear_slots = try memory.alloc(u32, linear_count);
    const linear_values = try memory.alloc(f64, linear_count);
    var next: usize = 0;
    for (slots, list.kinds, list.values) |slot, kind, value| {
        if (kind != .linear or slot == none) continue;
        linear_slots[next] = slot;
        linear_values[next] = value;
        next += 1;
    }
    assert(next == linear_count);
    return .{
        .pattern = assembled.pattern,
        .pulls = .{
            .step = try pullOf(memory, assembled.pattern.slotCount(), slots, list, .step),
            .iteration = try pullOf(memory, assembled.pattern.slotCount(), slots, list, .iteration),
        },
        .linear_slots = linear_slots,
        .linear_values = linear_values,
    };
}

/// The pull map of the contributions of `kind` over `slot_count` slots:
/// slot `s` sums its own contributions in contribution order. `slots` names
/// each contribution's slot, `none` for ground.
fn pullOf(memory: Allocator, slot_count: u32, slots: []const u32, list: Contributions, kind: Kind) Allocator.Error!PullMap {
    assert(slots.len == list.kinds.len);
    const segment_starts = try memory.alloc(u32, @as(usize, slot_count) + 1);
    @memset(segment_starts, 0);
    for (slots, list.kinds) |slot, of| {
        if (of == kind and slot != none) segment_starts[slot + 1] += 1;
    }
    for (segment_starts[1..], segment_starts[0..slot_count]) |*end, start| end.* += start;
    const terms = try memory.alloc(Term, segment_starts[slot_count]);
    const filled = try memory.alloc(u32, slot_count);
    defer memory.free(filled);
    @memset(filled, 0);
    for (slots, list.kinds, list.terms) |slot, of, term| {
        if (of != kind or slot == none) continue;
        terms[segment_starts[slot] + filled[slot]] = term;
        filled[slot] += 1;
    }
    const map: PullMap = .{ .segment_starts = segment_starts, .terms = terms };
    assert(map.slotCount() == slot_count);
    return map;
}

/// Every contribution to `plane`: the devices' staged outputs, then, for
/// `G` and `C`, the linear elements' stamps. Rows and columns are unknowns
/// (`none` for ground); the column of `f` is unknown 0.
fn contributions(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, comptime plane: contract.Plane) Allocator.Error!Contributions {
    const count = devices(circuit, layout, plane, null) + linear(circuit, plane, null, 0);
    var list: Contributions = undefined;
    list.rows = try gpa.alloc(UnknownId, count);
    errdefer gpa.free(list.rows);
    list.columns = try gpa.alloc(UnknownId, count);
    errdefer gpa.free(list.columns);
    list.kinds = try gpa.alloc(Kind, count);
    errdefer gpa.free(list.kinds);
    list.terms = try gpa.alloc(Term, count);
    errdefer gpa.free(list.terms);
    list.values = try gpa.alloc(f64, count);
    errdefer gpa.free(list.values);
    const from_devices = devices(circuit, layout, plane, &list);
    const written = linear(circuit, plane, &list, from_devices);
    assert(from_devices + written == count);
    return list;
}

/// Writes (or, with no list, counts) the device contributions to `plane`:
/// batch by batch, output by output, instance by instance. A charge site
/// enters each row it is stamped in, negated for a minus stamp.
fn devices(circuit: *const Circuit, layout: assembly.Layout, comptime plane: contract.Plane, list: ?*Contributions) u32 {
    var next: u32 = 0;
    for (circuit.batches, 0..) |batch, batch_index| switch (device.kindOf(batch)) {
        inline else => |kind| {
            const D = device.Device(kind);
            const kind_of: Kind = if (batch.plane == .step_size) .step else .iteration;
            inline for (comptime contract.outputs(D, .linearize), 0..) |output, index| {
                if (comptime output.plane != plane) continue;
                const stamps = comptime stampsOf(D, plane, output.row);
                for (0..batch.instance_count) |at| {
                    const instance: u32 = @intCast(at);
                    const cell = layout.cell(.from(batch_index), index, instance);
                    inline for (stamps) |stamp| {
                        if (list) |out| {
                            out.rows[next] = unknownOf(batch, stamp.row, instance);
                            out.columns[next] = if (plane == .g or plane == .c) unknownOf(batch, output.column, instance) else .from(0);
                            out.kinds[next] = kind_of;
                            out.terms[next] = .{ .cell = @intCast(cell), .negate = stamp.negate };
                            out.values[next] = 0;
                        }
                        next += 1;
                    }
                }
            }
        },
    };
    return next;
}

/// The rows one output of device `D` enters, with their signs: its own row
/// for `f` and `g`, the rows its site is stamped in for `q` and `c`.
fn stampsOf(comptime D: type, comptime plane: contract.Plane, comptime row: u8) []const Stamp {
    if (plane == .f or plane == .g) return &[_]Stamp{.{ .row = row, .negate = false }};
    var list: []const Stamp = &.{};
    for (D.q_stamps) |stamp| {
        if (stamp.site == row) list = list ++ [_]Stamp{.{ .row = @backingInt(stamp.row), .negate = stamp.sign == .minus }};
    }
    return list;
}

/// The unknown device row or column `unknown` of `instance` lands in: its
/// terminal's node, or its internal unknown.
fn unknownOf(batch: Batch, unknown: u8, instance: u32) UnknownId {
    if (unknown < batch.terminal_count) return Circuit.unknownOf(batch.terminal(unknown)[instance]);
    return batch.internal(unknown - batch.terminal_count, instance);
}

/// Writes (or counts) the linear elements' stamps from position `first`:
/// for `G`, each voltage source's incidences (plus and minus rows take the
/// branch current, the branch row reads the two node voltages) and each
/// resistor's conductance; for `C`, each capacitor. Returns how many.
fn linear(circuit: *const Circuit, comptime plane: contract.Plane, list: ?*Contributions, first: u32) u32 {
    var next = first;
    const Writer = struct {
        fn stamp(out: ?*Contributions, at: *u32, row: core.circuit.NodeId, column: UnknownId, value: f64) void {
            stampUnknowns(out, at, Circuit.unknownOf(row), column, value);
        }
        fn stampUnknowns(out: ?*Contributions, at: *u32, row: UnknownId, column: UnknownId, value: f64) void {
            if (out) |o| {
                o.rows[at.*] = row;
                o.columns[at.*] = column;
                o.kinds[at.*] = .linear;
                o.terms[at.*] = .{ .cell = 0 };
                o.values[at.*] = value;
            }
            at.* += 1;
        }
        fn conductance(out: ?*Contributions, at: *u32, a: core.circuit.NodeId, b: core.circuit.NodeId, value: f64) void {
            stamp(out, at, a, Circuit.unknownOf(a), value);
            stamp(out, at, a, Circuit.unknownOf(b), -value);
            stamp(out, at, b, Circuit.unknownOf(a), -value);
            stamp(out, at, b, Circuit.unknownOf(b), value);
        }
    };
    switch (plane) {
        .g => {
            const sources = circuit.voltage_sources;
            for (sources.plus, sources.minus, 0..) |plus, minus, k| {
                const branch: UnknownId = .from(sources.first_branch.index() + k);
                Writer.stamp(list, &next, plus, branch, 1);
                Writer.stamp(list, &next, minus, branch, -1);
                Writer.stampUnknowns(list, &next, branch, Circuit.unknownOf(plus), 1);
                Writer.stampUnknowns(list, &next, branch, Circuit.unknownOf(minus), -1);
            }
            const resistors = circuit.resistors;
            for (resistors.a, resistors.b, resistors.siemens) |a, b, siemens| Writer.conductance(list, &next, a, b, siemens);
        },
        .c => {
            const grounded = circuit.grounded_capacitors;
            for (grounded.node, grounded.farads) |node, farads| Writer.stamp(list, &next, node, Circuit.unknownOf(node), farads);
            const coupling = circuit.coupling_capacitors;
            for (coupling.a, coupling.b, coupling.farads) |a, b, farads| Writer.conductance(list, &next, a, b, farads);
        },
        .f, .q => {},
    }
    return next - first;
}

/// Adds the linear elements' stamps of `plane` into its step-size values,
/// in table order, every lane alike.
fn stampElements(plane: Matrix, values: []f64, lane_count: u32) void {
    for (plane.linear_slots, plane.linear_values) |slot, value| {
        for (values[@as(usize, slot) * lane_count ..][0..lane_count]) |*lane| lane.* += value;
    }
}
