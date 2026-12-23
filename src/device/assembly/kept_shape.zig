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

const std = @import("std");
const core = @import("core");
const device = @import("device");
const solver = @import("solver");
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
            // A charge's row is the one its site is stamped into; it returns to the reference.
            const row = if (output.plane == .q or output.plane == .c) for (record.q_stamps[0..record.q_stamp_count]) |stamp| {
                if (stamp.site == output.row and !stamp.minus) break stamp.row;
            } else return null else output.row;
            const r = shape.directionOf(row) orelse return null;
            const place: u8 = @intCast(at);
            switch (output.plane) {
                .f => shape.current[r] = place,
                .q => shape.charge[r] = place,
                .g => shape.conductance[r][shape.directionOf(output.column) orelse return null] = place,
                .c => shape.capacitance[r][shape.directionOf(output.column) orelse return null] = place,
            }
        }
        return shape;
    }

    // ---- private ----

    fn directionOf(shape: Shape, unknown: u8) ?usize {
        return std.mem.findScalar(u8, shape.unknown[0..directions], unknown);
    }
};
