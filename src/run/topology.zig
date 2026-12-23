//! What one session builds once for its circuit's sparsity pattern: the
//! circuit, the queries, the pins and the contract in; the device layout,
//! the technique's system and the linear solvers' symbolic parts out. The
//! spine (`root.zig`) times it as `symbolic` and shares it, read only, with
//! every lane batch.
//! Cites: build brief 4.5 and 4.9; docs/DECISIONS.md OR3, OR4, ST7, SO6 and AS1.
//!
//! Contents:
//! - `pub const Held = struct`: what a held factor is made on.
//! - `pub const Topology = struct`
//!     - `pub fn init(gpa: Allocator, session: Session) sparse_lu.Error!Topology`
//!     - `pub fn factored(topology: *const Topology) Pattern`
//!     - `pub fn extend(topology: *Topology, gpa: Allocator, session: Session) sparse_lu.Error!void`
//!     - `pub fn deinit(topology: *Topology, gpa: Allocator) void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const assembly = @import("assembly");
const techniques = @import("techniques");
const plan = @import("plan");
const admission = @import("admission.zig");
const Session = @import("root.zig").Session;
const Pattern = core.pattern.Pattern;
const sparse_lu = solver.linear.sparse_lu;
const dense_lu = solver.linear.dense_lu;
const torn_krylov = solver.linear.torn_krylov;
const solve_forms = sparse_lu.solve_forms;

/// What a held factor is made on, and the entries its sweeps read once the
/// trial has made one; null where the matrix has none.
pub const Held = struct { structure: solver.linear.held.Structure, entries: ?u64 = null };

/// What the symbolic step builds once for the circuit's one pattern:
/// the device layout, the technique's system, the sparse LU's symbolic
/// step (whose counts the planner prices), the dense LU's shape when
/// the session pins it on a system small enough for it, the schedules
/// of a pinned rounding-class solve form, and N2's tearing when the
/// session pins it.
pub const Topology = struct {
    layout: assembly.Layout,
    system: techniques.Module(.charge_flux_mna).System,
    sparse: sparse_lu.Symbolic,
    /// The symbolic step under nested dissection, when the planner
    /// may want it: a thick block, or a pinned ordering.
    dissected: ?sparse_lu.Symbolic,
    dense: ?dense_lu.Symbolic,
    /// The thin factor's rows laid out in lanes, where that repays it.
    lanes: ?admission.LanePlan = null,
    /// The solve forms' schedules of `sparse` and of `dissected`.
    schedules: [2]?solve_forms.Schedule = .{ null, null },
    /// N2's symbolic part, borrowing `sparse` for its fallback.
    torn: ?torn_krylov.Symbolic = null,
    /// What a held factor is made on, where a transient could be solved behind one.
    held: ?Held = null,
    /// What N2's trial solve measured, when it ran and solved.
    trial: ?admission.Trial = null,
    /// Whether `system` holds the matrix without the nodes ideal sources fix, or why not.
    fixed_nodes: plan.FixedNodes,

    /// The topology on the pattern the session's queries need: without the
    /// capacitors where none reads a charge, unless only their slots keep
    /// the pattern whole. Caller owns it, puts it in its place, then calls `extend`.
    pub fn init(gpa: Allocator, session: Session) sparse_lu.Error!Topology {
        const static = admission.readsNoCharge(session.queries);
        return buildOn(gpa, session, static) catch |err| if (static and err == error.StructurallySingular) buildOn(gpa, session, false) else err;
    }

    /// The pattern the direct solvers factor: the whole matrix, or the one without the fixed nodes.
    pub fn factored(topology: *const Topology) Pattern {
        return factoredOf(&topology.system);
    }

    /// The parts of the topology that borrow its own fields, built once it
    /// has its place: the schedules of a pinned rounding-class solve form,
    /// and, where the session pins N2 or its contract allows N2's class and a supply
    /// mesh could make it pay (`admission.tearingMayPay`), its tearing (the
    /// supply meshes of at least `plan.mesh_block_unknowns_min` unknowns,
    /// the coupling capacitors nothing else joins) with the incumbent's
    /// factor for its fallback and the iteration bound the 2g + 4 rule sets
    /// on it.
    pub fn extend(topology: *Topology, gpa: Allocator, session: Session) sparse_lu.Error!void {
        if (session.overrides.solve_form) |form| if (form != .replay) {
            topology.schedules[0] = try .init(gpa, &topology.sparse);
            if (topology.dissected) |*dissected| topology.schedules[1] = try .init(gpa, dissected);
        };
        const h_ = core.lab.begin("hold");
        try topology.hold(gpa, session);
        core.lab.end(h_);
        const n2_ = core.lab.begin("N2");
        defer core.lab.end(n2_);
        const pinned = session.overrides.linear == .torn_krylov;
        if (!pinned and !session.contract.allows(plan.Item.torn_krylov.class())) return;
        // N2 splits the whole matrix: without the fixed nodes it cannot run, so nothing is built for it.
        if (topology.fixed_nodes == .taken_out) return;
        const circuit = session.circuit;
        var blocks = try core.classes.meshBlocks(gpa, circuit, plan.mesh_block_unknowns_min);
        defer blocks.deinit(gpa);
        const full = if (topology.dissected) |*dissected| dissected else &topology.sparse;
        if (!pinned and !admission.tearingMayPay(blocks, full.counts)) return;
        const pattern = topology.system.conductance.pattern;
        const mesh_of = try gpa.alloc(bool, circuit.unknown_count);
        defer gpa.free(mesh_of);
        for (mesh_of, blocks.block_of) |*flag, block| flag.* = block != core.classes.Blocks.outside;
        const lumped = try torn_krylov.lumpedSlots(gpa, circuit, pattern);
        defer gpa.free(lumped);
        topology.torn = try .init(gpa, pattern, topology.system.voltage, mesh_of, lumped, full, torn_krylov.iterationsMax(full.counts));
    }

    /// Frees everything built. Call it on the one that is in its place.
    pub fn deinit(topology: *Topology, gpa: Allocator) void {
        if (topology.held) |*held| held.structure.deinit();
        inline for (.{ &topology.torn, &topology.lanes, &topology.dense, &topology.dissected }) |part| if (part.*) |*built| built.deinit(gpa);
        for (&topology.schedules) |*schedule| if (schedule.*) |*built| built.deinit(gpa);
        topology.sparse.deinit(gpa);
        topology.system.deinit();
        topology.layout.deinit(gpa);
    }

    // ---- private ----

    /// The held factor's structure where the session pins it, or its
    /// contract may choose it and the matrix's counts leave it a chance.
    fn hold(topology: *Topology, gpa: Allocator, session: Session) Allocator.Error!void {
        if (!admission.mayHold(session.circuit, session.overrides, session.contract, session.queries)) return;
        const pattern = topology.factored();
        const unknowns: ?[]const u32 = if (topology.system.reduced) |*reduced| reduced.split.unknowns else null;
        for (0..pattern.unknownCount()) |row| {
            // A branch current or a device's internal unknown: no node, so no branch of the held matrix.
            if (!topology.system.voltage[if (unknowns) |own| own[row] else row]) return;
        }
        if (session.overrides.linear == null and !admission.holdingMayPay(pattern, topology.sparse.counts, if (topology.dissected) |*dissected| dissected.counts else null, if (topology.lanes) |*laid| laid.counts else null)) return;
        const structure = try solver.linear.held.Structure.init(gpa, pattern, topology.sparse.column_of_step);
        topology.held = .{ .structure = structure orelse return };
    }

    fn factoredOf(system: *const techniques.Module(.charge_flux_mna).System) Pattern {
        return if (system.reduced) |*reduced| reduced.split.pattern else system.conductance.pattern;
    }

    fn buildOn(gpa: Allocator, session: Session, static: bool) sparse_lu.Error!Topology {
        const a_ = core.lab.begin("layout");
        var layout: assembly.Layout = try .init(gpa, session.circuit);
        errdefer layout.deinit(gpa);
        core.lab.end(a_);
        const technique = techniques.Module(.charge_flux_mna);
        const f_ = core.lab.begin("fixedNodes");
        // The factor's matrix: without the nodes that ideal sources fix, where the whole session allows it (AS1).
        var fixed = try admission.fixedNodes(gpa, session.circuit, session.overrides, session.contract, session.queries);
        core.lab.end(f_);
        const b_ = core.lab.begin("systemOf");
        var system = try technique.systemOf(gpa, session.circuit, layout, .{ .charges = !static, .reduced = fixed == .taken_out, .laying = admission.layingOf(session.queries), .blocks = admission.blocksOf(session.overrides, session.contract, session.queries) });
        errdefer system.deinit();
        core.lab.end(b_);
        if (system.replayed == null) layout.dropBlocks();
        if (system.reduced == null and fixed == .taken_out) fixed = .none;
        const pattern = factoredOf(&system);
        const c_ = core.lab.begin("minimum degree symbolic");
        var sparse: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
        errdefer sparse.deinit(gpa);
        core.lab.end(c_);
        const d_ = core.lab.begin("dissectedOf");
        // Nested dissection's symbolic step where a pin asks for it or its counts repay it (DECISIONS OR3).
        var dissected = try admission.dissectedOf(gpa, pattern, &sparse, session.overrides, session.contract, session.queries);
        errdefer if (dissected) |*made| made.deinit(gpa);
        core.lab.end(d_);
        const e_ = core.lab.begin("lanesOf");
        var lanes = try admission.lanesOf(gpa, pattern, sparse.counts, session.overrides, session.contract, session.queries);
        errdefer if (lanes) |*made| made.deinit(gpa);
        core.lab.end(e_);
        const dense: ?dense_lu.Symbolic = if (session.overrides.linear == .dense_lu and pattern.unknownCount() <= dense_lu.unknowns_max) try .init(gpa, pattern) else null;
        return .{ .layout = layout, .system = system, .sparse = sparse, .dissected = dissected, .dense = dense, .lanes = lanes, .fixed_nodes = fixed };
    }
};
