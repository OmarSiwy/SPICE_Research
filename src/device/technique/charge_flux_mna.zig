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
//! A system may have one row of each weakly held wire say what enters the whole of it (`mna/wires.zig`): in its tables like any other row.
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
//! - `pub const Form = enum`: whether an assembly writes the whole matrix or the reduced one.
//! - `pub const Wires`, `pub const Asked`: the wires whose sums stand in a row, and what they are looked for by (`mna/wires.zig`).
//! - `pub const Linearised`: a linearised batch, asked for the matrix without the devices' state (`mna/passive.zig`).
//! - `pub const Companion = struct`: what a transient step adds to the Newton system.
//! - `pub const Laying = enum`: how the assembly's tables are laid.
//! - `pub const Blocks = enum`: when a step of a stage that replays reads the transistors' blocks.
//! - `pub const Wanted = struct`: what a session asks of its system.
//! - `pub const Begun = struct`: a system whose patterns stand and whose tables do not yet.
//!     - `pub fn factored(begun: *const Begun) core.pattern.Pattern`
//!     - `pub fn deinit(begun: *Begun, gpa: Allocator) void`
//!     - `pub fn finish(begun: *Begun, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System`
//! - `pub fn voltagesOf(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]bool`
//! - `pub fn unknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System`
//! - `pub fn staticUnknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System`
//! - `pub fn summedUnknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, wires: *const Wires) Allocator.Error!System`
//! - `pub fn reduce(system: *System, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!bool`
//! - `pub fn systemOf(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, wanted: Wanted) Allocator.Error!System`
//! - `pub fn begin(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, wanted: Wanted) Allocator.Error!Begun`
//! - `pub fn withValues(system: *const System, memory: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System`
//! - `pub fn stampLinear(system: *const System, circuit: *const Circuit, stage: assembly.Stage, planes: *Planes, volts: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//! - `pub fn stampOffset(system: *const System, stage: assembly.Stage, planes: *Planes, volts: []const f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn assemble(system: *const System, stage: assembly.Stage, planes: *Planes, x: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//! - `pub fn beginHolding(system: *const System, stage: *const assembly.Stage, planes: *Planes, x: []const f64) void`, `pub fn hold(system: *const System, stage: *const assembly.Stage, planes: *Planes, x: []const f64, accuracy: core.Accuracy) void`
//! - `pub fn capacitance(system: *const System, stage: *const assembly.Stage, planes: *Planes, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn stampCompanion(system: *const System, planes: *Planes, weights: []const f64, jacobian_step: []f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn assembleTransient(system: *const System, stage: *const assembly.Stage, planes: *Planes, x: []const f64, companion: Companion, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//! - `pub fn restingJacobian(system: *const System, stage: assembly.Stage, planes: *Planes) void`
//! - `pub fn moveTo(system: *const System, circuit: *const Circuit, layout: assembly.Layout, stage: *assembly.Stage, planes: *Planes, step: []const f64, x: []f64, charge: []f64, moved: []f64, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn isRounding(system: *const System, planes: *const Planes, cells: []const f64, x: []const f64, step: ?Companion, vntol: f64, lane: usize, magnitude: []f64) bool`
//! - `pub fn assembleAhead(system: *const System, stage: *const assembly.Stage, planes: *Planes, x: []const f64, weights: []const f64, jacobian_step: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`
//! - `pub fn stampSources(system: *const System, planes: *Planes, base: []const f64, volts: []const f64) void`
//! - `pub fn charges(system: *const System, stage: *const assembly.Stage, planes: *const Planes, x: []const f64, out: []f64, pool: *exec.Pool, width: exec.Width) void`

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
const matrix = @import("matrix");
const companion = @import("integrate").companion;
const Circuit = core.circuit.Circuit;
const Term = device.staging.Term;
const PullMap = device.staging.PullMap;
const contributed = @import("mna/contributions.zig");
const none = contributed.none;
const Reduced = @import("mna/reduced.zig").Reduced;
const reducedOf = @import("mna/reduced.zig").of;
const reducedTable = @import("mna/reduced.zig").tableOf;
const splitOf = @import("mna/reduced.zig").splitOf;
const pulled = @import("mna/pulled.zig");
const Tables = pulled.Tables;
const linearised = @import("mna/passive.zig").Linearised;
const Rested = @import("mna/rested.zig").Rested;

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
    /// current (`abstol`); of a device's internal unknown its layout record says which.
    voltage: []const bool,
    /// `G = df/dx`.
    conductance: Matrix,
    /// `C = dq/dx`.
    capacitance: Matrix,
    /// The slot of `conductance.pattern` each slot of `capacitance.pattern` lies at.
    capacitance_slots: []const u32,
    /// The slots of `conductance.pattern` that turn with the frequency: a line's.
    delays: []const assembly.Delay,
    /// `C`'s iteration plane: the iteration devices' terms per slot of `capacitance`.
    capacitance_iteration: PullMap,
    /// The iteration plane of every Newton matrix: the slots of
    /// `conductance.pattern` an iteration device's `G` or `C` term lies at,
    /// with those terms.
    jacobian: pulled.Jacobian,
    /// `f`, one slot per unknown.
    currents: Pulls,
    /// `q`, one slot per unknown: each row's charge from the devices.
    charges: Pulls,
    /// The branch row of each voltage source, in table order.
    source_rows: []const u32,
    /// The slots of `conductance.pattern` a linear element or a step-size
    /// device stamps, of `G` or of `C`: all the residual's product reads.
    stepped: core.pattern.Subset,
    /// The cell past the devices' own, which holds zero (`Stage.padded`).
    zero_cell: u32,
    /// What an assembly pulls the residual and the whole Newton matrix by; of a reduced system no matrix.
    whole: Tables,
    /// What a step of a stage that replays is pulled by, where the session
    /// may have one and it is less work (`Blocks`): each transistor's block and row entries in place of its partials
    /// and its currents and charges (`assembly.Blocked`). The charges of
    /// the transistors are then not summed by rows: such a stage reads them at the point it publishes (`moveTo`).
    replayed: ?Tables = null,
    /// The matrix's terms where the devices are closed over their inner nodes (`Layout.closeInner`):
    /// then no assembly reads the whole matrix, and the rows of inner nodes are nobody's. Null where none is.
    closed: ?pulled.Jacobian,
    /// What every row's charge is pulled by (`charges`): its product with `C_step`, then the iteration devices' charges.
    row_charges: Tables,
    /// The Newton matrix without the unknowns ideal sources fix, once `reduce` built it.
    reduced: ?Reduced = null,
    /// The wires whose sums stand in some rows, which outlive the system, and those rows; null where every row is its own.
    summed: ?Rested = null,

    /// Frees everything the system holds.
    pub fn deinit(system: *System) void {
        assert(system.voltage.len == system.unknown_count);
        if (system.reduced) |*reduced| reduced.deinit();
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
    /// plus the iteration devices' at the iterate, but for the transistors'
    /// where a stage replays (`System.replayed`).
    charge: []f64,
    /// `J` at the iterate, on `conductance.pattern` or, reduced, on the
    /// entries of `System.reduced`'s split, the first of the same plane.
    jacobian: []f64,
    /// Which of the two an assembly writes: the reduced one where the
    /// system has it, unless the owner asks otherwise.
    form: Form,
    /// `C` at the last evaluation.
    capacitance: []f64,
    /// `r` at the iterate; first the step-size plane times the iterate.
    residual: []f64,
    /// The step's `jacobian_step` as the tables of `System.replayed`, the matrix's and the rows', read it (`Table.laid`); and whether both are of
    /// the one there is, with `jacobian` where no device touches it. Whoever writes a `jacobian_step` says no.
    laid: [2][]f64,
    laid_stands: bool = false,
    /// Of one lane on a system with wires what `System.summed` keeps of each; else empty.
    by_wire: []f64,

    /// Allocates the planes of `lane_count` lanes. Caller owns the result
    /// and must `deinit` it with `gpa`.
    /// Asserts that `lane_count >= 1`.
    pub fn init(gpa: Allocator, system: *const System, lane_count: u32) Allocator.Error!Planes {
        assert(lane_count >= 1);
        const g: usize = system.conductance.pattern.slotCount();
        const c: usize = system.capacitance.pattern.slotCount();
        const n: usize = system.unknown_count;
        const laid: [2]usize = if (system.replayed) |*tables| .{ tables.matrix.laid.len, tables.rows.laid.len } else .{ 0, 0 };
        const by_wire = if (system.summed) |*rows| (if (lane_count == 1) rows.valuesNeeded() else 0) else 0;
        const memory = try gpa.alloc(f64, (2 * g + 2 * c + 4 * n + laid[0] + laid[1]) * lane_count + by_wire);
        var rest = memory;
        var planes: Planes = undefined;
        planes.form = if (system.reduced == null) .whole else .reduced;
        planes.lane_count = lane_count;
        planes.memory = memory;
        inline for (.{ "conductance_step", "jacobian" }) |field| @field(planes, field) = take(&rest, g * lane_count);
        inline for (.{ "capacitance_step", "capacitance" }) |field| @field(planes, field) = take(&rest, c * lane_count);
        inline for (.{ "offset", "residual", "charge_offset", "charge" }) |field| @field(planes, field) = take(&rest, n * lane_count);
        for (&planes.laid, laid) |*plane, len| plane.* = take(&rest, len * lane_count);
        planes.laid_stands = false;
        planes.by_wire = take(&rest, by_wire);
        @memset(planes.by_wire, 0);
        assert(rest.len == 0);
        return planes;
    }

    /// Frees the planes with the `gpa` that `init` allocated them from.
    pub fn deinit(planes: *Planes, gpa: Allocator) void {
        gpa.free(planes.memory);
        planes.* = undefined;
    }
};

/// The matrix an assembly writes: on the whole pattern; reduced, with the
/// columns of the sources that stand off their value at the iterate; or
/// reduced with every column, for a caller that moves the sources' rows
/// after it (the continuation ladder).
pub const Form = enum { whole, reduced, reduced_with_columns };

/// How the tables an assembly pulls by are laid.
pub const Laying = kernel.grouping.Laying;

/// When a step of a stage that replays reads blocks: never, as where no stage
/// does; where the slots' cells are scattered, so that a third of the terms
/// saves more than some 6 ns a transistor that forming them costs an iteration (BENCH 37); or always.
pub const Blocks = enum { never, where_less, always };

/// What a session asks of its system: whether it reads charges, whether the
/// nodes that ideal sources fix may leave the matrix, how its tables are
/// laid, and whether a step of a stage that replays reads the transistors' blocks; and the wires whose sums are to stand in some rows of the whole matrix.
pub const Wanted = struct { charges: bool = true, reduced: bool = false, laying: Laying = .grouped, blocks: Blocks = .never, wires: ?*const Wires = null };

/// The wires of a circuit that are too weakly held for a matrix of their own rows, and what they are looked for by.
pub const Wires = @import("mna/wires.zig").Wires;
pub const Asked = @import("mna/wires.zig").Asked;

/// A lane batch linearised at its iterates, as a solver asks it for the
/// matrix that no device's state enters.
pub const Linearised = linearised(System, Planes);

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

/// A system whose patterns stand and whose tables do not yet (`begin`).
pub const Begun = struct {
    arena: std.heap.ArenaAllocator,
    entries: contributed.Entries,
    /// `G`'s pattern and the slot of each entry.
    both: core.pattern.Located,
    /// The slot of `C`'s pattern of each entry that `C` stamps, and that pattern.
    charged: []u32,
    inner: core.pattern.Subset,
    split: ?matrix.reduction.Reduction,
    wanted: Wanted,

    /// The pattern the linear solver factors. Valid until `deinit`, and after `finish` as long as the system.
    pub fn factored(begun: *const Begun) core.pattern.Pattern {
        return if (begun.split) |*split| split.pattern else begun.both.pattern;
    }

    /// Frees what `begin` made, unless it was finished.
    pub fn deinit(begun: *Begun, gpa: Allocator) void {
        if (begun.split) |*split| split.deinit();
        begun.arena.deinit();
        begun.release(gpa);
    }

    /// The system, of the circuit and layout given to `begin`: it takes over
    /// the patterns and frees the rest. On an error nothing is taken.
    /// Reads `factored` and writes nothing of it.
    pub fn finish(begun: *Begun, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System {
        const system = try finished(begun, gpa, circuit, layout);
        begun.release(gpa);
        return system;
    }

    // ---- private ----

    /// What only the build reads.
    fn release(begun: *Begun, gpa: Allocator) void {
        begun.entries.deinit();
        gpa.free(begun.both.slots);
        gpa.free(begun.charged);
        begun.* = undefined;
    }
};

/// Per unknown of `circuit`, whether it is a node's voltage and no current. Caller owns it.
pub fn voltagesOf(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]bool {
    const voltage = try gpa.alloc(bool, circuit.unknown_count);
    for (voltage, 0..) |*is_voltage, unknown| is_voltage.* = unknown < circuit.nodeCount();
    for (circuit.batches) |batch| if (batch.instance_count > 0) for (0..batch.internal_count) |internal| {
        const flows = device.layoutOf(device.kindOf(batch)).flows;
        if (!batch.ownsInternal(@intCast(internal)) or flows >> @intCast(batch.terminal_count + internal) & 1 == 1) continue;
        @memset(voltage[batch.internal(@intCast(internal), 0).index()..][0..batch.instance_count], true);
    };
    return voltage;
}

/// Builds the system of `circuit` on the device layout `layout`: the
/// unknown table, both patterns and every pull map. Allocates into the
/// system's own arena, with scratch from `gpa` freed before it returns.
/// Caller owns the result and must `deinit` it.
pub fn unknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System {
    return systemOf(gpa, circuit, layout, .{});
}

/// The system of `circuit` with no charge in it, for a session that solves
/// operating points alone: `C` and `q` are empty, and `G`'s pattern holds no
/// slot a capacitor or a device's charge alone would add. A supply mesh
/// whose wires couple through capacitors factors at a fraction of its work.
/// Only `assemble` and `stampLinear` may run on it. Otherwise as `unknowns`.
pub fn staticUnknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System {
    return systemOf(gpa, circuit, layout, .{ .charges = false });
}

/// As `unknowns`, with one row of each of `wires`, which must outlive it, for what enters the whole wire. Stages on it have the cells of its shares:
/// their layout has no blocks and `wires.shares.len` of those (`Layout.share_cell_count`).
pub fn summedUnknowns(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, wires: *const Wires) Allocator.Error!System {
    return systemOf(gpa, circuit, layout, .{ .wires = wires, .laying = .listed });
}

/// Builds the Newton matrix of `system`, the one `unknowns` made of
/// `circuit`, without the unknowns its grounded ideal sources fix
/// (`mna/reduced.zig`). False where no source qualifies, `system` then as it
/// was. The factor's pattern is `reduced.?.split.pattern`; planes whose
/// `form` says so are assembled for it, and every other use of the system
/// is unchanged. Asserts that it was not built yet.
pub fn reduce(system: *System, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!bool {
    assert(system.reduced == null);
    assert(!layout.closed);
    system.reduced = try reducedOf(system.arena.allocator(), gpa, circuit, layout, system.conductance.pattern, system.jacobian, system.stepped, system.whole.rows, system.zero_cell, .grouped);
    // Its matrix is of the whole pattern.
    if (system.reduced != null) system.replayed = null;
    return system.reduced != null;
}

/// `unknowns`, `staticUnknowns` and `reduce` in one, with only the tables
/// the session pulls by: a reduced system has none of the whole matrix, so
/// no planes of it may ask for that form (`restingJacobian` reads it without).
/// Whether it was reduced says `System.reduced`. Caller owns the result and must `deinit` it.
pub fn systemOf(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, wanted: Wanted) Allocator.Error!System {
    var begun = try begin(gpa, circuit, layout, wanted);
    errdefer begun.deinit(gpa);
    return begun.finish(gpa, circuit, layout);
}

/// The first half of `systemOf`: the patterns, on which an order can be
/// found while the second half lays out the tables. The caller owns the
/// result, and must `finish` or `deinit` it.
pub fn begin(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, wanted: Wanted) Allocator.Error!Begun {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    if (wanted.wires) |wires| assert(!wanted.reduced and !layout.closed and layout.share_cell_count == wires.shares.len);
    var entries: contributed.Entries = try .init(gpa, circuit, layout, wanted.charges, wanted.wires);
    errdefer entries.deinit();
    // `G`'s pattern holds `C`'s: one build gives every entry its slot of `G`.
    const both = try core.pattern.locate(arena.allocator(), gpa, circuit.unknown_count, .{ entries.ends(), .{ .rows = &.{}, .columns = &.{} } });
    errdefer gpa.free(both.slots);
    const charged = try entries.charged(gpa, both.slots);
    errdefer gpa.free(charged);
    const inner = try core.pattern.subset(arena.allocator(), gpa, both.pattern, charged);
    const split = if (wanted.reduced) try splitOf(gpa, circuit, layout, both.pattern) else null;
    return .{ .arena = arena, .entries = entries, .both = both, .charged = charged, .inner = inner, .split = split, .wanted = wanted };
}

/// `system` with the values of `circuit`, one of the shape it was made for: the stamps of its resistors and capacitors and
/// the delays of its lines live in `memory`, and all else is `system`'s, which must outlive it. It is never to be freed by `System.deinit`.
/// Asserts as many stamps.
pub fn withValues(system: *const System, memory: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System {
    assert(system.unknown_count == circuit.unknown_count);
    const siemens = try memory.alloc(f64, system.conductance.linear_values.len);
    const farads = try memory.alloc(f64, system.capacitance.linear_values.len);
    try contributed.linearValues(memory, circuit, siemens, farads);
    var other = system.*;
    other.conductance.linear_values, other.capacitance.linear_values = .{ siemens, farads };
    other.delays = try assembly.delaysOf(memory, circuit, layout, system.conductance.pattern);
    return other;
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
    const scope = probe.begin(site.io, site.ledger);
    kernel.reduce.run(pool, width, system.conductance.step, stage.cells, planes.conductance_step, lane_count);
    kernel.reduce.run(pool, width, system.capacitance.step, stage.cells, planes.capacitance_step, lane_count);
    kernel.reduce.run(pool, width, system.charges.step, stage.cells, planes.charge_offset, lane_count);
    stampElements(system.conductance, planes.conductance_step, lane_count);
    stampElements(system.capacitance, planes.capacitance_step, lane_count);
    stampOffset(system, stage, planes, volts, pool, width);
    const slots = system.conductance.pattern.slotCount() + system.capacitance.pattern.slotCount() + 2 * system.unknown_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .stamp_linear, @as(u64, slots) * lane_count);
}

/// The one step-size plane that a source's value moves, as `stampLinear` leaves it: `stage` still holds what
/// that read. Allocates nothing.
pub fn stampOffset(system: *const System, stage: assembly.Stage, planes: *Planes, volts: []const f64, pool: *exec.Pool, width: exec.Width) void {
    const lane_count = planes.lane_count;
    assert(volts.len == system.source_rows.len * lane_count);
    kernel.reduce.run(pool, width, system.currents.step, stage.cells, planes.offset, lane_count);
    for (system.source_rows, 0..) |row, source| {
        for (0..lane_count) |lane| planes.offset[laneIndex(row, lane, lane_count)] -= volts[laneIndex(source, lane, lane_count)];
    }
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
    const scope = probe.begin(site.io, site.ledger);
    pull(system, &stage, planes, x, .rest, .{ .weights = &.{}, .jacobian_step = planes.conductance_step, .history = &.{} }, pool, width);
    const slots = system.conductance.pattern.slotCount() + system.unknown_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots) * lane_count);
}

/// The whole Newton matrix at rest at the point `stage` was linearised at,
/// one lane, into `planes.jacobian`: `assemble`'s bits, slot by slot from the
/// pull maps, for a reader that wants the held rows and columns of a reduced
/// system once or twice. Allocates nothing. Asserts one lane.
pub fn restingJacobian(system: *const System, stage: assembly.Stage, planes: *Planes) void {
    assert(planes.lane_count == 1 and stage.lane_count == 1);
    assert(system.jacobian.slots.len <= planes.jacobian.len);
    for (planes.jacobian, planes.conductance_step) |*value, step| value.* = step + 0;
    for (system.jacobian.slots, 0..) |slot, k| {
        var sum: f64 = 0;
        for (pulled.segmentOf(system.jacobian.conductance, k)) |term| sum += kernel.reduce.signed(core.lanes.Lanes(f64, 1), stage.cells[term.cell], term.negate);
        planes.jacobian[slot] = planes.conductance_step[slot] + sum;
    }
}

/// Moves every lane by `step` along the linear models of its last
/// evaluation, with no other: `x + step`, the rows' charges `charge + C
/// step` and the staged ones of the devices (`assembly.moveCharges`).
/// `step` is laid out as `linearize`'s `x`, ground's entries zero. Leaves
/// `C step` in `moved` and `C` in `planes.capacitance`, but where the stage
/// replays or the devices are closed over their inner nodes: there both are left as they were. Allocates nothing.
/// Asserts the planes' sizes.
pub fn moveTo(system: *const System, circuit: *const Circuit, layout: assembly.Layout, stage: *assembly.Stage, planes: *Planes, step: []const f64, x: []f64, charge: []f64, moved: []f64, pool: *exec.Pool, width: exec.Width) void {
    const entries = @as(usize, system.unknown_count) * planes.lane_count;
    assert(step.len == entries + planes.lane_count);
    assert(x.len == entries and charge.len == entries and moved.len == entries);
    if (stage.kept != null or system.closed != null) {
        // Every model's charges are read again where it stands, and the rows' summed from them: no matrix is.
        exec.map(kernel.sum.Sum(2), pool, width, .{ .inputs = .{ x, step[0..entries] }, .outputs = .{x}, .params = .{} });
        assembly.moveCharges(circuit, layout, stage, step, pool, width);
        return charges(system, stage, planes, x, charge, pool, width);
    }
    capacitance(system, stage, planes, pool, width);
    matrix.apply(system.capacitance.pattern, planes.capacitance, step[0..entries], moved, planes.lane_count, pool, width);
    exec.map(kernel.sum.Sum(2), pool, width, .{ .inputs = .{ x, step[0..entries] }, .outputs = .{x}, .params = .{} });
    exec.map(kernel.sum.Sum(2), pool, width, .{ .inputs = .{ charge, moved }, .outputs = .{charge}, .params = .{} });
    assembly.moveCharges(circuit, layout, stage, step, pool, width);
}

/// Takes what the charge of every wire is at `x`, where `stage` stands: what it has for good, before any current comes. Asserts one lane of a system with wires.
pub fn beginHolding(system: *const System, stage: *const assembly.Stage, planes: *Planes, x: []const f64) void {
    system.summed.?.begin(system, stage.padded(), planes, x);
}

/// Has the system that `assemble` made at `x` hold every wire, where there are any, by what enters it or by the charge it began with (`mna/rested.zig`): an
/// operating point's equations. Any other reader of a resting system has the currents alone. Asserts one lane of a system with wires.
pub fn hold(system: *const System, stage: *const assembly.Stage, planes: *Planes, x: []const f64, accuracy: core.Accuracy) void {
    if (system.summed) |*rows| rows.apply(system, stage.padded(), planes, x, accuracy);
}

/// Writes `C` at the point the iteration batches of `stage` were last
/// linearised at into `planes.capacitance`. Allocates nothing.
pub fn capacitance(system: *const System, stage: *const assembly.Stage, planes: *Planes, pool: *exec.Pool, width: exec.Width) void {
    const lane_count = planes.lane_count;
    assert(stage.lane_count == lane_count and system.closed == null);
    kernel.reduce.run(pool, width, system.capacitance_iteration, stage.cells, planes.capacitance, lane_count);
    exec.map(kernel.sum.Sum(2), pool, width, .{ .inputs = .{ planes.capacitance_step, planes.capacitance }, .outputs = .{planes.capacitance}, .params = .{} });
}

/// The step-size plane of a transient: `G_step + w C_step` per lane into
/// `jacobian_step`, on `conductance.pattern`, with `w` each lane's weight
/// of `C`. Run when a lane's weight changes, never per iteration (the
/// caller times it as `stamp_linear`). Allocates nothing. Asserts one
/// weight per lane and a plane of the pattern's size.
pub fn stampCompanion(system: *const System, planes: *Planes, weights: []const f64, jacobian_step: []f64, pool: *exec.Pool, width: exec.Width) void {
    planes.laid_stands = false;
    assert(weights.len == planes.lane_count);
    assert(jacobian_step.len == planes.conductance_step.len);
    exec.copy(pool, planes.conductance_step, jacobian_step);
    companion.scatterScaled(pool, width, weights, system.capacitance_slots, planes.capacitance_step, jacobian_step);
}

/// The assemble stage of one Newton iteration of a transient step at the
/// iterate `x`: `J = J_step + G_iteration + w C_iteration` into
/// `planes.jacobian`, the devices' charges into `planes.charge`, and
/// `r = J_step x + offset + f_iteration + w q_devices + history` into
/// `planes.residual`, all in one run of the team; `planes.offset`
/// must hold the sources' values at the step's end. `stage` must hold the
/// iteration batches linearised at `x`. Bitwise the plane-by-plane sums for
/// finite weights, which a step of positive length has. Opens one
/// `assemble` region, its items the slots and rows written times lanes.
/// Allocates nothing. Asserts the sizes of `x` and the companion.
pub fn assembleTransient(
    system: *const System,
    stage: *const assembly.Stage,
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
    const scope = probe.begin(site.io, site.ledger);
    pull(system, stage, planes, x, .step, step, pool, width);
    const slots = system.conductance.pattern.slotCount() + system.capacitance.pattern.slotCount() + 2 * system.unknown_count;
    probe.end(scope, site.io, site.ledger, site.worker, site.query, .assemble, @as(u64, slots) * lane_count);
}

/// Whether lane `lane`'s residual at `x`, as the last assembly left it, `step`'s or at rest without one, is no more than the
/// rounding of what it was summed from (DECISIONS SC18): on every row under 1e-12 of those terms' magnitudes, and on a
/// branch, whose terms may all be zero, or under `vntol`. A node has no such floor: where next to nothing holds
/// it, `abstol` is volts. A term is a slope, a device's in `cells` too, times the unknown it is taken at: one last digit of that moves the row by as
/// much, whatever little current the device makes of the difference of two. No voltage is known better than `vntol` is, so a
/// node at zero volts has terms as well. A step can be so short that one last digit of a voltage is a large
/// current in a capacitor, and no iteration brings two iterates closer. A NaN is none. `magnitude` is scratch, one
/// value an unknown. Allocates nothing. Asserts its size and that of `x`.
pub fn isRounding(system: *const System, planes: *const Planes, cells: []const f64, x: []const f64, step: ?Companion, vntol: f64, lane: usize, magnitude: []f64) bool {
    const lanes = planes.lane_count;
    assert(x.len == @as(usize, system.unknown_count) * lanes);
    assert(magnitude.len == system.unknown_count);
    const weight = if (step) |given| given.weights[lane] else 0;
    const constant = if (step) |given| given.jacobian_step else planes.conductance_step;
    for (magnitude, 0..) |*sum, row| {
        const at = laneIndex(row, lane, lanes);
        sum.* = @abs(planes.offset[at]);
        if (step) |given| sum.* += @abs(weight * planes.charge[at]) + @abs(given.history[at]);
    }
    const pattern = system.conductance.pattern;
    const slopes = system.closed orelse system.jacobian;
    for (0..system.unknown_count) |column| {
        const size = sizeOf(system, x, vntol, column, lane, lanes);
        for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            magnitude[pattern.row_of[slot].index()] += @abs(constant[laneIndex(slot, lane, lanes)]) * size;
        }
    }
    for (slopes.slots, 0..) |slot, at| {
        const column = std.sort.upperBound(u32, pattern.column_starts, slot, struct {
            fn order(wanted: u32, start: u32) std.math.Order {
                return std.math.order(wanted, start);
            }
        }.order) - 1;
        const size = sizeOf(system, x, vntol, column, lane, lanes);
        const sum = &magnitude[pattern.row_of[slot].index()];
        for (pulled.segmentOf(slopes.conductance, at)) |term| sum.* += @abs(cells[laneIndex(term.cell, lane, lanes)]) * size;
        if (step != null) for (pulled.segmentOf(slopes.capacitance, at)) |term| {
            sum.* += @abs(weight * cells[laneIndex(term.cell, lane, lanes)]) * size;
        };
    }
    return for (magnitude, system.voltage, 0..) |sum, node, row| {
        // A wire's row at rest is over its size.
        if (step == null) if (system.summed) |*rows| if (rows.shareOf(planes, row)) |share| if (share <= 1) continue;
        if (!(@abs(planes.residual[laneIndex(row, lane, lanes)]) <= 1e-12 * sum + if (node) 0 else vntol)) break false;
    } else true;
}

/// The parts of `assembleTransient` that a step's past does not enter, for
/// a step solved before its past is known (`window`): `J` into
/// `planes.jacobian`, `r` without its dynamic part into `planes.residual`
/// and the devices' charges into `planes.charge`, from which `r = residual +
/// (w charge + history)` has `assembleTransient`'s bits. One `assemble`
/// region, its items as there. Allocates nothing. Asserts the sizes of `x`,
/// the weights and `jacobian_step`.
pub fn assembleAhead(system: *const System, stage: *const assembly.Stage, planes: *Planes, x: []const f64, weights: []const f64, jacobian_step: []const f64, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void {
    const lane_count = planes.lane_count;
    assert(weights.len == lane_count);
    assert(x.len == @as(usize, system.unknown_count) * lane_count);
    assert(jacobian_step.len == planes.jacobian.len);
    const scope = probe.begin(site.io, site.ledger);
    pull(system, stage, planes, x, .ahead, .{ .weights = weights, .jacobian_step = jacobian_step, .history = &.{} }, pool, width);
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

/// Every row's charge at `x` into `out`, in one pull: `C_step x`, the step-size devices' charges at
/// zero, and the iteration devices' that `stage` holds linearised at `x`.
/// Allocates nothing. Asserts the sizes of `x` and `out`.
pub fn charges(system: *const System, stage: *const assembly.Stage, planes: *const Planes, x: []const f64, out: []f64, pool: *exec.Pool, width: exec.Width) void {
    const lane_count = planes.lane_count;
    assert(stage.lane_count == lane_count);
    assert(x.len == @as(usize, system.unknown_count) * lane_count);
    assert(out.len == x.len);
    const rows: kernel.pull.Residual = .{ .table = &system.row_charges.rows, .values = planes.capacitance_step, .x = x, .offset = planes.charge_offset, .charges = null, .out = out };
    kernel.pull.system(pool, width, .rest, system.row_charges.main(), stage.padded(), &.{}, null, rows, null, lane_count);
}

comptime {
    assert(@sizeOf(Term) == 4);
}

// ---- private ----

/// How large unknown `column` is, for `isRounding`.
fn sizeOf(system: *const System, x: []const f64, vntol: f64, column: usize, lane: usize, lanes: u32) f64 {
    return @max(@abs(x[laneIndex(column, lane, lanes)]), if (system.voltage[column]) vntol else 0);
}

/// The body of `Begun.finish`.
fn finished(begun: *Begun, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout) Allocator.Error!System {
    const memory = begun.arena.allocator();
    const wanted = begun.wanted;
    const both = &begun.both;
    const inner = &begun.inner;
    const charged = begun.charged;
    const device_slots = both.slots[0..begun.entries.device_count];
    const n = circuit.unknown_count;
    const voltage = try voltagesOf(memory, circuit);
    const sources = circuit.voltage_sources;
    const source_rows = try memory.alloc(u32, sources.volts.len);
    for (source_rows, 0..) |*row, k| row.* = @intCast(sources.first_branch.index() + k);

    const linear_values = try memory.dupe(f64, begun.entries.values);
    const conductance: Matrix = try matrixOf(memory, both.pattern, try begun.entries.pull(memory, memory, gpa, layout, circuit, .g, .step_size, both.slots, both.pattern.slotCount()), both.slots[begun.entries.device_count..][0..begun.entries.conductance_count], linear_values[0..begun.entries.conductance_count]);
    const capacitance_matrix: Matrix = try matrixOf(memory, inner.pattern, try begun.entries.pull(memory, memory, gpa, layout, circuit, .c, .step_size, charged, inner.pattern.slotCount()), charged[begun.entries.device_count..][0 .. linear_values.len - begun.entries.conductance_count], linear_values[begun.entries.conductance_count..]);
    const capacitance_iteration = try begun.entries.pull(memory, memory, gpa, layout, circuit, .c, .iteration, charged, inner.pattern.slotCount());
    // Only its terms are kept: `jacobian` names them.
    const conductance_iteration = try begun.entries.pull(memory, gpa, gpa, layout, circuit, .g, .iteration, both.slots, both.pattern.slotCount());
    defer gpa.free(conductance_iteration.segment_starts);
    const jacobian = try pulled.jacobianOf(memory, gpa, conductance_iteration, capacitance_iteration, inner.outer_slots);
    const stepped = try steppedSlots(memory, gpa, both.pattern, &.{ .{ conductance, null }, .{ capacitance_matrix, inner.outer_slots } });
    const currents: Pulls = .{ .step = try contributed.rowPull(memory, gpa, circuit, layout, .f, .step_size, wanted.wires), .iteration = try contributed.rowPull(memory, gpa, circuit, layout, .f, .iteration, wanted.wires) };
    const no_terms = try memory.alloc(u32, @as(usize, n) + 1);
    @memset(no_terms, 0);
    const nothing: PullMap = .{ .segment_starts = no_terms, .terms = &.{} };
    const charge_pulls: Pulls = if (wanted.charges) .{ .step = try contributed.rowPull(memory, gpa, circuit, layout, .q, .step_size, wanted.wires), .iteration = try contributed.rowPull(memory, gpa, circuit, layout, .q, .iteration, wanted.wires) } else .{ .step = nothing, .iteration = nothing };
    // Closed over their inner nodes, the devices give the matrix and the rows entries of their own in place of their partials.
    const closed: ?pulled.Jacobian = if (!layout.closed) null else try pulled.blockedOf(memory, gpa, circuit, layout, both.pattern.slotCount(), device_slots, &begun.entries, false);
    const rows = if (closed == null) try pulled.rowsTable(memory, gpa, stepped, currents.iteration, charge_pulls.iteration, &.{}, layout.cell_count, wanted.laying) else closed_rows: {
        const terms = try pulled.blockedRowsOf(memory, gpa, circuit, layout, false);
        break :closed_rows try pulled.rowsTable(memory, gpa, stepped, terms[0], terms[1], layout.blocked, layout.cell_count, wanted.laying);
    };
    const reduced: ?Reduced = if (begun.split) |*split| .{ .split = split.*, .tables = try .init(memory, try reducedTable(memory, gpa, split, closed orelse jacobian, both.pattern.slotCount(), stepped, layout.cell_count, wanted.laying), rows) } else null;
    const whole: Tables = try .init(memory, if (reduced == null) try pulled.wholeTable(memory, gpa, jacobian, both.pattern.slotCount(), stepped, layout.cell_count, wanted.laying) else .empty, rows);
    const partials = if (reduced) |*part| &part.tables else &whole;
    // Those closed have entries for a sleeping device or none: there replay always reads them.
    const replayed: ?Tables = if (wanted.charges and wanted.wires == null and layout.blocked.len > 0 and (wanted.blocks == .always or wanted.blocks == .where_less and (layout.closed or partials.scattered()))) made: {
        const terms = try pulled.blockedOf(memory, gpa, circuit, layout, both.pattern.slotCount(), device_slots, &begun.entries, true);
        const row_terms = try pulled.blockedRowsOf(memory, gpa, circuit, layout, true);
        // Many systems are pulled at one step's length: what the linear elements give lies in reading order.
        const laying: Laying = if (wanted.laying == .grouped) .laid else wanted.laying;
        const block_rows = try pulled.rowsTable(memory, gpa, stepped, row_terms[0], row_terms[1], if (layout.closed) layout.blocked else &.{}, layout.cell_count, laying);
        const block_matrix = if (reduced) |*part| try reducedTable(memory, gpa, &part.split, terms, both.pattern.slotCount(), stepped, layout.cell_count, laying) else try pulled.wholeTable(memory, gpa, terms, both.pattern.slotCount(), stepped, layout.cell_count, laying);
        break :made try .init(memory, block_matrix, block_rows);
    } else null;
    const charge_slots = try steppedSlots(memory, gpa, inner.pattern, &.{.{ capacitance_matrix, null }});
    const row_charges: Tables = try .init(memory, .empty, try pulled.rowsTable(memory, gpa, charge_slots, charge_pulls.iteration, nothing, &.{}, layout.cell_count, wanted.laying));
    const delays = try assembly.delaysOf(memory, circuit, layout, conductance.pattern);
    const summed: ?Rested = if (wanted.wires) |wires| try .init(memory, wires, conductance.pattern, inner.outer_slots) else null;
    // Last: the arena is copied into the result, so nothing may allocate after it.
    return .{
        .arena = begun.arena,
        .unknown_count = n,
        .voltage = voltage,
        .conductance = conductance,
        .capacitance = capacitance_matrix,
        .capacitance_slots = inner.outer_slots,
        .delays = delays,
        .capacitance_iteration = capacitance_iteration,
        .jacobian = jacobian,
        .currents = currents,
        .charges = charge_pulls,
        .source_rows = source_rows,
        .stepped = stepped,
        .zero_cell = layout.cell_count,
        .whole = whole,
        .replayed = replayed,
        .closed = closed,
        .row_charges = row_charges,
        .reduced = reduced,
        .summed = summed,
    };
}

/// The Newton matrix at the iterate `x` into `planes.jacobian`, in the form
/// `planes` asks for, the residual into `planes.residual` and, unless at
/// rest, the devices' charges into `planes.charge`: one run of the team over
/// the remaining matrix, the held rows and the residual. Then the column of each source whose
/// node is off its value in some lane: at its value it moves by an exact zero.
fn pull(system: *const System, stage: *const assembly.Stage, planes: *Planes, x: []const f64, dynamics: kernel.pull.Dynamics, step: Companion, pool: *exec.Pool, width: exec.Width) void {
    const lane_count = planes.lane_count;
    if (system.summed) |*rows| rows.wires.fill(stage.padded(), lane_count);
    const reduced: ?*const Reduced = if (planes.form == .whole) null else &system.reduced.?;
    // The blocks are read where they stand at this step's weights; the partials always could be, but not currents and charges left behind.
    const replayed = dynamics == .step and system.replayed != null and (reduced != null) == (system.reduced != null) and std.mem.eql(f64, step.weights, stage.block_weights);
    assert(replayed or !stage.cells_behind);
    if (system.closed != null) {
        assert(reduced != null and dynamics != .ahead);
        // Those that replay were closed where they were evaluated, at this step's weights and past.
        if (!replayed) assembly.inner.close(&.{ .blocked = stage.blocked, .cells = stage.cells, .out = stage.padded(), .unknowns = stage.unknowns, .lane_count = lane_count, .weights = step.weights, .history = step.history }, pool);
    }
    const tables: *const Tables = if (replayed) &system.replayed.? else if (reduced) |part| &part.tables else &system.whole;
    assert(tables.matrix.to.len + tables.matrix.bare.len > 0);
    const laid: ?kernel.pull.Laid = if (replayed and tables.rows.laid.len > 0) .{ .values = .{ planes.laid[0].ptr, planes.laid[1].ptr }, .stands = planes.laid_stands } else null;
    if (replayed and !planes.laid_stands) tables.layOut(step.jacobian_step, planes.laid, lane_count, pool);
    // Any other assembly writes another plane over the same slots.
    planes.laid_stands = replayed;
    const matrix_part: kernel.pull.Matrix = .{ .table = &tables.matrix, .base = step.jacobian_step, .out = planes.jacobian };
    const residual: kernel.pull.Residual = .{
        .table = &tables.rows,
        .values = step.jacobian_step,
        .x = x,
        .offset = planes.offset,
        .charges = if (dynamics == .rest) null else .{ .offset = planes.charge_offset, .history = step.history, .out = planes.charge },
        .out = planes.residual,
    };
    kernel.pull.system(pool, width, dynamics, tables.main(), stage.padded(), step.weights, matrix_part, residual, if (laid) |*values| values else null, lane_count);
    const part = reduced orelse return;
    for (part.split.sources, 0..) |source, k| {
        var moves = planes.form == .reduced_with_columns;
        for (0..lane_count) |lane| {
            const volts = x[laneIndex(source.node, lane, lane_count)];
            // The branch row's residual, as `kernel.pull` forms it.
            moves = moves or (if (source.negative) -volts else volts) + planes.offset[laneIndex(source.branch, lane, lane_count)] != 0;
        }
        if (moves) kernel.pull.system(pool, width, dynamics, tables.columnOf(k), stage.padded(), step.weights, matrix_part, null, null, lane_count);
    }
}

/// The slots of `pattern` that the step-size planes of `matrices` stamp,
/// each matrix with the slot of `pattern` each of its own lies at, null for the same.
fn steppedSlots(memory: Allocator, gpa: Allocator, pattern: core.pattern.Pattern, matrices: []const struct { Matrix, ?[]const u32 }) Allocator.Error!core.pattern.Subset {
    var slots: std.ArrayList(u32) = .empty;
    defer slots.deinit(gpa);
    for (matrices) |each| {
        const plane, const at = each;
        try slots.ensureUnusedCapacity(gpa, plane.linear_slots.len + plane.pattern.slotCount());
        for (plane.linear_slots) |slot| slots.appendAssumeCapacity(if (at) |outer| outer[slot] else slot);
        for (0..plane.pattern.slotCount()) |slot| {
            if (pulled.segmentOf(plane.step, slot).len != 0) slots.appendAssumeCapacity(if (at) |outer| outer[slot] else @intCast(slot));
        }
    }
    return core.pattern.subset(memory, gpa, pattern, slots.items);
}

/// A matrix plane on `pattern`: the pull `step` of its step-size devices and
/// the linear stamps `values` at `slots`, those to ground left out. In `memory`, which holds `values`.
fn matrixOf(memory: Allocator, pattern: core.pattern.Pattern, step: PullMap, slots: []const u32, values: []f64) Allocator.Error!Matrix {
    assert(slots.len == values.len);
    const linear_slots = try memory.alloc(u32, slots.len);
    var next: usize = 0;
    for (slots, values) |slot, value| {
        if (slot == none) continue;
        linear_slots[next] = slot;
        values[next] = value;
        next += 1;
    }
    return .{ .pattern = pattern, .step = step, .linear_slots = linear_slots[0..next], .linear_values = values[0..next] };
}

/// Adds the linear elements' stamps of `plane` into its step-size values,
/// in table order, every lane alike.
fn stampElements(plane: Matrix, values: []f64, lane_count: u32) void {
    for (plane.linear_slots, plane.linear_values) |slot, value| {
        for (values[@as(usize, slot) * lane_count ..][0..lane_count]) |*lane| lane.* += value;
    }
}
