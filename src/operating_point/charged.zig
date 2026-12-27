//! The point of rest of a circuit with islands, nodes that only capacitors hold, without time: its resting equations and the charge that
//! each island had in; the volts where all of them hold out. The currents of an island's nodes sum to nothing whatever its volts, so one of its rows
//! says nothing that the others do not. In its place stands that the island's charge is what it was, over the row's largest capacitance, which leaves
//! as good a matrix as the resting circuit's: a step in time has the charge beside the currents by C / h, and of an island with a resistor
//! inside nothing is left of it as h grows. What the row had said is asked at the end: a current that a source drives into an island has no point.
//! Cites: Nagel 1975 section 2.3.1 (a node needs a DC path to ground); docs/DECISIONS.md C13, C19.
//!
//! Contents:
//! - `pub const none`: an unknown of no island.
//! - `pub const Verdict = enum`: what became of it.
//! - `pub fn rest(comptime T: type, gpa: Allocator, context: anytype, own: Own(T), islands: []const u32, charge: []const f64, x: []f64) Allocator.Error!Verdict`
//! - `pub const Closed = struct`: the matrix with the charge in it, which a small signal at rest is solved on too (`resting.zig`).
//!     - `pub fn init(arena: Allocator, g: Pattern, c: Pattern, siemens: []const f64, island_of: []const u32, scratch: []f64) Allocator.Error!Closed`
//!     - `pub fn fill(closed: Closed, siemens: []const f64, farads: []const f64, scale: []f64, values: []f64) void`
//! - `pub fn Own(comptime T: type) type`: the system, the stage and the planes it is solved on.
//! - `pub fn endAtRounding(comptime T: type, gpa: Allocator, context: anytype, own: Own(T), state: *newton.State, x: []const f64, step: ?T.Companion, magnitude: []f64) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const assembly = @import("assembly");
const newton = @import("solver").nonlinear.newton;
const sparse_lu = @import("solver").linear.sparse_lu;
const knownOf = @import("adrift.zig").knownOf;

/// An unknown of no island.
pub const none = std.math.maxInt(u32);

/// What became of the search: a point; none here, for the matrix is singular, Newton does not end or a current goes into an island; or no answer,
/// for the rows of what was given for an island do not sum to nothing.
pub const Verdict = enum { rests, nowhere, unsure };

/// `G` with each island's charge in the place of one of its rows: the pattern, and where each entry of `G` and of `C` goes.
pub const Closed = struct {
    /// Per island, by its number, the row that is replaced; `none` elsewhere.
    row_of_island: []const u32,
    replaced: []const bool,
    pattern: core.pattern.Pattern,
    /// Per slot of `G`, then of `C`, the slot it is summed into, or `none`.
    slots: []const u32,
    /// Per slot of `C` the row it is summed into, or `none`.
    charged_rows: []const core.UnknownId,

    /// For the islands of `island_of` in a system of patterns `g` and `c`. The row that gives way is the one with the largest conductance to itself, for
    /// what is said of its node is said by the others, and of a row beside a far larger one only a last digit is left. Lives in `arena`; `scratch` is a value an unknown.
    pub fn init(arena: Allocator, g: core.pattern.Pattern, c: core.pattern.Pattern, siemens: []const f64, island_of: []const u32, scratch: []f64) Allocator.Error!Closed {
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
        const replaced = try arena.alloc(bool, n);
        for (replaced, island_of, 0..) |*is, island, row| is.* = island != none and row_of_island[island] == row;

        // The matrix: `G` but for the replaced rows, and there `C` of all rows of the island.
        const rows = [2][]core.UnknownId{ try arena.alloc(core.UnknownId, g.slotCount()), try arena.alloc(core.UnknownId, c.slotCount()) };
        const columns = [2][]core.UnknownId{ try arena.alloc(core.UnknownId, g.slotCount()), try arena.alloc(core.UnknownId, c.slotCount()) };
        for ([_]core.pattern.Pattern{ g, c }, rows, columns, 0..) |pattern, row_of, column_of, which| for (0..n) |column| {
            for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                const row = pattern.row_of[slot].index();
                const island = island_of[row];
                const stays = if (which == 0) !replaced[row] else island != none;
                row_of[slot] = if (!stays) .none else if (which == 0) .from(row) else .from(row_of_island[island]);
                column_of[slot] = .from(@intCast(column));
            }
        };
        const located = try core.pattern.locate(arena, arena, @intCast(n), .{ .{ .rows = rows[0], .columns = columns[0] }, .{ .rows = rows[1], .columns = columns[1] } });
        return .{ .row_of_island = row_of_island, .replaced = replaced, .pattern = located.pattern, .slots = located.slots, .charged_rows = rows[1] };
    }

    /// The matrix of `siemens` and `farads` into `values`, a replaced row over its largest capacitance, which `scale` then has. An island without any
    /// has a row of zeros.
    pub fn fill(closed: Closed, siemens: []const f64, farads: []const f64, scale: []f64, values: []f64) void {
        const conductances = closed.slots.len - closed.charged_rows.len;
        assert(values.len == closed.pattern.slotCount());
        @memset(scale, 0);
        for (closed.charged_rows, farads[0..closed.charged_rows.len]) |row, value| if (row != .none) {
            scale[row.index()] = @max(scale[row.index()], @abs(value));
        };
        @memset(values, 0);
        for (closed.slots[0..conductances], siemens[0..conductances]) |slot, value| if (slot != none) {
            values[slot] += value;
        };
        for (closed.slots[conductances..], farads[0..closed.charged_rows.len], closed.charged_rows) |slot, value, row| if (slot != none and value != 0) {
            values[slot] += value / scale[row.index()];
        };
    }
};

/// What is known before any solve: the unknowns whose volts ideal sources give (`adrift.knownOf`), and the slopes of the linear devices.
const Given = struct { known: []const bool, linear: []const f64 };

/// The system, the stage and the planes a circuit is solved on: one lane, its sources stamped, its step-size batches evaluated.
pub fn Own(comptime T: type) type {
    return struct { layout: assembly.Layout, system: *const T.System, stage: *assembly.Stage, planes: *T.Planes };
}

/// Solves for the point at rest nearest to `x` (the unknowns, then ground) that leaves every island its charge: `islands` names the island of each
/// unknown, `charge` is every row's charge, summed over an island's. `x` holds it where it `rests` and is as it was elsewhere.
/// Errors: `OutOfMemory`. Asserts one lane and the sizes.
pub fn rest(comptime T: type, gpa: Allocator, context: anytype, own: Own(T), islands: []const u32, charge: []const f64, x: []f64) Allocator.Error!Verdict {
    const system = own.system;
    const planes = own.planes;
    const n: usize = system.unknown_count;
    assert(own.stage.lane_count == 1);
    assert(islands.len == n and charge.len == n and x.len == n + 1);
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
    const island_of = try arena.dupe(u32, islands);
    const given: Given = .{ .known = try knownOf(arena, context.circuit), .linear = planes.conductance_step };
    if (!areIslands(system.conductance.pattern, planes.jacobian, given, island_of, next, context.accuracy.abstol, step, scale, try arena.alloc(bool, n))) return .unsure;

    const closed: Closed = try .init(arena, system.conductance.pattern, system.capacitance.pattern, planes.jacobian, island_of, scale);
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
        T.capacitance(system, own.stage, planes, context.pool, context.width);
        T.charges(system, own.stage, planes, next[0..n], now, context.pool, context.width);

        closed.fill(planes.jacobian, planes.capacitance, scale, values);
        for (step, planes.residual, replaced, wanted) |*right, residual, is, q| right.* = if (is) q else -residual;
        for (island_of, now) |island, q| if (island != none) {
            step[row_of_island[island]] -= q;
        };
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

    // What the replaced rows had said: nothing goes into an island. What its own volts drive is left out, for that cancels to the last digit only.
    @memset(scale, 0);
    @memset(step, 0);
    const g = system.conductance.pattern;
    for (0..n) |column| for (g.column_starts[column]..g.column_starts[column + 1]) |slot| {
        const island = island_of[g.row_of[slot].index()];
        if (island == none or island == island_of[column]) continue;
        const amperes = planes.conductance_step[slot] * next[column];
        step[row_of_island[island]] += amperes;
        scale[row_of_island[island]] += @abs(amperes);
    };
    T.assemble(system, own.stage.*, planes, zero, context.pool, context.width, context.site);
    for (island_of, planes.residual) |island, amperes| if (island != none) {
        step[row_of_island[island]] += amperes;
        scale[row_of_island[island]] += @abs(amperes);
    };
    for (step, scale, replaced) |net, sizes, is| if (is and !(@abs(net) <= context.accuracy.abstol + 1e-12 * sizes)) return .nowhere;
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
    if (!T.isRounding(own.system, own.planes, own.stage.padded(), x[0..own.system.unknown_count], step, context.accuracy.vntol, 0, magnitude)) return;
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
