//! The tearing of one pattern, the symbolic part of N2 that the circuit
//! decides: a pattern, which unknowns are the mesh and which slots hold
//! coupling capacitors alone in; the cell block's pattern (the other
//! unknowns, those slots left out: each such capacitor lumped to ground at
//! both ends, its diagonals kept), the mesh block's pattern, the slot of
//! the full pattern behind each of their slots, and the bridge (the entries
//! in a mesh row and a cell column, the coupling the preconditioner keeps)
//! out. The entries in a cell row and a mesh column are dropped: the
//! preconditioner is block lower triangular, the cells first. Built once
//! per topology.
//! Cites: build brief 2.5 item 5 ("tear linear meshes into their own block
//! ... lump coupling capacitors into the cell-block factor") and 4.2; round
//! 4 `bigdesigns/lib.py` (`suite`, N2: `A_LL` with the coupling capacitors
//! lumped, `P_GG` on the mesh, `A_GL` between them; docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const Block = struct`: one block's pattern and the full pattern's slot behind each slot.
//!     - `pub fn pattern(block: Block) Pattern`
//! - `pub const Tearing = struct`: both blocks, the bridge, and each unknown's place.
//!     - `pub fn init(gpa: Allocator, full: Pattern, mesh: []const bool, lumped: []const bool) Allocator.Error!Tearing`
//!     - `pub fn deinit(tearing: *Tearing) void`
//! - `pub fn lumpedSlots(gpa: Allocator, circuit: *const Circuit, full: Pattern) Allocator.Error![]bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Pattern = core.pattern.Pattern;
const UnknownId = core.UnknownId;
const Circuit = core.circuit.Circuit;

/// One block of a tearing: its own pattern on its unknowns (numbered in
/// ascending order of the full pattern's) and, per slot, the full
/// pattern's slot it reads.
pub const Block = struct {
    /// The unknowns of the full pattern this block holds, ascending.
    unknowns: []const u32,
    column_starts: []const u32,
    row_of: []const UnknownId,
    /// Per slot of the block: the slot of the full pattern.
    slots: []const u32,

    /// The block's pattern, a view of its arrays.
    pub fn pattern(block: Block) Pattern {
        assert(block.column_starts.len == block.unknowns.len + 1);
        return .{ .column_starts = block.column_starts, .row_of = block.row_of };
    }
};

/// The two blocks of a torn pattern and the bridge between them. Every
/// slice lives in `arena`.
pub const Tearing = struct {
    arena: std.heap.ArenaAllocator,
    /// Per unknown of the full pattern: its index in its block.
    local: []const u32,
    /// Per unknown of the full pattern: whether it is in the mesh block.
    mesh_of: []const bool,
    cell: Block,
    mesh: Block,
    /// The bridge, in the full pattern's order: each entry's full slot, its
    /// row in the mesh block and its column in the cell block.
    bridge_slots: []const u32,
    bridge_rows: []const u32,
    bridge_columns: []const u32,

    /// Tears `full`: the unknowns `mesh` marks form the mesh block, the rest
    /// the cell block, whose pattern leaves out the slots `lumped` marks.
    /// Caller owns the result and must `deinit` it.
    /// Asserts one flag per unknown and one per slot, and that no lumped
    /// slot is a diagonal.
    pub fn init(gpa: Allocator, full: Pattern, mesh: []const bool, lumped: []const bool) Allocator.Error!Tearing {
        const n = full.unknownCount();
        assert(mesh.len == n);
        assert(lumped.len == full.slotCount());
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const memory = arena.allocator();
        const local = try memory.alloc(u32, n);
        const mesh_count: u32 = @intCast(std.mem.count(bool, mesh, &.{true}));
        const mesh_unknowns = try memory.alloc(u32, mesh_count);
        const cell_unknowns = try memory.alloc(u32, n - mesh_count);
        var counts = [2]u32{ 0, 0 };
        for (mesh, local, 0..) |in_mesh, *index, unknown| {
            const side = @intFromBool(in_mesh);
            index.* = counts[side];
            (if (in_mesh) mesh_unknowns else cell_unknowns)[counts[side]] = @intCast(unknown);
            counts[side] += 1;
        }
        assert(counts[1] == mesh_count);

        // Count, then fill: each block's slots, and the bridge.
        var sizes: [4]u32 = @splat(0);
        for (0..n) |column| for (full.column_starts[column]..full.column_starts[column + 1]) |slot| {
            const row = full.row_of[slot].index();
            if (row == column) assert(!lumped[slot]);
            sizes[@intFromEnum(place(mesh, lumped, row, column, slot))] += 1;
        };
        const cell = try Filling.init(memory, cell_unknowns.len, sizes[@intFromEnum(Place.cell)]);
        const mesh_block = try Filling.init(memory, mesh_unknowns.len, sizes[@intFromEnum(Place.mesh)]);
        const bridge_slots = try memory.alloc(u32, sizes[@intFromEnum(Place.bridge)]);
        const bridge_rows = try memory.alloc(u32, bridge_slots.len);
        const bridge_columns = try memory.alloc(u32, bridge_slots.len);
        var filled: [4]u32 = @splat(0);
        for (0..n) |column| {
            for (full.column_starts[column]..full.column_starts[column + 1]) |slot| {
                const row = full.row_of[slot].index();
                const where = place(mesh, lumped, row, column, slot);
                const at = filled[@intFromEnum(where)];
                filled[@intFromEnum(where)] += 1;
                switch (where) {
                    .cell, .mesh => {
                        const block = if (where == .cell) cell else mesh_block;
                        block.row_of[at] = .from(local[row]);
                        block.slots[at] = @intCast(slot);
                    },
                    .bridge => {
                        bridge_slots[at] = @intCast(slot);
                        bridge_rows[at] = local[row];
                        bridge_columns[at] = local[column];
                    },
                    .dropped => {},
                }
            }
            const side: Place = if (mesh[column]) .mesh else .cell;
            (if (mesh[column]) mesh_block else cell).column_starts[local[column] + 1] = filled[@intFromEnum(side)];
        }
        if (std.debug.runtime_safety) for (filled, sizes) |count, size| assert(count == size);
        return .{
            .arena = arena,
            .local = local,
            .mesh_of = try memory.dupe(bool, mesh),
            .cell = cell.block(cell_unknowns),
            .mesh = mesh_block.block(mesh_unknowns),
            .bridge_slots = bridge_slots,
            .bridge_rows = bridge_rows,
            .bridge_columns = bridge_columns,
        };
    }

    /// Frees everything the tearing holds. Invalidates every view.
    pub fn deinit(tearing: *Tearing) void {
        assert(tearing.local.len == tearing.mesh_of.len);
        tearing.arena.deinit();
        tearing.* = undefined;
    }
};

/// Where one entry of the full pattern goes.
const Place = enum(u8) { cell, mesh, bridge, dropped };

/// A block's arrays while `Tearing.init` fills them.
const Filling = struct {
    column_starts: []u32,
    row_of: []UnknownId,
    slots: []u32,

    /// Room for `unknown_count` columns and `slot_count` slots; the column
    /// starts are written as the columns fill.
    fn init(memory: Allocator, unknown_count: usize, slot_count: u32) Allocator.Error!Filling {
        const column_starts = try memory.alloc(u32, unknown_count + 1);
        column_starts[0] = 0;
        return .{ .column_starts = column_starts, .row_of = try memory.alloc(UnknownId, slot_count), .slots = try memory.alloc(u32, slot_count) };
    }

    /// The filled block on `unknowns`.
    fn block(filling: Filling, unknowns: []const u32) Block {
        assert(filling.column_starts.len == unknowns.len + 1);
        assert(filling.column_starts[unknowns.len] == filling.slots.len);
        return .{ .unknowns = unknowns, .column_starts = filling.column_starts, .row_of = filling.row_of, .slots = filling.slots };
    }
};

/// Per slot of `full` (a pattern of `circuit`'s unknowns that holds both of
/// a coupling capacitor's off-diagonal entries, or neither): whether it holds coupling
/// capacitors and nothing else, so that leaving it out of a factor lumps
/// them. A pair of nodes counts as joined by something else when a
/// resistor or a source joins them or both are unknowns of one device
/// instance (which may stamp between them in `G` or `C`). Caller owns the
/// result and frees it with `gpa`; scratch from `gpa` is freed before return.
pub fn lumpedSlots(gpa: Allocator, circuit: *const Circuit, full: Pattern) Allocator.Error![]bool {
    assert(full.unknownCount() == circuit.unknown_count);
    const couplings = circuit.coupling_capacitors;
    // The node pairs of the coupling capacitors, each once, as sorted keys.
    const keys = try gpa.alloc(u64, couplings.a.len);
    defer gpa.free(keys);
    for (keys, couplings.a, couplings.b) |*key, a, b| key.* = pairKey(a.index(), b.index());
    std.mem.sort(u64, keys, {}, std.sort.asc(u64));
    var unique_count: usize = 0;
    for (keys) |key| {
        if (unique_count > 0 and keys[unique_count - 1] == key) continue;
        keys[unique_count] = key;
        unique_count += 1;
    }
    const unique = keys[0..unique_count];
    const joined = try gpa.alloc(bool, unique.len);
    defer gpa.free(joined);
    @memset(joined, false);

    const resistors = circuit.resistors;
    for (resistors.a, resistors.b) |a, b| mark(unique, joined, Circuit.unknownOf(a), Circuit.unknownOf(b));
    const sources = circuit.voltage_sources;
    for (sources.plus, sources.minus) |plus, minus| mark(unique, joined, Circuit.unknownOf(plus), Circuit.unknownOf(minus));
    var unknowns: [2 * std.math.maxInt(u8)]UnknownId = undefined;
    for (circuit.batches) |batch| for (0..batch.instance_count) |instance| {
        const count = @as(usize, batch.terminal_count) + batch.internal_count;
        for (unknowns[0..count], 0..) |*unknown, index| unknown.* = batch.unknownOf(@intCast(index), @intCast(instance));
        for (0..count) |first| for (first + 1..count) |second| mark(unique, joined, unknowns[first], unknowns[second]);
    };

    const lumped = try gpa.alloc(bool, full.slotCount());
    @memset(lumped, false);
    for (unique, joined) |key, is_joined| {
        if (is_joined) continue;
        const low: u32 = @intCast(key >> 32);
        const high: u32 = @truncate(key);
        // A pattern built without the capacitors holds neither entry.
        const slots = [2]?u32{ slotOf(full, low, high), slotOf(full, high, low) };
        assert((slots[0] == null) == (slots[1] == null));
        for (slots) |slot| lumped[slot orelse continue] = true;
    }
    return lumped;
}

// ---- private ----

/// The place of the entry at (`row`, `column`): inside a block, the
/// bridge (a mesh row, a cell column), or dropped (a cell row and a mesh
/// column, or a lumped slot).
fn place(mesh: []const bool, lumped: []const bool, row: usize, column: usize, slot: usize) Place {
    if (mesh[row] and mesh[column]) return .mesh;
    if (mesh[row]) return .bridge;
    if (mesh[column] or lumped[slot]) return .dropped;
    return .cell;
}

/// The key of an unordered pair of distinct unknowns: the lower in the high half.
fn pairKey(a: u32, b: u32) u64 {
    assert(a != b);
    return @as(u64, @min(a, b)) << 32 | @max(a, b);
}

/// Marks the pair (`a`, `b`) joined when it is a coupling capacitor's.
fn mark(keys: []const u64, joined: []bool, a: UnknownId, b: UnknownId) void {
    if (a == .none or b == .none or a == b) return;
    const key = pairKey(a.index(), b.index());
    const at = std.sort.lowerBound(u64, keys, key, orderKey);
    if (at < keys.len and keys[at] == key) joined[at] = true;
}

fn orderKey(key: u64, item: u64) std.math.Order {
    return std.math.order(key, item);
}

/// The slot of (`row`, `column`) in `full`, or null when it holds none.
fn slotOf(full: Pattern, row: u32, column: u32) ?u32 {
    const start = full.column_starts[column];
    const rows: []const u32 = @ptrCast(full.row_of[start..full.column_starts[column + 1]]);
    const at = std.sort.lowerBound(u32, rows, row, orderRow);
    if (at == rows.len or rows[at] != row) return null;
    return @intCast(start + at);
}

fn orderRow(row: u32, item: u32) std.math.Order {
    return std.math.order(row, item);
}

// ---- tests ----

const testing = std.testing;

test "Tearing splits a pattern as a dense mask does" {
    // Oracle: the dense boolean matrix of the same entries, its rows and columns
    // picked by hand from the mesh mask: the cell block is the cell rows and
    // columns less the lumped entries, the mesh block the mesh rows and columns,
    // the bridge the mesh rows of the cell columns. Each block's slot must name
    // the full slot holding the same (row, column).
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x7ea2);
    const random = prng.random();
    for (0..30) |_| {
        const n = 2 + random.uintLessThan(u32, 14);
        var present: [16][16]bool = @splat(@splat(false));
        var rows: std.ArrayList(UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (0..n) |column| for (0..n) |row| {
            if (row != column and random.float(f64) > 0.3) continue;
            present[row][column] = true;
            try rows.append(gpa, .from(row));
            try columns.append(gpa, .from(column));
        };
        var assembly = try core.pattern.build(gpa, n, rows.items, columns.items);
        defer assembly.deinit(gpa);
        const full = assembly.pattern;
        var mesh: [16]bool = undefined;
        for (mesh[0..n]) |*flag| flag.* = random.boolean();
        const lumped = try gpa.alloc(bool, full.slotCount());
        defer gpa.free(lumped);
        for (0..n) |column| for (full.column_starts[column]..full.column_starts[column + 1]) |slot| {
            lumped[slot] = full.row_of[slot].index() != column and random.float(f64) < 0.2;
        };
        var tearing = try Tearing.init(gpa, full, mesh[0..n], lumped);
        defer tearing.deinit();

        var expected = [3]usize{ 0, 0, 0 };
        for (0..n) |column| for (full.column_starts[column]..full.column_starts[column + 1]) |slot| {
            const row = full.row_of[slot].index();
            if (!mesh[row] and !mesh[column] and !lumped[slot]) expected[0] += 1;
            if (mesh[row] and mesh[column]) expected[1] += 1;
            if (mesh[row] and !mesh[column]) expected[2] += 1;
        };
        try testing.expectEqual(expected[0], tearing.cell.slots.len);
        try testing.expectEqual(expected[1], tearing.mesh.slots.len);
        try testing.expectEqual(expected[2], tearing.bridge_slots.len);
        for ([_]Block{ tearing.cell, tearing.mesh }) |block| {
            const sub = block.pattern();
            for (0..block.unknowns.len) |column| for (sub.column_starts[column]..sub.column_starts[column + 1]) |slot| {
                const row = block.unknowns[sub.row_of[slot].index()];
                const at = block.slots[slot];
                try testing.expectEqual(row, full.row_of[at].index());
                try testing.expect(at >= full.column_starts[block.unknowns[column]]);
                try testing.expect(at < full.column_starts[block.unknowns[column] + 1]);
                try testing.expect(present[row][block.unknowns[column]]);
            };
        }
        for (tearing.bridge_slots, tearing.bridge_rows, tearing.bridge_columns) |slot, row, column| {
            try testing.expectEqual(tearing.mesh.unknowns[row], full.row_of[slot].index());
            try testing.expect(!mesh[tearing.cell.unknowns[column]]);
        }
    }
}

test "lumpedSlots marks the coupling capacitors that nothing else joins" {
    // Oracle: a hand-built circuit. Capacitors between nodes 0 and 1 (also a
    // resistor), 1 and 2 (also one device instance's terminals), 2 and 3 (nothing
    // else) and twice between 3 and 4 (nothing else): only the last two pairs'
    // slots are lumped, both entries of each.
    const gpa = testing.allocator;
    var circuit = built: {
        var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 5, .resistors = 1, .capacitors = 5, .batches = 1 });
        errdefer builder.deinit();
        var nodes: [5]core.circuit.NodeId = undefined;
        for (&nodes) |*node| node.* = builder.node("");
        builder.resistor(nodes[0], nodes[1], 1e3);
        builder.capacitor(nodes[0], nodes[1], 1e-15);
        builder.capacitor(nodes[1], nodes[2], 1e-15);
        builder.capacitor(nodes[2], nodes[3], 1e-15);
        builder.capacitor(nodes[3], nodes[4], 1e-15);
        builder.capacitor(nodes[4], nodes[3], 2e-15);
        const devices = try builder.batch(.{ .kind = 1, .terminal_count = 2, .field_count = 1, .plane = .iteration, .card = &.{0} }, 1);
        builder.instance(devices, &.{ nodes[2], nodes[1] }, &.{1});
        break :built try builder.finish();
    };
    defer circuit.deinit();
    // The pattern: every diagonal and both entries of each neighbouring pair.
    var rows: [5 + 8]UnknownId = undefined;
    var columns: [5 + 8]UnknownId = undefined;
    for (0..5) |node| {
        rows[node] = .from(node);
        columns[node] = .from(node);
    }
    for (0..4) |pair| {
        rows[5 + 2 * pair] = .from(pair);
        columns[5 + 2 * pair] = .from(pair + 1);
        rows[6 + 2 * pair] = .from(pair + 1);
        columns[6 + 2 * pair] = .from(pair);
    }
    var assembly = try core.pattern.build(gpa, 5, &rows, &columns);
    defer assembly.deinit(gpa);
    const lumped = try lumpedSlots(gpa, &circuit, assembly.pattern);
    defer gpa.free(lumped);
    const pattern = assembly.pattern;
    for (0..5) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const row = pattern.row_of[slot].index();
        const pair = @min(row, column);
        const expected = row != column and pair >= 2;
        try testing.expectEqual(expected, lumped[slot]);
    };
}
