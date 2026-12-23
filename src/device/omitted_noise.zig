//! Which of a circuit's noise sources an analysis carries, and the ones it
//! leaves out: a circuit and what the analysis carries in; one row per batch
//! and source left out. A tabled source is in no density (DECISIONS M10); a
//! flicker one is in none of an analysis that folds or steps white noise
//! alone. And some model files hold fewer sources than ngspice's model of the
//! same device, or none: no record says so, so they are listed here by hand.
//! A noise figure is then too small, so a run names them all (NO1). A
//! source is listed because its model has it, whether or not its card turns
//! it on.
//! Cites: docs/DEVICE_INTERFACE.md section 7, V18; docs/DECISIONS.md M10, NO1,
//! NO2; docs/ARCHITECTURE.md 18.1 (which model has which source); the
//! `*noi.c` and `*noise.c` files of ngspice 45.2.
//!
//! Contents:
//! - `pub const Carried = enum`: the kinds of generator an analysis carries.
//!     - `pub fn holds(carried: Carried, kind: abi.NoiseKind) bool`
//! - `pub const Omission = struct`: one source of one batch.
//! - `pub fn lackingIn(model: []const u8) []const []const u8`: the sources ngspice's model has and our file has not.
//! - `pub fn omittedNoise(arena: Allocator, circuit: *const Circuit, carried: Carried) Allocator.Error![]const Omission`

const std = @import("std");
const Allocator = std.mem.Allocator;
const Circuit = @import("core").circuit.Circuit;
const abi = @import("vera_abi");
const batches = @import("batch.zig");
const models = @import("models.zig");

/// The kinds of noise generator an analysis carries.
pub const Carried = enum {
    white,
    white_and_flicker,

    /// Whether a generator of `kind` is carried.
    pub fn holds(carried: Carried, kind: abi.NoiseKind) bool {
        return kind == .white or carried == .white_and_flicker;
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

/// One model file with fewer noise sources than ngspice's model.
const Lacking = struct { model: []const u8, sources: []const []const u8 };

/// Every such file of `models/`, but for the devices ngspice has no noise for.
const lacking = [_]Lacking{
    .{ .model = "bsim3", .sources = &.{ "rd", "rs", "id", "1overf" } },
    .{ .model = "b3soidd", .sources = &.{ "rd", "rs", "id", "1overf", "fb" } },
    .{ .model = "b3soifd", .sources = &.{ "rd", "rs", "id", "1overf", "fb" } },
    .{ .model = "vdmos", .sources = &.{ "rd", "rs", "id", "1overf" } },
    .{ .model = "resistor", .sources = &.{"1overf"} },
    .{ .model = "vswitch", .sources = &.{"thermal"} },
    .{ .model = "cswitch", .sources = &.{"thermal"} },
};

/// The noise sources, by ngspice's names, that ngspice's model of the device
/// has and the model file `models/<model>.va` does not write.
pub fn lackingIn(model: []const u8) []const []const u8 {
    for (lacking) |one| if (std.mem.eql(u8, one.model, model)) return one.sources;
    return &.{};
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
        for (lackingIn(row.model)) |source| {
            try list.append(arena, row);
            list.items[list.items.len - 1].source = source;
        }
    }
    return list.items;
}

// ---- tests ----

const testing = std.testing;

test "no model of this build writes a source its file is listed as lacking" {
    // Oracle: the generators of the model's own record: a file that gains a source leaves the list.
    try testing.expectEqualStrings("1overf", lackingIn("bsim3")[3]);
    try testing.expectEqual(0, lackingIn("bsim4va").len);
    for (std.enums.values(models.Kind)) |kind| {
        const record = models.layoutOf(kind);
        for (lackingIn(std.mem.span(record.name))) |source| for (record.generators[0..record.generator_count]) |generator| {
            try testing.expect(!std.mem.eql(u8, source, std.mem.span(generator.name)));
        };
    }
}
