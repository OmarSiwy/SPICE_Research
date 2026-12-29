//! Every place a circuit enters the charge/flux system: a circuit and its
//! device layout in; the entries of the matrix it touches, each instance's
//! once however many of its outputs stamp it, and the pull maps of the
//! devices' staged cells over whatever numbers the caller gave the entries,
//! out. A transistor's 18 partials enter 72 places of 16 entries: the entries
//! are what the pattern is made from, the places only choose among them.
//! A pull map keeps the order every sum of the system has: card by card (`Circuit.parts`), output
//! by output, instance by instance, place by place.
//! Cites: build brief 4.3; Nagel 1975 eq. 3.28 (the source's incidences).
//!
//! Contents:
//! - `pub const none`: a contribution to ground.
//! - `pub const Entries = struct`: the entries, and which of them each output stamps.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, charges: bool) Allocator.Error!Entries`
//!     - `pub fn deinit(entries: *Entries) void`
//!     - `pub fn ends(entries: *const Entries) core.pattern.Ends`
//!     - `pub fn charged(entries: *const Entries, gpa: Allocator, slots: []const u32) Allocator.Error![]u32`
//!     - `pub fn pull(entries: *const Entries, memory: Allocator, starts_in: Allocator, gpa: Allocator, layout: assembly.Layout, circuit: *const Circuit, plane: Plane, kind: ValuePlane, slots: []const u32, slot_count: u32) Allocator.Error!PullMap`
//!     - `pub fn fillFrom(entries: *const Entries, making: *Making, layout: assembly.Layout, part: core.circuit.Part, plane: Plane, slots: []const u32) void`
//!     - `pub fn countFrom(entries: *const Entries, making: *Making, part: core.circuit.Part, plane: Plane, slots: []const u32) void`
//!     - `pub fn closedColumn(entries: *const Entries, batch: usize, row: usize, line: usize, slots: []const u32) []const u32`
//!     - `pub fn column(entries: *const Entries, batch: usize, source: assembly.Source, slots: []const u32) []const u32`
//! - `pub fn linearValues(gpa: Allocator, circuit: *const Circuit, conductance: []f64, capacitance: []f64) Allocator.Error!void`
//! - `pub fn rowPull(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, plane: Plane, kind: ValuePlane) Allocator.Error!PullMap`
//! - `pub const Making = struct`: a pull map in the making, counted first and then filled.
//!     - `pub fn init(memory: Allocator, gpa: Allocator, slot_count: u32) Allocator.Error!Making`
//!     - `pub fn deinit(making: *Making, gpa: Allocator) void`
//!     - `pub fn count(making: *Making, slots: []const u32, times: u32) void`
//!     - `pub fn counted(making: *Making, memory: Allocator) Allocator.Error!void`
//!     - `pub inline fn give(making: *Making, slot: u32, term: Term) void`
//!     - `pub fn made(making: *const Making) PullMap`
//!     - `pub fn addRows(making: *Making, comptime pass: Pass, circuit: *const Circuit, layout: assembly.Layout, plane: Plane, kind: ValuePlane, left_out: ?[]const bool) void`
//! - `pub const Pass = enum`: whether a map is counted or filled.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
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
                        if (row != circuit.unknown_count) making.starts[row + 1] += 1;
                    },
                    .fill => for (0..part.count) |instance| for (places) |place| {
                        const row = rowsOf(batch, layout, offsets, place.row)[part.first..][instance];
                        if (row == circuit.unknown_count) continue;
                        making.give(row, .{ .cell = @intCast(layout.cell(.from(at), @intCast(index), @intCast(part.first + instance))), .negate = place.minus });
                    },
                }
            }
        }
    }
};

/// The entries of the matrix: the devices', batch by batch, then each linear
/// element's stamps of `G`, then of `C`, in table order.
pub const Entries = struct {
    arena: std.heap.ArenaAllocator,
    rows: []const UnknownId,
    columns: []const UnknownId,
    stencils: []const Stencil,
    device_count: u32,
    /// How many of the linear stamps are `G`'s.
    conductance_count: u32,
    /// The linear stamps' values.
    values: []const f64,

    /// The entries of `circuit`; without `charges` those of `G` alone.
    /// Caller owns the result and must `deinit` it.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, charges: bool) Allocator.Error!Entries {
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
        const conductance_count = linear(circuit, .g, null, 0);
        const linear_count = conductance_count + if (charges) linear(circuit, .c, null, 0) else 0;
        const both = try memory.alloc(UnknownId, 2 * (@as(usize, device_count) + linear_count));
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
        const stamps: Stamps = .{ .rows = rows[device_count..], .columns = columns[device_count..], .values = values };
        const written = linear(circuit, .g, stamps, 0);
        assert(written == conductance_count);
        if (charges) assert(written + linear(circuit, .c, stamps, written) == linear_count);
        return .{ .arena = arena, .rows = rows, .columns = columns, .stencils = stencils, .device_count = device_count, .conductance_count = conductance_count, .values = values };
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
    /// capacitors. From `gpa`, for the caller to free.
    pub fn charged(entries: *const Entries, gpa: Allocator, slots: []const u32) Allocator.Error![]u32 {
        assert(slots.len == entries.rows.len);
        const linear_slots = slots[entries.device_count + entries.conductance_count ..];
        const own = try gpa.alloc(u32, entries.device_count + linear_slots.len);
        @memcpy(own[0..entries.device_count], slots[0..entries.device_count]);
        @memcpy(own[entries.device_count..], linear_slots);
        for (entries.stencils) |stencil| {
            for (stencil.hits, 0..) |hits, pair| {
                if (hits[1] == 0) @memset(own[stencil.first + pair * stencil.instance_count ..][0..stencil.instance_count], none);
            }
        }
        return own;
    }

    /// The pull map of the devices of value plane `kind` in `plane`, `G` or
    /// `C`, whose entry `e` lies at slot `slots[e]` of `slot_count`. Its terms
    /// live in `memory`, its starts in `starts_in`, scratch in `gpa`.
    pub fn pull(entries: *const Entries, memory: Allocator, starts_in: Allocator, gpa: Allocator, layout: assembly.Layout, circuit: *const Circuit, plane: Plane, kind: ValuePlane, slots: []const u32, slot_count: u32) Allocator.Error!PullMap {
        var making: Making = try .init(starts_in, gpa, slot_count);
        defer making.deinit(gpa);
        for (circuit.parts) |part| if (circuit.batches[part.batch].plane == kind) entries.countFrom(&making, part, plane, slots);
        try making.counted(memory);
        for (circuit.parts) |part| if (circuit.batches[part.batch].plane == kind) entries.fillFrom(&making, layout, part, plane, slots);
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
pub fn rowPull(memory: Allocator, gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, plane: Plane, kind: ValuePlane) Allocator.Error!PullMap {
    var making: Making = try .init(memory, gpa, circuit.unknown_count);
    defer making.deinit(gpa);
    making.addRows(.count, circuit, layout, plane, kind, null);
    try making.counted(memory);
    making.addRows(.fill, circuit, layout, plane, kind, null);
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

// ---- private ----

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
