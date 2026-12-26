//! The levels of wires that next to nothing holds. A point in; the same point where every such wire stands at the level that what is outside of it gives it.
//! Two nodes on a milli-ohm share a row of 1e3 S, whose last digit is 1e-13 S: a leak, a shut junction or a femtofarad that holds both says nothing in
//! that matrix, and Newton ends where rounding left them. The currents of the wire's own resistors sum to nothing whatever its level, so they are left
//! out: what goes into the whole of it is summed term by term, a leak's as `g (a - b)`, a device's as its model gives it, and where no current holds it
//! at all its charge against the one it began with. That sum over its own slope is what the level is off by. The wire is then held where it
//! belongs while the rest is solved again, and weighed once more.
//! Cites: docs/DECISIONS.md C19, K26; Nagel 1975 section 2.3.1.
//!
//! Contents:
//! - `pub const Verdict = enum`: what became of the point.
//! - `pub fn isTied(gpa: Allocator, circuit: *const Circuit) Allocator.Error!bool`: whether there can be no such wire.
//! - `pub fn level(gpa: Allocator, context: anytype, alone: anytype, found: bool) Allocator.Error!Verdict`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const solver = @import("solver");
const Circuit = core.circuit.Circuit;

/// What became of the point: every wire stands where it was, or some level moved and the rest with it, or no level closes the balance of one.
pub const Verdict = enum { stands, moved, lost };

/// A link of less than this share of the strongest on either side says nothing in a matrix that has both: seven digits are left of it.
const share = 1e-9;
/// How often the wires are weighed: Newton on their levels doubles its digits a time, a junction that must first open takes some.
const rounds_max = 40;
/// Of more wires at once each is weighed by its own slope alone.
const dense_max = 200;
/// How far off a level may be of a point that is left as it is, and how closely one is found once it moves: of what Newton allows a step.
const stands_within = 0.1;
const closely = 1e-3;

/// A pair of unknowns that pass current to each other, and how strongly.
const Link = struct { a: u32, b: u32, siemens: f64 };

/// Whether resistors and ideal sources alone tie every node of `circuit` to ground, each by no less than `share` of the strongest: one walk over them, where
/// the wires are looked for among all devices. Errors: `OutOfMemory`.
pub fn isTied(gpa: Allocator, circuit: *const Circuit) Allocator.Error!bool {
    const n = circuit.unknown_count;
    // Each joins two sets at most, so fewer than the nodes cannot.
    if (circuit.resistors.a.len + circuit.voltage_sources.plus.len < circuit.nodeCount()) return false;
    const parent = try gpa.alloc(u32, n + 1);
    defer gpa.free(parent);
    for (parent, 0..) |*of_one, index| of_one.* = @intCast(index);
    var most: f64 = 0;
    for (circuit.resistors.siemens) |siemens| most = @max(most, @abs(siemens));
    for (circuit.voltage_sources.plus, circuit.voltage_sources.minus) |a, b| parent[rootOf(parent, unknownOf(a, n))] = rootOf(parent, unknownOf(b, n));
    for (circuit.resistors.a, circuit.resistors.b, circuit.resistors.siemens) |a, b, siemens| {
        if (@abs(siemens) >= share * most) parent[rootOf(parent, unknownOf(a, n))] = rootOf(parent, unknownOf(b, n));
    }
    return for (0..circuit.nodeCount()) |node| {
        if (rootOf(parent, @intCast(node)) != rootOf(parent, n)) break false;
    } else true;
}

/// Moves every wire of the one lane of `alone` that next to nothing holds to its own level, the rest of the circuit following. `alone.x` is a point that
/// was `found`; where none was, the climb is made once more with every such wire held at 0 V, by 1 S at one of its nodes, and they are let go from there.
/// The wires stay the ones of the start, for one that is held at a wrong level may have its diode open. `alone.x` is as it was where the verdict is
/// not `moved`. Errors: `OutOfMemory`. Asserts a lane that does not run.
pub fn level(gpa: Allocator, context: anytype, alone: anytype, found: bool) Allocator.Error!Verdict {
    assert(alone.lane_count == 1 and !alone.state.running());
    assert(found or alone.anchors.items.len == 0);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const n: usize = context.circuit.unknown_count;
    var weigher: Weigher = try .init(arena, context, alone);
    const zero = try arena.alloc(f64, n + 1);
    @memset(zero, 0);
    try weigher.look(if (found) alone.x else zero);
    const count = try weigher.group();
    if (count == 0) return if (found) .stands else .lost;

    const before = try arena.dupe(f64, alone.x);
    const steps = try arena.alloc(f64, count);
    defer alone.anchors.clearRetainingCapacity();
    if (!found) {
        for (weigher.first) |node| try alone.anchors.append(gpa, .{ .node = .from(node) });
        alone.stands = false;
        @memset(alone.x, 0);
        alone.ladder.refuseSettled(0);
        alone.state.verdicts[0] = .failed;
        alone.state.restart(0, alone.ladder.coldStart(0));
        assembly.seedJunctions(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
        try alone.solve(gpa, context);
        if (alone.state.verdicts[0] != .converged) {
            @memcpy(alone.x, before);
            return .lost;
        }
        try weigher.look(alone.x);
    }
    var moved = !found;
    for (0..rounds_max) |_| {
        if (!try weigher.weigh(alone.x, steps)) break;
        const near = for (steps, weigher.first) |step, node| {
            const allowed = context.accuracy.reltol * @abs(alone.x[node]) + context.accuracy.vntol;
            if (!(@abs(step) <= if (moved) closely * allowed else stands_within * allowed)) break false;
        } else true;
        if (near) {
            return if (moved) .moved else .stands;
        }
        moved = true;
        for (alone.x[0..n], weigher.of[0..n], context.system.voltage) |*volts, group, is_voltage| {
            if (group != none and is_voltage) volts.* += steps[group];
        }
        alone.anchors.clearRetainingCapacity();
        for (weigher.first) |node| try alone.anchors.append(gpa, .{ .node = .from(node), .volts = alone.x[node] });
        alone.stands = false;
        alone.ladder.refuseSettled(0);
        alone.state.verdicts[0] = .failed;
        alone.state.restart(0, alone.ladder.startSettled(0));
        assembly.seedLimits(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
        while (alone.state.running()) try alone.iterate(gpa, context);
        if (alone.state.verdicts[0] != .converged) break;
        try weigher.look(alone.x);
    }
    @memcpy(alone.x, before);
    return .lost;
}

// ---- private ----

/// An unknown of no such wire.
const none = std.math.maxInt(u32);

/// The circuit's devices at one point, and its wires.
const Weigher = struct {
    arena: Allocator,
    circuit: *const Circuit,
    layout: assembly.Layout,
    voltage: []const bool,
    context_pool: *@import("exec").Pool,
    site: assembly.Site,
    abstol: f64,
    /// The devices at the point, and where no source has come on yet.
    stage: assembly.Stage,
    rest: assembly.Stage,
    /// Per unknown and ground the wire it is on, and per wire one of its nodes.
    of: []u32,
    first: []u32 = &.{},

    fn init(arena: Allocator, context: anytype, alone: anytype) Allocator.Error!Weigher {
        const layout = context.layout.opened();
        const n: usize = context.circuit.unknown_count;
        var weigher: Weigher = .{
            .arena = arena,
            .circuit = context.circuit,
            .layout = layout,
            .voltage = context.system.voltage,
            .context_pool = context.pool,
            .site = context.site,
            .abstol = context.accuracy.abstol,
            .stage = try .init(arena, context.circuit, layout, 1, .none),
            .rest = try .init(arena, context.circuit, layout, 1, .none),
            .of = try arena.alloc(u32, n + 1),
        };
        const zero = try arena.alloc(f64, n + 1);
        @memset(zero, 0);
        for ([_]*assembly.Stage{ &weigher.stage, &weigher.rest }) |stage| {
            @memcpy(stage.fields, alone.stage.fields);
            @memcpy(stage.state.committed, alone.stage.state.committed);
            assembly.linearize(.step_size, context.circuit, layout, stage, zero, context.pool, .w1, context.site);
        }
        assembly.seedLimits(context.circuit, layout, &weigher.rest, zero, context.pool);
        assembly.linearize(.iteration, context.circuit, layout, &weigher.rest, zero, context.pool, .w1, context.site);
        return weigher;
    }

    /// Evaluates every device at `x`.
    fn look(weigher: *Weigher, x: []const f64) Allocator.Error!void {
        assembly.seedLimits(weigher.circuit, weigher.layout, &weigher.stage, x, weigher.context_pool);
        assembly.linearize(.iteration, weigher.circuit, weigher.layout, &weigher.stage, x, weigher.context_pool, .w1, weigher.site);
    }

    /// Finds the wires at the point last looked at; returns how many. Links join in the order of their strength, and one of under `share` of the
    /// strongest on a side joins nothing. What ends with ground is held.
    fn group(weigher: *Weigher) Allocator.Error!usize {
        const n: u32 = weigher.circuit.unknown_count;
        const parent = weigher.of;
        const strongest = try weigher.arena.alloc(f64, n + 1);
        @memset(strongest, 0);
        for (parent, 0..) |*of_one, index| of_one.* = @intCast(index);
        var links: std.ArrayList(Link) = .empty;
        const sources = weigher.circuit.voltage_sources;
        for (sources.plus, sources.minus) |a, b| join(parent, strongest, n, .{ .a = unknownOf(a, n), .b = unknownOf(b, n), .siemens = std.math.inf(f64) });
        const resistors = weigher.circuit.resistors;
        for (resistors.a, resistors.b, resistors.siemens) |a, b, siemens| try links.append(weigher.arena, .{ .a = unknownOf(a, n), .b = unknownOf(b, n), .siemens = @abs(siemens) });
        for (0..weigher.circuit.batches.len) |index| {
            const batch = weigher.circuit.batches[index];
            const record = device.layoutOf(device.kindOf(batch));
            const offsets = weigher.layout.offsets[index];
            const width: usize = record.unknown_count;
            const slopes = try weigher.arena.alloc(f64, width * width);
            for (0..offsets.instance_count) |instance| {
                @memset(slopes, 0);
                for (weigher.layout.staged[index].outputs, 0..) |output, number| {
                    if (output.plane != .g) continue;
                    const cell = weigher.stage.cells[weigher.layout.cell(.from(index), @intCast(number), @intCast(instance))];
                    var buffer: [assembly.places_max]assembly.Place = undefined;
                    for (assembly.placesOf(record, output, &buffer)) |place| slopes[@as(usize, place.row) * width + place.column.?] += if (place.minus) -cell else cell;
                }
                for (0..width) |row| for (0..row) |column| {
                    const siemens = @min(@abs(slopes[row * width + column]), @abs(slopes[column * width + row]));
                    const a = weigher.entry(index, row, instance);
                    const b = weigher.entry(index, column, instance);
                    if (!(siemens > 0) or a == b) continue;
                    // A branch's own current ties the two sides of an ideal one.
                    const ideal = a != n and !weigher.voltage[a] or b != n and !weigher.voltage[b];
                    try links.append(weigher.arena, .{ .a = a, .b = b, .siemens = if (ideal) std.math.inf(f64) else siemens });
                };
            }
        }
        std.mem.sortUnstable(Link, links.items, {}, struct {
            fn before(_: void, one: Link, other: Link) bool {
                return one.siemens > other.siemens;
            }
        }.before);
        for (links.items) |link| join(parent, strongest, n, link);

        const ground = rootOf(parent, n);
        const named = try weigher.arena.alloc(u32, n + 1);
        @memset(named, none);
        var first: std.ArrayList(u32) = .empty;
        // A node alone has no row that hides what holds it: where there is nothing else no level is hidden. Beside a wire it may hang on that.
        const hidden = for (0..n) |unknown| {
            const root = rootOf(parent, @intCast(unknown));
            if (root != ground and strongest[root] != 0) break true;
        } else false;
        for (0..n) |unknown| {
            const root = rootOf(parent, @intCast(unknown));
            if (!hidden or root == ground or named[root] != none or !weigher.voltage[unknown]) continue;
            named[root] = @intCast(first.items.len);
            try first.append(weigher.arena, @intCast(unknown));
        }
        for (0..n + 1) |unknown| named[unknown] = named[rootOf(parent, @intCast(unknown))];
        @memcpy(parent, named);
        weigher.first = first.items;
        return first.items.len;
    }

    /// What every wire's level is off by at `x`, where the devices were last looked at, into `steps`. False where a current goes into one that nothing holds,
    /// or the slopes are none.
    fn weigh(weigher: *Weigher, x: []const f64, steps: []f64) Allocator.Error!bool {
        const count = steps.len;
        const wide = if (count <= dense_max) count else 1;
        const amperes = try weigher.arena.alloc(f64, count);
        const slopes = try weigher.arena.alloc(f64, count * wide);
        const coulombs = try weigher.arena.alloc(f64, count);
        const farads = try weigher.arena.alloc(f64, count * wide);
        for ([_][]f64{ amperes, slopes, coulombs, farads }) |plane| @memset(plane, 0);
        const current: Sum = .{ .of = weigher.of, .x = x, .total = amperes, .slopes = slopes, .wide = wide };
        const charge: Sum = .{ .of = weigher.of, .x = x, .total = coulombs, .slopes = farads, .wide = wide };
        const n: u32 = weigher.circuit.unknown_count;
        const circuit = weigher.circuit;
        for (circuit.resistors.a, circuit.resistors.b, circuit.resistors.siemens) |a, b, siemens| current.pass(unknownOf(a, n), unknownOf(b, n), siemens);
        for (circuit.coupling_capacitors.a, circuit.coupling_capacitors.b, circuit.coupling_capacitors.farads) |a, b, value| charge.pass(unknownOf(a, n), unknownOf(b, n), value);
        for (circuit.grounded_capacitors.node, circuit.grounded_capacitors.farads) |a, value| charge.pass(unknownOf(a, n), n, value);
        for (0..circuit.batches.len) |index| weigher.devices(index, current, charge);
        for (0..count) |at| {
            const diagonal = at * wide + if (wide > 1) at else 0;
            if (@abs(slopes[diagonal]) == 0) {
                // No current holds it: its charge does, and a current that goes into it has no point.
                if (!(@abs(amperes[at]) <= weigher.abstol)) return false;
                amperes[at] = coulombs[at];
                @memcpy(slopes[at * wide ..][0..wide], farads[at * wide ..][0..wide]);
            }
            const own = slopes[diagonal];
            if (own == 0 or !std.math.isFinite(own)) return false;
            steps[at] = -amperes[at] / own;
            for (slopes[at * wide ..][0..wide]) |*slope| slope.* /= own;
        }
        if (wide > 1) _ = solver.linear.dense_lu.solveDense(count, slopes, steps) catch return false;
        return true;
    }

    /// Adds what the devices of batch `index` send into the wires, and the charge they hold there beyond the one at the start.
    fn devices(weigher: *Weigher, index: usize, current: Sum, charge: Sum) void {
        const batch = weigher.circuit.batches[index];
        const record = device.layoutOf(device.kindOf(batch));
        const steady = batch.plane == .step_size;
        for (0..weigher.layout.offsets[index].instance_count) |instance| {
            const touches = for (0..record.unknown_count) |unknown| {
                if (weigher.of[weigher.entry(index, unknown, instance)] != none) break true;
            } else false;
            if (!touches) continue;
            for (weigher.layout.staged[index].outputs, 0..) |output, number| {
                const at = weigher.layout.cell(.from(index), @intCast(number), @intCast(instance));
                const cell = weigher.stage.cells[at];
                if (cell == 0 and weigher.rest.cells[at] == 0) continue;
                const sum = if (output.plane == .f or output.plane == .g) current else charge;
                var buffer: [assembly.places_max]assembly.Place = undefined;
                const places = assembly.placesOf(record, output, &buffer);
                for (places, 0..) |place, at_place| {
                    const row = weigher.entry(index, place.row, instance);
                    const wire = weigher.of[row];
                    if (wire == none or !weigher.voltage[row]) continue;
                    // Places of one wire that take each other away are met once, at the first of them, and leave a whole number.
                    const column = if (place.column) |of| weigher.entry(index, of, instance) else none;
                    var net: i32 = 0;
                    const met = for (places, 0..) |other, at_other| {
                        const other_row = weigher.entry(index, other.row, instance);
                        const other_column = if (other.column) |of| weigher.entry(index, of, instance) else none;
                        if (weigher.of[other_row] != wire or !weigher.voltage[other_row] or other_column != column) continue;
                        if (at_other < at_place) break true;
                        net += if (other.minus) -1 else 1;
                    } else false;
                    if (met or net == 0) continue;
                    const value = @as(f64, @floatFromInt(net)) * cell;
                    switch (output.plane) {
                        .f => sum.total[wire] += value,
                        // A device whose slopes never move gives what it gives at zero volts beside them, and its charge there is the one it began with.
                        .q => if (!steady) {
                            sum.total[wire] += value - @as(f64, @floatFromInt(net)) * weigher.rest.cells[at];
                        },
                        .g, .c => {
                            sum.slope(wire, column, value);
                            if (steady) sum.total[wire] += value * sum.x[column];
                        },
                    }
                }
            }
        }
    }

    /// The unknown behind local unknown `unknown` of an instance, the unknown count for ground.
    fn entry(weigher: *const Weigher, index: usize, unknown: usize, instance: usize) u32 {
        const offsets = weigher.layout.offsets[index];
        return weigher.layout.entries[offsets.first_unknown + unknown * offsets.instance_count + instance];
    }
};

/// Currents or charges into every wire, and what each moves by with each level.
const Sum = struct {
    of: []const u32,
    x: []const f64,
    total: []f64,
    slopes: []f64,
    wide: usize,

    /// Adds an element of `value` between `a` and `b`, unless both are on one wire.
    fn pass(sum: Sum, a: u32, b: u32, value: f64) void {
        if (sum.of[a] == sum.of[b]) return;
        const through = value * (sum.x[a] - sum.x[b]);
        for ([_]u32{ a, b }, [_]f64{ 1, -1 }) |end, sign| if (sum.of[end] != none) {
            sum.total[sum.of[end]] += sign * through;
            sum.slope(sum.of[end], a, sign * value);
            sum.slope(sum.of[end], b, -sign * value);
        };
    }

    /// Adds `value` to what goes into `wire` a volt of unknown `column`.
    fn slope(sum: Sum, wire: u32, column: u32, value: f64) void {
        const other = sum.of[column];
        if (other == none) return;
        if (sum.wide > 1 or sum.total.len == 1) sum.slopes[wire * sum.wide + other] += value else if (other == wire) sum.slopes[wire] += value;
    }
};

fn unknownOf(node: core.circuit.NodeId, ground: u32) u32 {
    return if (node == .none) ground else node.index();
}

/// Joins the two ends of `link` unless it is lost beside the strongest link of either; what ends with ground has no strength of its own.
fn join(parent: []u32, strongest: []f64, ground: u32, link: Link) void {
    const a = rootOf(parent, link.a);
    const b = rootOf(parent, link.b);
    if (a == b) return;
    const held = rootOf(parent, ground);
    const most = @max(if (a == held) 0 else strongest[a], if (b == held) 0 else strongest[b]);
    if (link.siemens < share * most) {
        // Through it the digits that the stronger side lacks are lacking on the other too, whatever little holds that one.
        if (a != held and b != held) strongest[a], strongest[b] = .{ most, most };
        return;
    }
    parent[a] = b;
    // An ideal source has no conductance whose digits could hide another.
    strongest[b] = @max(most, if (std.math.isInf(link.siemens)) 0 else link.siemens);
}

/// The root of `one`'s set, every second link on the way shortened.
fn rootOf(parent: []u32, one: u32) u32 {
    var at = one;
    while (parent[at] != at) {
        parent[at] = parent[parent[at]];
        at = parent[at];
    }
    return at;
}
