//! The production model library: a VerA-generated device namespace in, its
//! entries exported under the ABI's symbols out (`exportModel`); and a
//! straight-line kernel VerA generated of it for one card shape, exported
//! the same way (`exportKernel`). This is
//! everything of the mapping that names VerA's contract or a generated
//! type; the core reaches it only through `vera_abi` and the symbols
//! (`src/device/model/vera_map.zig`). `build/models.zig` roots one object per
//! model and per kernel at a generated file that calls one of them once, compiles it
//! ReleaseFast for the build's target and archives the objects into one
//! static library; a release build compiles the same files inside the core's
//! own compilation instead. Either way the entries are these functions.
//! Cites: VerA 0.23.0 `lib/contract.zig`; docs/DECISIONS.md M3, M7 and ML1 to ML4.
//!
//! Contents:
//! - `pub fn exportModel(comptime V: type, comptime name: [:0]const u8, comptime prefix: []const u8) void`: exports every entry of device `V`.
//! - `pub fn exportInside(comptime V: type, comptime Own: type, comptime name: [:0]const u8, comptime prefix: []const u8) void`: exports what device `V` names of itself.
//! - `pub fn exportKernel(comptime V: type, comptime K: type, comptime shape: type, comptime name: [:0]const u8, comptime prefix: []const u8) void`: exports every entry of kernel `K` of device `V`.
//! - `pub fn Model(comptime V: type, comptime name: [:0]const u8) type`: the entries of device `V`, one declaration per field of `abi.Cards` and `abi.Evaluations`.
//!     - `pub const layout: abi.Layout`
//!     - `pub const initialize`, `set_simparam`, `set`, `finish`, `prepare`, `value`, `same`, `instance`, `collapse`, `dc_pattern`: the card entries (`card.zig`).
//!     - `pub const linearize`, `linearize_static`, `seed`, `limit`, `accept`, `noise`: the chunk entries (`evaluate.zig`).

const std = @import("std");
const abi = @import("vera_abi");
const tables = @import("tables.zig");
const card = @import("card.zig");
const evaluate = @import("evaluate.zig");
const kernel = @import("kernel.zig");

/// Exports every entry of device `V` as model `name`, each under
/// `abi.symbol(prefix, name, entry)`. Call it once per model, from a
/// `comptime` block of the model's own root file. A compile error names
/// what VerA declares that the mapping refuses.
pub fn exportModel(comptime V: type, comptime name: [:0]const u8, comptime prefix: []const u8) void {
    const M = Model(V, name);
    exportEntries(abi.Cards, M, name, prefix);
    exportEntries(abi.Evaluations, M, name, prefix);
}

/// Exports `abi.Inside` of model `name`, whose cards are device `V`'s: from
/// an object of its own, with `Own` the model's source generated with
/// `INSIDE` defined, or `V` itself where the source does not ask for it.
pub fn exportInside(comptime V: type, comptime Own: type, comptime name: [:0]const u8, comptime prefix: []const u8) void {
    const listed = tables.insideOf(Own);
    const spelled = comptime list: {
        var list: [listed.len][*:0]const u8 = undefined;
        for (&list, listed) |*into, one| into.* = std.fmt.comptimePrint("{s}", .{Own.op_vars[one.variable]});
        break :list list;
    };
    exportEntries(abi.Inside, struct {
        const names: abi.Names = .{ .count = spelled.len, .list = &spelled };
        fn values(chunk: *const abi.Chunk) callconv(.c) void {
            if (comptime listed.len == 0) return;
            const given: *const V.Model = @ptrCast(@alignCast(chunk.card));
            if (comptime V == Own) return evaluate.Evaluation(V).inside(given, chunk);
            const own = card.Card(V).as(Own, given);
            evaluate.Evaluation(Own).inside(&own, chunk);
        }
    }, name, prefix);
}

/// Exports every entry of `K`, a kernel VerA generated of device `V` on the
/// cards of `shape`, as `name`, each under `abi.symbol(prefix, name, entry)`. Call it once per
/// kernel, from a `comptime` block of the kernel's own root file.
pub fn exportKernel(comptime V: type, comptime K: type, comptime shape: type, comptime name: [:0]const u8, comptime prefix: []const u8) void {
    const E = kernel.Kernel(V, K, shape, name);
    exportEntries(abi.Admission, E, name, prefix);
    exportEntries(abi.Evaluations, E, name, prefix);
}

/// The entries of device `V` as model `name`: the layout record and the
/// card, collapse and chunk entries, named as the fields of `abi.Cards` and `abi.Evaluations`.
pub fn Model(comptime V: type, comptime name: [:0]const u8) type {
    comptime {
        std.debug.assert(@alignOf(V.Model) <= @alignOf(f64));
        // An instance that writes its own while it is evaluated may write what a `$fatal` or `$error` left, which `card.finish` and
        // `evaluate` read; every evaluation starts from a fresh one, so there is nothing for `setupInstance` to clear.
        if (!@hasField(V.Instance, "vera_status__")) {
            if (@hasDecl(V, "setupInstance")) @compileError(name ++ ": `setupInstance` is not mapped");
            if (@hasDecl(V, "mutable_eval") and V.mutable_eval) @compileError(name ++ ": `mutable_eval` is not mapped");
        }
    }
    const C = card.Card(V);
    const E = evaluate.Evaluation(V);
    return struct {
        pub const layout: abi.Layout = tables.layout(V, name);
        pub const initialize = C.initialize;
        pub const set_simparam = C.setSimparam;
        pub const set = C.set;
        pub const finish = C.finish;
        /// VerA's set-up is in `finish`.
        pub fn prepare(_: [*]f64) callconv(.c) void {}
        pub const value = C.value;
        pub const same = C.same;
        pub const instance = C.instance;
        pub const collapse = C.collapse;
        pub const dc_pattern = C.dcPattern;
        pub const linearize = E.linearize;
        /// VerA's `evalQ` gives the charges with the currents.
        pub const linearize_static = E.linearize;
        pub const seed = E.seed;
        pub const limit = E.limit;
        pub const accept = E.accept;
        pub const noise = E.noise;
    };
}

// ---- private ----

/// Exports `M`'s declaration of every field of `Entries`.
fn exportEntries(comptime Entries: type, comptime M: type, comptime name: []const u8, comptime prefix: []const u8) void {
    inline for (@typeInfo(Entries).@"struct".field_names) |entry| {
        const exported = if (@TypeOf(@field(M, entry)) == fn (*const abi.Chunk) callconv(.c) void and Entries == abi.Evaluations) &silent(@field(M, entry)) else &@field(M, entry);
        comptime std.debug.assert(@TypeOf(exported) == @FieldType(Entries, entry));
        @export(exported, .{ .name = abi.symbol(prefix, name, entry) });
    }
}

/// `entry` as the ABI has it: only a model's own `linearize` says what it met.
fn silent(comptime entry: fn (*const abi.Chunk) callconv(.c) void) fn (*const abi.Chunk) callconv(.c) abi.Flags {
    return struct {
        fn call(chunk: *const abi.Chunk) callconv(.c) abi.Flags {
            @call(.always_inline, entry, .{chunk});
            return .{};
        }
    }.call;
}
