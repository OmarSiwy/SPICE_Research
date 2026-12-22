//! The supply nets of an operating point, as P4's pass tears them: a
//! circuit's sources and resistors in; out, the nodes a source holds, each
//! with the voltage of the source nearest to it by resistance, so that a
//! resistive supply mesh no longer ties every stage on it to every other.
//! A node a source ties to ground through sources alone is rigid: its
//! voltage is exact. Every other node a rigid one reaches through resistors
//! is a candidate, at the value of the nearest (Dijkstra, a resistor's cost
//! its resistance; ground is a rigid node like the rest, so a load to
//! ground ends there). `release` then frees the candidates their net does
//! not hold: a node stays held while its conductance to neighbours held at
//! the same rigid node outweighs everything else on its row, a load, a
//! resistor to another net, a device's partials at a probe point. A node
//! an amplifier drives through its load resistor is freed, a rail's tap is
//! not. The values are a start: they decide nothing Newton accepts.
//! Cites: round 5 `timeloop/REPORT.md` R2 (P4 on the graph with resistive
//! nets contracted) and `check/REPORT.md` section 4 (the nearest source,
//! where a net holds several); Dijkstra, Numerische Mathematik 1, 1959.
//!
//! Contents:
//! - `pub const Supplies = struct`: which nodes a source holds, and through what.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Supplies`
//!     - `pub fn deinit(supplies: *Supplies, gpa: Allocator) void`
//!     - `pub fn holds(supplies: Supplies, unknown: usize) bool`
//!     - `pub fn torn(supplies: Supplies, unknown: usize) bool`
//!     - `pub fn write(supplies: Supplies, circuit: *const Circuit, volts: []const f64, lanes: usize, x: []f64) void`
//!     - `pub fn release(supplies: *Supplies, pattern: Pattern, jacobian: []const f64, lanes: usize) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const take = core.take;
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;
const ground = core.circuit.ground;

/// Which nodes a source holds. Nodes are numbered as unknowns, ground last
/// (`nodeCount()`). Owned by the caller of `init`.
pub const Supplies = struct {
    /// The one allocation every `u32` array below is a part of.
    memory: []u32,
    /// Per node, the rigid node whose value it takes; itself when rigid; `none` when free.
    origin: []u32,
    /// The rigid nodes in the order they were reached, ground first.
    rigid: []u32,
    /// Per rigid node of `rigid` after ground, the source that ties it to an earlier one.
    tied_by: []u32,
    /// Node `n`'s resistors are `edge_starts[n] .. edge_starts[n + 1]` of the two arrays after it.
    edge_starts: []u32,
    edge_nodes: []u32,
    edge_siemens: []f64,
    /// `release`'s work: every node's row at the last probe, and the nodes to look at again.
    row_sums: []f64,
    lane_sums: []f64,
    pending: []u32,

    /// The nodes of `circuit` its sources reach, every one a resistor path
    /// reaches still held. Caller owns the result and must `deinit` it with
    /// `gpa`, which scratch comes from too.
    pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Supplies {
        const nodes: usize = circuit.nodeCount() + 1;
        const resistors = circuit.resistors;
        const edges = 2 * resistors.siemens.len;
        const memory = try gpa.alloc(u32, 5 * nodes + 1 + edges);
        errdefer gpa.free(memory);
        const edge_siemens = try gpa.alloc(f64, edges);
        errdefer gpa.free(edge_siemens);
        const row_sums = try gpa.alloc(f64, nodes);
        errdefer gpa.free(row_sums);
        const lane_sums = try gpa.alloc(f64, 2 * (nodes - 1));
        errdefer gpa.free(lane_sums);
        var rest = memory;
        var supplies: Supplies = .{
            .memory = memory,
            .origin = take(&rest, nodes),
            .rigid = take(&rest, nodes),
            .tied_by = take(&rest, nodes),
            .edge_starts = take(&rest, nodes + 1),
            .edge_nodes = take(&rest, edges),
            .pending = take(&rest, nodes),
            .edge_siemens = edge_siemens,
            .row_sums = row_sums,
            .lane_sums = lane_sums,
        };
        assert(rest.len == 0);
        supplies.link(circuit);
        supplies.tie(circuit);
        try supplies.reach(gpa);
        return supplies;
    }

    /// Frees the arrays with the `gpa` that made them.
    pub fn deinit(supplies: *Supplies, gpa: Allocator) void {
        assert(supplies.origin.len == supplies.row_sums.len);
        gpa.free(supplies.memory);
        gpa.free(supplies.edge_siemens);
        gpa.free(supplies.row_sums);
        gpa.free(supplies.lane_sums);
        supplies.* = undefined;
    }

    /// Whether `unknown` is a node a source holds, through sources or
    /// resistors: `write` gives its voltage.
    pub fn holds(supplies: Supplies, unknown: usize) bool {
        // Past the nodes, and at ground's place among them, are branches and internal unknowns.
        return unknown < supplies.origin.len - 1 and supplies.origin[unknown] != none;
    }

    /// Whether `unknown` is a node held through resistors: its voltage is
    /// its nearest source's, and its own equation is not solved.
    pub fn torn(supplies: Supplies, unknown: usize) bool {
        return supplies.holds(unknown) and supplies.origin[unknown] != unknown;
    }

    /// Writes the voltage of every held node into `x` (one entry per
    /// unknown, then ground), each lane at its own source values `volts`
    /// (`volts[laneIndex(source, lane, lanes)]`). Leaves every other entry.
    /// Asserts the size of `volts`.
    pub fn write(supplies: Supplies, circuit: *const Circuit, volts: []const f64, lanes: usize, x: []f64) void {
        const sources = circuit.voltage_sources;
        assert(volts.len == sources.volts.len * lanes);
        const last = supplies.origin.len - 1;
        for (supplies.rigid[1..], supplies.tied_by[1..]) |node, source| {
            // A source's plus is its minus and its value; read the other way, less it.
            const plus = nodeIndex(sources.plus[source], last);
            const minus = nodeIndex(sources.minus[source], last);
            for (0..lanes) |lane| {
                const value = volts[laneIndex(source, lane, lanes)];
                const from = if (node == plus) minus else plus;
                const base = if (from == last) 0 else x[laneIndex(from, lane, lanes)];
                x[laneIndex(node, lane, lanes)] = if (node == plus) base + value else base - value;
            }
        }
        for (supplies.origin[0..last], 0..) |origin, node| {
            if (origin == none or origin == node) continue;
            const to = x[node * lanes ..][0..lanes];
            if (origin == last) @memset(to, 0) else @memcpy(to, x[@as(usize, origin) * lanes ..][0..lanes]);
        }
    }

    /// Frees every held node whose net does not hold it at the point
    /// `jacobian` (on `pattern`, `lanes` lanes) was assembled at, and the
    /// nodes that leaves without a hold of their own. Everything on a node
    /// stamps its conductance twice in the node's row, once at the far end,
    /// so a node stays while four times its conductance to neighbours of its
    /// own origin exceeds its row's sum of magnitudes. The entry at ground,
    /// which no column holds, is what the others leave: a row sums to zero
    /// over every node. Asserts the size of `jacobian`.
    pub fn release(supplies: *Supplies, pattern: Pattern, jacobian: []const f64, lanes: usize) void {
        assert(jacobian.len == pattern.slotCount() * lanes);
        const last = supplies.origin.len - 1;
        @memset(supplies.row_sums, 0);
        const magnitudes = supplies.lane_sums[0..last];
        const balances = supplies.lane_sums[last..];
        for (0..lanes) |lane| {
            @memset(supplies.lane_sums, 0);
            for (pattern.row_of, 0..) |row, slot| {
                if (row.index() >= last) continue;
                const value = jacobian[laneIndex(slot, lane, lanes)];
                magnitudes[row.index()] += @abs(value);
                balances[row.index()] += value;
            }
            for (supplies.row_sums[0..last], magnitudes, balances) |*sum, magnitude, balance| sum.* = @max(sum.*, magnitude + @abs(balance));
        }
        // A node is looked at once, then again each time a neighbour of its
        // net is freed; it is listed at most once at a time.
        var count: usize = 0;
        for (0..last) |node| {
            if (!supplies.torn(node) or supplies.outweighs(node)) continue;
            supplies.origin[node] = none;
            supplies.pending[count] = @intCast(node);
            count += 1;
        }
        while (count > 0) {
            count -= 1;
            const freed = supplies.pending[count];
            for (supplies.edge_nodes[supplies.edge_starts[freed]..supplies.edge_starts[freed + 1]]) |node| {
                if (!supplies.torn(node) or supplies.outweighs(node)) continue;
                supplies.origin[node] = none;
                supplies.pending[count] = node;
                count += 1;
            }
            assert(count <= last);
        }
    }

    /// Whether the conductance of torn node `node` to neighbours of its own
    /// origin outweighs the rest of its row.
    fn outweighs(supplies: Supplies, node: usize) bool {
        var same: f64 = 0;
        const edges = [2]usize{ supplies.edge_starts[node], supplies.edge_starts[node + 1] };
        for (supplies.edge_nodes[edges[0]..edges[1]], supplies.edge_siemens[edges[0]..edges[1]]) |neighbour, siemens| {
            same += if (supplies.origin[neighbour] == supplies.origin[node]) siemens else 0;
        }
        return 4 * same > supplies.row_sums[node];
    }

    /// The resistors by node: a counting sort of the table, both ways.
    fn link(supplies: *Supplies, circuit: *const Circuit) void {
        const resistors = circuit.resistors;
        const last = supplies.origin.len - 1;
        const starts = supplies.edge_starts;
        const fill = supplies.pending;
        @memset(starts, 0);
        for ([_][]const core.circuit.NodeId{ resistors.a, resistors.b }) |ends| {
            for (ends) |end| starts[nodeIndex(end, last) + 1] += 1;
        }
        for (1..starts.len) |node| starts[node] += starts[node - 1];
        assert(starts[last + 1] == supplies.edge_nodes.len);
        @memcpy(fill, starts[0 .. last + 1]);
        for (resistors.a, resistors.b, resistors.siemens) |a, b, siemens| {
            const ends = [2]u32{ nodeIndex(a, last), nodeIndex(b, last) };
            for (ends, [2]u32{ ends[1], ends[0] }) |from, to| {
                supplies.edge_nodes[fill[from]] = to;
                supplies.edge_siemens[fill[from]] = siemens;
                fill[from] += 1;
            }
        }
    }

    /// The rigid nodes: what sources alone tie to ground, by passes over
    /// the source table until one adds none.
    fn tie(supplies: *Supplies, circuit: *const Circuit) void {
        const sources = circuit.voltage_sources;
        const last: u32 = @intCast(supplies.origin.len - 1);
        @memset(supplies.origin, none);
        supplies.origin[last] = last;
        supplies.rigid[0] = last;
        supplies.tied_by[0] = none;
        var count: usize = 1;
        var before: usize = 0;
        while (count > before) {
            before = count;
            for (sources.plus, sources.minus, 0..) |plus, minus, source| {
                const ends = [2]u32{ nodeIndex(plus, last), nodeIndex(minus, last) };
                const known = [2]bool{ supplies.origin[ends[0]] != none, supplies.origin[ends[1]] != none };
                if (known[0] == known[1]) continue;
                const node = ends[@intFromBool(known[0])];
                supplies.origin[node] = node;
                supplies.rigid[count] = node;
                supplies.tied_by[count] = @intCast(source);
                count += 1;
            }
        }
        assert(count <= supplies.origin.len);
        supplies.rigid = supplies.rigid[0..count];
        supplies.tied_by = supplies.tied_by[0..count];
    }

    /// Dijkstra from every rigid node at once: each node a resistor path
    /// reaches takes the origin of the node it is nearest through. Of two
    /// equal paths the one through the lower node wins.
    fn reach(supplies: *Supplies, gpa: Allocator) Allocator.Error!void {
        const Reached = struct { ohms: f64, node: u32, from: u32 };
        var queue: std.PriorityQueue(Reached, void, struct {
            fn order(_: void, a: Reached, b: Reached) std.math.Order {
                const by_ohms = std.math.order(a.ohms, b.ohms);
                if (by_ohms != .eq) return by_ohms;
                return std.math.order(@as(u64, a.node) << 32 | a.from, @as(u64, b.node) << 32 | b.from);
            }
        }.order) = .empty;
        defer queue.deinit(gpa);
        // One entry an edge end at most, and one a rigid node.
        try queue.ensureTotalCapacity(gpa, supplies.edge_nodes.len + supplies.rigid.len);
        for (supplies.rigid) |node| try queue.push(gpa, .{ .ohms = 0, .node = node, .from = node });
        while (queue.pop()) |reached| {
            const rigid = reached.from == reached.node;
            if (!rigid and supplies.origin[reached.node] != none) continue;
            supplies.origin[reached.node] = supplies.origin[reached.from];
            const edges = [2]usize{ supplies.edge_starts[reached.node], supplies.edge_starts[reached.node + 1] };
            for (supplies.edge_nodes[edges[0]..edges[1]], supplies.edge_siemens[edges[0]..edges[1]]) |node, siemens| {
                if (supplies.origin[node] != none) continue;
                try queue.push(gpa, .{ .ohms = reached.ohms + 1 / siemens, .node = node, .from = reached.node });
            }
        }
    }
};

/// A node, edge or source that names nothing.
const none = std.math.maxInt(u32);

// ---- private ----

/// `node`'s index among the nodes with ground at `last`.
fn nodeIndex(node: core.circuit.NodeId, last: usize) u32 {
    return if (node == ground) @intCast(last) else @intCast(node.index());
}

// ---- tests ----

const testing = std.testing;

/// A circuit of one-letter nodes from sources `{ plus, minus, volts }` and
/// resistors `{ a, b, ohms }`, `0` for ground.
fn circuitOf(gpa: Allocator, nodes: u32, sources: []const struct { u8, u8, f64 }, resistors: []const struct { u8, u8, f64 }) !Circuit {
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = nodes, .name_bytes = nodes, .voltage_sources = @intCast(sources.len), .resistors = @intCast(resistors.len) });
    errdefer builder.deinit();
    var ids: [8]core.circuit.NodeId = undefined;
    for (0..nodes) |node| ids[node] = builder.node(&.{'a' + @as(u8, @intCast(node))});
    for (sources) |source| builder.voltageSource(nodeOf(&ids, source[0]), nodeOf(&ids, source[1]), source[2]);
    for (resistors) |resistor| builder.resistor(nodeOf(&ids, resistor[0]), nodeOf(&ids, resistor[1]), resistor[2]);
    return builder.finish();
}

fn nodeOf(ids: []const core.circuit.NodeId, letter: u8) core.circuit.NodeId {
    return if (letter == '0') ground else ids[letter - 'a'];
}

test "every node a resistor path joins to a source takes the nearest source's value, each lane its own" {
    // Oracle: by hand. `a` is 1.2 V and `b`, a source on top of it, 1.2 - 0.3 V. `c` is
    // 1 ohm from `a` and 5 from ground; `d` is 1 + 10 ohms from `a` by `c`, 2 from `b`;
    // `e` hangs on `f`, which no source reaches. In the second lane the first source is 2 V.
    const gpa = testing.allocator;
    var circuit = try circuitOf(gpa, 6, &.{ .{ 'a', '0', 1.2 }, .{ 'a', 'b', 0.3 } }, &.{ .{ 'a', 'c', 1 }, .{ 'c', '0', 5 }, .{ 'c', 'd', 10 }, .{ 'd', 'b', 2 }, .{ 'e', 'f', 1 } });
    defer circuit.deinit();
    var supplies: Supplies = try .init(gpa, &circuit);
    defer supplies.deinit(gpa);
    var x: [2 * 9]f64 = @splat(7);
    supplies.write(&circuit, &.{ 1.2, 2, 0.3, 0.3 }, 2, &x);
    for ([_]f64{ 1.2, 2, 0.9, 1.7, 1.2, 2, 0.9, 1.7, 7, 7, 7, 7 }, x[0..12]) |expected, held| try testing.expectApproxEqRel(expected, held, 1e-15);
    for ([_]bool{ false, false, true, true, false, false }, 0..) |expected, node| try testing.expectEqual(expected, supplies.torn(node));
}

test "a node is freed where its net does not outweigh what else hangs on it, and so are the nodes it held" {
    // Oracle: by hand, from the row sums typed below. The net is the ladder a-b-c-d-e of
    // 1 ohm resistors, `a` at the source. A row's magnitudes from its resistors alone are
    // twice their conductances: 4, 4, 4 and 2 on b to e. `b`, `c` and `e` carry nothing
    // else and `d` a device of 8 in all: d's net conductance is 2, and 4 * 2 is not over
    // 4 + 8, so it goes; `e` then has no neighbour at the source, and `c` one of its two
    // conductances, which only matches the other (4 * 1 against 4); so does `b`, once `c`
    // is gone. With a device of 1 at `d` (4 * 2 over 4 + 1) every node stays.
    const gpa = testing.allocator;
    var circuit = try circuitOf(gpa, 5, &.{.{ 'a', '0', 1 }}, &.{ .{ 'a', 'b', 1 }, .{ 'b', 'c', 1 }, .{ 'c', 'd', 1 }, .{ 'd', 'e', 1 } });
    defer circuit.deinit();
    // Two slots a node row, each half of the row's sum and of opposite signs, so that
    // nothing is left for ground: its own column's, and one in the branch's column.
    const starts = [_]u32{ 0, 1, 2, 3, 4, 5, 10 };
    var rows: [10]core.UnknownId = undefined;
    for (&rows, 0..) |*row, index| row.* = .from(index % 5);
    const pattern: Pattern = .{ .column_starts = &starts, .row_of = &rows };
    for ([_]f64{ 1, 8 }, [_]bool{ true, false }) |device, expected| {
        var supplies: Supplies = try .init(gpa, &circuit);
        defer supplies.deinit(gpa);
        const half = 2 + device / 2;
        supplies.release(pattern, &.{ 1, 2, 2, half, 1, -1, -2, -2, -half, -1 }, 1);
        for (1..5) |node| try testing.expectEqual(expected, supplies.torn(node));
        try testing.expect(!supplies.torn(0));
    }
}

test "the middle of an even divider to ground is not held" {
    // Oracle: by hand. `b` is 1 ohm from the source and 1 ohm from ground: half its
    // conductance goes each way, so neither end holds it. Its row's slots are its own, 2,
    // and the source's, -1; ground's -1 has none. With 3 ohm to ground (1.33 and -1) it is held.
    const gpa = testing.allocator;
    const starts = [_]u32{ 0, 1, 2, 2 };
    const pattern: Pattern = .{ .column_starts = &starts, .row_of = &.{ .from(1), .from(1) } };
    for ([_]f64{ 1, 3 }, [_]bool{ false, true }) |ohms, expected| {
        var circuit = try circuitOf(gpa, 2, &.{.{ 'a', '0', 1 }}, &.{ .{ 'a', 'b', 1 }, .{ 'b', '0', ohms } });
        defer circuit.deinit();
        var supplies: Supplies = try .init(gpa, &circuit);
        defer supplies.deinit(gpa);
        supplies.release(pattern, &.{ -1, 1 + 1 / ohms }, 1);
        try testing.expectEqual(expected, supplies.torn(1));
    }
}

test "no allocation of the supply nets leaks when one fails" {
    // Oracle: the standard library's failing allocator, at every allocation in turn.
    var circuit = try circuitOf(testing.allocator, 2, &.{.{ 'a', '0', 1 }}, &.{.{ 'a', 'b', 1 }});
    defer circuit.deinit();
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn attempt(gpa: Allocator, tested: *const Circuit) !void {
            var supplies: Supplies = try .init(gpa, tested);
            supplies.deinit(gpa);
        }
    }.attempt, .{&circuit});
}
