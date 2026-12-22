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
//! iteration, at the slots it touches only (`kernel.pull`). Device values
//! reach a plane only through the device stage's staging cells and the
//! fixed-order pulls; linear elements are stamped by slot in table order,
//! once per step size.
//! The Newton system at an iterate `x` is written in delta form: the
//! Jacobian `J = G_step + G_iteration`, the residual
//! `r = G_step x + offset + f_iteration`, where `offset` holds the
//! constant devices' currents at zero and minus each source's value on its
//! branch row, so the step `dx` solves `J dx = -r`.
//! A transient step adds the companion of `dq/dt`: with each lane's weight
//! `w` of its step and the history `h` its past gives, `J = J_step +
//! G_iteration + w C_iteration` and `r = J_step x + offset + f_iteration +
//! w q_devices + h`, where `J_step = G_step + w C_step` is restamped only
//! when a lane's weight changes and `q_devices` is the devices' charge
//! (the step-size devices' at zero, plus the iteration devices'). `G`'s
//! pattern is the union of `G`'s and `C`'s structure, so an operating
//! point and a transient factor on one pattern.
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
//! - `pub const Companion = struct`: what a transient step adds to the Newton system.
//! - `pub fn unknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System`
//! - `pub fn staticUnknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System`
//! - `pub fn stampLinear(system: *const System, circuit: *const Circuit, stage: assembly.Stage, planes: *Planes, volts: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//! - `pub fn assemble(system: *const System, stage: assembly.Stage, planes: *Planes, x: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//! - `pub fn capacitance(system: *const System, stage: assembly.Stage, planes: *Planes, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn stampCompanion(system: *const System, planes: *const Planes, weights: []const f64, jacobian_step: []f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn assembleTransient(system: *const System, stage: assembly.Stage, planes: *Planes, x: []const f64, companion: Companion, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//! - `pub fn moveTo(system: *const System, circuit: *const Circuit, layout: assembly.Layout, stage: *assembly.Stage, planes: *Planes, step: []const f64, x: []f64, charge: []f64, moved: []f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn assembleAhead(system: *const System, stage: assembly.Stage, planes: *Planes, x: []const f64, weights: []const f64, jacobian_step: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//! - `pub fn stampSources(system: *const System, planes: *Planes, base: []const f64, volts: []const f64) void`
//! - `pub fn deviceCharges(system: *const System, stage: assembly.Stage, planes: *Planes, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn charges(system: *const System, planes: *const Planes, x: []const f64, out: []f64, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const laneIndex = core.lanes.laneIndex;
const probe = @import("probe");
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const assembly = @import("assembly");
const solver = @import("solver");
const contract = device.contract;
const companion = solver.integrate.companion;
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

/// The pull map of each value plane over one row plane's rows.
pub const Pulls = struct {
    /// Devices whose Jacobians are constant, pulled once per step size.
    step: PullMap,
    /// Every other device, pulled every Newton iteration.
    iteration: PullMap,
};

/// A matrix plane (`G` or `C`): its pattern, the pull of its step-size
/// devices (constant Jacobians, pulled once per step size), and the stamps
/// of the linear elements, one slot and one value each, in table order.
/// `G`'s pattern also holds every slot of `C`'s, so it is the pattern
/// every Newton matrix of the topology is factored on.
pub const Matrix = struct {
    pattern: core.pattern.Pattern,
    step: PullMap,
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
    /// The slot of `conductance.pattern` each slot of `capacitance.pattern` lies at.
    capacitance_slots: []const u32,
    /// `C`'s iteration plane: the iteration devices' terms per slot of `capacitance`.
    capacitance_iteration: PullMap,
    /// The iteration plane of every Newton matrix: the slots of
    /// `conductance.pattern` an iteration device's `G` or `C` term lies at,
    /// with those terms.
    jacobian: kernel.pull.Jacobian,
    /// `f`, one slot per unknown.
    currents: Pulls,
    /// `q`, one slot per unknown: each row's charge from the devices.
    charges: Pulls,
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
    /// The step-size devices' charges at zero, one value per unknown.
    charge_offset: []f64,
    /// The devices' charges at the last transient assembly: `charge_offset`
    /// plus the iteration devices' at the iterate.
    charge: []f64,
    /// `J` at the iterate.
    jacobian: []f64,
    /// `C` at the last evaluation.
    capacitance: []f64,
    /// `r` at the iterate; first the step-size plane times the iterate.
    residual: []f64,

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
        inline for (.{ "offset", "residual", "charge_offset", "charge" }) |field| @field(planes, field) = take(&rest, n * lane_count);
        assert(rest.len == 0);
        return planes;
    }

    /// Frees the planes with the `gpa` that `init` allocated them from.
    pub fn deinit(planes: *Planes, gpa: Allocator) void {
        gpa.free(planes.memory);
        planes.* = undefined;
    }
};

/// What a transient step adds to the Newton system of its lanes. Views
/// into the caller's planes, valid for one assembly.
pub const Companion = struct {
    /// Each lane's weight of `C` and of `q`: its step's `current` weight.
    weights: []const f64,
    /// `G_step + w C_step`, on `conductance.pattern` (`stampCompanion`).
    jacobian_step: []const f64,
    /// Per unknown and lane, the part of `dq/dt` the step's past gives.
    history: []const f64,
};

/// A slot or row index that names nothing: a contribution to ground.
const none = std.math.maxInt(u32);

/// Which value plane a contribution belongs to.
const Kind = enum(u8) { step, iteration, linear };

/// The contributions of one plane, one array per field. Device
/// contributions name a staging cell; linear ones carry their value.
const Contributions = struct {
    rows: []UnknownId,
    columns: []UnknownId,
    kinds: []Kind,
    terms: []Term,
    values: []f64,

    const empty: Contributions = .{ .rows = &.{}, .columns = &.{}, .kinds = &.{}, .terms = &.{}, .values = &.{} };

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
    return build(gpa, circuit, layout, true);
}

/// The system of `circuit` with no charge in it, for a session that solves
/// operating points alone: `C` and `q` are empty, and `G`'s pattern holds no
/// slot a capacitor or a device's charge alone would add. A supply mesh
/// whose wires couple through capacitors factors at a fraction of its work.
/// Only `assemble` and `stampLinear` may run on it. Otherwise as `unknowns`.
pub fn staticUnknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System {
    return build(gpa, circuit, layout, false);
}

/// The stamp-linear stage: fills the step-size planes of one lane batch
/// from the constant-Jacobian devices, which `stage` must hold evaluated at
/// zero (`assembly.linearize(.step_size, ...)`), and from the linear
/// elements; `volts` holds each voltage source's value per lane,
/// `volts[laneIndex(source, lane, lane_count)]`. Opens one `stamp_linear` region,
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
    kernel.reduce.run(pool, width, system.conductance.step, stage.cells, planes.conductance_step, lane_count);
    kernel.reduce.run(pool, width, system.capacitance.step, stage.cells, planes.capacitance_step, lane_count);
    kernel.reduce.run(pool, width, system.currents.step, stage.cells, planes.offset, lane_count);
    kernel.reduce.run(pool, width, system.charges.step, stage.cells, planes.charge_offset, lane_count);
    stampElements(system.conductance, planes.conductance_step, lane_count);
    stampElements(system.capacitance, planes.capacitance_step, lane_count);
    for (system.source_rows, 0..) |row, source| {
        for (0..lane_count) |lane| planes.offset[laneIndex(row, lane, lane_count)] -= volts[laneIndex(source, lane, lane_count)];
    }
    const slots = system.conductance.pattern.slotCount() + system.capacitance.pattern.slotCount() + 2 * system.unknown_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .stamp_linear, @as(u64, slots) * lane_count);
}

/// The assemble stage of one Newton iteration at the iterate `x`: pulls
/// the iteration plane out of `stage` (which must hold the iteration
/// batches linearised at `x`) at the slots it touches and writes
/// `planes.jacobian` and `planes.residual`. Opens one `assemble` region
/// with the slots and rows written times lanes as items. Allocates nothing.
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
    kernel.pull.jacobian(pool, width, system.jacobian, planes.conductance_step, stage.cells, null, planes.jacobian, lane_count);
    solver.linear.apply(system.conductance.pattern, planes.conductance_step, x, planes.residual, lane_count, pool, width);
    kernel.pull.residual(pool, width, planes.residual, planes.offset, system.currents.iteration, stage.cells, null, planes.residual, lane_count);
    const slots = system.conductance.pattern.slotCount() + system.unknown_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots) * lane_count);
}

/// Moves every lane by `step` along the linear models of its last
/// evaluation, with no other: `x + step`, the rows' charges `charge + C
/// step` and the staged ones of the devices (`assembly.moveCharges`).
/// `step` is laid out as `linearize`'s `x`, ground's entries zero. Leaves
/// `C step` in `moved` and `C` in `planes.capacitance`. Allocates nothing.
/// Asserts the planes' sizes.
pub fn moveTo(system: *const System, circuit: *const Circuit, layout: assembly.Layout, stage: *assembly.Stage, planes: *Planes, step: []const f64, x: []f64, charge: []f64, moved: []f64, pool: *exec.Pool, width: exec.Width) void {
    const entries = @as(usize, system.unknown_count) * planes.lane_count;
    assert(step.len == entries + planes.lane_count);
    assert(x.len == entries and charge.len == entries and moved.len == entries);
    capacitance(system, stage.*, planes, pool, width);
    solver.linear.apply(system.capacitance.pattern, planes.capacitance, step[0..entries], moved, planes.lane_count, pool, width);
    exec.map(kernel.sum.Sum(2), pool, width, .{ .inputs = .{ x, step[0..entries] }, .outputs = .{x}, .params = .{} });
    exec.map(kernel.sum.Sum(2), pool, width, .{ .inputs = .{ charge, moved }, .outputs = .{charge}, .params = .{} });
    assembly.moveCharges(circuit, layout, stage, step);
}

/// Writes `C` at the point the iteration batches of `stage` were last
/// linearised at into `planes.capacitance`. Allocates nothing.
pub fn capacitance(system: *const System, stage: assembly.Stage, planes: *Planes, pool: *exec.Pool, width: exec.Width) void {
    const lane_count = planes.lane_count;
    assert(stage.lane_count == lane_count);
    kernel.reduce.run(pool, width, system.capacitance_iteration, stage.cells, planes.capacitance, lane_count);
    exec.map(kernel.sum.Sum(2), pool, width, .{ .inputs = .{ planes.capacitance_step, planes.capacitance }, .outputs = .{planes.capacitance}, .params = .{} });
}

/// The step-size plane of a transient: `G_step + w C_step` per lane into
/// `jacobian_step`, on `conductance.pattern`, with `w` each lane's weight
/// of `C`. Run when a lane's weight changes, never per iteration (the
/// caller times it as `stamp_linear`). Allocates nothing. Asserts one
/// weight per lane and a plane of the pattern's size.
pub fn stampCompanion(system: *const System, planes: *const Planes, weights: []const f64, jacobian_step: []f64, pool: *exec.Pool, width: exec.Width) void {
    assert(weights.len == planes.lane_count);
    assert(jacobian_step.len == planes.conductance_step.len);
    @memcpy(jacobian_step, planes.conductance_step);
    companion.scatterScaled(pool, width, weights, system.capacitance_slots, planes.capacitance_step, jacobian_step);
}

/// The assemble stage of one Newton iteration of a transient step at the
/// iterate `x`: `J = J_step + G_iteration + w C_iteration` into
/// `planes.jacobian` (one slot pass, the iteration plane pulled at the
/// slots it touches), the devices' charges into `planes.charge`, and
/// `r = J_step x + offset + f_iteration + w q_devices + history` into
/// `planes.residual` (one row pass after the product); `planes.offset`
/// must hold the sources' values at the step's end. `stage` must hold the
/// iteration batches linearised at `x`. Bitwise the plane-by-plane sums for
/// finite weights, which a step of positive length has. Opens one
/// `assemble` region, its items the slots and rows written times lanes.
/// Allocates nothing. Asserts the sizes of `x` and the companion.
pub fn assembleTransient(
    system: *const System,
    stage: assembly.Stage,
    planes: *Planes,
    x: []const f64,
    step: Companion,
    pool: *exec.Pool,
    width: exec.Width,
    site: assembly.Site,
) void {
    const lane_count = planes.lane_count;
    assert(step.weights.len == lane_count);
    assert(x.len == @as(usize, system.unknown_count) * lane_count);
    assert(step.jacobian_step.len == planes.jacobian.len);
    const scope = probe.begin(site.io);
    kernel.pull.jacobian(pool, width, system.jacobian, step.jacobian_step, stage.cells, step.weights, planes.jacobian, lane_count);
    solver.linear.apply(system.conductance.pattern, step.jacobian_step, x, planes.residual, lane_count, pool, width);
    const charges_part: kernel.pull.Charges = .{ .offset = planes.charge_offset, .pull = system.charges.iteration, .weights = step.weights, .history = step.history, .out = planes.charge };
    kernel.pull.residual(pool, width, planes.residual, planes.offset, system.currents.iteration, stage.cells, charges_part, planes.residual, lane_count);
    const slots = system.conductance.pattern.slotCount() + system.capacitance.pattern.slotCount() + 2 * system.unknown_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots) * lane_count);
}

/// The parts of `assembleTransient` that a step's past does not enter, for
/// a step solved before its past is known (`window`): `J` into
/// `planes.jacobian`, `r` without its dynamic part into `planes.residual`
/// and the devices' charges into `planes.charge`, from which `r = residual +
/// (w charge + history)` has `assembleTransient`'s bits. One `assemble`
/// region, its items as there. Allocates nothing. Asserts the sizes of `x`,
/// the weights and `jacobian_step`.
pub fn assembleAhead(system: *const System, stage: assembly.Stage, planes: *Planes, x: []const f64, weights: []const f64, jacobian_step: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void {
    const lane_count = planes.lane_count;
    assert(weights.len == lane_count);
    assert(x.len == @as(usize, system.unknown_count) * lane_count);
    assert(jacobian_step.len == planes.jacobian.len);
    const scope = probe.begin(site.io);
    kernel.pull.jacobian(pool, width, system.jacobian, jacobian_step, stage.cells, weights, planes.jacobian, lane_count);
    solver.linear.apply(system.conductance.pattern, jacobian_step, x, planes.residual, lane_count, pool, width);
    kernel.pull.residual(pool, width, planes.residual, planes.offset, system.currents.iteration, stage.cells, null, planes.residual, lane_count);
    deviceCharges(system, stage, planes, pool, width);
    const slots = system.conductance.pattern.slotCount() + system.capacitance.pattern.slotCount() + 2 * system.unknown_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots) * lane_count);
}

/// Writes each voltage source's value per lane, `volts[source * lane_count
/// + lane]`, into its branch row of `planes.offset` over `base`, the
/// offset `stampLinear` stamped with every source at zero: the one part of
/// the step-size planes a source's shape moves, so a transient restamps
/// only these rows per attempt. Allocates nothing. Asserts the planes' sizes.
pub fn stampSources(system: *const System, planes: *Planes, base: []const f64, volts: []const f64) void {
    const lane_count = planes.lane_count;
    assert(base.len == planes.offset.len);
    assert(volts.len == system.source_rows.len * lane_count);
    for (system.source_rows, 0..) |row, source| for (0..lane_count) |lane| {
        const at = laneIndex(row, lane, lane_count);
        planes.offset[at] = base[at] - volts[laneIndex(source, lane, lane_count)];
    };
}

/// The devices' charge of every row into `planes.charge`: the step-size
/// devices' at zero plus the iteration devices' that `stage` holds
/// linearised. Allocates nothing.
pub fn deviceCharges(system: *const System, stage: assembly.Stage, planes: *Planes, pool: *exec.Pool, width: exec.Width) void {
    const lane_count = planes.lane_count;
    assert(stage.lane_count == lane_count);
    assert(planes.charge.len == @as(usize, system.unknown_count) * lane_count);
    kernel.reduce.run(pool, width, system.charges.iteration, stage.cells, planes.charge, lane_count);
    exec.map(kernel.sum.Sum(2), pool, width, .{ .inputs = .{ planes.charge_offset, planes.charge }, .outputs = .{planes.charge}, .params = .{} });
}

/// Every row's charge at `x` into `out`: `C_step x` plus the devices'
/// charges, which `planes.charge` must hold at `x` (`deviceCharges` or a
/// transient assembly there). Allocates nothing. Asserts the sizes of `x` and `out`.
pub fn charges(system: *const System, planes: *const Planes, x: []const f64, out: []f64, pool: *exec.Pool, width: exec.Width) void {
    const lane_count = planes.lane_count;
    assert(x.len == @as(usize, system.unknown_count) * lane_count);
    assert(out.len == x.len);
    solver.linear.apply(system.capacitance.pattern, planes.capacitance_step, x, out, lane_count, pool, width);
    exec.map(kernel.sum.Sum(2), pool, width, .{ .inputs = .{ out, planes.charge }, .outputs = .{out}, .params = .{} });
}

comptime {
    assert(@sizeOf(Term) == 4);
    assert(@backingInt(Kind.step) == 0);
    assert(@backingInt(Kind.iteration) == 1);
}

// ---- private ----

/// `unknowns` and `staticUnknowns`: with charges, or without.
fn build(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, charged: bool) Allocator.Error!System {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const memory = arena.allocator();
    const n = circuit.unknown_count;
    const voltage = try memory.alloc(bool, n);
    for (voltage, 0..) |*is_voltage, unknown| is_voltage.* = unknown < circuit.nodeCount();
    const sources = circuit.voltage_sources;
    const source_rows = try memory.alloc(u32, sources.volts.len);
    for (source_rows, 0..) |*row, k| row.* = @intCast(sources.first_branch.index() + k);

    var g_list = try contributions(gpa, circuit, layout, .g);
    defer g_list.deinit(gpa);
    var c_list: Contributions = if (charged) try contributions(gpa, circuit, layout, .c) else .empty;
    defer c_list.deinit(gpa);
    // `G`'s pattern holds `C`'s: one build gives every contribution its slot of `G`.
    const g_count = g_list.rows.len;
    const both = try unionSlots(memory, gpa, n, g_list, c_list);
    defer gpa.free(both.slots);
    // `jacobianPull` reads the iteration plane of `G` and nothing keeps it.
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const conductance = try matrix(memory, scratch.allocator(), gpa, both.pattern, both.slots[0..g_count], g_list);
    const inner = try core.pattern.subset(memory, gpa, both.pattern, both.slots[g_count..]);
    const capacitance_matrix = try matrix(memory, memory, gpa, inner.pattern, both.slots[g_count..], c_list);
    const jacobian = try jacobianPull(memory, gpa, conductance.iteration, capacitance_matrix.iteration, inner.outer_slots);
    var f_list = try contributions(gpa, circuit, layout, .f);
    defer f_list.deinit(gpa);
    const currents = try rowPulls(memory, gpa, n, f_list);
    var q_list: Contributions = if (charged) try contributions(gpa, circuit, layout, .q) else .empty;
    defer q_list.deinit(gpa);
    const charge_pulls = try rowPulls(memory, gpa, n, q_list);
    // Last: the arena is copied into the result, so nothing may allocate after it.
    return .{
        .arena = arena,
        .unknown_count = n,
        .voltage = voltage,
        .conductance = conductance.matrix,
        .capacitance = capacitance_matrix.matrix,
        .capacitance_slots = inner.outer_slots,
        .capacitance_iteration = capacitance_matrix.iteration,
        .jacobian = jacobian,
        .currents = currents,
        .charges = charge_pulls,
        .source_rows = source_rows,
    };
}

/// The pattern of the contributions of `first` and `second` together, and
/// the slot of each (`first`'s, then `second`'s), `none` for ground, the
/// slots from `gpa`.
fn unionSlots(memory: Allocator, gpa: Allocator, unknown_count: u32, first: Contributions, second: Contributions) Allocator.Error!struct { pattern: core.pattern.Pattern, slots: []u32 } {
    const count = first.rows.len + second.rows.len;
    const ends = try gpa.alloc(UnknownId, 2 * count);
    defer gpa.free(ends);
    for ([2][]UnknownId{ ends[0..count], ends[count..] }, [2][]const UnknownId{ first.rows, first.columns }, [2][]const UnknownId{ second.rows, second.columns }) |part, of_first, of_second| {
        @memcpy(part[0..of_first.len], of_first);
        @memcpy(part[of_first.len..], of_second);
    }
    const assembled = try core.pattern.build(memory, unknown_count, ends[0..count], ends[count..]);
    const map = assembled.slot_map;
    const slots = try gpa.alloc(u32, count);
    errdefer gpa.free(slots);
    @memset(slots, none);
    for (0..assembled.pattern.slotCount()) |slot| {
        for (map.segment_starts[slot]..map.segment_starts[slot + 1]) |position| slots[position] = @intCast(slot);
    }
    // `slots` held each position's slot; each contribution reads its own.
    const by_position = try gpa.dupe(u32, slots);
    defer gpa.free(by_position);
    for (slots, map.cell_of) |*slot, position| slot.* = by_position[position.index()];
    return .{ .pattern = assembled.pattern, .slots = slots };
}

/// A matrix plane of the contributions `list` on `pattern`, contribution
/// `k` at slot `slots[k]`: its step pull and linear stamps in `memory`,
/// and its iteration pull in `iteration_memory`.
fn matrix(memory: Allocator, iteration_memory: Allocator, gpa: Allocator, pattern: core.pattern.Pattern, slots: []const u32, list: Contributions) Allocator.Error!struct { matrix: Matrix, iteration: PullMap } {
    assert(slots.len == list.rows.len);
    var linear_count: usize = 0;
    for (slots, list.kinds) |slot, kind| linear_count += @intFromBool(kind == .linear and slot != none);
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
    const pulls = try pullsOf(memory, iteration_memory, gpa, pattern.slotCount(), slots, list);
    return .{
        .matrix = .{ .pattern = pattern, .step = pulls.step, .linear_slots = linear_slots, .linear_values = linear_values },
        .iteration = pulls.iteration,
    };
}

/// The iteration plane of the Newton matrix over the slots of `G`'s pattern
/// it touches: each slot that `g_pull` (over `G`'s slots) or `c_pull`
/// (over `C`'s, lying at `capacitance_slots`) gives a term,
/// ascending, with both segments of terms in their pulls' order.
fn jacobianPull(memory: Allocator, gpa: Allocator, g_pull: PullMap, c_pull: PullMap, capacitance_slots: []const u32) Allocator.Error!kernel.pull.Jacobian {
    const slot_count = g_pull.slotCount();
    assert(c_pull.slotCount() == capacitance_slots.len);
    // The slot of `C`'s pattern lying at each slot of `G`'s, `none` where none does.
    const capacitance_at = try gpa.alloc(u32, slot_count);
    defer gpa.free(capacitance_at);
    @memset(capacitance_at, none);
    for (capacitance_slots, 0..) |slot, inner| capacitance_at[slot] = @intCast(inner);
    var touched: u32 = 0;
    for (0..slot_count) |slot| touched += @intFromBool(segmentOf(g_pull, slot).len + capacitanceAt(c_pull, capacitance_at, slot).len != 0);
    const slots = try memory.alloc(u32, touched);
    const starts = try memory.alloc(u32, 2 * (@as(usize, touched) + 1));
    const conductance_terms = try memory.alloc(Term, g_pull.terms.len);
    const capacitance_terms = try memory.alloc(Term, c_pull.terms.len);
    var next: u32 = 0;
    var filled: [2]u32 = .{ 0, 0 };
    for (0..slot_count) |slot| {
        const segments = [2][]const Term{ segmentOf(g_pull, slot), capacitanceAt(c_pull, capacitance_at, slot) };
        if (segments[0].len + segments[1].len == 0) continue;
        slots[next] = @intCast(slot);
        for (segments, [2][]Term{ conductance_terms, capacitance_terms }, &filled, 0..) |segment, terms, *at, part| {
            starts[part * (touched + 1) + next] = at.*;
            for (terms[at.*..][0..segment.len], segment) |*copied, term| copied.* = term;
            at.* += @intCast(segment.len);
        }
        next += 1;
    }
    assert(next == touched);
    starts[touched] = filled[0];
    starts[2 * touched + 1] = filled[1];
    return .{
        .slots = slots,
        .conductance = .{ .segment_starts = starts[0 .. touched + 1], .terms = conductance_terms[0..filled[0]] },
        .capacitance = .{ .segment_starts = starts[touched + 1 ..], .terms = capacitance_terms[0..filled[1]] },
    };
}

/// The terms of slot `slot` of `map`.
fn segmentOf(map: PullMap, slot: usize) []const Term {
    return map.terms[map.segment_starts[slot]..map.segment_starts[slot + 1]];
}

/// The terms of the slot of `C` lying at slot `slot` of `G`, none where none lies there.
fn capacitanceAt(c_pull: PullMap, capacitance_at: []const u32, slot: usize) []const Term {
    const inner = capacitance_at[slot];
    return if (inner == none) &.{} else segmentOf(c_pull, inner);
}

/// The pull maps of the contributions of `list` over `slot_count` slots,
/// the step plane's in `step_memory` and the iteration plane's in
/// `iteration_memory`: slot `s` of each sums its own contributions of that
/// plane in contribution order. `slots` names each contribution's slot,
/// `none` for ground. Two passes over the list make both.
fn pullsOf(step_memory: Allocator, iteration_memory: Allocator, gpa: Allocator, slot_count: u32, slots: []const u32, list: Contributions) Allocator.Error!Pulls {
    assert(slots.len == list.kinds.len);
    const memories = [2]Allocator{ step_memory, iteration_memory };
    var starts: [2][]u32 = undefined;
    for (&starts, memories) |*plane_starts, memory| {
        plane_starts.* = try memory.alloc(u32, @as(usize, slot_count) + 1);
        @memset(plane_starts.*, 0);
    }
    for (slots, list.kinds) |slot, kind| {
        if (kind != .linear and slot != none) starts[@backingInt(kind)][slot + 1] += 1;
    }
    // Where each slot's next term of each plane goes.
    const cursors = try gpa.alloc(u32, 2 * @as(usize, slot_count));
    defer gpa.free(cursors);
    var terms: [2][]Term = undefined;
    for (starts, &terms, memories, 0..) |plane_starts, *plane_terms, memory, plane| {
        for (plane_starts[1..], plane_starts[0..slot_count]) |*end, start| end.* += start;
        @memcpy(cursors[plane * slot_count ..][0..slot_count], plane_starts[0..slot_count]);
        plane_terms.* = try memory.alloc(Term, plane_starts[slot_count]);
    }
    for (slots, list.kinds, list.terms) |slot, kind, term| {
        if (kind == .linear or slot == none) continue;
        const cursor = &cursors[@as(usize, @backingInt(kind)) * slot_count + slot];
        terms[@backingInt(kind)][cursor.*] = term;
        cursor.* += 1;
    }
    const pulls: Pulls = .{ .step = .{ .segment_starts = starts[0], .terms = terms[0] }, .iteration = .{ .segment_starts = starts[1], .terms = terms[1] } };
    assert(pulls.step.slotCount() == slot_count);
    assert(pulls.iteration.slotCount() == slot_count);
    return pulls;
}

/// The pulls of a row plane, one slot per unknown, for both value planes,
/// from its contributions `list` (of `f` or `q`).
fn rowPulls(memory: Allocator, gpa: Allocator, unknown_count: u32, list: Contributions) Allocator.Error!Pulls {
    const rows = try gpa.alloc(u32, list.rows.len);
    defer gpa.free(rows);
    for (rows, list.rows) |*slot, row| slot.* = if (row == .none) none else row.index();
    return pullsOf(memory, memory, gpa, unknown_count, rows, list);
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
/// batch by batch, output by output, instance by instance, each output at
/// every place it enters (`assembly.placesOf`). Counting takes an output's places
/// times its instances, with no walk of them.
fn devices(circuit: *const Circuit, layout: assembly.Layout, comptime plane: contract.Plane, list: ?*Contributions) u32 {
    var next: u32 = 0;
    const wanted: device.abi.Plane = @fromBackingInt(@backingInt(plane));
    for (circuit.batches, 0..) |batch, batch_index| {
        const record = device.layoutOf(device.kindOf(batch));
        const kind_of: Kind = if (batch.plane == .step_size) .step else .iteration;
        for (layout.staged[batch_index].outputs, 0..) |output, index| {
            if (output.plane != wanted) continue;
            var buffer: [assembly.places_max]assembly.Place = undefined;
            const places = assembly.placesOf(record, output, &buffer);
            const out = list orelse {
                next += @as(u32, @intCast(places.len)) * batch.instance_count;
                continue;
            };
            for (0..batch.instance_count) |at| {
                const instance: u32 = @intCast(at);
                const cell = layout.cell(.from(batch_index), @intCast(index), instance);
                for (places) |place| {
                    out.rows[next] = batch.unknownOf(place.row, instance);
                    out.columns[next] = if (place.column) |column| batch.unknownOf(column, instance) else .from(0);
                    out.kinds[next] = kind_of;
                    out.terms[next] = .{ .cell = @intCast(cell), .negate = place.minus };
                    out.values[next] = 0;
                    next += 1;
                }
            }
        }
    }
    return next;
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
