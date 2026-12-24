//! Which batches replay on a budget, and where a replaying model's outputs
//! sit among its staged ones: a batch in, its shape out, or null for a
//! model the rule was not judged for or a card with nodes of its own. The
//! planner asks here too, so that what it counts is what replays.
//! Cites: docs/DECISIONS.md RB3 and RB5.
//!
//! Contents:
//! - `pub const Shape = struct`: one batch's.
//!     - `pub const absent`: the place of an output the card makes zero.
//!     - `pub fn of(batch: Batch) ?Shape`
//!     - `pub fn sourceOf(shape: Shape, row: usize, column: usize, charges: bool) ?Source`
//! - `pub const Source = struct`: a staged partial and which of its places an entry of the transistor's block is.

const std = @import("std");
const core = @import("core");
const device = @import("device");
const solver = @import("solver");
const staged = @import("staged.zig");
const Batch = core.circuit.Batch;
const directions = solver.nonlinear.budget.directions;
const rows = solver.nonlinear.budget.rows;

/// Where a replaying model's outputs sit among its staged ones: per
/// direction its unknown; per row its current, its charge and their
/// partials, `absent` for one the card makes zero.
pub const Shape = struct {
    /// The unknown of each direction, then the reference.
    unknown: [rows]u8,
    current: [directions]u8,
    charge: [directions]u8,
    conductance: [directions][directions]u8,
    capacitance: [directions][directions]u8,

    /// The place of an output the card makes zero.
    pub const absent = std.math.maxInt(u8);

    /// The shape of `batch`, or null where the rule was not judged for its model.
    pub fn of(batch: Batch) ?Shape {
        const kind = device.kindOf(batch);
        if (device.handWrittenOf(kind) != null) return null;
        const record = device.layoutOf(kind);
        if (!std.mem.startsWith(u8, std.mem.span(record.name), "bsim4va")) return null;
        if (!record.limits or record.state_count != 0 or record.unknown_count != rows or record.terminal_count != rows or record.floating != (1 << rows) - 1) return null;
        for (batch.merges, 0..) |root, unknown| if (root != unknown) return null;
        var shape: Shape = .{ .unknown = undefined, .current = @splat(absent), .charge = @splat(absent), .conductance = @splat(@splat(absent)), .capacitance = @splat(@splat(absent)) };
        shape.unknown[directions] = record.reference;
        var next: usize = 0;
        for (0..rows) |unknown| if (unknown != record.reference) {
            shape.unknown[next] = @intCast(unknown);
            next += 1;
        };
        for (record.outputs[0..record.linearize_count], 0..) |output, at| {
            const charged = output.plane == .q or output.plane == .c;
            const r = shape.directionOf(if (charged) rowOf(record, output.row) orelse return null else output.row) orelse return null;
            const place = switch (output.plane) {
                .f => &shape.current[r],
                .q => &shape.charge[r],
                .g => &shape.conductance[r][shape.directionOf(output.column) orelse return null],
                .c => &shape.capacitance[r][shape.directionOf(output.column) orelse return null],
            };
            if (place.* != absent) return null;
            // `Source.place` counts all four places of a partial.
            var buffer: [staged.places_max]staged.Place = undefined;
            if ((output.plane == .g or output.plane == .c) and staged.placesOf(record, output, &buffer).len != 4) return null;
            place.* = @intCast(at);
        }
        return shape;
    }

    /// A partial that enters entry (`row`, `column`) of the block, of a
    /// charge only where `charges`; null for an entry none enters.
    pub fn sourceOf(shape: Shape, row: usize, column: usize, charges: bool) ?Source {
        const planes = [2]*const [directions][directions]u8{ &shape.conductance, &shape.capacitance };
        for (planes[0 .. 1 + @as(usize, @intFromBool(charges))]) |plane| {
            for (plane, 0..) |partials, r| for (partials, 0..) |output, k| {
                if (output == absent or (row != r and row != directions) or (column != k and column != directions)) continue;
                // `placesOf`: the terminal's row, then the reference's; in each the column, then the reference's.
                return .{ .output = output, .place = 2 * @as(u8, @intFromBool(row == directions)) + @intFromBool(column == directions) };
            };
        }
        return null;
    }

    // ---- private ----

    fn directionOf(shape: Shape, unknown: u8) ?usize {
        return std.mem.findScalar(u8, shape.unknown[0..directions], unknown);
    }

    /// The one row the charge of `site` is stamped into and returned to the reference from, or null.
    fn rowOf(record: *const device.abi.Layout, site: u8) ?u8 {
        var into: ?u8 = null;
        var returned = false;
        for (record.q_stamps[0..record.q_stamp_count]) |stamp| {
            if (stamp.site != site) continue;
            if (stamp.minus) {
                if (returned or stamp.row != record.reference) return null;
                returned = true;
            } else {
                if (into != null) return null;
                into = stamp.row;
            }
        }
        return if (returned) into else null;
    }
};

/// Staged output `output`, and which of the places it enters (`assembly.placesOf`).
pub const Source = struct { output: u8, place: u8 };
