//! A circuit linearised at its point of rest where nodes hang on capacitors alone, or coils close a loop: `G`, `C` and the point of one lane in; the factor of
//! the matrix that a slow change moves by out, and what an answer on it means. `G` has none, for the currents of such an island sum to nothing
//! whatever its volts, and the volts of such a loop whatever its current. As the point itself is found (`charged.zig`), the island's charge or the loop's flux stands
//! in the place of one of its rows: a source that is moved slowly moves the island by its capacitors, and what does not feel the island as if it were not there.
//! Cites: docs/DECISIONS.md C19, C20 and C23.
//!
//! Contents:
//! - `pub const Resting = struct`: the factor.
//!     - `pub fn init(resting: *Resting, gpa: Allocator, context: anytype, linearized: anytype, lane: usize, with_loops: bool) Allocator.Error!bool`
//!     - `pub fn deinit(resting: *Resting, gpa: Allocator) void`
//!     - `pub fn solve(resting: *Resting, context: anytype, x: []f64) void`, `pub fn solveTransposed(resting: *Resting, context: anytype, x: []f64) void`
//!     - `pub fn charges(resting: Resting, adjoint: []f64, held: []f64) bool`
//!     - `pub fn isShort(resting: Resting, context: anytype, x: []const f64) bool`
//!     - `pub fn takesCurrent(resting: Resting, into: core.UnknownId, out_of: core.UnknownId) bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const sparse_lu = @import("sparse_lu");
const adrift = @import("adrift.zig");
const charged = @import("charged.zig");
const laneIndex = core.lanes.laneIndex;
const none = charged.none;

/// The factor of one lane's resting circuit with its islands' charges.
pub const Resting = struct {
    /// Holds `closed`, `island_of` and `scale`.
    arena: std.heap.ArenaAllocator,
    closed: charged.Closed,
    island_of: []u32,
    /// Per replaced row the capacitance it was divided by.
    scale: []const f64,
    /// `G` as it was given, and room for a value a row.
    siemens: []const f64,
    sums: []f64,
    symbolic: sparse_lu.Symbolic,
    /// Borrows `symbolic`.
    numeric: sparse_lu.Numeric,

    /// Makes that of lane `lane` of `linearized` (`small_signal.Linearized`, evaluated) in its place, `with_loops` where the lane's point needed them (its
    /// `Record.loop`). False, with nothing to free, where no node is afloat and no loop is there, where something from outside feeds an island, whose level then never rests, or where the matrix is singular all the same.
    pub fn init(resting: *Resting, gpa: Allocator, context: anytype, linearized: anytype, lane: usize, with_loops: bool) Allocator.Error!bool {
        const system = context.system;
        const n: usize = system.unknown_count;
        const g = system.conductance.pattern;
        const c = system.capacitance.pattern;
        const lanes = linearized.lane_count;
        resting.arena = .init(gpa);
        var made = false;
        defer if (!made) resting.arena.deinit();
        const arena = resting.arena.allocator();
        const x = try arena.alloc(f64, n + 1);
        const siemens = try arena.alloc(f64, g.slotCount());
        const farads = try arena.alloc(f64, c.slotCount());
        for ([_][]f64{ x, siemens, farads }, [_][]const f64{ linearized.x, linearized.conductance(), linearized.capacitance() }) |own, plane| {
            for (own, 0..) |*value, at| value.* = plane[laneIndex(at, lane, lanes)];
        }
        const islands = try adrift.islandsOf(gpa, context.circuit, system.voltage, context.pool, context.site, x);
        defer gpa.free(islands);
        resting.island_of = try arena.dupe(u32, islands);
        if (system.summed) |*rows| {
            // The sum of an island that is one of its wires stands in a row already, and its charge with it.
            rows.judge(system, &linearized.planes);
            @memset(resting.island_of, none);
            @memset(islands, none);
            for (rows.wires.list, 0..) |wire, index| if (!rows.isHeld(&linearized.planes, index)) {
                islands[wire.row] = wire.row;
                for (rows.wires.order[wire.first..][0..wire.count]) |node| resting.island_of[node] = wire.row;
            };
        }
        const loops = if (with_loops) try @import("loops.zig").of(arena, context.circuit, true) else &.{};
        if (loops.len == 0 and std.mem.allEqual(u32, islands, none) or try isFed(arena, g, siemens, islands)) return false;
        const scale = try arena.alloc(f64, n);
        resting.closed = try .init(arena, g, c, siemens, islands, loops, scale);
        const values = try arena.alloc(f64, resting.closed.pattern.slotCount());
        resting.closed.fill(siemens, farads, scale, values);
        resting.scale = scale;
        resting.siemens = siemens;
        resting.sums = try arena.alloc(f64, n);
        resting.symbolic = sparse_lu.Symbolic.init(gpa, resting.closed.pattern, .minimum_degree) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.StructurallySingular => return false,
        };
        defer if (!made) resting.symbolic.deinit(gpa);
        resting.numeric = try .init(gpa, 1);
        defer if (!made) resting.numeric.deinit(gpa);
        _ = try sparse_lu.factor(&resting.symbolic, &resting.numeric, values, .of(context.accuracy), gpa, context.pool, context.width);
        made = !resting.numeric.singular[0];
        return made;
    }

    /// Frees what `init` allocated, with the same `gpa`.
    pub fn deinit(resting: *Resting, gpa: Allocator) void {
        resting.numeric.deinit(gpa);
        resting.symbolic.deinit(gpa);
        resting.arena.deinit();
        resting.* = undefined;
    }

    /// Solves for the response to `x`, one value an unknown, in place. Asserts that no island's row is asked anything.
    pub fn solve(resting: *Resting, context: anytype, x: []f64) void {
        if (std.debug.runtime_safety) for (resting.closed.replaced, x) |is, value| assert(!is or value == 0);
        sparse_lu.solve(&resting.numeric, x, context.pool, context.width);
    }

    /// Solves the transposed system in place: an entry of a replaced row is then by the island's charge over its capacitance.
    pub fn solveTransposed(resting: *Resting, context: anytype, x: []f64) void {
        sparse_lu.solveTransposed(&resting.numeric, x, context.pool, context.width);
    }

    /// Takes the entries of `adjoint` that are by a charge, or a flux, out of it and into `held`, a value a row of the island by the coulomb there: `adjoint` is by
    /// currents alone then, into any row that takes one. Whether there is any. Where wires are summed (`System.summed`) both are still by those rows.
    pub fn charges(resting: Resting, adjoint: []f64, held: []f64) bool {
        assert(adjoint.len == resting.island_of.len and held.len == adjoint.len);
        @memset(held, 0);
        for (resting.closed.kept) |one| held[one.row] += one.of(adjoint[one.into] / resting.scale[one.into]);
        const any = for (held) |by| {
            if (by != 0) break true;
        } else false;
        for (adjoint, resting.closed.replaced) |*entry, is| if (is) {
            entry.* = 0;
        };
        return any;
    }

    /// Whether the response `x` to one volt or one ampere leaves volts across a coil that closes a loop: what goes round then grows without end.
    pub fn isShort(resting: Resting, context: anytype, x: []const f64) bool {
        const g = context.system.conductance.pattern;
        @memset(resting.sums, 0);
        for (x, g.column_starts[0..x.len], g.column_starts[1..]) |value, first, end| {
            for (g.row_of[first..end], resting.siemens[first..end]) |row, siemens| resting.sums[row.index()] += siemens * value;
        }
        return for (resting.closed.replaced, resting.island_of, resting.sums) |is, island, volts| {
            if (is and island == none and @abs(volts) > 1e-9) break true;
        } else false;
    }

    /// Whether a current that lasts can go into the node `into` and out of `out_of`, `.none` for ground: not into an island and out of elsewhere.
    pub fn takesCurrent(resting: Resting, into: core.UnknownId, out_of: core.UnknownId) bool {
        const own = resting.island_of[into.index()];
        return own == if (out_of == .none) none else resting.island_of[out_of.index()];
    }

    /// Whether an island's rows read a node outside it: what comes in from there never ends.
    fn isFed(arena: Allocator, g: core.pattern.Pattern, siemens: []const f64, island_of: []const u32) Allocator.Error!bool {
        // An island's own conductances, beside which a last digit from outside is none.
        const sizes = try arena.alloc(f64, island_of.len);
        @memset(sizes, 0);
        for ([_]bool{ true, false }) |own| for (island_of, 0..) |of_column, column| for (g.column_starts[column]..g.column_starts[column + 1]) |slot| {
            const island = island_of[g.row_of[slot].index()];
            if (island == none or (of_column == island) != own) continue;
            if (own) sizes[island] = @max(sizes[island], @abs(siemens[slot])) else if (@abs(siemens[slot]) > 1e-9 * sizes[island]) return true;
        };
        return false;
    }
};
