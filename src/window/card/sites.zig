//! The charges that bound a step of a window on a card: the host window's own list of them (`assembly.StepCharges`), so
//! that a model's rule, a multiplier and the copies of a folded circuit stand in one place, in; the same charges by
//! their cells and partials on the card, out.
//! Cites: `src/device/assembly/step_charges.zig`.
//!
//! Contents:
//! - `pub const Sites = struct`
//!     - `pub fn deinit(sites: *Sites, gpa: Allocator) void`
//!     - `pub fn ofDevices(sites: *Sites, gpa: Allocator, making: *const Making, asked: Asked, batches: []const Placed) !u32`

const std = @import("std");
const layout = @import("view.zig");
const matrix = @import("matrix.zig");
const Asked = @import("tables.zig").Asked;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Making = matrix.Making;
const Placed = matrix.Placed;

/// The sites that bound a step, as the view has them: the devices', then the capacitors'.
pub const Sites = struct {
    cells: std.ArrayList([4]u32) = .empty,
    rows: std.ArrayList([4]u32) = .empty,
    scale: std.ArrayList(f64) = .empty,
    terms: std.ArrayList(layout.Term) = .empty,

    /// Frees the lists.
    pub fn deinit(sites: *Sites, gpa: Allocator) void {
        inline for (.{ &sites.cells, &sites.rows, &sites.scale, &sites.terms }) |list| list.deinit(gpa);
    }

    /// The devices' charges that the host's window bounds a step by, by their cells and partials here. First those of one charge
    /// with three partials against the reference, whose number it returns; then the others, such as BSIM-CMG's source, which
    /// returns what the three nodes beside it hold.
    pub fn ofDevices(sites: *Sites, gpa: Allocator, making: *const Making, asked: Asked, batches: []const Placed) !u32 {
        const columns = asked.charges.columns;
        var plain: u32 = 0;
        for ([_]bool{ true, false }) |wants_plain| {
            var next: usize = 0;
            while (next < columns.len) {
                const first = columns[next];
                const from = next;
                while (next < columns.len and columns[next].charge == first.charge) next += 1;
                const kind = &making.kinds.items[batches[first.batch].kind];
                const record = kind.record;
                const outputs = kind.outputs;
                // The charges summed, each with its sign, then their partials.
                var found: [found_max]struct { output: usize, column: u8, minus: bool } = undefined;
                var count: usize = 0;
                for (columns[from..next]) |column| {
                    assert(!column.pending and count < found.len);
                    found[count] = .{ .output = (column.cell - asked.layout.offsets[column.batch].first_cell) / column.count, .column = 0, .minus = column.sign < 0 };
                    count += 1;
                }
                const summed = count;
                var floats = true;
                for (0..summed) |charge| for (outputs, 0..) |output, at| {
                    if (output.plane != .c or output.row != outputs[found[charge].output].row) continue;
                    floats = floats and record.floating >> @intCast(output.column) & 1 == 1;
                    found[count] = .{ .output = at, .column = output.column, .minus = found[charge].minus };
                    count += 1;
                };
                if (wants_plain != (summed == 1 and count == 4 and floats and !found[0].minus)) continue;
                for (asked.charges.scales[first.charge..][0..first.count], batches[first.batch].first..) |scale, instance| {
                    const own = making.points.items[kind.first_point + instance ..];
                    if (wants_plain) {
                        var cells: [4]u32 = undefined;
                        for (&cells, found[0..4]) |*cell, one| cell.* = kind.first_of[one.output] + @as(u32, @intCast(instance));
                        try sites.cells.append(gpa, cells);
                        try sites.rows.append(gpa, .{ own[found[1].column * kind.instances], own[found[2].column * kind.instances], own[found[3].column * kind.instances], own[record.reference * kind.instances] });
                    } else {
                        const start: u32 = @intCast(sites.terms.items.len);
                        for (found[0..count], 0..) |one, at| {
                            var term: layout.Term = .{ .at = kind.first_of[one.output] + @as(u32, @intCast(instance)) | @as(u32, @intFromBool(one.minus)) << 31 };
                            if (at >= summed) {
                                term.row = own[one.column * kind.instances];
                                term.against = if (record.floating >> @intCast(one.column) & 1 == 1) own[record.reference * kind.instances] else making.ground;
                            }
                            try sites.terms.append(gpa, term);
                        }
                        try sites.cells.append(gpa, .{ start, start + @as(u32, @intCast(summed)), start + @as(u32, @intCast(count)), 0 });
                        try sites.rows.append(gpa, @splat(0));
                    }
                    try sites.scale.append(gpa, scale);
                }
            }
            if (wants_plain) plain = @intCast(sites.cells.items.len);
        }
        return plain;
    }
};

/// The most charges and partials that one site sums: a few charges of a model of thirty unknowns.
const found_max = 1024;
