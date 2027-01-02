//! Every place a circuit enters the charge/flux system: a circuit and its
//! device layout in; the entries of the matrix it touches, each instance's
//! once however many of its outputs stamp it, and the pull maps of the
//! devices' staged cells over whatever numbers the caller gave the entries,
//! out. A transistor's 18 partials enter 72 places of 16 entries: the entries
//! are what the pattern is made from, the places only choose among them.
//! A pull map keeps the order every sum of the system has: card by card (`Circuit.parts`), output
//! by output, instance by instance, place by place.
//! Where wires are given (`wires.zig`) a row that gave way to a wire's sum has none of its own entries, and what enters the wire is entered there, last.
//! Cites: build brief 4.3; Nagel 1975 eq. 3.28 (the source's incidences).
//!
//! Contents:
//! - `pub const none`: a contribution to ground.
//! - `pub const Entries = struct`: the entries, and which of them each output stamps.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, charges: bool, wires: ?*const Wires) Allocator.Error!Entries`
//!     - `pub fn deinit(entries: *Entries) void`
//!     - `pub fn ends(entries: *const Entries) core.pattern.Ends`
//!     - `pub fn charged(entries: *const Entries, gpa: Allocator, slots: []const u32) Allocator.Error![]u32`
//!     - `pub fn pull(entries: *const Entries, memory: Allocator, starts_in: Allocator, gpa: Allocator, layout: assembly.Layout, circuit: *const Circuit, plane: Plane, kind: ValuePlane, slots: []const u32, slot_count: u32) Allocator.Error!PullMap`
//!     - `pub fn fillFrom(entries: *const Entries, making: *Making, layout: assembly.Layout, part: core.circuit.Part, plane: Plane, slots: []const u32) void`
//!     - `pub fn countFrom(entries: *const Entries, making: *Making, part: core.circuit.Part, plane: Plane, slots: []const u32) void`
//!     - `pub fn closedColumn(entries: *const Entries, batch: usize, row: usize, line: usize, slots: []const u32) []const u32`
//!     - `pub fn column(entries: *const Entries, batch: usize, source: assembly.Source, slots: []const u32) []const u32`
//! - `pub fn linearValues(gpa: Allocator, circuit: *const Circuit, conductance: []f64, capacitance: []f64) Allocator.Error!void`
//! - `pub fn summedValues(memory: Allocator, circuit: *const Circuit, layout: assembly.Layout, wires: *const Wires, conductance: []f64, capacitance: []f64) Allocator.Error!void`
//! - `pub fn rowPull(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, plane: Plane, kind: ValuePlane, wires: ?*const Wires) Allocator.Error!PullMap`
//! - `pub const Making = struct`: a pull map in the making, counted first and then filled.
//!     - `pub fn init(memory: Allocator, gpa: Allocator, slot_count: u32) Allocator.Error!Making`
//!     - `pub fn deinit(making: *Making, gpa: Allocator) void`
//!     - `pub fn count(making: *Making, slots: []const u32, times: u32) void`
//!     - `pub fn counted(making: *Making, memory: Allocator) Allocator.Error!void`
//!     - `pub inline fn give(making: *Making, slot: u32, term: Term) void`
//!     - `pub fn made(making: *const Making) PullMap`
//!     - `pub fn addRows(making: *Making, comptime pass: Pass, circuit: *const Circuit, layout: assembly.Layout, plane: Plane, kind: ValuePlane, left_out: ?[]const bool) void`
//!     - `pub fn addSums(making: *Making, comptime pass: Pass, cells: *const Cells, slots: []const u32) void`
//! - `pub const Pass = enum`: whether a map is counted or filled.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const Wires = @import("wires.zig").Wires;
const Cells = @import("wires.zig").Cells;
const Circuit = core.circuit.Circuit;
const ValuePlane = core.circuit.ValuePlane;
const UnknownId = core.UnknownId;
const Plane = device.abi.Plane;
const Term = device.staging.Term;
const PullMap = device.staging.PullMap;

/// A slot or row index that names nothing: a contribution to ground.
pub const none = std.math.maxInt(u32);

/// Whether a map's segments are measured or written.
pub const Pass = enum { count, fill };

/// A pull map in the making: every term is counted at its slot, then given
/// to it, both in the order the sums keep.
pub const Making = struct {
    starts: []u32,
    cursors: []u32,
    terms: []Term = &.{},
    /// Per unknown the wire whose sum stands in its row, where there are any: `addRows` gives such a row nothing.
    wire_of: []const u32 = &.{},

    /// A map of `slot_count` slots, its starts in `memory`, scratch in `gpa`.
    pub fn init(memory: Allocator, gpa: Allocator, slot_count: u32) Allocator.Error!Making {
        const cursors = try gpa.alloc(u32, slot_count);
        errdefer gpa.free(cursors);
        const starts = try memory.alloc(u32, @as(usize, slot_count) + 1);
        @memset(starts, 0);
        return .{ .starts = starts, .cursors = cursors };
    }

    /// Frees the scratch, and nothing of the map.
    pub fn deinit(making: *Making, gpa: Allocator) void {
        gpa.free(making.cursors);
        making.* = undefined;
    }

    /// Counts `times` terms at each of `slots`, `none` among them.
    pub fn count(making: *Making, slots: []const u32, times: u32) void {
        if (times == 0) return;
        for (slots) |slot| if (slot != none) {
            making.starts[slot + 1] += times;
        };
    }

    /// Closes the count and makes room for the terms, in `memory`.
    pub fn counted(making: *Making, memory: Allocator) Allocator.Error!void {
        const starts = making.starts;
        for (starts[1..], starts[0 .. starts.len - 1]) |*end, start| end.* += start;
        @memcpy(making.cursors, starts[0 .. starts.len - 1]);
        making.terms = try memory.alloc(Term, starts[starts.len - 1]);
    }

    /// Gives slot `slot` its next term, unless it is `none`.
    pub inline fn give(making: *Making, slot: u32, term: Term) void {
        if (slot == none) return;
        making.terms[making.cursors[slot]] = term;
        making.cursors[slot] += 1;
    }

    /// The map, once every term counted was given.
    pub fn made(making: *const Making) PullMap {
        if (std.debug.runtime_safety) for (making.cursors, making.starts[1..]) |cursor, end| assert(cursor == end);
        return .{ .segment_starts = making.starts, .terms = making.terms };
    }

    /// Every place of the outputs of `plane`, `f` or `q`, of the batches of
    /// `kind`, over the unknowns; without the batches that `left_out`, one a batch, says.
    pub fn addRows(making: *Making, comptime pass: Pass, circuit: *const Circuit, layout: assembly.Layout, plane: Plane, kind: ValuePlane, left_out: ?[]const bool) void {
        for (circuit.parts) |part| {
            const at = part.batch;
            const batch, const staged, const offsets = .{ circuit.batches[at], layout.staged[at], layout.offsets[at] };
            if (batch.plane != kind) continue;
            if (left_out) |out| if (out[at]) continue;
            const record = device.layoutOf(device.kindOf(batch));
            for (staged.outputs, 0..) |output, index| {
                if (output.plane != plane) continue;
                var buffer: [assembly.places_max]assembly.Place = undefined;
                const places = assembly.placesOf(record, output, &buffer);
                switch (pass) {
                    .count => for (places) |place| for (rowsOf(batch, layout, offsets, place.row)[part.first..][0..part.count]) |row| {
                        if (row != circuit.unknown_count and making.isOwn(row)) making.starts[row + 1] += 1;
                    },
                    .fill => for (0..part.count) |instance| for (places) |place| {
                        const row = rowsOf(batch, layout, offsets, place.row)[part.first..][instance];
                        if (row == circuit.unknown_count or !making.isOwn(row)) continue;
                        making.give(row, .{ .cell = @intCast(layout.cell(.from(at), @intCast(index), @intCast(part.first + instance))), .negate = place.minus });
                    },
                }
            }
        }
    }

    /// What devices give the wires: `cells` by their `slots`, or of a row's output by their rows.
    pub fn addSums(making: *Making, comptime pass: Pass, cells: *const Cells, slots: []const u32) void {
        assert(slots.len == cells.terms.items.len);
        switch (pass) {
            .count => making.count(slots, 1),
            .fill => for (slots, cells.terms.items) |slot, term| making.give(slot, term),
        }
    }

    /// Whether the row of `unknown` is its own, and no wire's.
    fn isOwn(making: *const Making, unknown: u32) bool {
        return making.wire_of.len == 0 or making.wire_of[unknown] == none;
    }
};

/// The entries of the matrix: the devices', batch by batch, then each linear
/// element's stamps of `G`, then of `C`, in table order, and last what devices give wires: of `G` and then of `C`, each by value plane.
pub const Entries = struct {
    arena: std.heap.ArenaAllocator,
    rows: []const UnknownId,
    columns: []const UnknownId,
    stencils: []const Stencil,
    device_count: u32,
    /// How many of the linear stamps are `G`'s.
    conductance_count: u32,
    /// The linear stamps' values, the wires' behind the circuit's own of either matrix.
    values: []const f64,
    /// Null for a circuit whose every row is a node's own.
    wires: ?*const Wires,

    /// The entries of `circuit`; without `charges` those of `G` alone, for which no wire is summed.
    /// Caller owns the result and must `deinit` it.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, charges: bool, wires: ?*const Wires) Allocator.Error!Entries {
        assert(wires == null or charges);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const memory = arena.allocator();
        const stencils = try memory.alloc(Stencil, circuit.batches.len);
        var device_count: u32 = 0;
        // Two unknowns a pair: the merged ones, as the batch's columns of `layout.entries` hold them.
        const pairs_of = try gpa.alloc(std.ArrayList([2]u8), circuit.batches.len);
        @memset(pairs_of, .empty);
        defer {
            for (pairs_of) |*pairs| pairs.deinit(gpa);
            gpa.free(pairs_of);
        }
        for (circuit.batches, layout.staged, stencils, pairs_of, 0..) |batch, staged, *stencil, *pairs, batch_index| {
            const record = device.layoutOf(device.kindOf(batch));
            const closed_over = layout.closedOf(batch_index);
            const starts = try memory.alloc(u32, staged.outputs.len + 1);
            starts[0] = 0;
            for (staged.outputs, staged.place_counts, starts[0..staged.outputs.len], starts[1..]) |output, places, start, *end| {
                // One closed over its inner nodes gives its block's entries alone.
                end.* = start + if (closed_over == null and (output.plane == .g or output.plane == .c and charges)) places else 0;
            }
            const places = try memory.alloc(Placed, starts[staged.outputs.len]);
            var hits: std.ArrayList([2]u16) = .empty;
            for (staged.outputs, starts[0..staged.outputs.len], starts[1..]) |output, start, end| {
                if (start == end) continue;
                var buffer: [assembly.places_max]assembly.Place = undefined;
                for (places[start..end], assembly.placesOf(record, output, &buffer)) |*placed, place| {
                    const pair = [2]u8{ rootOf(batch, place.row), rootOf(batch, place.column.?) };
                    const at = for (pairs.items, 0..) |known, index| {
                        if (std.meta.eql(known, pair)) break index;
                    } else new: {
                        try pairs.append(gpa, pair);
                        try hits.append(memory, .{ 0, 0 });
                        break :new pairs.items.len - 1;
                    };
                    placed.* = .{ .pair = @intCast(at), .minus = place.minus };
                    hits.items[at][@intFromBool(output.plane == .c)] += 1;
                }
            }
            // The block of an instance closed over its inner nodes joins every terminal to every other.
            var closed: [closed_max][closed_max]u16 = undefined;
            if (closed_over) |own| {
                const terminals = own.terminals();
                for (terminals, &closed) |row, *line| for (terminals, line) |across, *place| {
                    place.* = @intCast(pairs.items.len);
                    try pairs.append(gpa, .{ row, across });
                    try hits.append(memory, .{ 0, 0 });
                };
            }
            stencil.* = .{ .first = device_count, .instance_count = batch.instance_count, .place_starts = starts, .places = places, .hits = hits.items, .closed = closed };
            device_count += @intCast(pairs.items.len * batch.instance_count);
        }
        const own_conductances = linear(circuit, .g, null, 0);
        const conductance_count = own_conductances + if (wires) |sums| @as(u32, @intCast(sums.stamps[0].values.items.len)) else 0;
        const own_count = conductance_count + if (charges) linear(circuit, .c, null, 0) else 0;
        const linear_count = own_count + if (wires) |sums| @as(u32, @intCast(sums.stamps[1].values.items.len)) else 0;
        const sum_count = if (wires) |sums| cellCount(sums, .g) + cellCount(sums, .c) else 0;
        const both = try memory.alloc(UnknownId, 2 * (@as(usize, device_count) + linear_count + sum_count));
        const rows = both[0 .. both.len / 2];
        const columns = both[both.len / 2 ..];
        for (stencils, pairs_of, layout.offsets) |stencil, pairs, offsets| for (pairs.items, 0..) |pair, at| {
            for (pair, [2][]UnknownId{ rows, columns }) |unknown, ends_of| {
                const read = layout.entries[offsets.first_unknown + @as(usize, unknown) * offsets.instance_count ..][0..offsets.instance_count];
                for (ends_of[stencil.first + at * offsets.instance_count ..][0..offsets.instance_count], read) |*end, entry| {
                    end.* = if (entry == circuit.unknown_count) .none else .from(entry);
                }
            }
        };
        const values = try memory.alloc(f64, linear_count);
        const stamps: Stamps = .{ .rows = rows[device_count..][0..linear_count], .columns = columns[device_count..][0..linear_count], .values = values };
        const written = linear(circuit, .g, stamps, 0);
        assert(written == own_conductances);
        if (charges) assert(conductance_count + linear(circuit, .c, stamps, conductance_count) == own_count);
        if (wires) |sums| {
            for ([_][2]u32{ .{ 0, device_count + own_conductances }, .{ device_count + conductance_count, own_count - conductance_count } }) |part| for (rows[part[0]..][0..part[1]]) |*row| {
                if (row.* != .none and sums.wire_of[row.index()] != none) row.* = .none;
            };
            for (&sums.stamps, [_]u32{ own_conductances, own_count }) |*given, first| {
                const count = given.values.items.len;
                @memcpy(stamps.rows[first..][0..count], given.rows.items);
                @memcpy(stamps.columns[first..][0..count], given.columns.items);
                @memcpy(stamps.values[first..][0..count], given.values.items);
            }
            var next: usize = device_count + linear_count;
            for ([_]Plane{ .g, .c }) |plane| for (std.enums.values(ValuePlane)) |kind| {
                const cells = sums.cells.getPtrConst(plane).getPtrConst(kind);
                for (cells.rows.items, cells.columns.items) |row, across| {
                    rows[next] = .from(row);
                    columns[next] = .from(across);
                    next += 1;
                }
            };
            assert(next == rows.len);
        }
        return .{ .arena = arena, .rows = rows, .columns = columns, .stencils = stencils, .device_count = device_count, .conductance_count = conductance_count, .values = values, .wires = wires };
    }

    /// Frees everything the entries hold.
    pub fn deinit(entries: *Entries) void {
        entries.arena.deinit();
        entries.* = undefined;
    }

    /// The rows and columns, for `core.pattern.locate`.
    pub fn ends(entries: *const Entries) core.pattern.Ends {
        return .{ .rows = entries.rows, .columns = entries.columns };
    }

    /// The slots that `C` stamps: of `slots`, one an entry, those of the
    /// devices' (`none` where no capacitance does), then those of the linear
    /// capacitors, then what devices' capacitances give wires. From `gpa`, for the caller to free.
    pub fn charged(entries: *const Entries, gpa: Allocator, slots: []const u32) Allocator.Error![]u32 {
        assert(slots.len == entries.rows.len);
        const linear_slots = slots[entries.device_count + entries.conductance_count ..][0 .. entries.values.len - entries.conductance_count];
        const sums = slots[slots.len - if (entries.wires) |wires| cellCount(wires, .c) else 0 ..];
        const own = try gpa.alloc(u32, entries.device_count + linear_slots.len + sums.len);
        @memcpy(own[0..entries.device_count], slots[0..entries.device_count]);
        @memcpy(own[entries.device_count..][0..linear_slots.len], linear_slots);
        @memcpy(own[entries.device_count + linear_slots.len ..], sums);
        for (entries.stencils) |stencil| {
            for (stencil.hits, 0..) |hits, pair| {
                if (hits[1] == 0) @memset(own[stencil.first + pair * stencil.instance_count ..][0..stencil.instance_count], none);
            }
        }
        return own;
    }

    /// The pull map of the devices of value plane `kind` in `plane`, `G` or
    /// `C`, whose entry `e` lies at slot `slots[e]` of `slot_count`: of `C` as `charged` lists them. Its terms
    /// live in `memory`, its starts in `starts_in`, scratch in `gpa`.
    pub fn pull(entries: *const Entries, memory: Allocator, starts_in: Allocator, gpa: Allocator, layout: assembly.Layout, circuit: *const Circuit, plane: Plane, kind: ValuePlane, slots: []const u32, slot_count: u32) Allocator.Error!PullMap {
        var making: Making = try .init(starts_in, gpa, slot_count);
        defer making.deinit(gpa);
        for (circuit.parts) |part| if (circuit.batches[part.batch].plane == kind) entries.countFrom(&making, part, plane, slots);
        if (entries.wires) |wires| making.addSums(.count, wires.cells.getPtrConst(plane).getPtrConst(kind), entries.sumsOf(wires, plane, kind, slots));
        try making.counted(memory);
        for (circuit.parts) |part| if (circuit.batches[part.batch].plane == kind) entries.fillFrom(&making, layout, part, plane, slots);
        if (entries.wires) |wires| making.addSums(.fill, wires.cells.getPtrConst(plane).getPtrConst(kind), entries.sumsOf(wires, plane, kind, slots));
        return making.made();
    }

    /// Gives `making` the terms of `part` in `plane`: output by output, instance by instance, place by place.
    pub fn fillFrom(entries: *const Entries, making: *Making, layout: assembly.Layout, part: core.circuit.Part, plane: Plane, slots: []const u32) void {
        const batch = part.batch;
        const stencil = &entries.stencils[batch];
        const instances: usize = stencil.instance_count;
        for (layout.staged[batch].outputs, 0..) |output, index| {
            if (output.plane != plane or instances == 0) continue;
            const places = stencil.places[stencil.place_starts[index]..stencil.place_starts[index + 1]];
            const first = layout.cell(.from(batch), @intCast(index), part.first);
            const own = slots[stencil.first + part.first ..];
            for (0..part.count) |instance| for (places) |place| {
                making.give(own[place.pair * instances + instance], .{ .cell = @intCast(first + instance), .negate = place.minus });
            };
        }
    }

    /// Counts them.
    pub fn countFrom(entries: *const Entries, making: *Making, part: core.circuit.Part, plane: Plane, slots: []const u32) void {
        const stencil = &entries.stencils[part.batch];
        for (stencil.hits, 0..) |hits, pair| {
            making.count(slots[stencil.first + pair * stencil.instance_count + part.first ..][0..part.count], hits[@intFromBool(plane == .c)]);
        }
    }

    /// The slots, among `slots`, of the entry in row `row` and
    /// column `line` of the terminals of batch `batch`, closed over its inner nodes, one an instance.
    pub fn closedColumn(entries: *const Entries, batch: usize, row: usize, line: usize, slots: []const u32) []const u32 {
        const stencil = &entries.stencils[batch];
        return slots[stencil.first + @as(usize, stencil.closed[row][line]) * stencil.instance_count ..][0..stencil.instance_count];
    }

    /// The slots, among `slots`, of the entry that place `source.place` of
    /// staged output `source.output` of batch `batch` stamps, one an instance.
    pub fn column(entries: *const Entries, batch: usize, source: assembly.Source, slots: []const u32) []const u32 {
        const stencil = &entries.stencils[batch];
        const placed = stencil.places[stencil.place_starts[source.output] + source.place];
        return slots[stencil.first + @as(usize, placed.pair) * stencil.instance_count ..][0..stencil.instance_count];
    }

    /// The slots, among `slots`, of what devices of `kind` give wires in `plane`: they end the list, `C`'s behind `G`'s where both are in it.
    fn sumsOf(entries: *const Entries, wires: *const Wires, plane: Plane, kind: ValuePlane, slots: []const u32) []const u32 {
        const of_c = cellCount(wires, .c);
        const end = slots.len - if (plane == .g) of_c else 0;
        assert(plane == .c or slots.len == entries.rows.len);
        const counts = [2]usize{ wires.cells.getPtrConst(plane).getPtrConst(.step_size).terms.items.len, wires.cells.getPtrConst(plane).getPtrConst(.iteration).terms.items.len };
        return if (kind == .iteration) slots[end - counts[1] .. end] else slots[end - counts[1] - counts[0] .. end - counts[1]];
    }
};

/// What one batch stamps: its entries are a column of `instance_count` for
/// each of `hits` from `first` on; staged output `k`'s places are
/// `places[place_starts[k] .. place_starts[k + 1]]`, none for a row's output.
const Stencil = struct {
    first: u32,
    instance_count: u32,
    place_starts: []const u32,
    places: []const Placed,
    /// Per pair and plane, `G` then `C`, how many places of one instance stamp it.
    hits: []const [2]u16,
    /// Of a batch closed over its inner nodes, the pair of each two terminals.
    closed: [closed_max][closed_max]u16,
};

/// The terminals of a batch that is closed over its inner nodes.
const closed_max = 4;

/// A place of an output: the pair of its batch it stamps, and whether negated.
const Placed = struct { pair: u16, minus: bool };

/// Where the linear stamps are written.
const Stamps = struct { rows: []UnknownId, columns: []UnknownId, values: []f64 };

/// The pull map of the devices of value plane `kind` in `plane`, `f` or `q`,
/// over the unknowns. In `memory`, scratch in `gpa`.
pub fn rowPull(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, plane: Plane, kind: ValuePlane, wires: ?*const Wires) Allocator.Error!PullMap {
    var making: Making = try .init(memory, gpa, circuit.unknown_count);
    defer making.deinit(gpa);
    if (wires) |sums| making.wire_of = sums.wire_of;
    inline for ([_]Pass{ .count, .fill }) |pass| {
        if (pass == .fill) try making.counted(memory);
        making.addRows(pass, circuit, layout, plane, kind, null);
        if (wires) |sums| {
            const cells = sums.cells.getPtrConst(plane).getPtrConst(kind);
            making.addSums(pass, cells, cells.rows.items);
        }
    }
    return making.made();
}

/// The values of the linear stamps of `circuit` into `conductance` and, unless it is empty, `capacitance`, those to
/// ground left out: what `Matrix.linear_values` holds, in its order. Scratch from `gpa`. Asserts their lengths.
pub fn linearValues(gpa: Allocator, circuit: *const Circuit, conductance: []f64, capacitance: []f64) Allocator.Error!void {
    inline for (.{ .g, .c }, .{ conductance, capacitance }) |plane, out| if (out.len > 0) {
        const count = linear(circuit, plane, null, 0);
        const ends = try gpa.alloc(UnknownId, 2 * @as(usize, count));
        defer gpa.free(ends);
        const values = try gpa.alloc(f64, count);
        defer gpa.free(values);
        const stamps: Stamps = .{ .rows = ends[0..count], .columns = ends[count..], .values = values };
        assert(linear(circuit, plane, stamps, 0) == count);
        var next: usize = 0;
        for (stamps.rows, stamps.columns, values) |row, column, value| if (row != .none and column != .none) {
            out[next] = value;
            next += 1;
        };
        assert(next == out.len);
    };
}

/// `linearValues` of a system with the sums of `wires`, which have the values of `circuit` (`Wires.withValues`). `layout` is its own. Scratch from `memory`, an arena.
pub fn summedValues(memory: Allocator, circuit: *const Circuit, layout: assembly.Layout, wires: *const Wires, conductance: []f64, capacitance: []f64) Allocator.Error!void {
    const entries: Entries = try .init(memory, circuit, layout, true, wires);
    var next = [2]usize{ 0, 0 };
    for (entries.values, entries.device_count..) |value, entry| if (entries.rows[entry] != .none and entries.columns[entry] != .none) {
        const which = @intFromBool(entry >= entries.device_count + entries.conductance_count);
        (if (which == 0) conductance else capacitance)[next[which]] = value;
        next[which] += 1;
    };
    assert(next[0] == conductance.len and next[1] == capacitance.len);
}

// ---- private ----

/// How many cells of `plane` devices give the wires.
fn cellCount(wires: *const Wires, plane: Plane) u32 {
    var count: usize = 0;
    for (std.enums.values(ValuePlane)) |kind| count += wires.cells.getPtrConst(plane).getPtrConst(kind).terms.items.len;
    return @intCast(count);
}

/// The unknown that unknown `unknown` of `batch` merges into, itself for most.
fn rootOf(batch: core.circuit.Batch, unknown: u8) u8 {
    return if (batch.merges.len == 0) unknown else batch.merges[unknown];
}

/// The circuit's unknown behind unknown `unknown` of each instance, the unknown count for ground.
fn rowsOf(batch: core.circuit.Batch, layout: assembly.Layout, offsets: assembly.Offsets, unknown: u8) []const u32 {
    return layout.entries[offsets.first_unknown + @as(usize, rootOf(batch, unknown)) * offsets.instance_count ..][0..offsets.instance_count];
}

/// Writes (or, with no arrays, counts) the linear elements' stamps from position `first`:
/// for `G`, each voltage source's incidences (plus and minus rows take the
/// branch current, the branch row reads the two node voltages) and each
/// resistor's conductance; for `C`, each capacitor. Returns how many.
fn linear(circuit: *const Circuit, comptime plane: enum { g, c }, stamps: ?Stamps, first: u32) u32 {
    var next = first;
    const Writer = struct {
        fn stamp(out: ?Stamps, at: *u32, row: core.circuit.NodeId, column: UnknownId, value: f64) void {
            stampUnknowns(out, at, Circuit.unknownOf(row), column, value);
        }
        fn stampUnknowns(out: ?Stamps, at: *u32, row: UnknownId, column: UnknownId, value: f64) void {
            if (out) |o| {
                o.rows[at.*] = row;
                o.columns[at.*] = column;
                o.values[at.*] = value;
            }
            at.* += 1;
        }
        fn conductance(out: ?Stamps, at: *u32, a: core.circuit.NodeId, b: core.circuit.NodeId, value: f64) void {
            stamp(out, at, a, Circuit.unknownOf(a), value);
            stamp(out, at, a, Circuit.unknownOf(b), -value);
            stamp(out, at, b, Circuit.unknownOf(a), -value);
            stamp(out, at, b, Circuit.unknownOf(b), value);
        }
    };
    switch (plane) {
        .g => {
            const sources = circuit.voltage_sources;
            for (sources.plus, sources.minus, 0..) |plus, minus, k| {
                const branch: UnknownId = .from(sources.first_branch.index() + k);
                Writer.stamp(stamps, &next, plus, branch, 1);
                Writer.stamp(stamps, &next, minus, branch, -1);
                Writer.stampUnknowns(stamps, &next, branch, Circuit.unknownOf(plus), 1);
                Writer.stampUnknowns(stamps, &next, branch, Circuit.unknownOf(minus), -1);
            }
            const resistors = circuit.resistors;
            for (resistors.a, resistors.b, resistors.siemens) |a, b, siemens| Writer.conductance(stamps, &next, a, b, siemens);
        },
        .c => {
            const grounded = circuit.grounded_capacitors;
            for (grounded.node, grounded.farads) |node, farads| Writer.stamp(stamps, &next, node, Circuit.unknownOf(node), farads);
            const coupling = circuit.coupling_capacitors;
            for (coupling.a, coupling.b, coupling.farads) |a, b, farads| Writer.conductance(stamps, &next, a, b, farads);
        },
    }
    return next - first;
}
