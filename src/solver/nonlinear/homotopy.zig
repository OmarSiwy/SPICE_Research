//! The terms the continuation ladder and the nodesets load into one Newton
//! iteration's system: the Jacobian `J`, the residual `r`, the iterate and
//! every source's value per lane, with each lane's rung values, in; `J` and
//! `r` of the circuit as that lane's solve sees it out. A lane on a gmin rung
//! sees a conductance `g` from every node to ground (`J` gains `g` on the
//! node's diagonal, `r` gains `g x`: ngspice's `LoadGmin`, written on the
//! residual); a lane stepping its sources sees each at its share `s` (`r`
//! gains `(1 - s) V` on the source's branch row, whose offset holds `-V`);
//! a lane holding its nodesets sees a `1e10` siemens conductance from each
//! held node to a source at its nodeset value, at the share `s` too (ngspice's `cktload.c`). A
//! lane that loads nothing keeps its bytes. The work is per lane and per
//! node or source for the ladder's terms, and per nodeset for the holds,
//! whatever the circuit's size: no row is searched or cleared.
//! Cites: ngspice `spsmp.c` (`LoadGmin`), `cktload.c` (the nodeset hold,
//! `1.0e10`) and `cktop.c` (`CKTsrcFact` scales every independent source),
//! read at ngspice 45.2; ESpice `main` `src/solver/converger.zig` at 9578555
//! (`Force`, `GminStamp`: both written on the residual) (docs/PROVENANCE.md);
//! docs/DECISIONS.md C4 and C5.
//!
//! Contents:
//! - `pub const hold_siemens`: the conductance a nodeset is held with.
//! - `pub const Targets = struct`: the rows and slots the ladder's terms land on.
//!     - `pub fn init(gpa: Allocator, pattern: core.pattern.Pattern, entry_of: ?[]const u32, voltage: []const bool, source_rows: []const u32) Allocator.Error!Targets`
//!     - `pub fn deinit(targets: *Targets, gpa: Allocator) void`
//! - `pub const Holds = struct`: every lane's held nodesets, one array per field.
//!     - `pub fn init(gpa: Allocator, capacity: u32) Allocator.Error!Holds`
//!     - `pub fn deinit(holds: *Holds, gpa: Allocator) void`
//!     - `pub fn append(holds: *Holds, row: u32, slot: u32, lane: u32, volts: f64) void`
//!     - `pub fn alone(holds: Holds, gpa: Allocator, lane: usize) Allocator.Error!Holds`
//! - `pub const Planes = struct`: the planes one load writes and reads.
//! - `pub fn diagonalSlot(pattern: core.pattern.Pattern, row: u32) ?u32`
//! - `pub fn carriesCurrent(pattern: core.pattern.Pattern, voltage: []const bool, node: u32) bool`
//! - `pub fn load(targets: Targets, holds: Holds, ladder: *const Ladder, planes: Planes, pool: *exec.Pool, width: exec.Width) u64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const exec = @import("exec");
const groups = @import("../groups.zig");
const Ladder = @import("continuation.zig").Ladder;

/// The conductance a nodeset is held with, in siemens: ngspice's.
pub const hold_siemens = 1e10;

/// Where the ladder's terms land on one pattern: every node row that has a
/// diagonal slot, with that slot, and every source's branch row. A node
/// with no diagonal slot is held by a source's branch alone, so a diagonal
/// conductance there would change nothing a solve sees.
pub const Targets = struct {
    node_rows: []u32,
    node_slots: []u32,
    source_rows: []const u32,

    /// Finds the diagonal slot of every row `voltage` marks, in the plane
    /// the load writes: `pattern`'s own slots or, with `entry_of`, the
    /// entry it gives each (`linear.reduction`): a row without one, an inner node its device has solved for, is not loaded. `source_rows`
    /// is borrowed and must outlive the result. Caller owns the result and
    /// must `deinit` it with `gpa`.
    /// Asserts one flag per unknown of the pattern.
    pub fn init(gpa: Allocator, pattern: core.pattern.Pattern, entry_of: ?[]const u32, voltage: []const bool, source_rows: []const u32) Allocator.Error!Targets {
        assert(voltage.len == pattern.unknownCount());
        var count: u32 = 0;
        for (voltage, 0..) |is_voltage, row| count += @intFromBool(is_voltage and entryOf(pattern, entry_of, @intCast(row)) != null);
        const node_rows = try gpa.alloc(u32, count);
        errdefer gpa.free(node_rows);
        const node_slots = try gpa.alloc(u32, count);
        var next: u32 = 0;
        for (voltage, 0..) |is_voltage, row| {
            if (!is_voltage) continue;
            const entry = entryOf(pattern, entry_of, @intCast(row)) orelse continue;
            node_slots[next] = entry;
            node_rows[next] = @intCast(row);
            next += 1;
        }
        assert(next == count);
        return .{ .node_rows = node_rows, .node_slots = node_slots, .source_rows = source_rows };
    }

    /// Frees what `init` allocated with the same `gpa`.
    pub fn deinit(targets: *Targets, gpa: Allocator) void {
        gpa.free(targets.node_rows);
        gpa.free(targets.node_slots);
        targets.* = undefined;
    }
};

/// The nodesets every lane of a batch holds, one entry per held node: its
/// row, its diagonal slot, its lane and its value in volts.
pub const Holds = struct {
    rows: []u32,
    slots: []u32,
    lanes: []u32,
    volts: []f64,
    /// Entries appended so far; the arrays hold `capacity`.
    len: u32,

    /// Allocates room for `capacity` holds. Caller owns the result and
    /// must `deinit` it with `gpa`.
    pub fn init(gpa: Allocator, capacity: u32) Allocator.Error!Holds {
        const rows = try gpa.alloc(u32, capacity);
        errdefer gpa.free(rows);
        const slots = try gpa.alloc(u32, capacity);
        errdefer gpa.free(slots);
        const lanes = try gpa.alloc(u32, capacity);
        errdefer gpa.free(lanes);
        const volts = try gpa.alloc(f64, capacity);
        assert(volts.len == rows.len);
        return .{ .rows = rows, .slots = slots, .lanes = lanes, .volts = volts, .len = 0 };
    }

    /// Frees what `init` allocated with the same `gpa`.
    pub fn deinit(holds: *Holds, gpa: Allocator) void {
        gpa.free(holds.rows);
        gpa.free(holds.slots);
        gpa.free(holds.lanes);
        gpa.free(holds.volts);
        holds.* = undefined;
    }

    /// Adds a hold of `row`, whose diagonal is `slot`, at `volts` on `lane`.
    /// Asserts that a hold is left of the capacity and that `volts` is finite.
    pub fn append(holds: *Holds, row: u32, slot: u32, lane: u32, volts: f64) void {
        assert(holds.len < holds.rows.len);
        assert(std.math.isFinite(volts));
        holds.rows[holds.len] = row;
        holds.slots[holds.len] = slot;
        holds.lanes[holds.len] = lane;
        holds.volts[holds.len] = volts;
        holds.len += 1;
    }

    /// Those of `lane`, as a batch of that lane alone has them. Caller owns the result and must `deinit` it with `gpa`.
    pub fn alone(holds: Holds, gpa: Allocator, lane: usize) Allocator.Error!Holds {
        var own: Holds = try .init(gpa, holds.len);
        for (holds.rows[0..holds.len], holds.slots[0..holds.len], holds.lanes[0..holds.len], holds.volts[0..holds.len]) |row, slot, of, volts| {
            if (of == lane) own.append(row, slot, 0, volts);
        }
        return own;
    }
};

/// The planes of one load, each with the lanes of an entry adjacent:
/// `jacobian` over the pattern's slots and `residual` over its rows, which
/// it writes; the iterate `x` over the rows and `volts` over the sources,
/// which it reads.
pub const Planes = struct {
    lane_count: u32,
    jacobian: []f64,
    residual: []f64,
    x: []const f64,
    volts: []const f64,
};

/// The slot of the diagonal entry of `row` in `pattern`, or null when the
/// row has none: a node held by a source's branch alone. Costs a binary
/// search of one column.
/// Asserts that `row` is an unknown of the pattern.
pub fn diagonalSlot(pattern: core.pattern.Pattern, row: u32) ?u32 {
    assert(row < pattern.unknownCount());
    const first = pattern.column_starts[row];
    const column = pattern.row_of[first..pattern.column_starts[row + 1]];
    const found = std.sort.binarySearch(core.UnknownId, column, row, struct {
        fn order(wanted: u32, candidate: core.UnknownId) std.math.Order {
            return std.math.order(wanted, candidate.index());
        }
    }.order) orelse return null;
    assert(column[found].index() == row);
    return first + @as(u32, @intCast(found));
}

/// Whether a branch current whose own equation reads `node` flows into it:
/// a source sets its voltage, and a hold only moves that current (the
/// `currents` of ngspice's `ZeroNoncurRow`). Costs the entries of `node`'s
/// column and of those branches'. Asserts that `node` is an unknown of the pattern.
pub fn carriesCurrent(pattern: core.pattern.Pattern, voltage: []const bool, node: u32) bool {
    assert(node < pattern.unknownCount());
    for (pattern.row_of[pattern.column_starts[node]..pattern.column_starts[node + 1]]) |reader| {
        if (voltage[reader.index()]) continue;
        const branch = pattern.row_of[pattern.column_starts[reader.index()]..pattern.column_starts[reader.index() + 1]];
        if (std.mem.findScalar(core.UnknownId, branch, .from(node)) != null) return true;
    }
    return false;
}

/// Loads each lane's rung terms and held nodesets into `planes`. Returns
/// the entries written, counted per lane: two per node of a lane on a gmin
/// rung, one per source of a lane stepping its sources, two per held
/// nodeset. Allocates nothing.
/// Asserts that the planes, the targets and the ladder agree in size.
pub fn load(targets: Targets, holds: Holds, ladder: *const Ladder, planes: Planes, pool: *exec.Pool, width: exec.Width) u64 {
    const lanes = planes.lane_count;
    assert(ladder.lane_count == lanes);
    assert(planes.x.len == planes.residual.len);
    assert(planes.volts.len == targets.source_rows.len * lanes);
    const Context = struct { targets: Targets, ladder: *const Ladder, planes: Planes };
    const context: Context = .{ .targets = targets, .ladder = ladder, .planes = planes };
    groups.run(pool, width, lanes, &context, struct {
        fn group(comptime F: type, shared: *const Context, first: usize) void {
            const p = shared.planes;
            const count = p.lane_count;
            const g = F.load(shared.ladder.diagonal, first);
            const stepping = F.cmp(.neq, g, F.splat(0));
            // One branch per group of lanes: most groups load nothing.
            if (F.any(stepping)) for (shared.targets.node_rows, shared.targets.node_slots) |row, slot| {
                const at_slot = laneIndex(slot, first, count);
                const at_row = laneIndex(row, first, count);
                const jacobian = F.load(p.jacobian, at_slot);
                const residual = F.load(p.residual, at_row);
                F.store(p.jacobian, at_slot, F.select(stepping, jacobian + g, jacobian));
                F.store(p.residual, at_row, F.select(stepping, residual + g * F.load(p.x, at_row), residual));
            };
            const s = F.load(shared.ladder.scale, first);
            const scaled = F.cmp(.neq, s, F.splat(1));
            if (F.any(scaled)) for (shared.targets.source_rows, 0..) |row, source| {
                const at_row = laneIndex(row, first, count);
                const residual = F.load(p.residual, at_row);
                const share = (F.splat(1) - s) * F.load(p.volts, laneIndex(source, first, count));
                F.store(p.residual, at_row, F.select(scaled, residual + share, residual));
            };
        }
    }.group);
    var held: u64 = 0;
    for (holds.rows[0..holds.len], holds.slots[0..holds.len], holds.lanes[0..holds.len], holds.volts[0..holds.len]) |row, slot, lane, volts| {
        if (!ladder.held[lane]) continue;
        const at_row = laneIndex(row, lane, lanes);
        planes.jacobian[laneIndex(slot, lane, lanes)] += hold_siemens;
        planes.residual[at_row] += hold_siemens * (planes.x[at_row] - ladder.scale[lane] * volts);
        held += 1;
    }
    var stepping: u64 = 0;
    var scaled: u64 = 0;
    for (ladder.diagonal, ladder.scale) |g, s| {
        stepping += @intFromBool(g != 0);
        scaled += @intFromBool(s != 1);
    }
    return 2 * targets.node_rows.len * stepping + targets.source_rows.len * scaled + 2 * held;
}

// ---- private ----

/// The entry of row `row`'s diagonal: its slot, or what `entry_of` gives it; null where it has none.
fn entryOf(pattern: core.pattern.Pattern, entry_of: ?[]const u32, row: u32) ?u32 {
    const slot = diagonalSlot(pattern, row) orelse return null;
    const entry = if (entry_of) |entries| entries[slot] else slot;
    return if (entry == std.math.maxInt(u32)) null else entry;
}
