//! The wires of a circuit that hold together far more strongly than anything holds them: a circuit and a point in; the nodes of each, and what enters it from
//! outside, out. Two nodes on a milli-ohm have rows of 1e3 S, whose last digit is 1e-13 S; a leak, a shut junction or a small capacitor that holds both is
//! smaller than that digit, so no matrix of their rows knows it. One of a wire's nodes gives up its row, and in its place stands the sum of the rows of all,
//! formed term by term: what enters twice with opposite signs, a resistor inside, a source, a device's inner resistance, is left out as whole numbers before
//! anything is rounded. What is left goes into the system's tables like any other contribution (`contributions.zig`).
//! Links are taken in the order of their strength, as the edges of a greatest tree are. A wire is closed where the next link that leads out of it is `gap`
//! weaker than its strongest; one inside another is one of its own, and of those inside a wire the one that is held best gives the larger its row.
//! How strongly two nodes of a device are linked: over all sets of its nodes with one of the two alone, the least of what the set passes and of what feels it.
//! In the order in which wires were joined every wire is a stretch of nodes, so that one pass over the elements says which of them lead out of which.
//! Cites: Vavasis, SIAM J. Matrix Anal. Appl. 15(4), 1994, 1108 (networks whose conductances lie decades apart); Kruskal 1956; docs/DECISIONS.md C27.
//!
//! Contents:
//! - `pub const none`: no wire, unknown or column.
//! - `pub const Wire = struct`: a stretch of nodes and the row that speaks for it.
//! - `pub const Asked = struct`: where the links are looked at, and what else holds a node.
//! - `pub const Stamps = struct`, `pub const Cells = struct`: what linear elements and what devices give the rows.
//! - `pub const Share = struct`: a device's sum that is taken over its rows inside a wire or from those outside.
//! - `pub const Wires = struct`
//!     - `pub fn of(arena: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, pool: *exec.Pool, width: exec.Width, site: assembly.Site, asked: Asked) Allocator.Error!Wires`
//!     - `pub fn withValues(wires: *const Wires, arena: Allocator, circuit: *const Circuit) Allocator.Error!Wires`
//!     - `pub fn holds(wires: *const Wires, other: *const Wires) bool`
//!     - `pub fn isOn(wires: *const Wires, wire: Wire, unknown: u32) bool`
//!     - `pub fn fill(wires: *const Wires, cells: []f64, lanes: u32) void`
//!     - `pub fn spread(wires: *const Wires, adjoint: []f64, lanes: usize) void`
//!     - `pub fn gather(wires: *const Wires, currents: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const assembly = @import("assembly");
const links_of = @import("links.zig");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const ValuePlane = core.circuit.ValuePlane;
const UnknownId = core.UnknownId;
const Plane = device.abi.Plane;
const Term = device.staging.Term;

/// No wire, unknown or column.
pub const none = std.math.maxInt(u32);

/// Nodes `order[first .. first + count]`, whose sum stands in the row of `row`; `above` is the smallest wire that it lies in.
pub const Wire = struct { row: u32, first: u32, count: u32, above: u32 = none };

/// Where the links are looked at and what holds a node besides the circuit.
pub const Asked = struct {
    /// A point, its unknowns and then ground; null for volts drawn for every node, of which a nonlinear device then says only what is wire in it.
    at: ?[]const f64 = null,
    /// The stage of one lane whose instance fields and positions the devices have; null for the circuit's own.
    like: ?*const assembly.Stage = null,
    /// The nodes that a conductance outside of the circuit holds.
    held: []const u32 = &.{},
    /// One over the longest step of a transient, whose capacitors hold a wire by as much; zero at rest.
    per_second: f64 = 0,
};

/// Entries of a matrix that linear elements stamp.
pub const Stamps = struct { rows: std.ArrayList(UnknownId) = .empty, columns: std.ArrayList(UnknownId) = .empty, values: std.ArrayList(f64) = .empty };

/// Staged cells by the row they enter and, of a partial, the column.
pub const Cells = struct { rows: std.ArrayList(u32) = .empty, columns: std.ArrayList(u32) = .empty, terms: std.ArrayList(Term) = .empty };

/// What a device with several nodes in a wire gives it in one column, or of current: `share_terms[first .. middle]` over its rows inside, or `[middle .. end]`
/// of those outside, where its currents add up to nothing. Which of the two has the smaller terms changes with the volts.
pub const Share = struct { first: u32, middle: u32, end: u32 };

/// The wires of a circuit and what enters each.
pub const Wires = struct {
    /// A smaller one before the one it lies in.
    list: []const Wire,
    /// The unknowns wire by wire, and the place of each.
    order: []const u32,
    position: []const u32,
    /// Per unknown the wire whose sum stands in its row, or `none`, and the smallest that it is on.
    wire_of: []const u32,
    smallest: []const u32 = &.{},
    /// Per unknown, then ground, whether ideal sources give its volts.
    known: []const bool,
    /// Of `G` and of `C`.
    stamps: [2]Stamps,
    /// By plane and by value plane.
    cells: std.EnumArray(Plane, std.EnumArray(ValuePlane, Cells)),
    /// The staged cells past the circuit's own, from `first_share` on, one a share.
    shares: []const Share,
    share_terms: []const Term,
    first_share: u32,

    /// The wires of `circuit` as it is `asked`, none where none is so weakly held. `layout` has no batch closed over its inner nodes. They live in `arena`,
    /// scratch in `gpa`. Errors: `OutOfMemory`. Asserts the sizes.
    pub fn of(arena: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, pool: *exec.Pool, width: exec.Width, site: assembly.Site, asked: Asked) Allocator.Error!Wires {
        assert(!layout.closed);
        const n = circuit.unknown_count;
        const known = try core.classes.knownOf(arena, circuit);
        var scratch_state: std.heap.ArenaAllocator = .init(gpa);
        defer scratch_state.deinit();
        const scratch = scratch_state.allocator();
        const looked = try links_of.look(scratch, circuit, layout, known, pool, width, site, asked);
        var clusters: Clusters = try .init(scratch, circuit, looked, asked.per_second);
        for (looked.links) |link| try clusters.join(scratch, link);
        for (0..circuit.nodeCount()) |node| {
            const root = core.classes.find(clusters.parent, @intCast(node));
            if (root != core.classes.find(clusters.parent, n)) try clusters.close(scratch, root, 0);
        }

        var wires: Wires = .{ .list = &.{}, .order = &.{}, .position = &.{}, .wire_of = &.{}, .known = known, .stamps = @splat(.{}), .cells = .initFill(.initFill(.{})), .shares = &.{}, .share_terms = &.{}, .first_share = layout.cell_count + 1 + layout.block_cell_count };
        const list, const place = try clusters.laidOut(arena);
        wires.list, wires.order, wires.position = .{ list, place.order, place.position };
        const wire_of = try arena.alloc(u32, n);
        @memset(wire_of, none);
        for (list, 0..) |wire, index| wire_of[wire.row] = @intCast(index);
        wires.wire_of, wires.smallest = .{ wire_of, place.smallest };
        if (list.len == 0) return wires;
        const inside: Inside = .{ .wires = &wires, .list = list, .smallest = place.smallest };
        try wires.addLinear(arena, circuit, inside);
        try wires.addDevices(arena, circuit, layout, inside, looked);
        return wires;
    }

    /// The same wires with what the resistors and capacitors of `circuit` give them, one of the shape they were found in. The stamps live in `arena`, all else is
    /// `wires`'. Errors: `OutOfMemory`.
    pub fn withValues(wires: *const Wires, arena: Allocator, circuit: *const Circuit) Allocator.Error!Wires {
        var other = wires.*;
        other.stamps = @splat(.{});
        try other.addLinear(arena, circuit, .{ .wires = &other, .list = wires.list, .smallest = wires.smallest });
        for (&other.stamps, &wires.stamps) |own, given| assert(own.values.items.len == given.values.items.len);
        return other;
    }

    /// Whether every wire of `other` is one of these.
    pub fn holds(wires: *const Wires, other: *const Wires) bool {
        for (other.list) |one| {
            for (wires.list) |own| {
                if (own.count != one.count) continue;
                for (other.order[one.first..][0..one.count]) |node| {
                    if (!wires.isOn(own, node)) break;
                } else break;
            } else return false;
        }
        return true;
    }

    /// Whether `unknown` is a node of `wire`.
    pub fn isOn(wires: *const Wires, wire: Wire, unknown: u32) bool {
        // A wire's nodes are neighbours; whatever lies before the first wraps round.
        return wires.position[unknown] -% wire.first < wire.count;
    }

    /// Writes the shares into `cells`, every cell of a stage and those of the shares behind them, from what the devices staged there.
    // Scalar: a wire has a handful, in lists of one to eight terms.
    pub fn fill(wires: *const Wires, cells: []f64, lanes: u32) void {
        for (wires.shares, wires.first_share..) |share, cell| for (0..lanes) |lane| {
            const inside = sumOf(wires.share_terms[share.first..share.middle], cells, lane, lanes);
            const outside = sumOf(wires.share_terms[share.middle..share.end], cells, lane, lanes);
            const sum, const size = if (share.end > share.middle and outside[1] < inside[1]) outside else inside;
            cells[laneIndex(cell, lane, lanes)] = if (@abs(sum) <= nothing * size) 0 else sum;
        };
    }

    /// Makes `adjoint`, a value an unknown and lane that solves the transposed system with these rows, one of the circuit's own rows: what a current into a
    /// node does, it does by the node's row and by that of every wire the node is on.
    pub fn spread(wires: *const Wires, adjoint: []f64, lanes: usize) void {
        // A row of a wire is on larger ones alone, so none is read after it was added to.
        for (wires.list) |wire| for (wires.order[wire.first..][0..wire.count]) |node| if (node != wire.row) {
            for (adjoint[node * lanes ..][0..lanes], adjoint[wire.row * lanes ..][0..lanes]) |*own, sum| own.* += sum;
        };
    }

    /// Makes `currents`, an ampere an unknown that enters it from outside of the circuit, a right-hand side of these rows: what enters a node enters its wires.
    pub fn gather(wires: *const Wires, currents: []f64) void {
        // The larger first: the row of a wire is on none that lies in it.
        var index = wires.list.len;
        while (index > 0) {
            index -= 1;
            var sum: f64 = 0;
            for (wires.order[wires.list[index].first..][0..wires.list[index].count]) |node| sum += currents[node];
            currents[wires.list[index].row] = sum;
        }
    }

    // ---- private ----

    /// What resistors, sources and capacitors give: of one with both ends in a wire nothing.
    fn addLinear(wires: *Wires, arena: Allocator, circuit: *const Circuit, inside: Inside) Allocator.Error!void {
        const r, const c, const g = .{ circuit.resistors, circuit.coupling_capacitors, circuit.grounded_capacitors };
        for (r.a, r.b, r.siemens) |a, b, siemens| try wires.across(arena, 0, inside, indexOf(a), indexOf(b), siemens);
        for (g.node, g.farads) |node, farads| try wires.across(arena, 1, inside, indexOf(node), none, farads);
        for (c.a, c.b, c.farads) |a, b, farads| try wires.across(arena, 1, inside, indexOf(a), indexOf(b), farads);
        const s = circuit.voltage_sources;
        if (s.volts.len > 0) for (s.plus, s.minus, s.first_branch.index()..) |plus, minus, branch| for ([_][2]core.circuit.NodeId{ .{ plus, minus }, .{ minus, plus } }, [_]f64{ 1, -1 }) |ends, sign| {
            var at = inside.smallestOf(indexOf(ends[0]));
            while (at != none and !inside.has(at, indexOf(ends[1]))) : (at = inside.list[at].above) try wires.stamp(arena, 0, at, @intCast(branch), sign);
        };
    }

    /// An element of `value` between `a` and `b` in the rows of every wire that has one of them alone.
    fn across(wires: *Wires, arena: Allocator, matrix: usize, inside: Inside, a: u32, b: u32, value: f64) Allocator.Error!void {
        for ([_][2]u32{ .{ a, b }, .{ b, a } }) |ends| {
            var at = inside.smallestOf(ends[0]);
            while (at != none and !inside.has(at, ends[1])) : (at = inside.list[at].above) {
                try wires.stamp(arena, matrix, at, ends[0], value);
                if (ends[1] != none) try wires.stamp(arena, matrix, at, ends[1], -value);
            }
        }
    }

    fn stamp(wires: *Wires, arena: Allocator, matrix: usize, wire: u32, column: u32, value: f64) Allocator.Error!void {
        const into = &wires.stamps[matrix];
        try into.rows.append(arena, .from(wires.list[wire].row));
        try into.columns.append(arena, .from(column));
        try into.values.append(arena, value);
    }

    /// What every device on a wire gives it.
    fn addDevices(wires: *Wires, arena: Allocator, circuit: *const Circuit, layout: assembly.Layout, inside: Inside, looked: links_of.Looked) Allocator.Error!void {
        var shares: std.ArrayList(Share) = .empty;
        var terms: std.ArrayList(Term) = .empty;
        var met: std.ArrayList(u32) = .empty;
        for (circuit.batches, layout.staged, layout.offsets, 0..) |batch, staged, offsets, index| {
            const record = device.layoutOf(device.kindOf(batch));
            for (0..batch.instance_count) |instance| {
                var entries: [device.contract.unknowns_max]u32 = undefined;
                met.clearRetainingCapacity();
                for (entries[0..record.unknown_count], 0..) |*entry, unknown| {
                    entry.* = layout.entries[offsets.first_unknown + unknown * offsets.instance_count + instance];
                    if (entry.* == circuit.unknown_count) entry.* = none;
                    var at = inside.smallestOf(entry.*);
                    while (at != none) : (at = inside.list[at].above) if (std.mem.findScalar(u32, met.items, at) == null) try met.append(arena, at);
                }
                for (met.items) |wire| {
                    var on: On = .{ .wires = wires, .arena = arena, .shares = &shares, .terms = &terms, .wire = wire, .record = record, .entries = entries[0..record.unknown_count], .plane = batch.plane };
                    for (on.entries, 0..) |entry, unknown| if (inside.has(wire, entry)) {
                        on.weights[unknown] = 1;
                    };
                    const first = layout.cell(.from(index), 0, @intCast(instance));
                    const beside = looked.beside[offsets.first_instance + instance];
                    if (record.flows | beside != 0) on.follow(staged.outputs, looked, beside, first, offsets.instance_count);
                    for (staged.outputs, 0..) |output, number| try on.add(output, first + @as(u32, @intCast(number)) * offsets.instance_count);
                    try on.finish(looked.closed[offsets.first_instance + instance]);
                }
            }
        }
        wires.shares, wires.share_terms = .{ shares.items, terms.items };
    }
};

/// A link out of a wire this much weaker than its strongest one closes it: eight of sixteen digits are then left for what holds it.
const gap = 1e-8;

/// And in a transient: what rounding leaves of a step then moves a wire's level by a ten-millionth of it at the most.
const gap_in_steps = 1e-9;

/// A sum this small beside its terms is their rounding.
const nothing = 1e-13;

/// Which wires a node is on.
const Inside = struct {
    wires: *const Wires,
    list: []const Wire,
    /// Per unknown the smallest wire it is on.
    smallest: []const u32,

    fn smallestOf(inside: Inside, unknown: u32) u32 {
        return if (unknown == none) none else inside.smallest[unknown];
    }

    fn has(inside: Inside, wire: u32, unknown: u32) bool {
        return unknown != none and inside.wires.isOn(inside.list[wire], unknown);
    }
};

/// One device on one wire: its staged outputs in, each cell as often as the rows of the wire have it more in one sense than in the other, out.
const On = struct {
    wires: *Wires,
    arena: Allocator,
    shares: *std.ArrayList(Share),
    terms: *std.ArrayList(Term),
    wire: u32,
    record: *const device.abi.Layout,
    entries: []const u32,
    plane: ValuePlane,
    /// How its rows count in the wire's.
    weights: [device.contract.unknowns_max]i8 = @splat(0),
    /// Of a device whose sums are shares, per column, the last for currents, its terms inside and outside.
    columns: std.ArrayList(Column) = .empty,

    const Column = struct { column: u32, of: [2]std.ArrayList(Term) = @splat(.empty) };

    /// Has the rows that say what one of the device's own unknowns is count with the wire's rows that carry it, if it is as often in them as in its own: what it is
    /// then stands in the sum by the volts and the charges. Those `beside` the circuit first, then the currents that their own rows give, which may stand in those.
    fn follow(on: *On, outputs: []const device.abi.Output, looked: links_of.Looked, beside: u64, first: u32, stride: u32) void {
        for ([_]u64{ beside, on.record.flows }) |kind| for (0..on.entries.len) |unknown| if (kind >> @intCast(unknown) & 1 != 0) {
            var carried: f64 = 0;
            var itself: f64 = 0;
            for (outputs, 0..) |output, number| if (output.plane == .g and output.column == unknown) {
                const slope = looked.stage.cells[(first + number * stride) * looked.probes];
                if (output.row == unknown) itself += slope else if (kind == beside) {
                    // Of a current that stands in its row alone, by what that is.
                    if (on.record.flows >> @intCast(output.row) & 1 != 0) itself -= slope * shareOf(outputs, looked, @intCast(unknown), output.row, first, stride);
                }
                carried += slope * @as(f64, @floatFromInt(on.weights[output.row]));
            };
            if (itself != 0 and @abs(carried) == @abs(itself)) on.weights[unknown] = if (carried == itself) -1 else 1;
        };
    }

    fn add(on: *On, output: device.abi.Output, cell: u32) Allocator.Error!void {
        var buffer: [assembly.places_max]assembly.Place = undefined;
        // By column, how often more with its sign than against it: in the rows of the wire, and against it in the others.
        var nets: [4]struct { column: u32, inside: i32, outside: i32 } = undefined;
        var count: usize = 0;
        const is_current = output.plane == .f or output.plane == .g;
        for (assembly.placesOf(on.record, output, &buffer)) |place| {
            const column = if (place.column) |by| on.entries[by] else none;
            if (place.column != null and column == none) continue; // of no node but ground
            const at = for (nets[0..count], 0..) |net, at| {
                if (net.column == column) break at;
            } else new: {
                nets[count] = .{ .column = column, .inside = 0, .outside = 0 };
                count += 1;
                break :new count - 1;
            };
            const sign: i32 = if (place.minus) -1 else 1;
            const weight = on.weights[place.row];
            nets[at].inside += sign * weight;
            if (weight == 0 and on.record.flows >> @intCast(place.row) & 1 == 0) nets[at].outside -= sign;
        }
        for (nets[0..count]) |net| {
            if (is_current and on.hasShares()) {
                const own = for (on.columns.items) |*one| {
                    if (one.column == net.column) break one;
                } else new: {
                    try on.columns.append(on.arena, .{ .column = net.column });
                    break :new &on.columns.items[on.columns.items.len - 1];
                };
                for ([_]i32{ net.inside, net.outside }, &own.of) |net_of, *list| try list.appendNTimes(on.arena, .{ .cell = @intCast(cell), .negate = net_of < 0 }, @abs(net_of));
            } else for (0..@abs(net.inside)) |_| try on.give(output.plane, net.column, .{ .cell = @intCast(cell), .negate = net.inside < 0 });
        }
    }

    /// The shares, from the rows outside too where the currents of all `add_up` to nothing and each is staged by itself.
    fn finish(on: *On, add_up: bool) Allocator.Error!void {
        for (on.columns.items) |column| {
            if (column.of[0].items.len == 0) continue;
            const first: u32 = @intCast(on.terms.items.len);
            try on.terms.appendSlice(on.arena, column.of[0].items);
            const middle: u32 = @intCast(on.terms.items.len);
            if (add_up and on.record.reference == device.abi.no_row) try on.terms.appendSlice(on.arena, column.of[1].items);
            try on.give(if (column.column == none) .f else .g, column.column, .{ .cell = @intCast(on.wires.first_share + on.shares.items.len) });
            try on.shares.append(on.arena, .{ .first = first, .middle = middle, .end = @intCast(on.terms.items.len) });
        }
    }

    /// Whether several nodes of a device that is evaluated anew every iteration are on the wire: what passes between them cancels to its rounding alone.
    fn hasShares(on: *const On) bool {
        if (on.plane != .iteration) return false;
        var first: u32 = none;
        return for (on.weights[0..on.entries.len], on.entries) |weight, entry| {
            if (weight == 0) continue;
            if (first == none) first = entry;
            if (entry != first) break true;
        } else false;
    }

    fn give(on: *On, plane: Plane, column: u32, term: Term) Allocator.Error!void {
        const into = on.wires.cells.getPtr(plane).getPtr(on.plane);
        try into.rows.append(on.arena, on.wires.list[on.wire].row);
        try into.columns.append(on.arena, column);
        try into.terms.append(on.arena, term);
    }
};

/// The nodes as links join them, each cluster a list, so that one joined to another lies behind it for good.
const Clusters = struct {
    /// What is known of a cluster, at its root.
    const Cluster = struct {
        /// The nodes, from `first` to `last`, and how many.
        first: u32,
        last: u32,
        count: u32 = 1,
        /// Its strongest link, in a transient of those that are conductances, and what its capacitors hold it by in a step.
        strongest: f64 = 0,
        by_charge: f64,
        /// Who gives up a row, and by how much it is held: a node that is on no wire inside this cluster, or the wire there that is held best.
        candidate: u32,
        candidate_held: f64,
        is_wire: bool = false,
        /// How many nodes it had when it was last closed.
        closed_at: u32 = 0,
    };
    /// A wire as it was closed: its first node, for its place is not known before the last is joined.
    const Closed = struct { first: u32, count: u32, row: u32 };

    parent: []u32,
    next: []u32,
    of: []Cluster,
    closed: std.ArrayList(Closed) = .empty,
    at_rest: bool,

    fn init(arena: Allocator, circuit: *const Circuit, looked: links_of.Looked, per_second: f64) Allocator.Error!Clusters {
        const count: usize = circuit.unknown_count + 1;
        const words = try arena.alloc(u32, 2 * count);
        const clusters: Clusters = .{ .parent = words[0..count], .next = words[count..], .of = try arena.alloc(Cluster, count), .at_rest = per_second == 0 };
        for (clusters.parent, 0..) |*parent, node| parent.* = @intCast(node);
        @memset(clusters.next, none);
        for (clusters.of, looked.own, looked.farads, 0..) |*own, siemens, farads, node| {
            own.* = .{ .first = @intCast(node), .last = @intCast(node), .by_charge = farads * per_second, .candidate = if (node < circuit.nodeCount()) @intCast(node) else none, .candidate_held = siemens };
        }
        return clusters;
    }

    /// Takes the next link, no stronger than the last.
    fn join(clusters: *Clusters, arena: Allocator, link: links_of.Link) Allocator.Error!void {
        const roots = [2]u32{ core.classes.find(clusters.parent, link.a), core.classes.find(clusters.parent, link.b) };
        if (roots[0] == roots[1]) return;
        const ground = core.classes.find(clusters.parent, @intCast(clusters.parent.len - 1));
        for (roots) |root| if (root != ground and clusters.of[root].count > 1) try clusters.close(arena, root, link.strength);
        const one, const other = .{ &clusters.of[roots[0]], &clusters.of[roots[1]] };
        clusters.next[one.last] = other.first;
        one.last = other.last;
        one.count += other.count;
        one.strongest = @max(one.strongest, other.strongest, if (link.is_ideal and !clusters.at_rest) 0 else link.strength);
        one.by_charge += other.by_charge;
        if (one.candidate == none or other.candidate != none and other.candidate_held > one.candidate_held) {
            one.candidate, one.candidate_held, one.is_wire = .{ other.candidate, other.candidate_held, other.is_wire };
        }
        clusters.parent[roots[1]] = roots[0];
    }

    /// Makes the cluster of `root`, without ground in it, which a link of `strength` leads out of and none that is stronger, a wire, if that is far weaker than what it has inside,
    /// with what its charge holds it by; of a lone node, if nothing at all holds it.
    fn close(clusters: *Clusters, arena: Allocator, root: u32, strength: f64) Allocator.Error!void {
        const own = &clusters.of[root];
        if (own.closed_at == own.count or own.candidate == none) return;
        const holds = strength + own.by_charge;
        const weakly = if (clusters.at_rest) holds < gap * own.strongest or holds == 0 and (own.count > 1 or own.candidate_held == 0) else holds < gap_in_steps * own.strongest;
        if (!weakly) return;
        // A wire inside gives its row, for what it says is said by this one and the others.
        const row = if (own.is_wire) clusters.closed.items[own.candidate].row else own.candidate;
        if (own.is_wire) clusters.closed.items[own.candidate].count = 0;
        own.candidate, own.candidate_held, own.is_wire = .{ @intCast(clusters.closed.items.len), strength, true };
        own.closed_at = own.count;
        try clusters.closed.append(arena, .{ .first = own.first, .count = own.count, .row = row });
    }

    /// The wires by the places of their nodes: cluster by cluster, each in the order it was joined in.
    fn laidOut(clusters: *const Clusters, arena: Allocator) Allocator.Error!struct { []const Wire, struct { order: []const u32, position: []const u32, smallest: []const u32 } } {
        const n = clusters.parent.len - 1;
        const words = try arena.alloc(u32, 3 * n);
        const order, const position, const smallest = .{ words[0..n], words[n..][0..n], words[2 * n ..] };
        @memset(position, none);
        @memset(smallest, none);
        var place: u32 = 0;
        for (clusters.of, clusters.parent, 0..) |own, parent, root| if (parent == root) {
            var node = own.first;
            while (node != none) : (node = clusters.next[node]) if (node != n) {
                position[node] = place;
                order[place] = node;
                place += 1;
            };
        };
        assert(place == n);
        var list: std.ArrayList(Wire) = .empty;
        for (clusters.closed.items) |wire| if (wire.count > 0) try list.append(arena, .{ .row = wire.row, .first = position[wire.first], .count = wire.count });
        // The larger first, which the smaller then write over.
        var index = list.items.len;
        while (index > 0) {
            index -= 1;
            const wire = &list.items[index];
            wire.above = smallest[order[wire.first]];
            for (order[wire.first..][0..wire.count]) |node| smallest[node] = @intCast(index);
        }
        return .{ list.items, .{ .order = order, .position = position, .smallest = smallest } };
    }
};

// ---- private ----

/// The sum of `terms` at `lane`, and that of their sizes.
fn sumOf(terms: []const Term, cells: []const f64, lane: usize, lanes: u32) [2]f64 {
    var sum: f64 = 0;
    var size: f64 = 0;
    for (terms) |term| {
        const value = cells[laneIndex(term.cell, lane, lanes)];
        sum += if (term.negate) -value else value;
        size += @abs(value);
    }
    return .{ sum, size };
}

/// How much of `current`, over what its own row has of it, stands in `row` of the device whose cells begin at `first`.
fn shareOf(outputs: []const device.abi.Output, looked: links_of.Looked, row: u8, current: u8, first: u32, stride: u32) f64 {
    var carried: f64 = 0;
    var itself: f64 = 0;
    for (outputs, 0..) |output, number| if (output.plane == .g and output.column == current) {
        const slope = looked.stage.cells[(first + number * stride) * looked.probes];
        if (output.row == row) carried += slope;
        if (output.row == current) itself += slope;
    };
    return if (itself == 0) 0 else carried / itself;
}

fn indexOf(node: core.circuit.NodeId) u32 {
    return if (node == core.circuit.ground) none else node.index();
}
