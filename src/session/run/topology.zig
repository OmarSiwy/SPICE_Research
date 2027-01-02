//! What one session builds once for its circuit's sparsity pattern: the
//! circuit, the queries and the pins in; the device layout,
//! the technique's system and the linear solvers' symbolic parts out. The
//! spine (`root.zig`) times it as `symbolic` and shares it, read only, with
//! every lane batch.
//! Cites: build brief 4.5 and 4.9; docs/DECISIONS.md OR3, OR4, ST7, SO6 and AS1.
//!
//! Contents:
//! - `pub const Held = struct`: what a held factor is made on.
//! - `pub const Topology = struct`
//!     - `pub fn init(gpa: Allocator, pool: *exec.Pool, session: Session) sparse_lu.Error!Topology`
//!     - `pub fn initSummed(gpa: Allocator, pool: *exec.Pool, circuit: *const Circuit, layout: assembly.Layout, wires: *const technique.Wires) sparse_lu.Error!Topology`
//!     - `pub fn factored(topology: *const Topology) Pattern`
//!     - `pub fn hold(topology: *Topology, gpa: Allocator, session: Session) Allocator.Error!void`
//!     - `pub fn extend(topology: *Topology, gpa: Allocator, session: Session) sparse_lu.Error!void`
//!     - `pub fn memberOf(topology: *const Topology, placed: *const plan.Plan, problem: *const plan.Features) linear.Member`
//!     - `pub fn cardBar(topology: *const Topology, circuit: *const Circuit, steps: bool) ?window.card.Bar`
//!     - `pub fn deinit(topology: *Topology, gpa: Allocator) void`, `pub fn deinitSummed(topology: *Topology, gpa: Allocator) void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const HeldStructure = @import("held").Structure;
const device = @import("device");
const assembly = @import("assembly");
const technique = @import("technique");
const plan = @import("plan");
const window = @import("window");
const linear = @import("linear");
const admission = @import("admission.zig");
const root = @import("root.zig");
const Session = root.Session;
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;
const sparse_lu = @import("sparse_lu");
const dense_lu = @import("matrix").dense_lu;
const torn_krylov = @import("torn_krylov");
const Taken = @import("held").taken.Taken;

/// What a held factor is made on, the currents taken out of the matrix for
/// it, and the entries its sweeps read once the trial has made one; null where the matrix has none.
pub const Held = struct {
    structure: HeldStructure,
    currents: ?Taken,
    entries: ?u64 = null,

    fn deinit(held: *Held) void {
        held.structure.deinit();
        if (held.currents) |*taken| taken.deinit();
    }
};

/// What the symbolic step builds once for the circuit's one pattern:
/// the device layout, the technique's system, the sparse LU's symbolic
/// step (whose counts the planner prices), the dense LU's shape when
/// the session pins it on a system small enough for it, and N2's tearing
/// when the session pins it.
pub const Topology = struct {
    layout: assembly.Layout,
    system: technique.System,
    sparse: sparse_lu.Symbolic,
    /// The symbolic step under nested dissection, when the planner
    /// may want it: a thick block, or a pinned ordering.
    dissected: ?sparse_lu.Symbolic,
    /// Whether `dissected` waits for `extend`, which knows by then whether a held factor leaves it anything to do.
    put_off: bool,
    dense: ?dense_lu.Symbolic,
    /// The thin factor's rows laid out in lanes, where that repays it.
    lanes: ?admission.LanePlan = null,
    /// N2's symbolic part, borrowing `sparse` for its fallback.
    torn: ?torn_krylov.Symbolic = null,
    /// The sources between two nodes of a linear circuit, taken out of the matrix that is factored.
    tied: ?Taken = null,
    /// What a held factor is made on, where a transient could be solved behind one.
    held: ?Held = null,
    /// The current that keeps the circuit from a held factor its counts leave a chance.
    held_refused: ?core.UnknownId = null,
    /// What N2's trial solve measured, when it ran and solved.
    trial: ?admission.Trial = null,
    /// Whether `system` holds the matrix without the nodes ideal sources fix, or why not.
    fixed_nodes: plan.FixedNodes,

    /// The topology on the pattern the session's queries need: without the
    /// capacitors where none reads a charge, unless only their slots keep
    /// the pattern whole. Two workers of `pool` halve it, if it has them; `gpa` must take both. Caller owns it, puts it in its place, then calls `extend`.
    pub fn init(gpa: Allocator, pool: *exec.Pool, session: Session) sparse_lu.Error!Topology {
        const static = admission.readsNoCharge(session.queries);
        return buildOn(gpa, pool, session, static) catch |err| if (static and err == error.StructurallySingular) buildOn(gpa, pool, session, false) else err;
    }

    /// That of one row whose point or whose steps want the sums of `wires`, which must outlive it: the whole matrix under minimum degree, and no other choice.
    /// Its layout is `layout`'s, opened, and must not be freed: free it with `deinitSummed`.
    pub fn initSummed(gpa: Allocator, pool: *exec.Pool, circuit: *const Circuit, layout: assembly.Layout, wires: *const technique.Wires) sparse_lu.Error!Topology {
        var open = layout.opened();
        open.dropBlocks();
        open.share_cell_count = @intCast(wires.shares.len);
        var begun = try technique.begin(gpa, circuit, open, .{ .wires = wires });
        var halves: Halves = .{ .order = .minimum_degree, .gpa = gpa, .circuit = circuit, .layout = open, .begun = &begun, .pattern = begun.factored() };
        pool.run(2, &halves, Halves.half);
        var system = halves.system catch |err| {
            if (halves.sparse) |*made| made.deinit(gpa) else |_| {}
            begun.deinit(gpa);
            return err;
        };
        errdefer system.deinit();
        return .{ .layout = open, .system = system, .sparse = try halves.sparse, .dissected = null, .put_off = false, .dense = null, .fixed_nodes = .none };
    }

    /// The pattern the direct solvers factor: the whole matrix, or the one without the fixed nodes.
    pub fn factored(topology: *const Topology) Pattern {
        if (topology.tied) |*tied| return tied.pattern;
        return if (topology.system.reduced) |*reduced| reduced.split.pattern else topology.system.conductance.pattern;
    }

    /// The held factor's structure where the session pins it, or the
    /// planner may choose it and the matrix's counts leave it a chance.
    /// Call it before `extend`, and count its entries between the two.
    pub fn hold(topology: *Topology, gpa: Allocator, session: Session) Allocator.Error!void {
        if (!admission.mayHold(session.circuit, session.overrides, session.queries)) return;
        const pattern = topology.factored();
        const order = topology.sparse.column_of_step;
        if (session.overrides.linear == null and !admission.holdingMayPay(session.circuit.isLinear(), pattern, topology.sparse.counts, topology.laneCounts())) return;
        const unknowns: ?[]const u32 = if (topology.tied) |*tied| tied.unknowns else if (topology.system.reduced) |*reduced| reduced.split.unknowns else null;
        // What a line reads of its other end it reads at rest, and only a transient is held.
        const silent = try gpa.alloc(bool, pattern.slotCount());
        defer gpa.free(silent);
        @memset(silent, false);
        for (topology.system.delays) |delay| {
            const slot = if (topology.system.reduced) |*reduced| reduced.split.entry_of[delay.slot] else delay.slot;
            if (slot < silent.len and !delay.own) silent[slot] = true;
        }
        // A model's current without a diagonal is a source's too: a controlled one's, or its ammeter's.
        switch (try Taken.init(gpa, pattern, unknowns, topology.system.voltage, session.circuit.unknown_count, silent)) {
            .nothing => if (try HeldStructure.init(gpa, pattern, order)) |structure| {
                topology.held = .{ .structure = structure, .currents = null };
            },
            .refused => |current| topology.held_refused = .from(current),
            .taken => |found| {
                var taken = found;
                errdefer taken.deinit();
                const nodes = try taken.order(gpa, order);
                defer gpa.free(nodes);
                // Every node that stays has a diagonal: a coil's too, which its conductance gave it.
                topology.held = .{ .structure = (try HeldStructure.init(gpa, taken.pattern, nodes)) orelse return taken.deinit(), .currents = taken };
            },
        }
    }

    /// The parts of the topology that borrow its own fields, built once it
    /// has its place and `held` is settled: nested dissection's symbolic step, where a
    /// held factor put it off and does not make it idle (DECISIONS HF11);
    /// and, where the session pins N2 or a supply
    /// mesh could make it pay (`admission.tearingMayPay`), its tearing (the
    /// supply meshes of at least `plan.mesh_block_unknowns_min` unknowns,
    /// the coupling capacitors nothing else joins) with the incumbent's
    /// factor for its fallback and the iteration bound the 2g + 4 rule sets
    /// on it.
    pub fn extend(topology: *Topology, gpa: Allocator, session: Session) sparse_lu.Error!void {
        if (topology.put_off) {
            const entries = if (topology.held) |held| held.entries else null;
            const idle = if (entries) |count| admission.holdsWhateverOrder(session.circuit.isLinear(), topology.factored(), topology.sparse.counts, topology.laneCounts(), count, session.overrides, session.queries) else false;
            if (!idle) topology.dissected = try admission.dissectedOf(gpa, session.circuit.isLinear(), topology.factored(), &topology.sparse, session.overrides, session.queries);
            topology.put_off = false;
        }
        const circuit = session.circuit;
        if (!admission.mayTear(circuit, session.overrides, session.queries)) return;
        var blocks = try core.classes.meshBlocks(gpa, circuit, plan.mesh_block_unknowns_min);
        defer blocks.deinit(gpa);
        const full = if (topology.dissected) |*dissected| dissected else &topology.sparse;
        if (session.overrides.linear == null and !admission.tearingMayPay(blocks, full.counts)) return;
        const pattern = topology.system.conductance.pattern;
        const mesh_of = try gpa.alloc(bool, circuit.unknown_count);
        defer gpa.free(mesh_of);
        for (mesh_of, blocks.block_of) |*flag, block| flag.* = block != core.classes.Blocks.outside;
        const split = if (topology.system.reduced) |*reduced| &reduced.split else null;
        // The mesh is all there is to solve for: nothing is left to tear it from, and the direct factor takes it.
        if (split) |rest| {
            for (rest.unknowns) |unknown| {
                if (!mesh_of[unknown]) break;
            } else return;
        } else if (std.mem.allEqual(bool, mesh_of, true)) return;
        const lumped = try torn_krylov.lumpedSlots(gpa, circuit, pattern);
        defer gpa.free(lumped);
        topology.torn = try .init(gpa, pattern, split, topology.system.voltage, mesh_of, lumped, full, torn_krylov.iterationsMax(full.counts));
    }

    /// The linear solver that `placed` names, on what was built for it; of the features `problem` a held factor's price. Asserts that it was.
    pub fn memberOf(topology: *const Topology, placed: *const plan.Plan, problem: *const plan.Features) linear.Member {
        const exact: sparse_lu.exact.Exact = .{
            .symbolic = switch (placed.where.ordering) {
                .minimum_degree, .independent_sets => &topology.sparse,
                .nested_dissection => &topology.dissected.?,
            },
            .lanes = if (placed.where.ordering == .independent_sets) &topology.lanes.? else null,
        };
        return switch (placed.what.linear) {
            .sparse_lu => .{ .sparse_lu = exact },
            .dense_lu => .{ .dense_lu = &topology.dense.? },
            .torn_krylov => .{ .torn_krylov = .{ .symbolic = &topology.torn.?, .precision = placed.where.preconditioner } },
            // A pinned one holds whatever it costs; a chosen one leaves a length of step that comes out dearer.
            .held_factor => .{ .held_factor = .{ .structure = &topology.held.?.structure, .taken = if (topology.held.?.currents) |*taken| taken else null, .exact = exact, .price = if (placed.reasonOf(.linear) == .pinned) null else admission.heldPrice(problem) } },
        };
    }

    /// What keeps `circuit`, as the session split it, off a card (`window.card.barOf`); null for nothing. `steps`: whether what is asked is a transient as a card walks it.
    pub fn cardBar(topology: *const Topology, circuit: *const Circuit, steps: bool) ?window.card.Bar {
        if (!steps) return .transient;
        if (topology.system.summed != null) return .wire;
        for (circuit.batches) |batch| if (device.isBrought(device.kindOf(batch))) return .{ .module = device.kindOf(batch) };
        if (topology.system.delays.len > 0) return .{ .state = .line };
        const held = if (topology.held) |*made| made else return if (topology.held_refused != null) .current else .matrix;
        const reduced = if (topology.system.reduced) |*split| split else return .matrix;
        if (held.currents != null) return .current;
        return window.card.barOf(circuit, &held.structure, &reduced.split);
    }

    /// Frees everything built. Call it on the one that is in its place.
    pub fn deinit(topology: *Topology, gpa: Allocator) void {
        if (topology.held) |*held| held.deinit();
        if (topology.lanes) |*laid| laid.deinit();
        inline for (.{ &topology.torn, &topology.dense, &topology.dissected }) |part| if (part.*) |*built| built.deinit(gpa);
        topology.sparse.deinit(gpa);
        if (topology.tied) |*tied| tied.deinit();
        topology.system.deinit();
        topology.layout.deinit(gpa);
    }

    /// Frees what `initSummed` built.
    pub fn deinitSummed(topology: *Topology, gpa: Allocator) void {
        topology.sparse.deinit(gpa);
        topology.system.deinit();
    }

    // ---- private ----

    fn laneCounts(topology: *const Topology) ?sparse_lu.row_lanes.Counts {
        return if (topology.lanes) |*laid| laid.counts else null;
    }

    /// The sources between two nodes of a linear circuit, where they are all
    /// the currents its matrix holds. Left in, each is a pivot of zero that
    /// the frozen order fails on; taken out, a grid of resistors stays, whose
    /// diagonal is its pivots. Null without one, or with a coil, whose own
    /// diagonal is zero at rest, a controlled source or a loop of them.
    fn tiedOf(gpa: Allocator, circuit: *const Circuit, begun: *const technique.Begun) Allocator.Error!?Taken {
        const voltage = try technique.voltagesOf(gpa, circuit);
        defer gpa.free(voltage);
        switch (try Taken.init(gpa, begun.factored(), if (begun.split) |*split| split.unknowns else null, voltage, idealEnd(circuit), null)) {
            .nothing, .refused => return null,
            .taken => |found| {
                var taken = found;
                if (taken.coils.len == 0) return taken;
                taken.deinit();
                return null;
            },
        }
    }

    /// The first unknown past the nodes and the currents of the ideal sources.
    fn idealEnd(circuit: *const Circuit) u32 {
        return circuit.nodeCount() + @as(u32, @intCast(circuit.voltage_sources.volts.len));
    }

    fn buildOn(gpa: Allocator, pool: *exec.Pool, session: Session, static: bool) sparse_lu.Error!Topology {
        var layout: assembly.Layout = try .init(gpa, session.circuit);
        errdefer layout.deinit(gpa);
        // The factor's matrix: without the nodes that ideal sources fix, where the whole session allows it (AS1).
        var fixed = admission.fixedNodes(session.overrides, session.queries);
        const wanted: technique.Wanted = .{ .charges = !static, .reduced = fixed == .taken_out, .laying = admission.layingOf(session), .blocks = admission.blocksOf(session.overrides, session.queries) };
        if (fixed == .taken_out and admission.mayClose(session.overrides, session.queries, session.parameters)) try layout.closeInner(session.circuit, admission.mayReplay(session.circuit, session.overrides, session.parameters));
        var begun = try technique.begin(gpa, session.circuit, layout, wanted);
        if (begun.split == null and layout.closed) {
            // No source's node leaves, so the matrix stays whole, and the devices open.
            begun.deinit(gpa);
            layout = layout.opened();
            begun = try technique.begin(gpa, session.circuit, layout, wanted);
        }
        var tied = if (fixed == .taken_out and session.circuit.isLinear() and session.overrides.linear != .torn_krylov) tiedOf(gpa, session.circuit, &begun) catch |err| {
            begun.deinit(gpa);
            return err;
        } else null;
        errdefer if (tied) |*sources| sources.deinit();
        // The order needs the pattern alone, and the assembly's tables nothing of the order.
        // A linear circuit at rest is factored once.
        const once = session.circuit.isLinear() and admission.readsNoCharge(session.queries);
        var halves: Halves = .{ .order = if (once) .minimum_degree_once else .minimum_degree, .gpa = gpa, .circuit = session.circuit, .layout = layout, .begun = &begun, .pattern = if (tied) |*sources| sources.pattern else begun.factored() };
        pool.run(2, &halves, Halves.half);
        var system = halves.system catch |err| {
            if (halves.sparse) |*made| made.deinit(gpa) else |_| {}
            begun.deinit(gpa);
            return err;
        };
        errdefer system.deinit();
        var sparse = try halves.sparse;
        errdefer sparse.deinit(gpa);
        if (system.replayed == null and !layout.closed) layout.dropBlocks();
        if (system.reduced == null and fixed == .taken_out) fixed = .none;
        const pattern = halves.pattern;
        // Nested dissection's symbolic step where a pin asks for it or its counts repay it (DECISIONS OR3), at once where no held factor may come first.
        const put_off = session.overrides.ordering == null and admission.mayHold(session.circuit, session.overrides, session.queries);
        var dissected = if (put_off) null else try admission.dissectedOf(gpa, session.circuit.isLinear(), pattern, &sparse, session.overrides, session.queries);
        errdefer if (dissected) |*made| made.deinit(gpa);
        var lanes = try admission.lanesOf(gpa, pattern, sparse.counts, session.overrides, session.queries, pool.workerCount());
        errdefer if (lanes) |*made| made.deinit();
        const dense: ?dense_lu.Symbolic = if (session.overrides.linear == .dense_lu and pattern.unknownCount() <= dense_lu.unknowns_max) try .init(gpa, pattern) else null;
        return .{ .layout = layout, .system = system, .tied = tied, .sparse = sparse, .dissected = dissected, .put_off = put_off, .dense = dense, .lanes = lanes, .fixed_nodes = fixed };
    }
};

/// The two halves of a build that share nothing but the pattern, one a worker.
const Halves = struct {
    order: sparse_lu.Ordering,
    gpa: Allocator,
    circuit: *const Circuit,
    layout: assembly.Layout,
    begun: *technique.Begun,
    /// `begun`'s, which its finishing leaves in place.
    pattern: Pattern,
    sparse: sparse_lu.Error!sparse_lu.Symbolic = error.OutOfMemory,
    system: Allocator.Error!technique.System = error.OutOfMemory,

    fn half(halves: *Halves, index: u32, _: u32) void {
        switch (index) {
            0 => halves.sparse = .init(halves.gpa, halves.pattern, halves.order),
            1 => halves.system = halves.begun.finish(halves.gpa, halves.circuit, halves.layout),
            else => unreachable,
        }
    }
};

// ---- tests ----

test "a session whose steps read no block of a transistor holds no plane for one" {
    // Oracle: the layout by itself, which has the blocks of every transistor that can replay. Sixteen alike have their
    // cells side by side, so their transient reads them as they are (GA4).
    const gpa = std.testing.allocator;
    const words = try device.example(gpa, .bsim4va_bench);
    defer gpa.free(words);
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 32, .name_bytes = 32, .batches = 1 });
    const alike = try device.productionCard(&b, .bsim4va, words, 16);
    for ("abcdefghijklmnop", "ABCDEFGHIJKLMNOP") |drain, gate| try alike.instance(&b, &.{ b.node(&.{drain}), b.node(&.{gate}), core.circuit.ground, core.circuit.ground }, &.{});
    var circuit = try b.finish();
    defer circuit.deinit();
    var alone: assembly.Layout = try .init(gpa, &circuit);
    defer alone.deinit(gpa);
    try std.testing.expect(alone.block_cell_count > 0);
    var pool: exec.Pool = try .init(gpa, std.testing.io, 1);
    defer pool.deinit(gpa);
    var topology: Topology = try .init(gpa, &pool, .{ .circuit = &circuit, .queries = &.{.{ .analysis = root.tagOf("tran"), .params = 0 }}, .parameters = .{ .tran = &.{.{ .end = 1e-9, .print_step = 1e-12 }} }, .machine = &.{ .host = .{ .name = "no host" } } });
    defer topology.deinit(gpa);
    try std.testing.expectEqual(0, topology.layout.block_cell_count);
}
