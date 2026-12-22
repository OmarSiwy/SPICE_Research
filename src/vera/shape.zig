//! A build-time program: one card shape (`shape`, the module
//! `build/models.zig` writes: its cards by parameter, the tier, the
//! reference terminal) and the generated device in; on standard output the
//! shape file `vera --kernel` reads, taken from the device's own set-up
//! code (`contract.writeShape`). Runs on the build host once per shape.
//! Cites: VerA `docs/host/kernels.md`; docs/DECISIONS.md K1.

const std = @import("std");
const vera = @import("contract");
const V = @import("generated");
const shape = @import("shape");
const Card = @import("card.zig").Card;
const Tables = @import("tables.zig").Tables;

/// Prepares every card of the shape and writes the shape file. Fails on a
/// parameter the model refuses, or cards that collapse differently.
pub fn main(init: std.process.Init) !void {
    @setEvalBranchQuota(1_000_000);
    var words: [shape.cards.len][Tables(V).word_count]f64 = undefined;
    var models: [shape.cards.len]*const V.Model = undefined;
    inline for (shape.cards, &words, &models) |given, *card, *model| {
        Card(V).initialize(card);
        inline for (.{ given.parameters, given.geometry }) |list| inline for (list) |parameter| {
            if (Card(V).set(card, parameter.name.ptr, parameter.name.len, parameter.value) != .ok) return refused(parameter.name);
        };
        if (Card(V).finish(card) != .ok) return refused("the card's checks");
        model.* = @ptrCast(@alignCast(card));
    }
    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buffer);
    try vera.writeShape(V, &out.interface, shape.units, @field(V.U, shape.reference), &models);
    try out.interface.flush();
}

fn refused(what: []const u8) error{CardRefused} {
    std.debug.print("shape: the model refuses {s}\n", .{what});
    return error.CardRefused;
}
