//! The temporary mapping of the production models onto this core's device
//! contract, the core's half: the model names of the build (`production`)
//! in; per model its entries in the model library, declared from the ABI's
//! one description (`vera_abi`), its layout checked once at start, and the
//! calls the device module makes through them out (a card, an instance's
//! values, the collapse, one chunk of a batch). TEMPORARY: it exists until
//! VerA's generated devices conform to this core's interface
//! (docs/DEVICE_INTERFACE.md section 7). It holds no VerA type: everything
//! that names VerA's contract or a generated type is the library's
//! (`src/vera/`), compiled once, ReleaseFast, into one static library for a
//! development build and inside the core's own compilation for a release
//! build (docs/DECISIONS.md ML1). The core's calls are the same either way:
//! one per chunk of a batch, through a table indexed by model.
//! Cites: docs/DECISIONS.md M4, M8 and ML1 to ML4; docs/DEVICE_INTERFACE.md section 9.
//!
//! Contents:
//! - `pub const Parameter = struct`: one named card or instance value.
//! - `pub const CardError = error`: why a card or an instance value is refused.
//! - `pub const count`: the production models of the build.
//! - `pub const names`: their names, in `device.Kind` order.
//! - `pub fn entries(index: u16) *const abi.Entries`: the library's entries of one model.
//! - `pub fn layout(index: u16) *const abi.Layout`: what the model declares.
//! - `pub fn check(index: u16, record: *const abi.Layout) error{LibraryMismatch}!void`: a layout against this core.
//! - `pub fn prepare(index: u16, card: []f64, parameters: []const Parameter, geometry: []const Parameter) CardError!void`
//! - `pub fn instance(index: u16, fields: []f64, parameters: []const Parameter) CardError!void`
//! - `pub fn merges(index: u16, card: []const f64, buffer: []u8) []const u8`

const std = @import("std");
const assert = std.debug.assert;
const abi = @import("vera_abi");
const production = @import("production");

/// One value by name: a parameter as the model's source spells it, in any
/// case as SPICE reads it. An integer parameter takes an integral value.
pub const Parameter = struct { name: []const u8, value: f64 };

/// Why a card or an instance value is refused.
pub const CardError = error{
    /// A name the model declares no parameter (or instance field) for.
    UnknownParameter,
    /// A value with a fraction, or out of its field's range, for an integer parameter.
    NotAnInteger,
    /// A parameter that sizes the model or picks one of its arms, which the
    /// library was generated for another value of (`checkShape`).
    ShapeParameter,
    /// A parameter outside its declared range (`checkRange`, LRM 3.4.2), or
    /// a system parameter outside LRM Table 9-29 (`checkCard`).
    OutOfRange,
    /// The linked library's layout is not the one this core was built
    /// against (`check`): a mislinked library, refused before any card.
    LibraryMismatch,
};

/// How many production models the build has.
pub const count = production.names.len;
/// The production models' names, in `device.Kind` order.
pub const names = production.names;

/// Every model's entries, as declared externals: resolved at link time
/// against the model library, or in the same compilation for a release.
const table: [count]abi.Entries = list: {
    @setEvalBranchQuota(10_000 * (count + 1));
    var list: [count]abi.Entries = undefined;
    for (&list, names) |*model, name| model.* = abi.externs("", name);
    break :list list;
};

/// The library's entries of production model `index`.
/// Asserts that the model exists.
pub fn entries(index: u16) *const abi.Entries {
    assert(index < count);
    return &table[index];
}

/// What production model `index` declares.
/// Asserts that the model exists.
pub fn layout(index: u16) *const abi.Layout {
    assert(index < count);
    return table[index].layout;
}

/// Checks `record` as the layout of model `index` against this core: the
/// ABI version, the record and chunk sizes, the name, and the bounds of
/// every list the core indexes with it. `prepare` runs it on the library's
/// record first, so a mislinked library fails before its first card.
/// `error.LibraryMismatch` names the failure.
/// Asserts that the model exists.
pub fn check(index: u16, record: *const abi.Layout) error{LibraryMismatch}!void {
    assert(index < count);
    if (record.version != abi.version or record.layout_bytes != @sizeOf(abi.Layout) or record.chunk_bytes != @sizeOf(abi.Chunk)) return error.LibraryMismatch;
    if (!std.mem.eql(u8, std.mem.span(record.name), names[index])) return error.LibraryMismatch;
    if (record.unknown_count > 64 or record.terminal_count > record.unknown_count) return error.LibraryMismatch;
    if (record.residual_count != @as(u32, record.row_count) + record.site_count or record.linearize_count < record.residual_count) return error.LibraryMismatch;
    for (record.outputs[0..record.linearize_count], 0..) |output, position| {
        const rows: u8 = if (output.plane == .f or output.plane == .g) record.unknown_count else record.site_count;
        if (output.row >= rows or output.column >= record.unknown_count) return error.LibraryMismatch;
        if ((position < record.row_count) != (output.plane == .f)) return error.LibraryMismatch;
    }
    for (record.q_stamps[0..record.q_stamp_count]) |stamp| {
        if (stamp.site >= record.site_count or stamp.row >= record.unknown_count) return error.LibraryMismatch;
    }
}

/// Writes into `card` the card of model `index` from `parameters`, then
/// `geometry`, applied in order (a later value of a name wins) over VerA's
/// defaults, then prepared by the model's own `derive`, checks and `setup`.
/// Cost: one pass of the model's set-up code.
/// Asserts that `card` holds the layout's `word_count` words.
pub fn prepare(index: u16, card: []f64, parameters: []const Parameter, geometry: []const Parameter) CardError!void {
    try check(index, layout(index));
    const model = entries(index);
    assert(card.len == model.layout.word_count);
    model.initialize(card.ptr);
    for ([_][]const Parameter{ parameters, geometry }) |list| for (list) |parameter| {
        try refused(model.set(card.ptr, parameter.name.ptr, parameter.name.len, parameter.value));
    };
    try refused(model.finish(card.ptr));
}

/// Writes into `fields` the instance values of model `index`: VerA's
/// defaults, then `parameters` by name.
/// Asserts that `fields` holds the layout's `field_count` values.
pub fn instance(index: u16, fields: []f64, parameters: []const Parameter) CardError!void {
    const model = entries(index);
    assert(fields.len == model.layout.field_count);
    @memcpy(fields, model.layout.field_defaults[0..fields.len]);
    for (parameters) |parameter| try refused(model.instance(fields.ptr, parameter.name.ptr, parameter.name.len, parameter.value));
}

/// The merges of a batch of model `index` with the prepared `card`, VerA's
/// `collapse`: per unknown, the unknown it merges into, itself when none;
/// written into `buffer`, which the result borrows. Cost: one evaluation of
/// the model's collapse.
/// Asserts that `buffer` holds one entry per unknown, and that every
/// unknown merges into a lower one that merges into nothing.
pub fn merges(index: u16, card: []const f64, buffer: []u8) []const u8 {
    const model = entries(index);
    assert(buffer.len == model.layout.unknown_count);
    assert(card.len == model.layout.word_count);
    model.collapse(card.ptr, buffer.ptr);
    if (std.debug.runtime_safety) for (buffer, 0..) |root, unknown| {
        assert(root <= unknown);
        assert(buffer[root] == root);
    };
    return buffer;
}

// ---- private ----

/// `status` as an error.
fn refused(status: abi.Status) CardError!void {
    return switch (status) {
        .ok => {},
        .unknown_parameter => error.UnknownParameter,
        .not_an_integer => error.NotAnInteger,
        .shape => error.ShapeParameter,
        .out_of_range => error.OutOfRange,
    };
}
