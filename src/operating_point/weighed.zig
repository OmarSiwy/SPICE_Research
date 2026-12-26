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
//! - `pub fn level(gpa: Allocator, context: anytype, alone: anytype, wires: *Wires, found: bool) Allocator.Error!Verdict`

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
const Circuit = core.circuit.Circuit;

/// What became of the point: every wire stands where it was, or some level moved and the rest with it, or no level closes the balance of one.
pub const Verdict = enum { stands, moved, lost };

/// How often the wires are weighed: Newton on their levels doubles its digits a time, a junction that must first open takes some.
const rounds_max = 40;
/// After how many rounds a point that was found must have come half the way.
const creeping_max = 6;
/// How much more than all of a step must come back before the last one says anything.
const back_least = 1e-3;
/// Of more wires at once each is weighed by its own slope alone.
const dense_max = 200;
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
    abstol: f64,
    /// The devices at the point, and where no source has come on yet.
    stage: assembly.Stage,
    rest: assembly.Stage,
    wires: *const Wires,

    fn init(arena: Allocator, context: anytype, alone: anytype, wires: *const Wires) Allocator.Error!Weigher {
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
            .wires = wires,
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
        // The step that was taken last: none yet.
        const last = try arena.alloc(f64, count);
        @memset(last, 0);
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
            if (found and round >= creeping_max and size > 0.5 * opening) break;
            moved = true;
            // What a level does to itself through what it drives is in no wire's own slopes. Where the steps turn back or grow, the last one says how much of it
            // comes back (Broyden 1965; for one wire a secant). Steps that creep the same way are a junction that opens, and are left as they are.
            const back = dot(last, steps) / dot(last, last);
            if (back < 0 or back > 1 + back_least) for (steps) |*step| {
                step.* /= 1 - back;
            };
            @memcpy(last, steps);
            for (alone.x[0..n], wires.of[0..n], context.system.voltage) |*volts, group, is_voltage| {
                if (group != none and is_voltage) volts.* += steps[group];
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
    fn weigh(weigher: *Weigher, x: []const f64, steps: []f64, by: By) Allocator.Error!bool {
        const count = steps.len;
        const wide = if (count <= dense_max) count else 1;
        const amperes = try weigher.arena.alloc(f64, count);
        const slopes = try weigher.arena.alloc(f64, count * wide);
        const coulombs = try weigher.arena.alloc(f64, count);
        const farads = try weigher.arena.alloc(f64, count * wide);
        for ([_][]f64{ amperes, slopes, coulombs, farads }) |plane| @memset(plane, 0);
        const current: Sum = .{ .of = weigher.wires.of, .x = x, .total = amperes, .slopes = slopes, .wide = wide };
        const charge: Sum = .{ .of = weigher.wires.of, .x = x, .total = coulombs, .slopes = farads, .wide = wide };
        const n: u32 = weigher.circuit.unknown_count;
        const circuit = weigher.circuit;
        for (circuit.resistors.a, circuit.resistors.b, circuit.resistors.siemens) |a, b, siemens| current.pass(unknownOf(a, n), unknownOf(b, n), siemens);
        for (circuit.coupling_capacitors.a, circuit.coupling_capacitors.b, circuit.coupling_capacitors.farads) |a, b, value| charge.pass(unknownOf(a, n), unknownOf(b, n), value);
        for (circuit.grounded_capacitors.node, circuit.grounded_capacitors.farads) |a, value| charge.pass(unknownOf(a, n), n, value);
        for (0..circuit.batches.len) |index| weigher.devices(index, current, charge, by);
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
    fn devices(weigher: *Weigher, index: usize, current: Sum, charge: Sum, by: By) void {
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

/// Moves every wire of the one lane of `alone` that next to nothing holds to its own level, the rest of the circuit following. `alone.x` is a point that
/// was `found`; where none was, or that one comes to no rest, the climb is made once more with every such wire held by 1 S at one of its nodes, first where
/// the slopes at rest would have it, then at 0 V, and they are let go from there. `alone.x` is as it was where the verdict is not `moved`. Errors: `OutOfMemory`. Asserts a lane that does not run.
pub fn level(gpa: Allocator, context: anytype, alone: anytype, wires: *Wires, found: bool) Allocator.Error!Verdict {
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
        if (try wires.find(weigher.stage.cells, 0, 1) == 0) return .stands;
        const verdict = try weigher.letGo(gpa, context, alone, true);
        if (verdict != .lost) return verdict;
    }
    // The wires stay the ones of the start: one that is held at a wrong level may have its diode open.
    const count = try wires.find(weigher.rest.cells, 0, 1);
    if (count == 0) return .lost;
    const volts = try arena.alloc(f64, count);
    for ([_]bool{ true, false }) |guessed| {
        @memset(volts, 0);
        if (guessed) {
            // Where the devices as they are without any volts would have it between its neighbours: an open junction there pushes it nowhere.
            @memcpy(alone.x, before);
            for (alone.x, wires.of) |*value, wire| if (wire != none) {
                value.* = 0;
            };
            if (!try weigher.weigh(alone.x, volts, .at_rest)) continue;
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
        if (try weigher.letGo(gpa, context, alone, false) == .moved) return .moved;
    }
    @memcpy(alone.x, before);
    return .lost;
}

// ---- private ----

fn dot(one: []const f64, other: []const f64) f64 {
    var sum: f64 = 0;
    for (one, other) |a, b| sum += a * b;
    return sum;
}
