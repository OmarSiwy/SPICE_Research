//! Which of a circuit's noise sources an analysis carries, and the ones it
//! leaves out: a circuit and what the analysis carries in; one row per batch
//! and source left out. A tabled source is in no density (DECISIONS M10); a
//! flicker one is in none of an analysis that folds or steps white noise
//! alone. A noise figure is then too small, so a run names them all (NO1). A
//! source is listed because its model has it, whether or not its card turns
//! it on.
//! Cites: docs/DEVICE_INTERFACE.md section 7, V18; docs/DECISIONS.md M10, NO1,
//! NO2; docs/ARCHITECTURE.md 18.1 (which model has which source).
//!
//! Contents:
//! - `pub const Carried = enum`: the kinds of generator an analysis carries.
//!     - `pub fn holds(carried: Carried, kind: abi.NoiseKind) bool`
//! - `pub const Omission = struct`: one source of one batch.
//! - `pub fn tabled(kind: models.Kind) ?[]const u8`: a source of a model that is in no density of any analysis.
//! - `pub fn omittedNoise(arena: Allocator, circuit: *const Circuit, carried: Carried) Allocator.Error![]const Omission`

const std = @import("std");
const Allocator = std.mem.Allocator;
const Circuit = @import("core").circuit.Circuit;
const abi = @import("model_abi");
const batches = @import("batch.zig");
const models = @import("models.zig");

/// The kinds of noise generator an analysis carries.
pub const Carried = enum {
    white,
    white_and_flicker,

    /// Whether a generator of `kind` is carried: a table over frequency by none.
    pub fn holds(carried: Carried, kind: abi.NoiseKind) bool {
        // Each carries the kinds up to its own number: white 0, flicker 1, and the tables behind them.
        return @backingInt(kind) <= @backingInt(carried);
    }
};

/// One noise source in no density of a run: `source` of every device of
/// batch `batch`, as the model names it; `model` is the model's own name where a kernel runs it.
pub const Omission = struct {
    model: []const u8,
    batch: u32,
    /// Devices `0 .. devices` of the batch, each with one.
    devices: u32,
    source: []const u8,
};

/// The first noise source of the model of `kind` that is a table over frequency, which no analysis carries; null for none.
pub fn tabled(kind: models.Kind) ?[]const u8 {
    const record = models.layoutOf(kind);
    if (record.omitted_count > 0) return std.mem.span(record.omitted[0].name);
    return for (record.generators[0..record.generator_count]) |generator| {
        if (!Carried.holds(.white_and_flicker, generator.kind)) break std.mem.span(generator.name);
    } else null;
}

/// Every noise source of `circuit`'s devices that an analysis carrying
/// `carried` leaves out, batch by batch. The list lives in `arena`, its
/// names as long as the program.
pub fn omittedNoise(arena: Allocator, circuit: *const Circuit, carried: Carried) Allocator.Error![]const Omission {
    var list: std.ArrayList(Omission) = .empty;
    for (circuit.batches, 0..) |batch, index| {
        const kind = batches.kindOf(batch);
        const record = models.layoutOf(kind);
        const row: Omission = .{
            .model = std.mem.span(models.layoutOf(models.modelOfKernel(kind)).name),
            .batch = @intCast(index),
            .devices = batch.instance_count,
            .source = "",
        };
        for (record.generators[0..record.generator_count]) |generator| if (!carried.holds(generator.kind)) {
            try list.append(arena, row);
            list.items[list.items.len - 1].source = std.mem.span(generator.name);
        };
        for (record.omitted[0..record.omitted_count]) |source| {
            try list.append(arena, row);
            list.items[list.items.len - 1].source = std.mem.span(source.name);
        }
    }
    return list.items;
}
