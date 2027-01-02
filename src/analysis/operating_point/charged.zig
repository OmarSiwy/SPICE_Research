//! The point of rest of a circuit with islands, nodes that only capacitors hold, without time: its resting equations and the charge that
//! each island had in; the volts where all of them hold out. The currents of an island's nodes sum to nothing whatever its volts, so one of its rows
//! says nothing that the others do not. In its place stands that the island's charge is what it was, over the row's largest capacitance, which leaves
//! as good a matrix as the resting circuit's: a step in time has the charge beside the currents by C / h, and of an island with a resistor
//! inside nothing is left of it as h grows. What the row had said is asked at the end: a current that a source drives into an island has no point.
//! A loop of coils and sources (`loops.zig`) is the same the other way round: its volts sum to nothing whatever its current, and in the place of the row of
//! the coil that closes it stands that its flux is what it was before the sources came on, none; volts that a source leaves across it have no point.
//! Cites: Nagel 1975 section 2.3.1 (a node needs a DC path to ground); docs/DECISIONS.md C13, C19, C23.
//!
//! Contents:
//! - `pub const none`: an unknown of no island.
//! - `pub const Verdict = enum`: what became of it.
//! - `pub const Kept = struct`: a row whose charge, or flux, stands in the place of another.
//! - `pub fn rest(comptime T: type, gpa: Allocator, context: anytype, own: Own(T), islands: Islands, charge: []const f64, x: []f64) Allocator.Error!Verdict`
//! - `pub const Closed = struct`: the matrix with the charge in it, which a small signal at rest is solved on too (`resting.zig`).
//!     - `pub fn init(arena: Allocator, g: Pattern, c: Pattern, siemens: []const f64, island_of: []const u32, loops: []const Kept, scratch: []f64) Allocator.Error!Closed`
//!     - `pub fn fill(closed: Closed, siemens: []const f64, farads: []const f64, scale: []f64, values: []f64) void`
//! - `pub fn Own(comptime T: type) type`: the system, the stage and the planes it is solved on.
//! - `pub fn endAtRounding(comptime T: type, gpa: Allocator, context: anytype, own: Own(T), state: *newton.State, x: []const f64, step: ?T.Companion, magnitude: []f64) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const assembly = @import("assembly");
const newton = @import("nonlinear").newton;
const sparse_lu = @import("sparse_lu");
const knownOf = @import("adrift.zig").knownOf;
const Islands = @import("late.zig").Islands;

/// An unknown of no island.
pub const none = std.math.maxInt(u32);

/// What became of the search: a point; none here, for the matrix is singular, Newton does not end or a current goes into an island; or no answer,
/// for the rows of what was given for an island do not sum to nothing.
pub const Verdict = enum { rests, nowhere, unsure };

/// Row `row`, of an island or of a coil or a source on the way round a loop, whose charge or flux counts in the place of row `into`: with the other sign where
/// the loop goes through it from its minus to its plus.
pub const Kept = struct {
    row: u32,
    into: u32,
    is_against: bool = false,

    /// What it adds of `amount`.
    pub fn of(kept: Kept, amount: f64) f64 {
        return if (kept.is_against) -amount else amount;
    }
};

/// `G` with each island's charge and each loop's flux in the place of one of its rows: the pattern, and where each entry of `G` and of `C` goes.
pub const Closed = struct {
    /// What slot `slot` of `C` is for row `kept.into`.
    const Term = struct { slot: u32, kept: Kept };

    /// Per island, by its number, the row that is replaced; `none` elsewhere.
    row_of_island: []const u32,
    replaced: []const bool,
    /// The rows of the islands, ascending, then those of the loops.
    kept: []const Kept,
    pattern: core.pattern.Pattern,
    /// Per slot of `G`, then per term, the slot it is summed into, or `none`.
    slots: []const u32,
    terms: []const Term,

    /// For the islands of `island_of` and the `loops` in a system of patterns `g` and `c`. The row of an island that gives way is the one with the largest
    /// conductance to itself, for what is said of its node is said by the others, and of a row beside a far larger one only a last digit is left; that of a
    /// loop is its closing coil's. Lives in `arena`; `scratch` is a value an unknown.
    pub fn init(arena: Allocator, g: core.pattern.Pattern, c: core.pattern.Pattern, siemens: []const f64, island_of: []const u32, loops: []const Kept, scratch: []f64) Allocator.Error!Closed {
        const n = island_of.len;
        const row_of_island = try arena.alloc(u32, n);
        @memset(row_of_island, none);
        @memset(scratch, -1);
        for (island_of, 0..) |island, row| if (island != none) {
            const diagonal = for (g.column_starts[row]..g.column_starts[row + 1]) |slot| {
                if (g.row_of[slot].index() == row) break @abs(siemens[slot]);
            } else 0;
            if (diagonal > scratch[island]) scratch[island], row_of_island[island] = .{ diagonal, @intCast(row) };
        };
        var kept: std.ArrayList(Kept) = .empty;
        for (island_of, 0..) |island, row| if (island != none) try kept.append(arena, .{ .row = @intCast(row), .into = row_of_island[island] });
        try kept.appendSlice(arena, loops);
        const replaced = try arena.alloc(bool, n);
        @memset(replaced, false);
        for (kept.items) |one| replaced[one.into] = true;

        // The matrix: `G` but for the replaced rows, and there `C` of all rows that are kept in them; those of one row as a list.
        const first_of = try arena.alloc(u32, n);
        @memset(first_of, none);
        const next_of = try arena.alloc(u32, kept.items.len);
        for (kept.items, next_of, 0..) |one, *next, at| next.*, first_of[one.row] = .{ first_of[one.row], @intCast(at) };
        var terms: std.ArrayList(Term) = .empty;
        var rows: [2]std.ArrayList(core.UnknownId) = @splat(.empty);
        var columns: [2]std.ArrayList(core.UnknownId) = @splat(.empty);
        for (0..n) |column| {
            for (g.row_of[g.column_starts[column]..g.column_starts[column + 1]]) |row| {
                try rows[0].append(arena, if (replaced[row.index()]) .none else row);
                try columns[0].append(arena, .from(@intCast(column)));
            }
            for (c.column_starts[column]..c.column_starts[column + 1]) |slot| {
                var at = first_of[c.row_of[slot].index()];
                while (at != none) : (at = next_of[at]) {
                    try terms.append(arena, .{ .slot = @intCast(slot), .kept = kept.items[at] });
                    try rows[1].append(arena, .from(kept.items[at].into));
                    try columns[1].append(arena, .from(@intCast(column)));
                }
            }
        }
        const located = try core.pattern.locate(arena, arena, @intCast(n), .{ .{ .rows = rows[0].items, .columns = columns[0].items }, .{ .rows = rows[1].items, .columns = columns[1].items } });
        return .{ .row_of_island = row_of_island, .replaced = replaced, .kept = kept.items, .pattern = located.pattern, .slots = located.slots, .terms = terms.items };
    }

    /// The matrix of `siemens` and `farads` into `values`, a replaced row over its largest capacitance, which `scale` then has. An island without any
    /// has a row of zeros.
    pub fn fill(closed: Closed, siemens: []const f64, farads: []const f64, scale: []f64, values: []f64) void {
        const conductances = closed.slots.len - closed.terms.len;
        assert(values.len == closed.pattern.slotCount());
        @memset(scale, 0);
        for (closed.terms) |term| scale[term.kept.into] = @max(scale[term.kept.into], @abs(farads[term.slot]));
        @memset(values, 0);
        for (closed.slots[0..conductances], siemens[0..conductances]) |slot, value| if (slot != none) {
            values[slot] += value;
        };
        for (closed.slots[conductances..], closed.terms) |slot, term| if (farads[term.slot] != 0) {
            values[slot] += term.kept.of(farads[term.slot]) / scale[term.kept.into];
        };
    }

    /// Adds `amounts`, a charge or a flux a row, into the replaced rows of `out`, `sign` times.
    pub fn sum(closed: Closed, amounts: []const f64, sign: f64, out: []f64) void {
        for (closed.kept) |one| out[one.into] += sign * one.of(amounts[one.row]);
    }
};

/// What is known before any solve: the unknowns whose volts ideal sources give (`adrift.knownOf`), and the slopes of the linear devices.
const Given = struct { known: []const bool, linear: []const f64 };

/// The system, the stage and the planes a circuit is solved on: one lane, its sources stamped, its step-size batches evaluated.
pub fn Own(comptime T: type) type {
    return struct { layout: assembly.Layout, system: *const T.System, stage: *assembly.Stage, planes: *T.Planes };
}

/// Solves for the point at rest nearest to `x` (the unknowns, then ground) that leaves every island its charge and every loop without a flux, the nodes that
/// `islands` holds at their volts: `charge` is every row's charge, summed over an island's. `x` holds it where it `rests` and is as it was elsewhere.
/// Errors: `OutOfMemory`. Asserts one lane and the sizes.
pub fn rest(comptime T: type, gpa: Allocator, context: anytype, own: Own(T), islands: Islands, charge: []const f64, x: []f64) Allocator.Error!Verdict {
    const system = own.system;
    const planes = own.planes;
    const n: usize = system.unknown_count;
    assert(own.stage.lane_count == 1);
    assert(islands.of.len == n and charge.len == n and x.len == n + 1);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const room = try arena.alloc(f64, 6 * n + 1);
    const step = room[0..n];
    const now = room[n..][0..n];
    const scale = room[2 * n ..][0..n];
    const wanted = room[3 * n ..][0..n];
    const next = room[4 * n ..][0 .. n + 1];
    const zero = room[5 * n + 1 ..];
    @memcpy(next, x);
    @memset(zero, 0);
    @memset(wanted, 0);
    assembly.seedLimits(context.circuit, own.layout, own.stage, next, context.pool);
    assembly.linearize(.iteration, context.circuit, own.layout, own.stage, next, context.pool, context.width, context.site);
    T.assemble(system, own.stage.*, planes, next[0..n], context.pool, context.width, context.site);
    const island_of = try arena.dupe(u32, islands.of);
    const given: Given = .{ .known = try knownOf(arena, context.circuit), .linear = planes.conductance_step };
    if (!areIslands(system.conductance.pattern, planes.jacobian, given, island_of, next, context.accuracy.abstol, step, scale, try arena.alloc(bool, n))) return .unsure;

    const closed: Closed = try .init(arena, system.conductance.pattern, system.capacitance.pattern, planes.jacobian, island_of, islands.loops, scale);
    const row_of_island = closed.row_of_island;
    const replaced = closed.replaced;
    const values = try arena.alloc(f64, closed.pattern.slotCount());
    var symbolic = sparse_lu.Symbolic.init(gpa, closed.pattern, .minimum_degree) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.StructurallySingular => return .nowhere,
    };
    defer symbolic.deinit(gpa);
    var numeric: sparse_lu.Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    var state: newton.State = try .init(gpa, 1, context.accuracy.itl1);
    defer state.deinit(gpa);

    for (island_of, charge) |island, q| if (island != none) {
        wanted[row_of_island[island]] += q;
    };
    // One step ends a linear circuit; a source's current that is the rounding of far larger ones would never stand still.
    var options: newton.Options = if (context.circuit.isLinear()) .linear else .of(context.accuracy);
    if (!context.circuit.isLinear()) options.keeps_last_step = false;
    while (state.running()) {
        assembly.linearize(.iteration, context.circuit, own.layout, own.stage, next, context.pool, context.width, context.site);
        T.assemble(system, own.stage.*, planes, next[0..n], context.pool, context.width, context.site);
        for (islands.held) |anchor| anchor.load(system.conductance.pattern, null, .{ .lane_count = 1, .jacobian = planes.jacobian, .residual = planes.residual, .x = next[0..n], .volts = &.{} }, 1);
        T.capacitance(system, own.stage, planes, context.pool, context.width);
        T.charges(system, own.stage, planes, next[0..n], now, context.pool, context.width);

        closed.fill(planes.jacobian, planes.capacitance, scale, values);
        for (step, planes.residual, replaced, wanted) |*right, residual, is, q| right.* = if (is) q else -residual;
        closed.sum(now, -1, step);
        for (step, replaced, scale) |*right, is, farads| if (is) {
            right.* /= farads;
        };
        _ = try sparse_lu.factor(&symbolic, &numeric, values, .of(context.accuracy), gpa, context.pool, context.width);
        state.fail(numeric.singular);
        sparse_lu.solve(&numeric, step, context.pool, context.width);
        assembly.limitedLanes(context.circuit, own.layout, own.stage, state.limited);
        try endAtRounding(T, gpa, context, own, &state, next, null, now);
        newton.accept(&state, next[0..n], step, system.voltage, options, context.pool, context.width);
    }
    if (state.verdicts[0] != .converged) return .nowhere;

    // What the replaced rows had said: nothing goes into an island, and no volts are left across a coil. What an island's own volts drive is left out, for that
    // cancels to the last digit only.
    @memset(scale, 0);
    @memset(step, 0);
    const g = system.conductance.pattern;
    for (0..n) |column| for (g.column_starts[column]..g.column_starts[column + 1]) |slot| {
        const row = g.row_of[slot].index();
        const island = island_of[row];
        if (if (island == none) !replaced[row] else island == island_of[column]) continue;
        const amount = planes.conductance_step[slot] * next[column];
        const into = if (island == none) row else row_of_island[island];
        step[into] += amount;
        scale[into] += @abs(amount);
    };
    T.assemble(system, own.stage.*, planes, zero, context.pool, context.width, context.site);
    for (island_of, planes.residual) |island, amperes| if (island != none) {
        step[row_of_island[island]] += amperes;
        scale[row_of_island[island]] += @abs(amperes);
    };
    for (step, scale, replaced, system.voltage) |net, sizes, is, is_voltage| {
        const floor = if (is_voltage) context.accuracy.abstol else context.accuracy.vntol;
        if (is and !(@abs(net) <= floor + 1e-12 * sizes)) return .nowhere;
    }
    @memcpy(x, next);
    return .rests;
}

/// Asked of the lone lane of `state` between its solve at `x` and `newton.accept`: in the last iteration but one keeps what its devices give, and in the last
/// accepts it where they stand as foretold and it is left with rounding alone (DECISIONS SC18), which beside a micro-ohm never stands still. `step` is the
/// step in time that is solved, null at rest; `magnitude` is scratch, one value an unknown. Errors: `OutOfMemory`.
pub fn endAtRounding(comptime T: type, gpa: Allocator, context: anytype, own: Own(T), state: *newton.State, x: []const f64, step: ?T.Companion, magnitude: []f64) Allocator.Error!void {
    const left = state.limits[0] - state.iterations[0];
    if (left == 2) try own.stage.foretold.keep(gpa, own.stage, x);
    if (left != 1 or state.verdicts[0] != .active or state.limited[0]) return;
    if (!own.stage.foretold.holds(context.circuit, own.layout, own.stage, x, own.system.voltage, context.accuracy, 0)) return;
    const farthest = try gpa.alloc(f64, magnitude.len);
    defer gpa.free(farthest);
    if (!T.isRounding(own.system, context.circuit, own.layout, own.planes, own.stage.padded(), x[0..own.system.unknown_count], step, context.accuracy.vntol, 0, .{ magnitude, farthest })) return;
    state.verdicts[0] = .converged;
    state.iterations[0] += 1;
}

// ---- private ----

/// Whether the rows of each island sum to nothing in every column of its own, beside their own sizes or as a current at `x`. One that something outside
/// feeds, a branch's current or a source that reads a voltage, is an island only if nobody feels its level either: else each of its rows says something,
/// and it is struck out of `island_of`. What a linear device makes of `given` volts is a known current and says nothing of a level: `rest` asks it at the end.
fn areIslands(g: core.pattern.Pattern, siemens: []const f64, given: Given, island_of: []u32, x: []const f64, abstol: f64, sums: []f64, sizes: []f64, fed: []bool) bool {
    @memset(sums, 0);
    @memset(sizes, 0);
    @memset(fed, false);
    for (island_of, 0..) |of_column, column| {
        const first = g.column_starts[column];
        const end = g.column_starts[column + 1];
        for (g.row_of[first..end], siemens[first..end], given.linear[first..end]) |row, all, linear| if (island_of[row.index()] != none) {
            const value = if (given.known[column]) all - linear else all;
            sums[island_of[row.index()]] += value;
            sizes[island_of[row.index()]] += @abs(value);
        };
        for (g.row_of[first..end]) |row| if (island_of[row.index()] != none) {
            const island = island_of[row.index()];
            const left = @abs(sums[island]);
            if (!(left <= 1e-9 * sizes[island] or left * @max(1, @abs(x[column])) <= abstol)) {
                if (of_column == island) return false;
                fed[island] = true;
            }
            sums[island] = 0;
            sizes[island] = 0;
        };
    }
    for (fed, 0..) |is_fed, island| if (is_fed) {
        // Who feels its level: the columns of its nodes together, row by row.
        for (island_of, 0..) |own, column| if (own == island) for (g.column_starts[column]..g.column_starts[column + 1]) |slot| {
            sums[g.row_of[slot].index()] += siemens[slot];
            sizes[g.row_of[slot].index()] += @abs(siemens[slot]);
        };
        const felt = for (sums, sizes) |sum, size| {
            if (!(@abs(sum) <= 1e-9 * size)) break true;
        } else false;
        if (felt) for (island_of) |*own| {
            if (own.* == island) own.* = none;
        };
        @memset(sums, 0);
        @memset(sizes, 0);
    };
    return true;
}
