//! Where the outputs of a four-terminal kernel sit among its staged ones, its inner nodes'
//! too: a batch in, its shape out, or null for one of another build; and
//! which of them replay on a budget, those the rule was judged for. The
//! planner asks here too, so that what it counts is what replays.
//! Cites: docs/DECISIONS.md RB3, RB5 and DN1.
//!
//! Contents:
//! - `pub const nodes_max`, `pub const sides_max`: the most inner nodes of a shape, and with them its directions.
//! - `pub const Shape = struct`: one batch's.
//!     - `pub const absent`: the place of an output the card makes zero.
//!     - `pub fn of(batch: Batch) ?Shape`
//!     - `pub fn judged(batch: Batch) bool`
//!     - `pub fn sides(shape: Shape) usize`
//!     - `pub fn sourceOf(shape: Shape, row: usize, column: usize, charges: bool) ?Source`
//!     - `pub fn rowOf(record: *const device.abi.Layout, site: u8) ?u8`
//! - `pub const Source = struct`: a staged partial and which of its places an entry of the transistor's block is.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const device = @import("device");
const solver = @import("solver");
const Batch = core.circuit.Batch;
const directions = solver.nonlinear.budget.directions;
const rows = solver.nonlinear.budget.rows;

/// The most inner nodes of a shape: BSIM4's gate, or its drain, its source and three of its body.
pub const nodes_max = 5;
/// Its directions then.
pub const sides_max = directions + nodes_max;

/// Where a kernel's outputs sit among its staged ones. Its sides are its terminals but the
/// reference, ascending, then its inner nodes: per side its unknown, its current, its charge and
/// their partials, `absent` for one the card makes zero.
pub const Shape = struct {
    unknown: [sides_max]u8,
    /// The device's unknown the others' potentials are taken against.
    reference: u8,
    node_count: u8,
    current: [sides_max]u8,
    charge: [sides_max]u8,
    conductance: [sides_max][sides_max]u8,
    capacitance: [sides_max][sides_max]u8,

    /// The place of an output the card makes zero.
    pub const absent = std.math.maxInt(u8);

    /// The shape of `batch`, or null: a hand-written model, no kernel of four terminals
    /// one of which is its reference, more inner nodes, a current among its unknowns, a memory from step to step.
    pub fn of(batch: Batch) ?Shape {
        const kind = device.kindOf(batch);
        if (batch.plane != .iteration or device.handWrittenOf(kind) != null) return null;
        const record = device.layoutOf(kind);
        const n = record.unknown_count;
        if (record.state_count != 0 or record.flows != 0 or record.terminal_count != rows or n < rows or n > rows + nodes_max or record.reference >= rows or record.floating != (@as(u64, 1) << @intCast(n)) - 1) return null;
        for (batch.merges, 0..) |root, unknown| if (root != unknown) return null;
        var shape: Shape = .{ .unknown = @splat(absent), .reference = record.reference, .node_count = @intCast(n - rows), .current = @splat(absent), .charge = @splat(absent), .conductance = @splat(@splat(absent)), .capacitance = @splat(@splat(absent)) };
        var next: usize = 0;
        for (0..n) |unknown| if (unknown != record.reference) {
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
            place.* = @intCast(at);
        }
        return shape;
    }

    /// Whether replay takes `batch`, which has a shape: its model is the one the rule was judged for.
    pub fn judged(batch: Batch) bool {
        const record = device.layoutOf(device.kindOf(batch));
        return record.limits and std.mem.startsWith(u8, std.mem.span(record.name), "bsim4va");
    }

    /// Its directions: the terminals' and its inner nodes'.
    pub fn sides(shape: Shape) usize {
        return directions + @as(usize, shape.node_count);
    }

    /// A partial that enters entry (`row`, `column`) of the block of a shape without inner nodes, of a
    /// charge only where `charges`; null for an entry none enters.
    pub fn sourceOf(shape: Shape, row: usize, column: usize, charges: bool) ?Source {
        assert(shape.node_count == 0);
        const planes = [2]*const [sides_max][sides_max]u8{ &shape.conductance, &shape.capacitance };
        for (planes[0 .. 1 + @as(usize, @intFromBool(charges))]) |plane| {
            for (plane[0..directions], 0..) |partials, r| for (partials[0..directions], 0..) |output, k| {
                if (output == absent or (row != r and row != directions) or (column != k and column != directions)) continue;
                // `placesOf`: the terminal's row, then the reference's; in each the column, then the reference's.
                return .{ .output = output, .place = 2 * @as(u8, @intFromBool(row == directions)) + @intFromBool(column == directions) };
            };
        }
        return null;
    }

    /// The one row the charge of `site` is stamped into and returned to the reference from, or null.
    pub fn rowOf(record: *const device.abi.Layout, site: u8) ?u8 {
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

    // ---- private ----

    fn directionOf(shape: Shape, unknown: u8) ?usize {
        return std.mem.findScalar(u8, shape.unknown[0..shape.sides()], unknown);
    }
};

/// Staged output `output`, and which of the places it enters (`assembly.placesOf`).
pub const Source = struct { output: u8, place: u8 };
