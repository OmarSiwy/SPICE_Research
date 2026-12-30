//! A machine measured for forecasts: the planner's machine file, the stage
//! rows of whole runs, a graphics card's prices, and the hardware they were taken on, measured, saved
//! as one text and read back. Where the text is kept is the caller's: it
//! gives a writer, and the text it stored. A calibration taken on other
//! hardware is used as borrowed, never as this machine's.
//! Cites: docs/DECISIONS.md FC3, FC8; docs/ARCHITECTURE.md section 14 (the machine file).
//!
//! Contents:
//! - `pub const Calibration = struct`: one machine, measured.
//! - `pub const ParseError`: why `parse` refused.
//! - `pub const Sizes = struct`: what a calibration times.
//! - `pub const everyday: Sizes`, `pub const quick: Sizes`: the size sets.
//! - `pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, sizes: Sizes) !Calibration`
//! - `pub fn write(calibration: Calibration, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub fn parse(gpa: Allocator, arena: Allocator, source: [:0]const u8) ParseError!Calibration`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const calibrate = @import("calibrate");
const forecast = @import("forecast");
const plan = @import("plan");
const cards = @import("card.zig");
const reference = @import("reference.zig");

/// One machine, measured.
pub const Calibration = struct {
    /// What the machine said it was; `Hardware.same` holds it against what one says now.
    hardware: calibrate.hardware.Hardware,
    machine: plan.machine.Machine,
    stages: forecast.Stages,
    /// Of the card that is there; null for none, and then none is ever asked for.
    card: ?forecast.Card = null,
};

/// Why `parse` refused.
pub const ParseError = error{
    OutOfMemory,
    /// The text is no calibration of this version's schema.
    ParseZon,
    /// The text parsed, and holds a machine or rows no price can be read from.
    InvalidMachine,
};

/// What a calibration times: the machine file's rows, the reference runs, and whether a card.
pub const Sizes = struct { machine: calibrate.Options, reference: reference.Sizes, card: bool = false };

/// The machine file up to 10,000 devices a pass, and the whole reference: what a user waits for.
pub const everyday: Sizes = everyday: {
    var sizes: Sizes = .{ .machine = calibrate.full, .reference = reference.full, .card = true };
    sizes.machine.host.instances = sizes.machine.host.instances[0..4];
    sizes.machine.host.repeats = 5;
    break :everyday sizes;
};
/// Seconds, for tests alone: its chain of 20 transistors says nothing of a
/// circuit that sleeps, or of one of 10,000.
pub const quick: Sizes = .{ .machine = calibrate.quick, .reference = reference.quick };

/// Measures this machine: the planner's rows first, then whole runs
/// against them. Every slice of the result lives in `arena`; `gpa` holds
/// nothing on return. Errors: `calibrate.measure`'s and `reference.measure`'s.
pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, sizes: Sizes) !Calibration {
    const machine = try calibrate.measure(gpa, arena, io, sizes.machine);
    var hardware = try calibrate.hardware.now(gpa, arena, io);
    // The cores it was measured on: how many a process may use can change meanwhile.
    hardware.cores = machine.host.cores.?.value;
    // Three times at most, for a stall seldom comes twice in a few seconds; then the caller hears of it.
    const stages = for (0..2) |_| {
        break reference.measure(gpa, arena, io, &machine, sizes.reference) catch |err| if (err == error.Disturbed) continue else return err;
    } else try reference.measure(gpa, arena, io, &machine, sizes.reference);
    // A clock that was disturbed gives no price, and then no card is chosen.
    const card = if (sizes.card) try cards.measure(gpa, arena, io, &machine) else null;
    return .{ .hardware = hardware, .machine = machine, .stages = stages, .card = if (card != null and card.?.flawed()) null else card };
}

/// Writes `calibration` as the text `parse` reads.
/// Asserts that neither its machine nor its rows have a flaw.
pub fn write(calibration: Calibration, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(plan.machine.flaw(&calibration.machine) == null);
    assert(!calibration.stages.flawed());
    // The serializer walks the schema's types at compile time, past the default quota.
    @setEvalBranchQuota(20_000);
    try std.zon.stringify.serialize(calibration, .{ .emit_default_optional_fields = false }, writer);
    try writer.writeByte('\n');
}

/// Reads the text `write` wrote. Every slice of the result lives in
/// `arena`; `gpa` holds nothing on return.
pub fn parse(gpa: Allocator, arena: Allocator, source: [:0]const u8) ParseError!Calibration {
    @setEvalBranchQuota(20_000);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const calibration = try std.zon.parse.fromSlice(Calibration, .{ .gpa = gpa, .arena = arena, .source = source, .diagnostics = &diagnostics });
    if (plan.machine.flaw(&calibration.machine) != null or calibration.stages.flawed()) return error.InvalidMachine;
    if (calibration.card) |card| if (card.flawed()) return error.InvalidMachine;
    return calibration;
}
