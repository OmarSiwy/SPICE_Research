//! The noise sources a circuit's devices have and this core leaves out: a
//! circuit in; one row per batch and source out. The device contract's
//! `noise` has no frequency, so the model library maps thermal and shot
//! generators alone (DECISIONS M10, NO1); a flicker or a tabled one is in no
//! density, and a noise figure at low frequency is then too small. A source
//! is listed because its model has it, whether or not its card turns it on.
//! Cites: docs/DEVICE_INTERFACE.md section 7, V18; docs/DECISIONS.md M10, NO1.
//!
//! Contents:
//! - `pub const Omission = struct`: one source of one batch.
//! - `pub fn omittedNoise(arena: Allocator, circuit: *const Circuit) Allocator.Error![]const Omission`

const std = @import("std");
const Allocator = std.mem.Allocator;
const Circuit = @import("core").circuit.Circuit;
const batches = @import("batch.zig");
const models = @import("models.zig");

/// One noise source in no density of a run: `source` of every device of
/// batch `batch`, as the model names it; `model` is the model's own name where a kernel runs it.
pub const Omission = struct {
    model: []const u8,
    batch: u32,
    /// Devices `0 .. devices` of the batch, each with one.
    devices: u32,
    source: []const u8,
};

/// Every noise source of `circuit`'s devices that no density holds, batch by
/// batch. The list lives in `arena`, its names as long as the program.
pub fn omittedNoise(arena: Allocator, circuit: *const Circuit) Allocator.Error![]const Omission {
    var list: std.ArrayList(Omission) = .empty;
    for (circuit.batches, 0..) |batch, index| {
        const kind = batches.kindOf(batch);
        const record = models.layoutOf(kind);
        for (record.omitted[0..record.omitted_count]) |source| try list.append(arena, .{
            .model = std.mem.span(models.layoutOf(models.modelOfKernel(kind)).name),
            .batch = @intCast(index),
            .devices = batch.instance_count,
            .source = std.mem.span(source.name),
        });
    }
    return list.items;
}
