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
//! - `pub const Outcome = struct`: that, and what is told of its wires.
//! - `pub fn level(gpa: Allocator, context: anytype, alone: anytype, wires: *Wires, found: bool) Allocator.Error!Outcome`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const solver = @import("solver");
const Wires = @import("wires.zig").Wires;
const none = @import("wires.zig").none;
const unknownOf = @import("wires.zig").unknownOf;
const sparse_lu = solver.linear.sparse_lu;
const Circuit = core.circuit.Circuit;

/// What became of the point: every wire stands where it was, or some level moved and the rest with it, or no level closes the balance of one.
pub const Verdict = enum { stands, moved, lost };

/// The verdict, whether some wire is held by its charge alone, one whose charge says another level than it has but hangs on the path, and where it is lost the wire that was off the most, if they were let go at all.
pub const Outcome = struct { verdict: Verdict, charged: bool = false, unchecked: ?u32 = null, missing: ?solver.nonlinear.balance.Missing = null };

/// How often the wires are weighed: Newton on their levels doubles its digits a time, halving gains one binary digit.
const rounds_max = 100;
/// How far off a level may be, of what Newton allows a step.
const stands_within = 0.1;
/// How much of `vntol` two levels are apart that still have one between them.
const apart_least = 1e-3;
/// What is left of a device's slopes where they cancel, of their sizes: some last digits.
const cancelled = 1e-12;

/// The circuit's devices at one point, and its wires.
const Weigher = struct {
    arena: Allocator,
    circuit: *const Circuit,
    layout: assembly.Layout,
    voltage: []const bool,
    context_pool: *@import("exec").Pool,
    site: assembly.Site,
    accuracy: core.Accuracy,
    /// The devices at the point, and where no source has come on yet.
    stage: assembly.Stage,
    rest: assembly.Stage,
    wires: *const Wires,
    /// Per batch whether its charge is summed along the path that its volts took (DECISIONS M6), and is no function of where they are.
    bends: []const bool,
    /// Of the last weighing: whether some wire is held by its charge alone, and the one that is off the most, with the current into it.
    charged: bool = false,
    /// Whether some such charge hangs on the path, so that the wire was left where it is.
    bent: bool = false,
    unchecked: ?u32 = null,
    /// Whether what goes into every wire that a current holds is nothing beside what passes there: on a steep curve a small step leaves a large current (DECISIONS C12).
    balances: bool = true,
    missing: solver.nonlinear.balance.Missing = .{ .unknown = 0, .amount = 0 },

    fn init(arena: Allocator, context: anytype, alone: anytype, wires: *const Wires) Allocator.Error!Weigher {
        const layout = context.layout.opened();
        const n: usize = context.circuit.unknown_count;
        const bends = try arena.alloc(bool, context.circuit.batches.len);
        for (bends, context.circuit.batches) |*is, batch| is.* = try device.chargeOfPath(arena, batch);
        var weigher: Weigher = .{
            .arena = arena,
            .circuit = context.circuit,
            .layout = layout,
            .voltage = context.system.voltage,
            .context_pool = context.pool,
            .site = context.site,
            .accuracy = context.accuracy,
            .stage = try .init(arena, context.circuit, layout, 1, .none),
            .rest = try .init(arena, context.circuit, layout, 1, .none),
            .wires = wires,
            .bends = bends,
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

    /// Weighs the wires and moves them until they stand, from `alone.x`, where the devices were last looked at: a point that was `found`, or one with
    /// every wire held. `lost` leaves `alone.x` anywhere.
    fn letGo(weigher: *Weigher, gpa: Allocator, context: anytype, alone: anytype, found: bool) Allocator.Error!Verdict {
        const wires = weigher.wires;
        const count = wires.first.items.len;
        const planes = try weigher.arena.alloc(f64, 5 * count);
        @memset(planes, 0);
        const steps = planes[0..count];
        // What was weighed last and the step that was taken for it, none yet.
        const weighed = planes[count..][0..count];
        const last = planes[2 * count ..][0..count];
        // Per wire the last level that was too low and the last that was too high: its own lies between.
        const low = planes[3 * count ..][0..count];
        const high = planes[4 * count ..];
        @memset(low, -std.math.inf(f64));
        @memset(high, std.math.inf(f64));
        // No step is longer than a few times what the sources span: where a current is at its least it has next to no slope.
        var longest: f64 = 4;
        for (alone.volts) |volts| longest = @max(longest, 4 * @abs(volts));
        var moved = !found;
        var was_near = false;
        for (0..rounds_max) |_| {
            if (!try weigher.weigh(alone.x, steps)) break;
            const near = for (steps, wires.first.items) |step, node| {
                if (!(@abs(step) <= stands_within * (context.accuracy.reltol * @abs(alone.x[node]) + context.accuracy.vntol))) break false;
            } else !moved or weigher.balances;
            if (near and !moved) return .stands;
            // A step that ends near leaves its own error; the one behind it leaves next to none.
            if (near and was_near) return .moved;
            was_near = near;
            moved = true;
            for (steps, weighed, last, low, high, wires.first.items) |*step, *before, *went, *under, *over, node| {
                const volts = alone.x[node];
                const now = step.*;
                if (now > 0) under.* = volts else over.* = volts;
                // Where nothing is left between them the others have moved since: what the older of the two said holds no more.
                if (!(over.* - under.* > apart_least * context.accuracy.vntol)) if (now > 0) {
                    over.* = std.math.inf(f64);
                } else {
                    under.* = -std.math.inf(f64);
                };
                // What a level does to itself through what it drives is in no wire's own slope. Where the last step shows the sum to be so many times
                // steeper, the next one is as many times shorter. Between a level that was too low and one that was too high no step leaves them, and one
                // behind a step that did not halve what was left halves them; near its level only rounding would.
                const steeper = (before.* - now) / went.*;
                if (went.* != 0 and steeper > 1) step.* = now / steeper;
                step.* = std.math.clamp(step.*, -longest, longest);
                const next = volts + step.*;
                if (!near and std.math.isFinite(over.* - under.*) and !(next > under.* and next < over.* and @abs(now) <= 0.5 * @abs(before.*))) step.* = 0.5 * (under.* + over.*) - volts;
                before.* = now;
                went.* = step.*;
            }
            for (alone.x[0..context.circuit.unknown_count], wires.of[0..context.circuit.unknown_count], context.system.voltage) |*volts, wire, is_voltage| {
                if (wire != none and is_voltage) volts.* += steps[wire];
            }
            alone.anchors.clearRetainingCapacity();
            for (wires.first.items) |node| try alone.anchors.append(gpa, .{ .node = .from(node), .volts = alone.x[node] });
            alone.stands = false;
            alone.ladder.refuseSettled(0);
            alone.state.verdicts[0] = .failed;
            alone.state.restart(0, alone.ladder.startSettled(0));
            assembly.seedLimits(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
            while (alone.state.running()) try alone.iterate(gpa, context);
            if (alone.state.verdicts[0] != .converged) break;
            try weigher.look(alone.x);
        }
        return .lost;
    }

    /// What every wire's level is off by at `x`, where the devices were last looked at, into `steps`. False where a current goes into one that nothing holds,
    /// or the slopes are none.
    fn weigh(weigher: *Weigher, x: []const f64, steps: []f64) Allocator.Error!bool {
        const arena = weigher.arena;
        const wires = weigher.wires;
        const groups = wires.groups.items;
        var one = try weigher.gather(x, wires.of);
        // Of wires that pass current to each other the first is weighed with all of them, or what holds them together would be lost beside that current.
        const of = try arena.dupe(u32, wires.of);
        for (of) |*wire| if (wire.* != none) {
            wire.* = groups[wire.*];
        };
        var all = if (std.mem.eql(u32, of, wires.of)) one else try weigher.gather(x, of);
        weigher.charged = false;
        weigher.bent = false;
        weigher.unchecked = null;
        weigher.balances = true;
        var worst: f64 = -1;
        // Which sum each row is taken from, or none.
        const taken = try arena.alloc(?*const Sum, steps.len);
        for (steps, taken, groups, wires.first.items, 0..) |*step, *from, group, node, wire| {
            const amperes = all[0].total[wire];
            const farads = all[1].own[wire];
            // No current holds it: its charge does, and a current that goes into it has no point.
            const by_charge = group == wire and all[0].own[wire] == 0;
            weigher.charged = weigher.charged or by_charge;
            if (by_charge and all[1].bent[wire] and @abs(amperes) <= weigher.accuracy.abstol) {
                // It stays where the slow rise of the sources put it (DECISIONS C14).
                weigher.bent = true;
                if (!(@abs(all[1].total[wire] / farads) <= weigher.accuracy.reltol * @abs(x[node]) + weigher.accuracy.vntol)) weigher.unchecked = node;
                step.* = 0;
                from.* = null;
                continue;
            }
            const sum = if (group != wire) &one[0] else &all[@intFromBool(by_charge)];
            from.* = sum;
            // The way to go is the current's, also where a gate that leaks passes less the higher it is.
            if (!by_charge and sum.own[wire] < 0) {
                try sum.slopes.append(arena, .{ .row = @intCast(wire), .column = @intCast(wire), .value = -2 * sum.own[wire] });
                sum.own[wire] *= -1;
            }
            step.* = -sum.total[wire] / sum.own[wire];
            weigher.balances = weigher.balances and (by_charge or @abs(sum.total[wire]) <= weigher.accuracy.abstol + weigher.accuracy.reltol * sum.passing[wire]);
            const lost = !std.math.isFinite(step.*) or by_charge and !(@abs(amperes) <= weigher.accuracy.abstol);
            if (lost or @abs(step.*) > worst) {
                worst = if (lost) std.math.inf(f64) else @abs(step.*);
                weigher.missing = .{ .unknown = node, .amount = @floatCast(amperes) };
            }
        }
        if (worst == std.math.inf(f64)) return false;

        // What the wires do to each other, each row over its own slope.
        var rows: std.ArrayList(core.UnknownId) = .empty;
        var columns: std.ArrayList(core.UnknownId) = .empty;
        var values: std.ArrayList(f64) = .empty;
        for ([_]*const Sum{ &one[0], &all[0], &all[1] }) |sum| for (sum.slopes.items) |slope| if (taken[slope.row] == sum) {
            try rows.append(arena, .from(slope.row));
            try columns.append(arena, .from(slope.column));
            try values.append(arena, slope.value / sum.own[slope.row]);
        };
        const stays = try arena.alloc(core.UnknownId, steps.len);
        for (stays, taken, 0..) |*row, from, wire| row.* = if (from == null) .from(@intCast(wire)) else .none;
        const located = try core.pattern.locate(arena, arena, @intCast(steps.len), .{ .{ .rows = rows.items, .columns = columns.items }, .{ .rows = stays, .columns = stays } });
        const matrix = try arena.alloc(f64, located.pattern.slotCount());
        @memset(matrix, 0);
        for (values.items, located.slots[0..values.items.len]) |value, slot| matrix[slot] += value;
        for (located.slots[values.items.len..]) |slot| if (slot != none) {
            matrix[slot] = 1;
        };
        const symbolic = sparse_lu.Symbolic.init(arena, located.pattern, .minimum_degree) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.StructurallySingular => return false,
        };
        var numeric: sparse_lu.Numeric = try .init(arena, 1);
        _ = try sparse_lu.factor(&symbolic, &numeric, matrix, .{ .relative = 1e-3, .absolute = 0 }, arena, weigher.context_pool, .w1);
        if (numeric.singular[0]) return false;
        sparse_lu.solve(&numeric, steps, weigher.context_pool, .w1);
        return for (steps) |step| {
            if (!std.math.isFinite(step)) break false;
        } else true;
    }

    /// The currents and the charges that go into every set of `of`, which names one per unknown or `none`.
    fn gather(weigher: *Weigher, x: []const f64, of: []const u32) Allocator.Error![2]Sum {
        const count = weigher.wires.first.items.len;
        var sums: [2]Sum = .{ try .init(weigher.arena, of, weigher.wires.of, x, count), try .init(weigher.arena, of, weigher.wires.of, x, count) };
        const circuit = weigher.circuit;
        const n: u32 = circuit.unknown_count;
        for (circuit.resistors.a, circuit.resistors.b, circuit.resistors.siemens) |a, b, siemens| try sums[0].pass(unknownOf(a, n), unknownOf(b, n), siemens);
        for (circuit.coupling_capacitors.a, circuit.coupling_capacitors.b, circuit.coupling_capacitors.farads) |a, b, value| try sums[1].pass(unknownOf(a, n), unknownOf(b, n), value);
        for (circuit.grounded_capacitors.node, circuit.grounded_capacitors.farads) |a, value| try sums[1].pass(unknownOf(a, n), n, value);
        for (0..circuit.batches.len) |index| try weigher.devices(index, &sums[0], &sums[1]);
        return sums;
    }

    /// Adds what the devices of batch `index` send into the wires, and the charge they hold there beyond the one at the start.
    fn devices(weigher: *Weigher, index: usize, current: *Sum, charge: *Sum) Allocator.Error!void {
        const batch = weigher.circuit.batches[index];
        const record = device.layoutOf(device.kindOf(batch));
        const steady = batch.plane == .step_size;
        const cells = weigher.stage.cells;
        const of = current.of;
        for (0..weigher.layout.offsets[index].instance_count) |instance| {
            const touches = for (0..record.unknown_count) |unknown| {
                if (of[weigher.wires.entry(index, unknown, instance)] != none) break true;
            } else false;
            if (!touches) continue;
            for (weigher.layout.staged[index].outputs, 0..) |output, number| {
                const at = weigher.layout.cell(.from(index), @intCast(number), @intCast(instance));
                const cell = cells[at];
                if (cell == 0 and weigher.rest.cells[at] == 0) continue;
                const sum = if (output.plane == .f or output.plane == .g) current else charge;
                var buffer: [assembly.places_max]assembly.Place = undefined;
                const places = assembly.placesOf(record, output, &buffer);
                for (places, 0..) |place, at_place| {
                    const row = weigher.wires.entry(index, place.row, instance);
                    const wire = of[row];
                    if (row < weigher.voltage.len and !weigher.voltage[row]) continue;
                    const column = if (place.column) |unknown| weigher.wires.entry(index, unknown, instance) else none;
                    const inside = if (column != none and of[column] != none) try sum.within(column) else null;
                    if (inside) |one| if (one.set != wire) {
                        one.outside -= if (place.minus) -cell else cell;
                    };
                    if (wire == none) continue;
                    // Places of one wire that take each other away are met once, at the first of them, and leave a whole number.
                    var net: i32 = 0;
                    const met = for (places, 0..) |other, at_other| {
                        const other_row = weigher.wires.entry(index, other.row, instance);
                        const other_column = if (other.column) |unknown| weigher.wires.entry(index, unknown, instance) else none;
                        if (of[other_row] != wire or !weigher.voltage[other_row] or other_column != column) continue;
                        if (at_other < at_place) break true;
                        net += if (other.minus) -1 else 1;
                    } else false;
                    if (met or net == 0) continue;
                    const value = @as(f64, @floatFromInt(net)) * cell;
                    switch (output.plane) {
                        .f => sum.add(wire, value),
                        // A device whose slopes never move gives what it gives at zero volts beside them, and its charge there is the one it began with.
                        .q => if (!steady) {
                            sum.add(wire, value - @as(f64, @floatFromInt(net)) * weigher.rest.cells[at]);
                            sum.bent[wire] = sum.bent[wire] or weigher.bends[index];
                        },
                        .g, .c => {
                            sum.bent[wire] = sum.bent[wire] or weigher.bends[index] and output.plane == .c;
                            if (inside != null and inside.?.set == wire) {
                                inside.?.net += value;
                                inside.?.size += @abs(value);
                            } else try sum.slope(wire, column, value);
                            if (steady) sum.add(wire, value * sum.x[column]);
                        },
                    }
                }
            }
            try current.settle();
            try charge.settle();
        }
    }
};

/// A device's slopes by one wire's volts: in the rows of the set that the wire is of, with their sizes, and less those in the rows outside.
const Inside = struct { set: u32, wire: u32, net: f64 = 0, size: f64 = 0, outside: f64 = 0 };

/// Currents or charges into every set of wires, and what each moves by with each wire's level.
const Sum = struct {
    arena: Allocator,
    /// Per unknown its set, named by one of its wires, and its wire.
    of: []const u32,
    wire_of: []const u32,
    x: []const f64,
    total: []f64,
    /// Per set the same without their signs.
    passing: []f64,
    /// Per set what a volt of all its own moves.
    own: []f64,
    /// Per set whether a device put charge on it that hangs on the path.
    bent: []bool,
    slopes: std.ArrayList(struct { row: u32, column: u32, value: f64 }) = .empty,
    /// What the device at hand passes within a set, by the wire whose volts it is of.
    inside: std.ArrayList(Inside) = .empty,

    fn init(arena: Allocator, of: []const u32, wire_of: []const u32, x: []const f64, count: usize) Allocator.Error!Sum {
        const planes = try arena.alloc(f64, 3 * count);
        @memset(planes, 0);
        const bent = try arena.alloc(bool, count);
        @memset(bent, false);
        return .{ .arena = arena, .of = of, .wire_of = wire_of, .x = x, .total = planes[0..count], .own = planes[count..][0..count], .passing = planes[2 * count ..], .bent = bent };
    }

    /// Adds what goes into `set`.
    fn add(sum: *Sum, set: u32, value: f64) void {
        sum.total[set] += value;
        sum.passing[set] += @abs(value);
    }

    /// Adds an element of `value` between `a` and `b`, unless both are of one set.
    fn pass(sum: *Sum, a: u32, b: u32, value: f64) Allocator.Error!void {
        if (sum.of[a] == sum.of[b]) return;
        const through = value * (sum.x[a] - sum.x[b]);
        for ([_]u32{ a, b }, [_]f64{ 1, -1 }) |end, sign| if (sum.of[end] != none) {
            sum.add(sum.of[end], sign * through);
            try sum.slope(sum.of[end], a, sign * value);
            try sum.slope(sum.of[end], b, -sign * value);
        };
    }

    /// The entry of the device at hand for its slopes by unknown `column`, which is of some set, in the rows of that set.
    fn within(sum: *Sum, column: u32) Allocator.Error!*Inside {
        for (sum.inside.items) |*one| {
            if (one.wire == sum.wire_of[column]) return one;
        }
        try sum.inside.append(sum.arena, .{ .set = sum.of[column], .wire = sum.wire_of[column] });
        return &sum.inside.items[sum.inside.items.len - 1];
    }

    /// Adds what the device at hand passed within its sets, and forgets it. Of slopes that cancel there only rounding is left, for a model may give the
    /// sum of two conductances as one number; what they leave is then what the rows outside have of it, each by itself.
    fn settle(sum: *Sum) Allocator.Error!void {
        for (sum.inside.items) |one| {
            const value = if (@abs(one.net) <= cancelled * one.size) one.outside else one.net;
            if (value == 0) continue;
            sum.own[one.set] += value;
            try sum.slopes.append(sum.arena, .{ .row = one.set, .column = one.wire, .value = value });
        }
        sum.inside.clearRetainingCapacity();
    }

    /// Adds `value` to what goes into `set` a volt of unknown `column`.
    fn slope(sum: *Sum, set: u32, column: u32, value: f64) Allocator.Error!void {
        if (sum.of[column] == none) return;
        if (sum.of[column] == set) sum.own[set] += value;
        try sum.slopes.append(sum.arena, .{ .row = set, .column = sum.wire_of[column], .value = value });
    }
};

/// Moves every wire of the one lane of `alone` that next to nothing holds to its own level, the rest of the circuit following. `alone.x` is a point that
/// was `found`; where none was, or that one comes to no rest, the climb is made once more with every such wire held at 0 V by 1 S at one of its nodes, and
/// they are let go from there. `alone.x` is as it was where the verdict is not `moved`. Errors: `OutOfMemory`. Asserts a lane that does not run.
pub fn level(gpa: Allocator, context: anytype, alone: anytype, wires: *Wires, found: bool) Allocator.Error!Outcome {
    assert(alone.lane_count == 1 and !alone.state.running());
    assert(alone.anchors.items.len == 0);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    defer alone.anchors.clearRetainingCapacity();
    const before = try arena.dupe(f64, alone.x);
    var weigher: Weigher = try .init(arena, context, alone, wires);
    if (found) {
        try weigher.look(alone.x);
        if (try wires.find(weigher.stage.cells, 0, 1, .hidden) == 0) return .{ .verdict = .stands };
        const verdict = try weigher.letGo(gpa, context, alone, true);
        if (verdict != .lost) return .{ .verdict = verdict, .charged = weigher.charged, .unchecked = weigher.unchecked };
    }
    // Only the slow rise puts a charge right that hangs on the path: held and let go it would be told where nobody knows it.
    // The wires stay the ones of the start: one that is held at a wrong level may have its diode open.
    if (weigher.bent or try wires.find(weigher.rest.cells, 0, 1, .all) == 0) return .{ .verdict = .lost, .charged = weigher.charged };
    alone.anchors.clearRetainingCapacity();
    for (wires.first.items) |node| try alone.anchors.append(gpa, .{ .node = .from(node) });
    alone.stands = false;
    @memset(alone.x, 0);
    alone.ladder.refuseSettled(0);
    alone.state.verdicts[0] = .failed;
    alone.state.restart(0, alone.ladder.coldStart(0));
    assembly.seedJunctions(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
    try alone.solve(gpa, context);
    const climbed = alone.state.verdicts[0] == .converged;
    if (climbed) {
        try weigher.look(alone.x);
        if (try weigher.letGo(gpa, context, alone, false) == .moved and !weigher.bent) return .{ .verdict = .moved, .charged = weigher.charged };
    }
    @memcpy(alone.x, before);
    return .{ .verdict = .lost, .charged = weigher.charged, .missing = if (climbed) weigher.missing else null };
}
