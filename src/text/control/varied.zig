//! What a `.sens` varies of a deck's devices, and what it leaves out: the circuit and the deck's names for it in; the rows of the
//! core's table, and the elements of none in words, out.
//!
//! Contents:
//! - `pub fn gainsOf(arena: Allocator, built: *const Built) Allocator.Error!Devices`
//! - `pub fn leftOut(arena: Allocator, built: *const Built) Allocator.Error!?[]const u8`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const hidden = @import("netlist").place.hidden;
const Built = @import("netlist").place.Built;
const Devices = @FieldType(@import("session.zig").Row("sens"), "devices");

/// The sources whose gain is a parameter of their card.
const gained = [_][]const u8{ "vcvs", "vccs", "cccs", "ccvs" };

/// The gains of the deck's linear E, F, G and H: parameters of cards, which a sensitivity gives to those that name them.
pub fn gainsOf(arena: Allocator, built: *const Built) Allocator.Error!Devices {
    var gains: std.ArrayList(std.meta.Child(Devices)) = .empty;
    for (built.circuit.batches, built.names.devices, 0..) |batch, called, row| {
        if (!isAmong(batch, &gained)) continue;
        // One of no gain has no size that says how far to move it, and any step is exact.
        const none = (device.parameterOf(batch, "gain") catch unreachable) == 0;
        for (called, 0..) |name, instance| {
            const leaf = name[if (std.mem.findScalarLast(u8, name, '.')) |point| point + 1 else 0];
            // The reader made the others: a current source's, a switch's, a coupling's.
            if (std.mem.findScalar(u8, "efgh", leaf) == null) continue;
            try gains.append(arena, .{ .batch = @intCast(row), .name = "gain", .instance = @intCast(instance), .step = if (none) 1 else null });
        }
    }
    return gains.items;
}

/// The elements of which a sensitivity gives nothing, the first eight by name; null for none. Transistors, diodes, switches and formulas: coils, lines
/// and linear sources have their values in it, and what the reader made has no name.
pub fn leftOut(arena: Allocator, built: *const Built) Allocator.Error!?[]const u8 {
    var named: std.ArrayList(u8) = .empty;
    var count: usize = 0;
    for (built.circuit.batches, built.names.devices) |batch, called| {
        if (isAmong(batch, &(gained ++ .{ "lrs", "line" }))) continue;
        for (called) |name| if (name[0] != hidden) {
            count += 1;
            if (count <= 8) try named.print(arena, "{s} {s}", .{ if (count > 1) "," else "", name });
        };
    }
    if (count > 8) try named.print(arena, " and {d} more", .{count - 8});
    return if (count > 0) named.items else null;
}

// ---- private ----

/// Whether `batch` is of one of `models`.
fn isAmong(batch: core.circuit.Batch, models: []const []const u8) bool {
    const own = device.nameOf(device.modelOfKernel(device.kindOf(batch)));
    return for (models) |model| {
        if (std.mem.eql(u8, own, model)) break true;
    } else false;
}
