//! What the spine's symbolic step builds for a circuit, for the suites that
//! drive an analysis's own planes without the spine.
//!
//! Contents:
//! - `pub const Topology = struct`
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit) !Topology`
//!     - `pub fn deinit(topology: *Topology, gpa: Allocator) void`
//!     - `pub fn context(topology: *Topology, circuit: *const Circuit, pool: *exec.Pool, ledger: *probe.Ledger) op.Context(technique)`

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const solver = @import("solver");
const assembly = @import("assembly");
const op = @import("analyses").Module(.op);
const technique = @import("techniques").Module(.charge_flux_mna);
const Circuit = core.circuit.Circuit;

/// What the spine's symbolic step builds for one circuit, built here to
/// drive `op.Batch` directly.
pub const Topology = struct {
    layout: assembly.Layout,
    system: technique.System,
    symbolic: solver.linear.sparse_lu.Symbolic,

    /// Lays out, assembles and orders `circuit`; the caller must `deinit` it.
    pub fn init(gpa: Allocator, circuit: *const Circuit) !Topology {
        var layout: assembly.Layout = try .init(gpa, circuit);
        errdefer layout.deinit(gpa);
        var system = try technique.unknowns(gpa, circuit, layout);
        errdefer system.deinit();
        const symbolic: solver.linear.sparse_lu.Symbolic = try .init(gpa, system.conductance.pattern, .minimum_degree);
        return .{ .layout = layout, .system = system, .symbolic = symbolic };
    }

    /// Frees what `init` made with the same `gpa`.
    pub fn deinit(topology: *Topology, gpa: Allocator) void {
        topology.symbolic.deinit(gpa);
        topology.system.deinit();
        topology.layout.deinit(gpa);
    }

    /// A batch's context at the default accuracy, at width 1.
    pub fn context(topology: *Topology, circuit: *const Circuit, pool: *exec.Pool, ledger: *probe.Ledger) op.Context(technique) {
        return .{
            .circuit = circuit,
            .layout = topology.layout,
            .system = &topology.system,
            .linear = .{ .member = .{ .sparse_lu = .{ .symbolic = &topology.symbolic } } },
            .accuracy = .{},
            .pool = pool,
            .width = .w1,
            .site = .{ .io = testing.io, .ledger = ledger, .worker = 0, .query = .from(0) },
        };
    }
};
