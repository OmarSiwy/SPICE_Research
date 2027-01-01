//! Where a body's nodes stand in the circuit: a call's ports and first
//! number in; the circuit's node of each that its template numbers out.
//! Cites: `place.zig`, which numbers the nodes of a call.
//!
//! Contents:
//! - `pub const Nodes = struct`
//!     - `pub inline fn of(nodes: Nodes, at: u32) NodeId`, `pub inline fn pair(nodes: Nodes, at: u32) [2]NodeId`
//!     - `pub inline fn numbered(nodes: Nodes, node: u32) NodeId`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const outlines = @import("reader").outline;
const templates = @import("reader").template;
const NodeId = core.circuit.NodeId;
const Placer = @import("place.zig").Placer;

/// The nodes of one call as the circuit numbers them.
pub const Nodes = struct {
    placer: *const Placer,
    template: *const templates.Template,
    ranks: []const u32,
    first: u32,
    base: usize,

    /// Node `at` of the template's list.
    pub inline fn of(nodes: Nodes, at: u32) NodeId {
        return nodes.numbered(nodes.template.nodes[at]);
    }

    /// The node that the template numbers `node`.
    pub inline fn numbered(nodes: Nodes, node: u32) NodeId {
        if (node < templates.inner_bit) {
            const rank = if (nodes.ranks.len == 0) node else nodes.ranks[node];
            // A call may name a node nothing touches; nothing inside asks for it either.
            return if (rank == outlines.none) core.circuit.ground else .from(nodes.first + rank);
        }
        if (node == templates.ground) return core.circuit.ground;
        if (node & ~(templates.inner_bit - 1) == templates.inner_bit) return nodes.placer.inner.items[node & ~templates.inner_bit];
        if (node & templates.global_bit != 0) return nodes.placer.globals[node & ~templates.global_bit];
        const port = nodes.base + (node & ~templates.port_bit);
        assert(port < nodes.placer.ports.items.len);
        return nodes.placer.ports.items[port];
    }

    /// Node `at` of the template's list and the one behind it.
    pub inline fn pair(nodes: Nodes, at: u32) [2]NodeId {
        return .{ nodes.of(at), nodes.of(at + 1) };
    }
};
