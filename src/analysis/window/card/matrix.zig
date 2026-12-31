//! The matrix of a window on a card in the making: every kind of device, a kernel's or a batch of the host's, and every
//! linear element in; its pattern, linear values and the lists of what each row and entry sums, uploaded, out. A source's
//! row, thousands of terms on a supply, is cut into parts, which run through the kernels like any row.
//! Cites: `src/device/technique/mna/contributions.zig` (which output enters where).
//!
//! Contents:
//! - `pub const Placed = struct`: where a batch of the circuit went.
//! - `pub const Kind = struct`: the devices of one kernel, or of one batch of the host's.
//! - `pub const Making = struct`
//!     - `pub fn deinit(making: *Making) void`
//!     - `pub fn rowOf(making: *const Making, node: NodeId) u32`
//!     - `pub fn placed(making: *Making, arena: Allocator, asked: Asked, batches: []const Placed, number: u32, record: *const abi.Layout, outputs: []const abi.Output, instances: usize) !Kind`
//!     - `pub fn constant(making: *Making, asked: Asked, batch: Batch, index: usize, kind: Kind) !void`
//!     - `pub fn element(making: *Making, plane: u1, a: u32, b: u32, value: f64) !void`
//!     - `pub fn pattern(making: *Making, queue: anytype, view: *View, matrix_rows: u32) !u32`
//! - `pub fn entriesOf(laid: assembly.Layout, index: usize) []const u32`: the unknowns that a batch reads.
//! - `pub const part_terminals`: terminals and linear elements in one part of a source's row.

const std = @import("std");
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const abi = @import("model_abi");
const layout = @import("view.zig");
const tables = @import("tables.zig");
const Allocator = std.mem.Allocator;
const Batch = core.circuit.Batch;
const Circuit = core.circuit.Circuit;
const View = layout.View;
const Asked = tables.Asked;
const none = layout.none;
const put = tables.put;

/// Terminals and linear elements in one part of a source's row.
pub const part_terminals = 16;

/// Where a batch of the circuit went: its kernel, and its first instance there.
pub const Placed = struct { kind: u32, first: u32 };

/// The devices of one kernel, or of one batch of the host's, in the matrix: each unknown's row of it, terminals first, and each
/// pair's entry, `none` for none; where each staged output lies in its plane.
pub const Kind = struct {
    record: *const abi.Layout,
    outputs: []const abi.Output,
    instances: usize,
    /// Where the rows of `x` its unknowns are begin in `Making.points`.
    first_point: u32,
    rows: []u32,
    entries: []u32,
    first_of: []u32,

    /// Where the entry of `rows[at]`'s unknown and unknown `column` of the same device lies.
    fn pair(kind: Kind, at: usize, column: usize) usize {
        return (at / kind.instances * kind.record.unknown_count + column) * kind.instances + at % kind.instances;
    }
};

/// The matrix in the making.
pub const Making = struct {
    gpa: Allocator,
    n: u32,
    ground: u32,
    row_of: []const u32 = &.{},
    /// Per source its last part, and the terminals that has.
    open: []u32,
    filled: []u32,
    /// Per part its source.
    parts: std.ArrayList(u32) = .empty,
    kinds: std.ArrayList(Kind) = .empty,
    /// The rows of `x` that every kind's unknowns are; the cells and partials given out.
    points: std.ArrayList(u32) = .empty,
    next: [2]u32 = .{ 0, 0 },
    /// What a device without partials that move stages at zero volts, where that is not nothing.
    constants: std.ArrayList(struct { cell: usize, value: f64 }) = .empty,
    /// Of G and of C.
    linear: [2]std.ArrayList(struct { row: u32, column: u32, value: f64 }) = @splat(.empty),

    pub fn deinit(making: *Making) void {
        making.kinds.deinit(making.gpa);
        making.points.deinit(making.gpa);
        making.constants.deinit(making.gpa);
        for (&making.linear) |*list| list.deinit(making.gpa);
        making.parts.deinit(making.gpa);
        making.gpa.free(making.open);
        making.gpa.free(making.filled);
    }

    pub fn rowOf(making: *const Making, node: core.circuit.NodeId) u32 {
        return if (node == core.circuit.ground) making.ground else making.row_of[Circuit.unknownOf(node).index()];
    }

    /// The matrix's row for one more terminal on row `row` of `x`: its own, a part of a source's, or none for ground.
    fn matrixRow(making: *Making, row: u32) !u32 {
        if (row < making.n) return row;
        if (row == making.ground) return none;
        const source = row - making.n;
        if (making.filled[source] == part_terminals) {
            making.open[source] = @intCast(making.parts.items.len);
            making.filled[source] = 0;
            try making.parts.append(making.gpa, source);
        }
        making.filled[source] += 1;
        return making.n + making.open[source];
    }

    /// Gives the `instances` devices of kind `number`, of all batches that are `batches`' of it, their rows, cells and partials.
    pub fn placed(making: *Making, arena: Allocator, asked: Asked, batches: []const Placed, number: u32, record: *const abi.Layout, outputs: []const abi.Output, instances: usize) !Kind {
        const n: usize = record.unknown_count;
        const first = making.points.items.len;
        const rows = try making.points.addManyAsSlice(making.gpa, n * instances);
        const kind: Kind = .{ .record = record, .outputs = outputs, .instances = instances, .first_point = @intCast(first), .rows = try arena.alloc(u32, rows.len), .entries = try arena.alloc(u32, n * rows.len), .first_of = try arena.alloc(u32, outputs.len) };
        for (0..n) |unknown| for (asked.circuit.batches, 0..) |batch, index| {
            if (batches[index].kind != number) continue;
            const from = entriesOf(asked.layout, index)[unknown * batch.instance_count ..][0..batch.instance_count];
            for (from, unknown * instances + batches[index].first..) |entry, at| {
                rows[at] = if (entry == asked.layout.entry_count - 1) making.ground else making.row_of[entry];
                kind.rows[at] = try making.matrixRow(rows[at]);
            }
        };
        // Until the pattern stands, an entry is its column.
        for (0..n) |row| for (0..n) |column| {
            const into = kind.entries[(row * n + column) * instances ..][0..instances];
            for (into, kind.rows[row * instances ..][0..instances], rows[column * instances ..][0..instances]) |*entry, own, at| entry.* = if (own == none or at >= making.n) none else at;
        };
        // Currents and charges lie in one plane, the partials in another, each in the outputs' order.
        for (outputs, kind.first_of) |output, *into| {
            const plane = &making.next[@intFromBool(output.plane == .g or output.plane == .c)];
            into.* = plane.*;
            plane.* += @intCast(instances);
        }
        return kind;
    }

    /// The devices of `batch`, whose partials are constants: those are the matrix's own, as a resistor's, and none is pulled from a plane.
    pub fn constant(making: *Making, asked: Asked, batch: Batch, index: usize, kind: Kind) !void {
        const offsets = asked.layout.offsets[index];
        for (kind.outputs, kind.first_of, 0..) |output, first, at| {
            const cell = device.staging.cellOf(offsets.first_cell, batch.instance_count, @intCast(at), 0);
            const values = asked.stage.cells[cell..][0..batch.instance_count];
            var buffer: [assembly.places_max]assembly.Place = undefined;
            for (assembly.placesOf(kind.record, output, &buffer)) |place| if (place.column) |column| for (values, 0..) |value, i| {
                const row = kind.rows[place.row * kind.instances + i];
                const of = making.points.items[kind.first_point + column * kind.instances + i];
                if (row != none and of != making.ground) try making.linear[@intFromBool(output.plane == .c)].append(making.gpa, .{ .row = row, .column = of, .value = if (place.minus) -value else value });
            };
            if (output.plane == .f or output.plane == .q) for (values, first..) |value, own| {
                if (value != 0) try making.constants.append(making.gpa, .{ .cell = own, .value = value });
            };
        }
        @memset(kind.entries, none);
    }

    /// A linear element of `value` between two rows of `x`.
    pub fn element(making: *Making, plane: u1, a: u32, b: u32, value: f64) !void {
        for ([2][2]u32{ .{ a, b }, .{ b, a } }) |ends| {
            const row = try making.matrixRow(ends[0]);
            if (row == none) continue;
            try making.linear[plane].append(making.gpa, .{ .row = row, .column = ends[0], .value = value });
            if (ends[1] != making.ground) try making.linear[plane].append(making.gpa, .{ .row = row, .column = ends[1], .value = -value });
        }
    }

    /// Uploads the pattern, the linear values and the lists of cells; returns the entries.
    pub fn pattern(making: *Making, queue: anytype, view: *View, matrix_rows: u32) !u32 {
        const gpa = making.gpa;
        const starts = try gpa.alloc(u32, @as(usize, matrix_rows) + 1);
        defer gpa.free(starts);
        @memset(starts, 0);
        // Every column a row is stamped in, its diagonal first, then each once.
        for (starts[1 .. making.n + 1]) |*count| count.* = 1;
        for (making.kinds.items) |kind| for (kind.rows, 0..) |row, at| {
            if (row == none) continue;
            for (0..kind.record.unknown_count) |column| starts[row + 1] += @intFromBool(kind.entries[kind.pair(at, column)] != none);
        };
        for (making.linear) |list| for (list.items) |stamp| {
            starts[stamp.row + 1] += 1;
        };
        for (starts[1..], starts[0..matrix_rows]) |*end, start| end.* += start;
        const columns = try gpa.alloc(u32, starts[matrix_rows]);
        defer gpa.free(columns);
        const ends = try gpa.dupe(u32, starts[0..matrix_rows]);
        defer gpa.free(ends);
        for (0..making.n) |row| {
            columns[ends[row]] = @intCast(row);
            ends[row] += 1;
        }
        const Rows = struct {
            starts: []u32,
            ends: []u32,
            columns: []u32,

            fn meet(rows: @This(), row: u32, column: u32) void {
                if (std.mem.findScalar(u32, rows.columns[rows.starts[row]..rows.ends[row]], column) != null) return;
                rows.columns[rows.ends[row]] = column;
                rows.ends[row] += 1;
            }
        };
        const met: Rows = .{ .starts = starts, .ends = ends, .columns = columns };
        for (making.kinds.items) |kind| for (kind.rows, 0..) |row, at| for (0..kind.record.unknown_count) |column| {
            const own = kind.entries[kind.pair(at, column)];
            if (own != none) met.meet(row, own);
        };
        for (making.linear) |list| for (list.items) |stamp| met.meet(stamp.row, stamp.column);
        var entries: u32 = 0;
        for (0..matrix_rows) |row| {
            const own = columns[starts[row]..ends[row]];
            std.mem.sort(u32, own, {}, std.sort.asc(u32));
            starts[row] = entries;
            std.mem.copyForwards(u32, columns[entries..][0..own.len], own);
            entries += @intCast(own.len);
        }
        starts[matrix_rows] = entries;
        const found: Entry = .{ .starts = starts, .columns = columns[0..entries] };
        view.entry_starts = try put(queue, u32, starts);
        view.entry_columns = try put(queue, u32, columns[0..entries]);
        const diagonal = try gpa.alloc(u32, making.n);
        defer gpa.free(diagonal);
        for (diagonal, 0..) |*entry, row| entry.* = found.at(@intCast(row), @intCast(row));
        view.diagonal = try put(queue, u32, diagonal);
        for (making.linear, 0..) |list, plane| {
            const values = try gpa.alloc(f64, entries);
            defer gpa.free(values);
            @memset(values, 0);
            for (list.items) |stamp| values[found.at(stamp.row, stamp.column)] += stamp.value;
            (if (plane == 0) &view.entry_g else &view.entry_c).* = try put(queue, f64, values);
        }
        for (making.kinds.items) |kind| for (kind.rows, 0..) |row, at| for (0..kind.record.unknown_count) |column| {
            const entry = &kind.entries[kind.pair(at, column)];
            if (entry.* != none) entry.* = found.at(row, entry.*);
        };
        // The view's lists: the rows' currents and charges, the entries of G and of C, each its terms in the outputs' order.
        for ([4]abi.Plane{ .f, .q, .g, .c }, 0..) |plane, which| {
            const next = try gpa.alloc(u32, @as(usize, if (which < 2) matrix_rows else entries) + 1);
            defer gpa.free(next);
            @memset(next, 0);
            var terms: []u32 = &.{};
            defer gpa.free(terms);
            // Counted, then given: `next[d + 1]` is where destination `d`'s next term goes, and so, in the end, where `d + 1` begins.
            for ([_]bool{ true, false }) |counts| {
                for (making.kinds.items) |kind| for (kind.outputs, 0..) |output, at| {
                    if (output.plane != plane) continue;
                    var buffer: [assembly.places_max]assembly.Place = undefined;
                    for (assembly.placesOf(kind.record, output, &buffer)) |place| {
                        const into = if (place.column) |column| kind.entries[(@as(usize, place.row) * kind.record.unknown_count + column) * kind.instances ..] else kind.rows[place.row * kind.instances ..];
                        for (into[0..kind.instances], 0..) |to, instance| {
                            if (to == none) continue;
                            if (!counts) terms[next[to + 1]] = kind.first_of[at] + @as(u32, @intCast(instance)) | @as(u32, @intFromBool(place.minus)) << 31;
                            next[to + 1] += 1;
                        }
                    }
                };
                if (!counts) break;
                var sum: u32 = 0;
                for (next[1..]) |*own| {
                    sum += own.*;
                    own.* = sum - own.*;
                }
                terms = try gpa.alloc(u32, sum);
            }
            view.starts[which] = try put(queue, u32, next);
            view.terms[which] = try put(queue, u32, terms);
        }
        return entries;
    }
};

/// The entries by rows.
const Entry = struct {
    starts: []const u32,
    columns: []const u32,

    fn at(entry: Entry, row: u32, column: u32) u32 {
        return entry.starts[row] + @as(u32, @intCast(std.mem.findScalar(u32, entry.columns[entry.starts[row]..entry.starts[row + 1]], column).?));
    }
};

/// The rows of a layout's plane that batch `index` reads: unknown after unknown, an instance each.
pub fn entriesOf(laid: assembly.Layout, index: usize) []const u32 {
    const end = if (index + 1 < laid.offsets.len) laid.offsets[index + 1].first_unknown else laid.entries.len;
    return laid.entries[laid.offsets[index].first_unknown..end];
}
