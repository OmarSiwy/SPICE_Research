//! What each batch stages per instance: a batch and its model's layout
//! record in; the outputs of `linearize` over the unknowns the batch's card
//! leaves free, and where each of the model's own outputs is added, out. A
//! card that merges unknowns (a MOS without parasitic resistance: 18
//! unknowns, 4 of them its own) gives the circuit one row and one column a
//! merged set, so its outputs are summed as they are staged: 45 cells an
//! instance for BSIM4 instead of 142, and as many terms for every pull map.
//! Built once per topology.
//! Cites: docs/DECISIONS.md M8 (the merges) and VK4; docs/DEVICE_INTERFACE.md
//! section 4 (the staging order).
//!
//! Contents:
//! - `pub const Staged = struct`: what one batch stages.
//! - `pub const Move = struct`: how a staged charge goes with an unknown.
//! - `pub const Place = struct`, `pub const places_max`: where an output enters a plane.
//! - `pub fn of(arena: Allocator, batch: Batch) Allocator.Error!Staged`
//! - `pub fn mixtureOf(arena: Allocator, batch: Batch) Allocator.Error!?*const Mixture`
//! - `pub fn placesOf(record: *const abi.Layout, output: abi.Output, buffer: *[places_max]Place) []const Place`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Batch = @import("core").circuit.Batch;
const device = @import("device");
const abi = device.abi;
const contract = device.contract;
const Mixture = @import("kernel").mixture.Mixture;

/// What one batch stages per instance.
pub const Staged = struct {
    /// The staged outputs of `linearize`, in the record's order: rows and
    /// columns are unknowns the card leaves free.
    outputs: []const abi.Output,
    /// Per output of the model's `linearize`, the staged one it is added
    /// into (`abi.Chunk.places`); empty when each is its own.
    places: []const u16,
    /// Per staged output how many places it enters (`placesOf`).
    place_counts: []const u16,
    /// Every partial that moves a staged charge, in the outputs' order: what a displacement of the unknowns is taken along (`moved_charges.moveCharges`).
    moves: []const Move,
    /// What the cards of a batch of several differ in; null for a batch of one card, or whose model has no kernel.
    mixture: ?*const Mixture = null,
};

/// A staged charge and a partial of it, by their places among the staged outputs, and the unknown it is by; where that
/// floats with the model's reference, the reference's own displacement counts against it (`placesOf`).
pub const Move = struct { charge: u16, partial: u16, column: u8, floats: bool };

/// One place an output enters a plane: a row, a column for a partial, and
/// whether negated.
pub const Place = struct { row: u8, column: ?u8, minus: bool };

/// The most places one output has: two rows for each of 64 unknowns it may
/// stamp, each with its column and the reference's.
pub const places_max = 4 * contract.unknowns_max;

/// What `batch` stages. Slices live in `arena` or are the record's own.
pub fn of(arena: Allocator, batch: Batch) Allocator.Error!Staged {
    const record = device.layoutOf(device.kindOf(batch));
    const all = record.outputs[0..record.linearize_count];
    const merges_none = for (batch.merges, 0..) |root, unknown| {
        if (root != unknown) break false;
    } else true;
    if (merges_none) return .{ .outputs = all, .places = &.{}, .place_counts = try countsOf(arena, record, all), .moves = try movesOf(arena, record, all), .mixture = try mixtureOf(arena, batch) };
    assert(batch.merges.len == record.unknown_count);
    assert(record.reference == abi.no_row); // a kernel's unknowns are merged already, and `Coupling` names them
    const outputs = try arena.alloc(abi.Output, all.len);
    const places = try arena.alloc(u16, all.len);
    var staged: u16 = 0;
    for (all, places) |given, *place| {
        const output = merged(batch.merges, given);
        place.* = for (outputs[0..staged], 0..) |known, at| {
            if (std.meta.eql(known, output)) break @intCast(at);
        } else staged;
        if (place.* == staged) {
            outputs[staged] = output;
            staged += 1;
        }
    }
    return .{ .outputs = outputs[0..staged], .places = places, .place_counts = try countsOf(arena, record, outputs[0..staged]), .moves = try movesOf(arena, record, outputs[0..staged]) };
}

/// What the cards of `batch` differ in, where it has several of a kernel, whose constants lie behind its model's words; else null. Slices live in `arena`.
pub fn mixtureOf(arena: Allocator, batch: Batch) Allocator.Error!?*const Mixture {
    const kind = device.kindOf(batch);
    if (batch.parts.len < 2 or batch.instance_count == 0 or device.handWrittenOf(kind) != null) return null;
    const model = device.modelOfKernel(kind);
    if (model == kind) return null;
    const record = device.layoutOf(kind);
    assert(!record.limits_by_card);
    const mixture = try arena.create(Mixture);
    mixture.* = try .init(arena, batch, device.layoutOf(model).word_count + 1, record.word_count);
    return mixture;
}

/// Every place `output` of `record` enters: a current its own row, a charge
/// each row its site is stamped in, a partial its column in those rows. An
/// output of an unknown that floats with the record's reference is the
/// reference's too: a current negated in its row, a partial negated in its row and
/// its column, where the model has an entry there (`abi.Coupling`): elsewhere
/// those sums are zero whatever the device does.
pub fn placesOf(record: *const abi.Layout, output: abi.Output, buffer: *[places_max]Place) []const Place {
    const partial = output.plane == .g or output.plane == .c;
    var rows: [2 * contract.unknowns_max]struct { row: u8, minus: bool } = undefined;
    var row_count: usize = 0;
    if (output.plane == .f or output.plane == .g) {
        rows[0] = .{ .row = output.row, .minus = false };
        row_count = 1;
        if (record.floating >> @intCast(output.row) & 1 != 0) {
            rows[1] = .{ .row = record.reference, .minus = true };
            row_count = 2;
        }
    } else for (record.q_stamps[0..record.q_stamp_count]) |stamp| {
        if (stamp.site != output.row) continue;
        rows[row_count] = .{ .row = stamp.row, .minus = stamp.minus };
        row_count += 1;
    }
    const floats = partial and record.floating >> @intCast(output.column) & 1 != 0;
    const coupling = if (output.plane == .g) record.conductive else record.capacitive;
    var count: usize = 0;
    for (rows[0..row_count]) |row| {
        // The reference's own diagonal is minus its row, so it takes what its row takes.
        const own = row.row == record.reference;
        if (partial and own and coupling.columns >> @intCast(output.column) & 1 == 0) continue;
        buffer[count] = .{ .row = row.row, .column = if (partial) output.column else null, .minus = row.minus };
        count += 1;
        if (!floats or !own and coupling.rows >> @intCast(row.row) & 1 == 0) continue;
        buffer[count] = .{ .row = row.row, .column = record.reference, .minus = !row.minus };
        count += 1;
    }
    assert(count <= buffer.len);
    return buffer[0..count];
}

// ---- private ----

/// The moves of `outputs`; a constant capacitance stages no charge, and has none.
fn movesOf(arena: Allocator, record: *const abi.Layout, outputs: []const abi.Output) Allocator.Error![]const Move {
    const moves = try arena.alloc(Move, outputs.len);
    var count: usize = 0;
    for (outputs, 0..) |output, partial| {
        if (output.plane != .c) continue;
        const charge: u16 = for (outputs, 0..) |other, position| {
            if (other.plane == .q and other.row == output.row) break @intCast(position);
        } else continue;
        moves[count] = .{ .charge = charge, .partial = @intCast(partial), .column = output.column, .floats = record.floating >> @intCast(output.column) & 1 != 0 };
        count += 1;
    }
    return moves[0..count];
}

/// The number of places of each of `outputs`.
fn countsOf(arena: Allocator, record: *const abi.Layout, outputs: []const abi.Output) Allocator.Error![]const u16 {
    const counts = try arena.alloc(u16, outputs.len);
    var buffer: [places_max]Place = undefined;
    for (counts, outputs) |*count, output| count.* = @intCast(placesOf(record, output, &buffer).len);
    return counts;
}

/// `output` over the unknowns its own merge into; a charge's row is its site.
fn merged(merges: []const u8, output: abi.Output) abi.Output {
    return .{
        .plane = output.plane,
        .row = switch (output.plane) {
            .f, .g => merges[output.row],
            .q, .c => output.row,
        },
        .column = switch (output.plane) {
            .f, .q => 0,
            .g, .c => merges[output.column],
        },
    };
}
