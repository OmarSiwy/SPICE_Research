//! The production model library: a VerA-generated device namespace in, its
//! entries exported under the ABI's symbols out (`exportModel`). This is
//! everything of the mapping that names VerA's contract or a generated
//! type; the core reaches it only through `vera_abi` and the symbols
//! (`src/device/vera_map.zig`). `build/models.zig` roots one object per
//! model at a generated file that calls `exportModel` once, compiles it
//! ReleaseFast for the build's target and archives the objects into one
//! static library; a release build compiles the same files inside the core's
//! own compilation instead. Either way the entries are these functions.
//! Cites: VerA 0.23.0 `lib/contract.zig`; docs/DECISIONS.md M3, M7 and ML1 to ML4.
//!
//! Contents:
//! - `pub fn exportModel(comptime V: type, comptime name: [:0]const u8, comptime prefix: []const u8) void`: exports every entry of device `V`.
//! - `pub fn Model(comptime V: type, comptime name: [:0]const u8) type`: the entries of device `V`, one declaration per field of `abi.Entries`.
//!     - `pub const layout: abi.Layout`
//!     - `pub const initialize`, `set`, `finish`, `instance`, `collapse`, `dc_pattern`: the card entries (`card.zig`).
//!     - `pub const linearize`, `linearize_w4`, `linearize_w8`, `residual`, `residual_w4`, `residual_w8`,
//!       `seed`, `limit`, `accept`, `noise`: the chunk entries (`evaluate.zig`).

const std = @import("std");
const abi = @import("vera_abi");
const tables = @import("tables.zig");
const card = @import("card.zig");
const evaluate = @import("evaluate.zig");

/// Exports every entry of device `V` as model `name`, each under
/// `abi.symbol(prefix, name, entry)`. Call it once per model, from a
/// `comptime` block of the model's own root file. A compile error names
/// what VerA declares that the mapping refuses.
pub fn exportModel(comptime V: type, comptime name: [:0]const u8, comptime prefix: []const u8) void {
    const M = Model(V, name);
    inline for (@typeInfo(abi.Entries).@"struct".field_names) |entry| {
        const exported = &@field(M, entry);
        comptime std.debug.assert(@TypeOf(exported) == @FieldType(abi.Entries, entry));
        @export(exported, .{ .name = abi.symbol(prefix, name, entry) });
    }
}

/// The entries of device `V` as model `name`: the layout record and the
/// card, collapse and chunk entries, named as the fields of `abi.Entries`.
pub fn Model(comptime V: type, comptime name: [:0]const u8) type {
    comptime {
        std.debug.assert(@alignOf(V.Model) <= @alignOf(f64));
        if (@hasDecl(V, "setupInstance")) @compileError(name ++ ": `setupInstance` is not mapped");
        if (@hasDecl(V, "mutable_eval") and V.mutable_eval) @compileError(name ++ ": `mutable_eval` is not mapped");
    }
    const C = card.Card(V);
    const E = evaluate.Evaluation(V);
    return struct {
        pub const layout: abi.Layout = tables.layout(V, name);
        pub const initialize = C.initialize;
        pub const set = C.set;
        pub const finish = C.finish;
        pub const instance = C.instance;
        pub const collapse = C.collapse;
        pub const dc_pattern = C.dcPattern;
        pub const linearize = E.linearize;
        pub const linearize_w4 = E.linearizeW4;
        pub const linearize_w8 = E.linearizeW8;
        pub const residual = E.residual;
        pub const residual_w4 = E.residualW4;
        pub const residual_w8 = E.residualW8;
        pub const seed = E.seed;
        pub const limit = E.limit;
        pub const accept = E.accept;
        pub const noise = E.noise;
    };
}
