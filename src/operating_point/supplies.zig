//! The supply nets of an operating point, as P4's pass tears them: a
//! circuit's sources, resistors and coils in; out, the nodes a source holds, each
//! with the voltage of the source nearest to it by resistance, so that a
//! resistive supply mesh no longer ties every stage on it to every other.
//! A node a source ties to ground through sources alone is rigid: its
//! voltage is exact. Every other node a rigid one reaches through resistors
//! is a candidate, at the value of the nearest (Dijkstra, a resistor's cost
//! its resistance; ground is a rigid node like the rest, so a load to
//! ground ends there). A coil is a wire at rest: the nodes coils join are
//! one node here, by its source's name where one of them is rigid, and the
//! coils' rows, not their own, give the others' voltage. `release` then frees the candidates their net does
//! not hold: a node stays held while the conductance of its whole path to the rigid node outweighs
//! everything else on its row, a resistor to another net, a device's partials at a probe point. A node
//! an amplifier drives through its load resistor is freed, and so is one with a load of several resistors to ground; a
//! point of a supply mesh with its loads is held, a gate behind a resistor from the supply too, and the middle of a
//! divider takes the nearer end's voltage, of two equal ends neither's (docs/DECISIONS.md ST14).
//! The values are a start: they decide nothing Newton accepts.
//! Cites: round 5 `timeloop/REPORT.md` R2 (P4 on the graph with resistive
//! nets contracted) and `check/REPORT.md` section 4 (the nearest source,
//! where a net holds several); Dijkstra, Numerische Mathematik 1, 1959.
//!
//! Contents:
//! - `pub const Coil = struct`: a coil of the circuit and its end that stands for the nodes it joins.
//! - `pub const Supplies = struct`: which nodes a source holds, and through what.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Supplies`
//!     - `pub fn deinit(supplies: *Supplies, gpa: Allocator) void`
//!     - `pub fn holds(supplies: Supplies, unknown: usize) bool`
//!     - `pub fn torn(supplies: Supplies, unknown: usize) bool`, `pub fn severed(supplies: Supplies, unknown: usize) bool`
//!     - `pub fn write(supplies: Supplies, circuit: *const Circuit, volts: []const f64, lanes: usize, x: []f64) void`
//!     - `pub fn release(supplies: *Supplies, pattern: Pattern, jacobian: []const f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const take = core.take;
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const Pattern = core.pattern.Pattern;
const ground = core.circuit.ground;

/// A coil: its current's unknown, and the node that stands for those it joins; `none` where it joins none that others do not.
pub const Coil = struct { current: u32, node: u32 };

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
    /// Per node, the one that stands for all that coils join it to; itself without a coil.
    joined: []u32,
    /// Every coil, by its current.
    coils: []Coil,
    /// Node `n`'s resistors are `edge_starts[n] .. edge_starts[n + 1]` of the two arrays after it.
    edge_starts: []u32,
    edge_nodes: []u32,
    edge_siemens: []f64,
    /// Per node, the resistance of its path to its rigid node; once freed, of the load that freed it.
    ohms: []f64,
    /// `release`'s work: every node's row at the last probe, its sum of
    /// magnitudes and its sum, and the nodes to look at again.
    magnitudes: []f64,
    balances: []f64,
    pending: []u32,

    /// The nodes of `circuit` its sources reach, every one a resistor path
    /// reaches still held. Caller owns the result and must `deinit` it with
    /// `gpa`, which scratch comes from too.
    pub fn init(gpa: Allocator, circuit: *const Circuit) Allocator.Error!Supplies {
        const nodes: usize = circuit.nodeCount() + 1;
        const resistors = circuit.resistors;
        const edges = 2 * resistors.siemens.len;
        const memory = try gpa.alloc(u32, 6 * nodes + 1 + edges);
        errdefer gpa.free(memory);
        const coils = try coilsOf(gpa, circuit);
        errdefer gpa.free(coils);
        const edge_siemens = try gpa.alloc(f64, edges);
        errdefer gpa.free(edge_siemens);
        const ohms = try gpa.alloc(f64, nodes);
        errdefer gpa.free(ohms);
        const magnitudes = try gpa.alloc(f64, nodes);
        errdefer gpa.free(magnitudes);
        const balances = try gpa.alloc(f64, nodes);
        errdefer gpa.free(balances);
        var rest = memory;
        var supplies: Supplies = .{
            .memory = memory,
            .origin = take(&rest, nodes),
            .rigid = take(&rest, nodes),
            .tied_by = take(&rest, nodes),
            .joined = take(&rest, nodes),
            .coils = coils,
            .edge_starts = take(&rest, nodes + 1),
            .edge_nodes = take(&rest, edges),
            .pending = take(&rest, nodes),
            .edge_siemens = edge_siemens,
            .ohms = ohms,
            .magnitudes = magnitudes,
            .balances = balances,
        };
        assert(rest.len == 0);
        supplies.tie(circuit);
        supplies.join(circuit);
        supplies.link(circuit);
        try supplies.reach(gpa);
        supplies.share();
        return supplies;
    }

    /// Frees the arrays with the `gpa` that made them.
    pub fn deinit(supplies: *Supplies, gpa: Allocator) void {
        assert(supplies.origin.len == supplies.magnitudes.len);
        gpa.free(supplies.memory);
        gpa.free(supplies.coils);
        gpa.free(supplies.edge_siemens);
        gpa.free(supplies.ohms);
        gpa.free(supplies.magnitudes);
        gpa.free(supplies.balances);
        supplies.* = undefined;
    }

    /// Whether `unknown` is a node a source holds, through sources or
    /// resistors: `write` gives its voltage.
    pub fn holds(supplies: Supplies, unknown: usize) bool {
        // Past the nodes, and at ground's place among them, are branches and internal unknowns.
        return unknown < supplies.origin.len - 1 and supplies.origin[unknown] != none;
    }

    /// Whether `unknown` is a node held through resistors or coils: its
    /// voltage is its nearest source's.
    pub fn torn(supplies: Supplies, unknown: usize) bool {
        return supplies.holds(unknown) and supplies.origin[unknown] != unknown;
    }

    /// Whether `unknown` is a torn node whose own equation is not solved.
    /// Those a coil holds keep theirs: it gives the coil's current.
    pub fn severed(supplies: Supplies, unknown: usize) bool {
        return supplies.torn(unknown) and supplies.joined[unknown] == unknown;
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
    /// `jacobian` (on `pattern`, one lane) was assembled at, and the
    /// nodes that leaves without a hold of their own. Everything on a node
    /// stamps its conductance twice in the node's row, once at the far end. The entry at ground,
    /// which no column holds, is what the others leave: a row sums to zero
    /// over every node. Nodes that coils join go or stay as one, their rows
    /// together and the coils' currents left out. Asserts the size of `jacobian`.
    pub fn release(supplies: *Supplies, pattern: Pattern, jacobian: []const f64) void {
        assert(jacobian.len == pattern.slotCount());
        const last = supplies.origin.len - 1;
        @memset(supplies.magnitudes, 0);
        @memset(supplies.balances, 0);
        var coils = supplies.coils;
        for (0..pattern.unknownCount()) |column| {
            if (coils.len > 0 and coils[0].current == column) {
                coils = coils[1..];
                continue;
            }
            for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                if (row >= last) continue;
                supplies.magnitudes[supplies.joined[row]] += @abs(jacobian[slot]);
                supplies.balances[supplies.joined[row]] += jacobian[slot];
            }
        }
        // A node is looked at once, then again each time a neighbour of its
        // net is freed; it is listed at most once at a time.
        var count: usize = 0;
        for (0..last) |node| {
            if (!supplies.severed(node) or supplies.keeps(node)) continue;
            supplies.pending[count] = @intCast(node);
            count += 1;
        }
        while (count > 0) {
            count -= 1;
            const freed = supplies.pending[count];
            for (supplies.edge_nodes[supplies.edge_starts[freed]..supplies.edge_starts[freed + 1]]) |node| {
                if (!supplies.torn(node) or supplies.keeps(node)) continue;
                supplies.pending[count] = node;
                count += 1;
            }
            assert(count <= last);
        }
        supplies.share();
    }

    /// Whether the path of torn node `node`, one that stands for itself, outweighs the load on it; frees it where not. The
    /// load is its row less the resistors among the nodes it stands for and to neighbours of its own origin; one
    /// to a freed neighbour counts in series with that one's load, or a single freed point would free a whole mesh.
    fn keeps(supplies: *Supplies, node: usize) bool {
        var load = (supplies.magnitudes[node] + @abs(supplies.balances[node])) / 2;
        const edges = [2]usize{ supplies.edge_starts[node], supplies.edge_starts[node + 1] };
        for (supplies.edge_nodes[edges[0]..edges[1]], supplies.edge_siemens[edges[0]..edges[1]]) |neighbour, siemens| {
            if (neighbour == node or supplies.origin[neighbour] == supplies.origin[node]) load -= siemens;
            if (supplies.origin[neighbour] == none) load -= siemens - siemens / (1 + siemens * supplies.ohms[neighbour]);
        }
        if (load * supplies.ohms[node] < 1) return true;
        supplies.origin[node] = none;
        supplies.ohms[node] = 1 / load;
        return false;
    }

    /// Gives every node the origin of the one that stands for it.
    fn share(supplies: *Supplies) void {
        for (supplies.joined, supplies.origin) |first, *origin| origin.* = supplies.origin[first];
    }

    /// Joins the ends of every coil: a rigid node stands for its group, else the lowest. A coil between two
    /// rigid nodes, or two of one group already, joins nothing.
    fn join(supplies: *Supplies, circuit: *const Circuit) void {
        const joined = supplies.joined;
        for (joined, 0..) |*first, node| first.* = @intCast(node);
        var next: usize = 0;
        for (circuit.batches) |batch| if (isCoil(batch)) for (batch.terminal(0), batch.terminal(1)) |p, n| {
            const coil = &supplies.coils[next];
            next += 1;
            const ends = [2]u32{ supplies.standing(nodeIndex(p, joined.len - 1)), supplies.standing(nodeIndex(n, joined.len - 1)) };
            const rigid = [2]bool{ supplies.origin[ends[0]] != none, supplies.origin[ends[1]] != none };
            if (ends[0] == ends[1] or (rigid[0] and rigid[1])) continue;
            const kept = @intFromBool(if (rigid[0] == rigid[1]) ends[1] < ends[0] else rigid[1]);
            joined[ends[1 - @as(usize, kept)]] = ends[kept];
            coil.node = ends[kept];
        };
        assert(next == supplies.coils.len);
        for (0..joined.len) |node| joined[node] = supplies.standing(@intCast(node));
        for (supplies.coils) |*coil| coil.node = if (coil.node == none) none else joined[coil.node];
    }

    /// The node that stands for `node` so far; halves the way there.
    fn standing(supplies: *Supplies, node: u32) u32 {
        var at = node;
        while (supplies.joined[at] != at) {
            supplies.joined[at] = supplies.joined[supplies.joined[at]];
            at = supplies.joined[at];
        }
        return at;
    }

    /// The resistors by the nodes their ends stand for: a counting sort of the table, both ways.
    fn link(supplies: *Supplies, circuit: *const Circuit) void {
        const resistors = circuit.resistors;
        const last = supplies.origin.len - 1;
        const starts = supplies.edge_starts;
        const fill = supplies.pending;
        @memset(starts, 0);
        for ([_][]const core.circuit.NodeId{ resistors.a, resistors.b }) |ends| {
            for (ends) |end| starts[supplies.joined[nodeIndex(end, last)] + 1] += 1;
        }
        for (1..starts.len) |node| starts[node] += starts[node - 1];
        assert(starts[last + 1] == supplies.edge_nodes.len);
        @memcpy(fill, starts[0 .. last + 1]);
        for (resistors.a, resistors.b, resistors.siemens) |a, b, siemens| {
            const ends = [2]u32{ supplies.joined[nodeIndex(a, last)], supplies.joined[nodeIndex(b, last)] };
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
            supplies.ohms[reached.node] = reached.ohms;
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

/// Every coil of `circuit`, by its current, each joining nothing yet. Caller owns the slice.
fn coilsOf(gpa: Allocator, circuit: *const Circuit) Allocator.Error![]Coil {
    var count: usize = 0;
    for (circuit.batches) |batch| count += if (isCoil(batch)) batch.instance_count else 0;
    const coils = try gpa.alloc(Coil, count);
    var next: usize = 0;
    for (circuit.batches) |batch| if (isCoil(batch)) for (0..batch.instance_count) |instance| {
        coils[next] = .{ .current = @intCast(batch.internal(0, @intCast(instance)).index()), .node = none };
        assert(next == 0 or coils[next - 1].current < coils[next].current);
        next += 1;
    };
    return coils;
}

/// Whether the devices of `batch` are coils: two terminals and a current whose own row holds a flux, so
/// that at rest it says no more than how the terminals' voltages differ. A model with a source inside
/// would pass for a wire too: a start that is off, which Newton judges.
fn isCoil(batch: core.circuit.Batch) bool {
    const record = device.layoutOf(device.kindOf(batch));
    if (record.terminal_count != 2 or record.unknown_count != 3 or record.flows >> 2 & 1 == 0) return false;
    return for (record.q_stamps[0..record.q_stamp_count]) |stamp| {
        if (stamp.row == 2) break true;
    } else false;
}

/// `node`'s index among the nodes with ground at `last`.
fn nodeIndex(node: core.circuit.NodeId, last: usize) u32 {
    return if (node == ground) @intCast(last) else @intCast(node.index());
}

// ---- tests ----

const testing = std.testing;

/// A circuit of one-letter nodes from sources `{ plus, minus, volts }` and
/// resistors `{ a, b, ohms }`, `0` for ground.
fn circuitOf(gpa: Allocator, nodes: u32, sources: []const struct { u8, u8, f64 }, resistors: []const struct { u8, u8, f64 }) !Circuit {
    return coiledOf(gpa, nodes, sources, resistors, &.{});
}

/// The same with `coils` `{ a, b }` of 1 nH and no resistance.
fn coiledOf(gpa: Allocator, nodes: u32, sources: []const struct { u8, u8, f64 }, resistors: []const struct { u8, u8, f64 }, coils: []const [2]u8) !Circuit {
    var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = nodes, .name_bytes = nodes, .voltage_sources = @intCast(sources.len), .resistors = @intCast(resistors.len), .batches = 1 });
    errdefer builder.deinit();
    var ids: [8]core.circuit.NodeId = undefined;
    for (0..nodes) |node| ids[node] = builder.node(&.{'a' + @as(u8, @intCast(node))});
    for (sources) |source| builder.voltageSource(nodeOf(&ids, source[0]), nodeOf(&ids, source[1]), source[2]);
    for (resistors) |resistor| builder.resistor(nodeOf(&ids, resistor[0]), nodeOf(&ids, resistor[1]), resistor[2]);
    if (coils.len > 0) {
        const batch = try device.card(&builder, .lrs, .{}, @intCast(coils.len));
        for (coils) |coil| batch.instance(&builder, .{ nodeOf(&ids, coil[0]), nodeOf(&ids, coil[1]) }, .{ .l = 1e-9 });
    }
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

test "a node is freed where its load outweighs its path to the source, and so are the nodes the load reaches through it" {
    // Oracle: by hand, from the row sums typed below. The net is the ladder a-b-c-d-e of
    // 1 ohm resistors, `a` at the source: b to e lie 1, 2, 3 and 4 ohm from it. A row's
    // magnitudes from its resistors alone are twice their conductances: 4, 4, 4 and 2 on
    // b to e; `d` alone has a device, of `load` in all, half of it a conductance. With 0.5 it is 0.25 S
    // against 1/3 of the path, and all stay. With 8 it is 4 S: `d` goes, and pulls on `e` and on `c`
    // through 1 ohm with 0.8 S, over their 1/4 and 1/2. `c` then pulls on `b` with
    // 0.8 S through 1 ohm more, 0.44 S under `b`'s 1: it stays.
    const gpa = testing.allocator;
    var circuit = try circuitOf(gpa, 5, &.{.{ 'a', '0', 1 }}, &.{ .{ 'a', 'b', 1 }, .{ 'b', 'c', 1 }, .{ 'c', 'd', 1 }, .{ 'd', 'e', 1 } });
    defer circuit.deinit();
    // Two slots a node row, each half of the row's sum and of opposite signs, so that
    // nothing is left for ground: its own column's, and one in the branch's column.
    const starts = [_]u32{ 0, 1, 2, 3, 4, 5, 10 };
    var rows: [10]core.UnknownId = undefined;
    for (&rows, 0..) |*row, index| row.* = .from(index % 5);
    const pattern: Pattern = .{ .column_starts = &starts, .row_of = &rows };
    for ([_]f64{ 0.5, 8 }, [_][5]bool{ .{ false, true, true, true, true }, .{ false, true, false, false, false } }) |load, expected| {
        var supplies: Supplies = try .init(gpa, &circuit);
        defer supplies.deinit(gpa);
        const half = 2 + load / 2;
        supplies.release(pattern, &.{ 1, 2, 2, half, 1, -1, -2, -2, -half, -1 });
        for (expected, 0..) |held, node| try testing.expectEqual(held, supplies.torn(node));
    }
}

test "an output with a load of three resistors to ground is not ground's, a gate behind one from the supply is the supply's" {
    // Oracle: by hand. From `a`, the source, 1 kohm to the gate `b`, which draws nothing. `c` is a stage's output, 0.35 mS of
    // transistors on it, with 2 kohm, 50 ohm and 2 kohm to ground by `d` and `e`: less than the first resistor's 0.5 mS,
    // more than the 0.25 of all three, so `c` goes. It pulls on `d` through 2 kohm and its own 2.86 with 0.21 mS, under
    // the 0.49 of `d`'s way to ground: `d` and `e` stay ground's.
    const gpa = testing.allocator;
    var circuit = try circuitOf(gpa, 5, &.{.{ 'a', '0', 1 }}, &.{ .{ 'a', 'b', 1e3 }, .{ 'c', 'd', 2e3 }, .{ 'd', 'e', 50 }, .{ 'e', '0', 2e3 } });
    defer circuit.deinit();
    var supplies: Supplies = try .init(gpa, &circuit);
    defer supplies.deinit(gpa);
    // Columns: a, b, c, d, e, the source's current; ground's entries are what the others leave.
    const starts = [_]u32{ 0, 1, 2, 4, 7, 9, 9 };
    const pattern: Pattern = .{ .column_starts = &starts, .row_of = &.{ .from(1), .from(1), .from(2), .from(3), .from(2), .from(3), .from(4), .from(3), .from(4) } };
    supplies.release(pattern, &.{ -1e-3, 1e-3, 0.85e-3, -0.5e-3, -0.5e-3, 20.5e-3, -20e-3, -20e-3, 20.5e-3 });
    for ([_]bool{ false, true, false, true, true }, 0..) |held, node| try testing.expectEqual(held, supplies.torn(node));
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
        supplies.release(pattern, &.{ -1, 1 + 1 / ohms });
        try testing.expectEqual(expected, supplies.torn(1));
    }
}

test "a coil is a wire: its ends share a source's value, through a resistor or without, and ground's" {
    // Oracle: by hand. `a` is 1.2 V. `c` is behind 1 ohm and a coil from `b`, `d` behind a coil alone, `e` behind
    // 10 ohm from `c`, `f` on a coil to ground though a resistor joins it to `a`; `g` and `h` are a coil no source reaches.
    const gpa = testing.allocator;
    var circuit = try coiledOf(gpa, 8, &.{.{ 'a', '0', 1.2 }}, &.{ .{ 'a', 'b', 1 }, .{ 'c', 'e', 10 }, .{ 'a', 'f', 1 } }, &.{ .{ 'c', 'b' }, .{ 'a', 'd' }, .{ 'f', '0' }, .{ 'g', 'h' } });
    defer circuit.deinit();
    var supplies: Supplies = try .init(gpa, &circuit);
    defer supplies.deinit(gpa);
    // Eight nodes, a source's current, four coils', ground.
    var x: [14]f64 = @splat(7);
    supplies.write(&circuit, &.{1.2}, 1, &x);
    for ([_]f64{ 1.2, 1.2, 1.2, 1.2, 1.2, 0, 7, 7 }, x[0..8]) |expected, held| try testing.expectEqual(expected, held);
    // One end of a coil behind a resistor keeps its own row, the other's row gives the coil's current, as a source's does.
    for ([_]bool{ false, true, false, false, true, false, false, false }, 0..) |expected, node| try testing.expectEqual(expected, supplies.severed(node));
}

test "nodes that coils join are judged as one, a resistor between them left out" {
    // Oracle: by hand. A rail behind 1 ohm and two bond wires: `b` is 1 ohm from the source `a`, `c` and `d` hang on
    // `b` by a coil each, 0.1 ohm of mesh between them. As one node it has 1 S to the source, 4 with both ends of both
    // rows, against that and what a device adds, `load` S at `c` in all. The mesh, 10 S four times, cancels. A coil's
    // current stands with one in both its ends' rows, and weighs nothing. With 1 S it is held; with 3 it goes, all three of it.
    const gpa = testing.allocator;
    var circuit = try coiledOf(gpa, 4, &.{.{ 'a', '0', 1 }}, &.{ .{ 'a', 'b', 1 }, .{ 'c', 'd', 0.1 } }, &.{ .{ 'b', 'c' }, .{ 'b', 'd' } });
    defer circuit.deinit();
    // Columns: a, b, c, d, the source's current, the coils' two. Rows of nodes alone.
    const starts = [_]u32{ 0, 1, 2, 4, 6, 6, 8, 10 };
    const pattern: Pattern = .{ .column_starts = &starts, .row_of = &.{ .from(1), .from(1), .from(2), .from(3), .from(2), .from(3), .from(1), .from(2), .from(1), .from(3) } };
    for ([_]f64{ 1, 3 }, [_]bool{ true, false }) |load, expected| {
        var supplies: Supplies = try .init(gpa, &circuit);
        defer supplies.deinit(gpa);
        // `c`'s device draws from ground: its conductance stands once in the row and once at ground.
        supplies.release(pattern, &.{ -1, 1, 10 + load / 2, -10, -10, 10, 1, -1, 1, -1 });
        for (1..4) |node| try testing.expectEqual(expected, supplies.holds(node));
    }
}

test "no allocation of the supply nets leaks when one fails" {
    // Oracle: the standard library's failing allocator, at every allocation in turn.
    var circuit = try coiledOf(testing.allocator, 3, &.{.{ 'a', '0', 1 }}, &.{.{ 'a', 'b', 1 }}, &.{.{ 'b', 'c' }});
    defer circuit.deinit();
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn attempt(gpa: Allocator, tested: *const Circuit) !void {
            var supplies: Supplies = try .init(gpa, tested);
            supplies.deinit(gpa);
        }
    }.attempt, .{&circuit});
}
