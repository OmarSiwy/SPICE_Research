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

/// How often the wires are weighed: Newton on their levels doubles its digits a time, a junction that must first open takes some.
const rounds_max = 40;
/// After how many rounds a point that was found must have come half the way.
const creeping_max = 6;
/// How often a step that the rest of the circuit cannot follow is taken again, a quarter as long.
const shorter_max = 5;
/// How much more than all of a step must come back before the last one says anything.
const back_least = 1e-3;
/// How far off a level may be of a point that is left as it is, and how closely one is found once it moves: of what Newton allows a step.
const stands_within = 0.1;
const closely = 1e-3;

/// Whether the wires are weighed by what the devices give at the point last looked at, or by their slopes without any volts.
const By = enum { at_point, at_rest };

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
        const arena = weigher.arena;
        const wires = weigher.wires;
        const n: usize = context.circuit.unknown_count;
        const count = wires.first.items.len;
        const steps = try arena.alloc(f64, count);
        var opening: f64 = 0;
        var moved = !found;
        // What was weighed last and the step that was taken for it, none yet; where it started. None is longer than a few times what the sources span.
        const planes = try arena.alloc(f64, 4 * count);
        @memset(planes, 0);
        const weighed = planes[0..count];
        const last = planes[count..][0..count];
        // Per wire the last level that was too low and the last that was too high: its own lies between.
        const low = planes[2 * count ..][0..count];
        const high = planes[3 * count ..];
        @memset(low, -std.math.inf(f64));
        @memset(high, std.math.inf(f64));
        const good = try arena.alloc(f64, n + 1);
        var span: f64 = 1;
        for (alone.volts) |volts| span = @max(span, @abs(volts));
        for (0..rounds_max) |round| {
            if (!try weigher.weigh(alone.x, steps, .at_point)) break;
            const near = for (steps, wires.first.items) |step, node| {
                const allowed = context.accuracy.reltol * @abs(alone.x[node]) + context.accuracy.vntol;
                if (!(@abs(step) <= if (moved) closely * allowed else stands_within * allowed)) break false;
            } else true;
            if (near) {
                return if (moved) .moved else .stands;
            }
            // A junction that rounding left a volt too far open comes back by some 26 mV a round: sooner by holding the wire.
            const size = @sqrt(dot(steps, steps));
            if (round == 0) opening = size;
            for (steps, low, high, wires.first.items) |step, *under, *over, node| {
                const volts = alone.x[node];
                if (step > 0) under.* = volts else over.* = volts;
                // The others have moved since: what the older of the two said holds no more.
                if (under.* >= over.*) if (step > 0) {
                    over.* = std.math.inf(f64);
                } else {
                    under.* = -std.math.inf(f64);
                };
            }
            const between = count == 1 and std.math.isFinite(high[0] - low[0]);
            if (found and round >= creeping_max and size > 0.5 * opening and !between) break;
            moved = true;
            // What a level does to itself through what it drives is in no wire's own slopes. Where more than all or less than none of the last step came back,
            // that says what the next one will do (Broyden 1965; for one wire a secant). Steps that creep the same way are a junction that opens, and stay.
            const turned = dot(last, steps) - dot(last, weighed);
            const back = 1 + turned / dot(last, last);
            const share = dot(last, steps) / turned;
            for (steps, weighed, last) |*step, *before, went| {
                const now = step.*;
                if (back < 0 or back > 1 + back_least) step.* -= share * (now - before.* + went);
                before.* = now;
            }
            for (steps, low, high, wires.first.items) |*step, under, over, node| {
                const volts = alone.x[node] + step.*;
                if (std.math.isFinite(over - under) and !(volts > under and volts < over)) step.* = 0.5 * (under + over) - alone.x[node];
            }
            @memcpy(good, alone.x);
            var largest: f64 = 0;
            for (steps) |step| largest = @max(largest, @abs(step));
            var taken = @min(1, 4 * span / largest);
            for (0..shorter_max) |_| {
                @memcpy(alone.x, good);
                for (alone.x[0..n], wires.of[0..n], context.system.voltage) |*volts, wire, is_voltage| {
                    if (wire != none and is_voltage) volts.* += taken * steps[wire];
                }
                alone.anchors.clearRetainingCapacity();
                for (wires.first.items) |node| try alone.anchors.append(gpa, .{ .node = .from(node), .volts = alone.x[node] });
                alone.stands = false;
                alone.ladder.refuseSettled(0);
                alone.state.verdicts[0] = .failed;
                alone.state.restart(0, alone.ladder.startSettled(0));
                assembly.seedLimits(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
                while (alone.state.running()) try alone.iterate(gpa, context);
                if (alone.state.verdicts[0] == .converged) break;
                taken /= 4;
            } else break;
            for (last, steps) |*went, step| went.* = taken * step;
            try weigher.look(alone.x);
        }
        return .lost;
    }

    /// What every wire's level is off by at `x`, where the devices were last looked at, into `steps`. False where a current goes into one that nothing holds,
    /// or the slopes are none.
    fn weigh(weigher: *Weigher, x: []const f64, steps: []f64, by: By) Allocator.Error!bool {
        const arena = weigher.arena;
        const wires = weigher.wires;
        var current: Sum = try .init(arena, wires.of, x, steps.len);
        var charge: Sum = try .init(arena, wires.of, x, steps.len);
        const circuit = weigher.circuit;
        const n: u32 = circuit.unknown_count;
        for (circuit.resistors.a, circuit.resistors.b, circuit.resistors.siemens) |a, b, siemens| try current.pass(unknownOf(a, n), unknownOf(b, n), siemens);
        for (circuit.coupling_capacitors.a, circuit.coupling_capacitors.b, circuit.coupling_capacitors.farads) |a, b, value| try charge.pass(unknownOf(a, n), unknownOf(b, n), value);
        for (circuit.grounded_capacitors.node, circuit.grounded_capacitors.farads) |a, value| try charge.pass(unknownOf(a, n), n, value);
        for (0..circuit.batches.len) |index| try weigher.devices(index, &current, &charge, by);
        weigher.charged = false;
        weigher.bent = false;
        weigher.unchecked = null;
        var worst: f64 = -1;
        for (steps, current.total, current.own, charge.total, charge.own, wires.first.items) |*step, amperes, *siemens, coulombs, farads, node| {
            // No current holds it: its charge does, and a current that goes into it has no point.
            const held = siemens.* != 0;
            weigher.charged = weigher.charged or !held;
            const wire = wires.of[node];
            if (!held and charge.bent[wire] and @abs(amperes) <= weigher.accuracy.abstol) {
                // It stays where the slow rise of the sources put it (DECISIONS C14).
                weigher.bent = true;
                if (!(@abs(coulombs / farads) <= weigher.accuracy.reltol * @abs(x[node]) + weigher.accuracy.vntol)) weigher.unchecked = node;
                step.* = 0;
                siemens.* = 1;
                try current.slope(wire, node, 1);
                current.own[wire] = 1;
                charge.own[wire] = 0;
                continue;
            }
            if (!held) siemens.* = farads;
            step.* = -(if (held) amperes else coulombs) / siemens.*;
            const lost = siemens.* == 0 or !held and !(@abs(amperes) <= weigher.accuracy.abstol) or !std.math.isFinite(step.*);
            if (lost or @abs(step.*) > worst) {
                worst = if (lost) std.math.inf(f64) else @abs(step.*);
                weigher.missing = .{ .unknown = node, .amount = @floatCast(amperes) };
            }
            // Which of the two an entry of its row is taken from.
            charge.own[wires.of[node]] = if (held) 0 else 1;
        }
        if (worst == std.math.inf(f64)) return false;
        if (steps.len == 1) return true;

        // What the wires do to each other, each row over its own slope.
        for ([_]*Sum{ &current, &charge }, [_]f64{ 0, 1 }) |sum, taken| for (sum.rows.items, sum.values.items) |*row, *value| {
            value.* /= current.own[row.index()];
            if (charge.own[row.index()] != taken) row.* = .none;
        };
        const located = try core.pattern.locate(arena, arena, @intCast(steps.len), .{ .{ .rows = current.rows.items, .columns = current.columns.items }, .{ .rows = charge.rows.items, .columns = charge.columns.items } });
        const values = try arena.alloc(f64, located.pattern.slotCount());
        @memset(values, 0);
        for ([_][]const f64{ current.values.items, charge.values.items }, [_][]const u32{ located.slots[0..current.rows.items.len], located.slots[current.rows.items.len..] }) |from, slots| {
            for (from, slots) |value, slot| if (slot != none) {
                values[slot] += value;
            };
        }
        const symbolic = sparse_lu.Symbolic.init(arena, located.pattern, .minimum_degree) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.StructurallySingular => return false,
        };
        var numeric: sparse_lu.Numeric = try .init(arena, 1);
        _ = try sparse_lu.factor(&symbolic, &numeric, values, .{ .relative = 1e-3, .absolute = 0 }, arena, weigher.context_pool, .w1);
        if (numeric.singular[0]) return false;
        sparse_lu.solve(&numeric, steps, weigher.context_pool, .w1);
        return for (steps) |step| {
            if (!std.math.isFinite(step)) break false;
        } else true;
    }

    /// Adds what the devices of batch `index` send into the wires, and the charge they hold there beyond the one at the start.
    fn devices(weigher: *Weigher, index: usize, current: *Sum, charge: *Sum, by: By) Allocator.Error!void {
        const batch = weigher.circuit.batches[index];
        const record = device.layoutOf(device.kindOf(batch));
        const steady = batch.plane == .step_size or by == .at_rest;
        const cells = if (by == .at_rest) weigher.rest.cells else weigher.stage.cells;
        for (0..weigher.layout.offsets[index].instance_count) |instance| {
            const touches = for (0..record.unknown_count) |unknown| {
                if (weigher.wires.of[weigher.wires.entry(index, unknown, instance)] != none) break true;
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
                    const wire = weigher.wires.of[row];
                    if (wire == none or !weigher.voltage[row]) continue;
                    // Places of one wire that take each other away are met once, at the first of them, and leave a whole number.
                    const column = if (place.column) |of| weigher.wires.entry(index, of, instance) else none;
                    var net: i32 = 0;
                    const met = for (places, 0..) |other, at_other| {
                        const other_row = weigher.wires.entry(index, other.row, instance);
                        const other_column = if (other.column) |of| weigher.wires.entry(index, of, instance) else none;
                        if (weigher.wires.of[other_row] != wire or !weigher.voltage[other_row] or other_column != column) continue;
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
                            sum.bent[wire] = sum.bent[wire] or weigher.bends[index];
                        },
                        .g, .c => {
                            sum.bent[wire] = sum.bent[wire] or weigher.bends[index] and output.plane == .c;
                            try sum.slope(wire, column, value);
                            if (steady) sum.total[wire] += value * sum.x[column];
                        },
                    }
                }
            }
        }
    }
};

/// Currents or charges into every wire, and what each moves by with each level.
const Sum = struct {
    arena: Allocator,
    of: []const u32,
    x: []const f64,
    total: []f64,
    /// Per wire what a volt of its own moves, and one contribution a line what a volt of each does, its own among them.
    own: []f64,
    /// Per wire whether a device put charge on it that hangs on the path.
    bent: []bool,
    rows: std.ArrayList(core.UnknownId) = .empty,
    columns: std.ArrayList(core.UnknownId) = .empty,
    values: std.ArrayList(f64) = .empty,

    fn init(arena: Allocator, of: []const u32, x: []const f64, count: usize) Allocator.Error!Sum {
        const planes = try arena.alloc(f64, 2 * count);
        @memset(planes, 0);
        const bent = try arena.alloc(bool, count);
        @memset(bent, false);
        return .{ .arena = arena, .of = of, .x = x, .total = planes[0..count], .own = planes[count..], .bent = bent };
    }

    /// Adds an element of `value` between `a` and `b`, unless both are on one wire.
    fn pass(sum: *Sum, a: u32, b: u32, value: f64) Allocator.Error!void {
        if (sum.of[a] == sum.of[b]) return;
        const through = value * (sum.x[a] - sum.x[b]);
        for ([_]u32{ a, b }, [_]f64{ 1, -1 }) |end, sign| if (sum.of[end] != none) {
            sum.total[sum.of[end]] += sign * through;
            try sum.slope(sum.of[end], a, sign * value);
            try sum.slope(sum.of[end], b, -sign * value);
        };
    }

    /// Adds `value` to what goes into `wire` a volt of unknown `column`.
    fn slope(sum: *Sum, wire: u32, column: u32, value: f64) Allocator.Error!void {
        const other = sum.of[column];
        if (other == none) return;
        if (other == wire) sum.own[wire] += value;
        try sum.rows.append(sum.arena, .from(wire));
        try sum.columns.append(sum.arena, .from(other));
        try sum.values.append(sum.arena, value);
    }
};

/// Moves every wire of the one lane of `alone` that next to nothing holds to its own level, the rest of the circuit following. `alone.x` is a point that
/// was `found`; where none was, or that one comes to no rest, the climb is made once more with every such wire held by 1 S at one of its nodes, first where
/// the slopes at rest would have it, then at 0 V, and they are let go from there. `alone.x` is as it was where the verdict is not `moved`. Errors: `OutOfMemory`. Asserts a lane that does not run.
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
        if (try wires.find(weigher.stage.cells, 0, 1) == 0) return .{ .verdict = .stands };
        const verdict = try weigher.letGo(gpa, context, alone, true);
        if (verdict != .lost) return .{ .verdict = verdict, .charged = weigher.charged, .unchecked = weigher.unchecked };
    }
    // Only the slow rise puts a charge right that hangs on the path: held and let go it would be told where nobody knows it.
    if (weigher.bent) return .{ .verdict = .lost, .charged = weigher.charged };
    // The wires stay the ones of the start: one that is held at a wrong level may have its diode open.
    const count = try wires.find(weigher.rest.cells, 0, 1);
    if (count == 0) return .{ .verdict = .lost };
    var missing: ?solver.nonlinear.balance.Missing = null;
    const volts = try arena.alloc(f64, count);
    for ([_]bool{ true, false }) |guessed| {
        @memset(volts, 0);
        if (guessed) {
            // Where the devices as they are without any volts would have it between its neighbours: an open junction there pushes it nowhere.
            @memcpy(alone.x, before);
            for (alone.x, wires.of) |*value, wire| if (wire != none) {
                value.* = 0;
            };
            const guess = try weigher.weigh(alone.x, volts, .at_rest);
            if (weigher.bent) break;
            if (!guess) continue;
        }
        alone.anchors.clearRetainingCapacity();
        for (wires.first.items, volts) |node, level_there| try alone.anchors.append(gpa, .{ .node = .from(node), .volts = level_there });
        alone.stands = false;
        @memset(alone.x, 0);
        alone.ladder.refuseSettled(0);
        alone.state.verdicts[0] = .failed;
        alone.state.restart(0, alone.ladder.coldStart(0));
        assembly.seedJunctions(context.circuit, context.layout, &alone.stage, alone.x, context.pool);
        try alone.solve(gpa, context);
        if (alone.state.verdicts[0] != .converged) continue;
        try weigher.look(alone.x);
        if (try weigher.letGo(gpa, context, alone, false) == .moved) return .{ .verdict = .moved, .charged = weigher.charged };
        missing = weigher.missing;
    }
    @memcpy(alone.x, before);
    return .{ .verdict = .lost, .charged = weigher.charged, .missing = missing };
}

// ---- private ----

fn dot(one: []const f64, other: []const f64) f64 {
    var sum: f64 = 0;
    for (one, other) |a, b| sum += a * b;
    return sum;
}
