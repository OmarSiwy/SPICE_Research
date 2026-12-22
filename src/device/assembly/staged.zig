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
//! - `pub fn of(arena: Allocator, batch: Batch) Allocator.Error!Staged`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Batch = @import("core").circuit.Batch;
const device = @import("device");
const abi = device.abi;

/// What one batch stages per instance.
pub const Staged = struct {
    /// The staged outputs of `linearize`, in the record's order: rows and
    /// columns are unknowns the card leaves free.
    outputs: []const abi.Output,
    /// Per output of the model's `linearize`, the staged one it is added
    /// into (`abi.Chunk.places`); empty when each is its own.
    places: []const u16,
    /// The same for `residual`, whose staged outputs are the `f` and `q` ones.
    residual_places: []const u16,
};

/// What `batch` stages. Slices live in `arena` or are the record's own.
pub fn of(arena: Allocator, batch: Batch) Allocator.Error!Staged {
    const record = device.layoutOf(device.kindOf(batch));
    const all = record.outputs[0..record.linearize_count];
    const merges_none = for (batch.merges, 0..) |root, unknown| {
        if (root != unknown) break false;
    } else true;
    if (merges_none) return .{ .outputs = all, .places = &.{}, .residual_places = &.{} };
    assert(batch.merges.len == record.unknown_count);
    const outputs = try arena.alloc(abi.Output, all.len);
    const places = try arena.alloc(u16, all.len);
    const residual_places = try arena.alloc(u16, record.residual_count);
    var staged: u16 = 0;
    var residuals: u16 = 0;
    for (all, places) |given, *place| {
        const output = merged(batch.merges, given);
        place.* = for (outputs[0..staged], 0..) |known, at| {
            if (std.meta.eql(known, output)) break @intCast(at);
        } else staged;
        if (place.* == staged) {
            outputs[staged] = output;
            staged += 1;
        }
        if (output.plane != .f and output.plane != .q) continue;
        // The `f` and `q` outputs alone, numbered in the same order.
        var position: u16 = 0;
        for (outputs[0..place.*]) |known| position += @intFromBool(known.plane == .f or known.plane == .q);
        residual_places[residuals] = position;
        residuals += 1;
    }
    assert(residuals == record.residual_count);
    return .{ .outputs = outputs[0..staged], .places = places, .residual_places = residual_places };
}

// ---- private ----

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
