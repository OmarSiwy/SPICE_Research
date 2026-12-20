//! The device models this core ships: a tag in, the namespace of its model
//! out. The five hand-written models of the shared example, then one tag
//! per production model the build generated (`build/models.zig`, through
//! `production`), each under the contract through `vera_map.zig`. A closed
//! set per build: every caller dispatches per batch with `inline else`, so
//! the compiler lists each site a new model must reach.
//! Cites: build brief 4.4 ("Hand-write the five models"); circuit-sim-by-hand
//! `00-shared-example.md` section 2; docs/DECISIONS.md M3.
//!
//! Contents:
//! - `pub const Kind = enum(u16)`: one tag per device model.
//! - `pub fn Device(comptime kind: Kind) type`: the namespace of a model.
//! - `pub fn handWritten(comptime kind: Kind) bool`: whether `kind` is one of the five.
//! - `pub fn model(comptime kind: Kind, card: []const Parameter, geometry: []const Parameter) CardError!Device(kind).Model`: a production card.
//! - `pub fn merges(comptime kind: Kind, card: *const Device(kind).Model, buffer: *[...]u8) []const u8`: the unknowns a card merges.

const std = @import("std");
const production = @import("production");
const contract = @import("contract.zig");
const vera_map = @import("vera_map.zig");
const rt = @import("models/rt.zig");
const cnl = @import("models/cnl.zig");
const lrs = @import("models/lrs.zig");
const sql = @import("models/sql.zig");
const em1 = @import("models/em1.zig");

/// One tag per device model; a circuit batch stores its backing integer.
/// The five hand-written models come first, by their `name`, then the
/// production models in name order. Adding a hand-written model is one
/// file under `models/` and one entry of `hand_written`; a production
/// model is one `.va` file under the repository's `models/`.
pub const Kind = kinds: {
    const generated = @typeInfo(production).@"struct".decl_names;
    var names: [hand_written.len + generated.len][]const u8 = undefined;
    for (hand_written, 0..) |Model, index| names[index] = Model.name;
    for (generated, hand_written.len..) |name, index| names[index] = name;
    break :kinds @Enum(u16, .exhaustive, &names, &std.simd.iota(u16, names.len));
};

/// The five hand-written models, in tag order.
const hand_written = [_]type{ rt, cnl, lrs, sql, em1 };

/// The namespace of the model `kind`: its declarations under the contract.
pub fn Device(comptime kind: Kind) type {
    if (handWritten(kind)) return hand_written[@intFromEnum(kind)];
    return vera_map.Mapped(@tagName(kind), @field(production, @tagName(kind)));
}

/// Whether `kind` is one of the five hand-written models, whose kernels
/// have GPU entries; a production model runs on the CPU only.
pub fn handWritten(comptime kind: Kind) bool {
    return @intFromEnum(kind) < hand_written.len;
}

/// A card of production model `kind`: the parameters of `card`, then of
/// `geometry`, applied in order over the model's defaults and prepared by
/// its own set-up code. These models keep instance geometry (`l`, `w`,
/// ...) on the card, so each geometry is a card and a batch of its own.
pub fn model(comptime kind: Kind, card: []const vera_map.Parameter, geometry: []const vera_map.Parameter) vera_map.CardError!Device(kind).Model {
    comptime std.debug.assert(!handWritten(kind));
    return vera_map.card(Device(kind), card, geometry);
}

/// Which unknowns of a batch of `kind` with `card` merge into which
/// (a production model's collapse of its card; none for a hand-written
/// model), written into `buffer`, which the result borrows; empty for none.
pub fn merges(comptime kind: Kind, card: *const Device(kind).Model, buffer: *[contract.unknownCount(Device(kind))]u8) []const u8 {
    if (comptime handWritten(kind)) return &.{};
    return vera_map.merges(Device(kind), card, buffer);
}
