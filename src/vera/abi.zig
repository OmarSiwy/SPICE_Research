//! The C ABI between the production model library and the core: per model,
//! one layout record (what the model declares, as plain data) and one entry
//! point per family of work (the card, an instance value, the collapse, the
//! two evaluation modes, limiting, the state update and noise). Every entry
//! that evaluates takes one chunk of a batch, a range of elements over the
//! batch's SoA columns, so the core crosses the boundary once per chunk and
//! never per element. `Entries` is the one description both halves are
//! generated from: the library exports each of its fields under `symbol`,
//! the core declares each as an external of the same name, so a field added
//! here is a compile error on whichever side lacks it. No VerA type and no
//! core type appears here.
//! Cites: docs/DECISIONS.md ML1 to ML4; docs/DEVICE_INTERFACE.md sections 4
//! (the staging order of the outputs) and 9 (the mapping).
//!
//! Contents:
//! - `pub const version: u32`: the ABI's version, part of every symbol.
//! - `pub const Status = enum(u8)`: what a card or instance entry answers.
//! - `pub const Plane = enum(u8)`, `pub const Output = extern struct`: one staged output.
//! - `pub const QStamp = extern struct`: a charge site entering a row.
//! - `pub const Generator = extern struct`: a noise source's rows.
//! - `pub const no_row: u8`: a generator with no return row.
//! - `pub const Layout = extern struct`: what one model declares.
//! - `pub const Chunk = extern struct`: one range of one batch's columns.
//! - `pub const Entries = struct`: every entry point of one model.
//! - `pub fn symbol(comptime prefix: []const u8, comptime model: []const u8, comptime entry: []const u8) [:0]const u8`
//! - `pub fn externs(comptime prefix: []const u8, comptime model: []const u8) Entries`: the entries as declared externals.

const std = @import("std");

/// The ABI's version. It is part of every symbol, so a core and a library
/// built from different versions of this file do not link, and every
/// layout records it, so a library that links is checked at start.
pub const version: u32 = 2;

/// What a card or instance entry answers.
pub const Status = enum(u8) {
    ok,
    /// A name the model declares no parameter for.
    unknown_parameter,
    /// A fraction, or a value out of its field's range, for an integer parameter.
    not_an_integer,
    /// A parameter that sizes the model or picks one of its arms, which the
    /// library was generated for another value of.
    shape,
    /// A parameter outside its declared range.
    out_of_range,
};

/// The plane one output belongs to: `f` the current leaving a row, `g`
/// its partial by a column, `q` a site's charge, `c` its partial.
pub const Plane = enum(u8) { f, g, q, c };

/// One output of an evaluation, in staging order: `row` is a row of the
/// device for `f` and `g` and a charge site for `q` and `c`; `column` is the
/// unknown differentiated by, zero for `f` and `q`.
pub const Output = extern struct { plane: Plane, row: u8, column: u8 };

/// Charge site `site` enters row `row`, negated when `minus`.
pub const QStamp = extern struct { site: u8, row: u8, minus: bool };

/// A noise source injected into `row` and drawn from `return_row`
/// (`no_row` for none), named `name`.
pub const Generator = extern struct { name: [*:0]const u8, row: u8, return_row: u8 };

/// The return row of a generator drawn from no row.
pub const no_row: u8 = std.math.maxInt(u8);

/// What one model declares, as plain data: the counts the core sizes its
/// tables from and the lists it stamps and starts state from. The pointers
/// are the library's constants and live as long as the program. A record
/// whose `version`, `layout_bytes` or `chunk_bytes` differs from the core's
/// is a mislinked library, refused before the first card.
pub const Layout = extern struct {
    version: u32 = version,
    layout_bytes: u32 = @sizeOf(Layout),
    chunk_bytes: u32 = @sizeOf(Chunk),
    /// The model's name, as its symbols spell it.
    name: [*:0]const u8,
    /// Terminals first, then internal unknowns. At most 64.
    unknown_count: u8,
    terminal_count: u8,
    /// Rows the evaluation writes: the first `row_count` outputs are their `f`.
    row_count: u8,
    site_count: u8,
    /// Instance fields: one column each, defaults in `field_defaults`.
    field_count: u8,
    generator_count: u8,
    /// Whether `limit` moves a point; when false the core never calls it.
    limits: bool,
    /// Whether the wide entries evaluate several points per call (the model
    /// is exact per point in a batch); when false they run one at a time.
    batched: bool,
    /// The unknowns a cold start sets (`seed`), a subset of those `limit`
    /// may move; zero for a model that sets none.
    seeds: u64,
    /// `f64` words of a prepared card.
    word_count: u32,
    /// Committed state fields: one column each, defaults in `state_defaults`.
    state_count: u32,
    /// Outputs of `linearize`, in staging order: `f` per row, `g` per row
    /// and column, `q` per site, `c` per site and column.
    linearize_count: u32,
    /// Outputs of `residual`: the `f` and `q` entries of `outputs`, in order.
    residual_count: u32,
    q_stamp_count: u32,
    outputs: [*]const Output,
    q_stamps: [*]const QStamp,
    generators: [*]const Generator,
    field_defaults: [*]const f64,
    /// The instance fields' names, for a caller that labels them.
    field_names: [*]const [*:0]const u8,
    state_defaults: [*]const f64,
};

/// Elements `first` up to `end` of one batch's columns: element `e` of a
/// column is one instance at one lane. `inputs` and `outputs` hold one
/// column each, in the order the entry documents; `card` is the batch's
/// prepared card. An output column may be the very same column as an input
/// (limiting writes the previous point over itself): each element reads
/// all its inputs before it writes.
pub const Chunk = extern struct {
    inputs: [*]const [*]const f64,
    outputs: [*]const [*]f64,
    card: [*]const f64,
    first: usize,
    end: usize,
    /// Per element, its region signature (the decisions its evaluation
    /// took): a wide entry groups the chunk's points by the signatures it
    /// finds and writes each point's new one; null for none. Grouping only
    /// saves runs: every element's outputs are its own either way.
    regions: ?[*]u16 = null,
};

/// Every entry point of one model, the description both halves are
/// generated from. Evaluation entries take a `Chunk` whose inputs are, in
/// order: the unknowns, the instance fields, the committed state (`limit`:
/// the unknowns at the iterate, at the previous point, then the fields;
/// `seed`: the fields). Their outputs: `linearize` and `residual` the
/// layout's outputs of that mode, and so their `_w4` and `_w8` forms, which
/// evaluate 4 and 8 points per call with the same bits per element;
/// `limit` the point, one column per unknown; `seed` the cold-start point,
/// one column per unknown, of which those in `seeds` are set; `accept` the
/// state after the point; `noise` one density per generator.
pub const Entries = struct {
    layout: *const Layout,
    /// Writes VerA's defaults into a card of `word_count` words.
    initialize: *const fn (card: [*]f64) callconv(.c) void,
    /// Sets the parameter named `name` (any case) of a card.
    set: *const fn (card: [*]f64, name: [*]const u8, name_len: usize, value: f64) callconv(.c) Status,
    /// Derives, checks and sets up a card whose parameters are all set.
    finish: *const fn (card: [*]f64) callconv(.c) Status,
    /// Sets the instance field named `name` (any case) of `field_count` values.
    instance: *const fn (fields: [*]f64, name: [*]const u8, name_len: usize, value: f64) callconv(.c) Status,
    /// Per unknown of a prepared card, the unknown it merges into: itself for none.
    collapse: *const fn (card: [*]const f64, roots: [*]u8) callconv(.c) void,
    /// Per row, the unknowns its current depends on at DC with a prepared card.
    dc_pattern: *const fn (card: [*]const f64, rows: [*]u64) callconv(.c) void,
    linearize: *const fn (chunk: *const Chunk) callconv(.c) void,
    linearize_w4: *const fn (chunk: *const Chunk) callconv(.c) void,
    linearize_w8: *const fn (chunk: *const Chunk) callconv(.c) void,
    residual: *const fn (chunk: *const Chunk) callconv(.c) void,
    residual_w4: *const fn (chunk: *const Chunk) callconv(.c) void,
    residual_w8: *const fn (chunk: *const Chunk) callconv(.c) void,
    seed: *const fn (chunk: *const Chunk) callconv(.c) void,
    limit: *const fn (chunk: *const Chunk) callconv(.c) void,
    accept: *const fn (chunk: *const Chunk) callconv(.c) void,
    noise: *const fn (chunk: *const Chunk) callconv(.c) void,
};

/// The symbol of entry `entry` of model `model`: `prefix`, `vera`, the
/// version, the model, two underscores and the entry, so that no two
/// models' symbols clash and a model name never runs into an entry name.
pub fn symbol(comptime prefix: []const u8, comptime model: []const u8, comptime entry: []const u8) [:0]const u8 {
    return std.fmt.comptimePrint("{s}vera_v{d}_{s}__{s}", .{ prefix, version, model, entry });
}

/// The entries of `model`, each the external `symbol(prefix, model, name)`
/// of its field: resolved by the linker against the library, or against
/// the same compilation when the model is compiled inline.
pub fn externs(comptime prefix: []const u8, comptime model: []const u8) Entries {
    var entries: Entries = undefined;
    inline for (@typeInfo(Entries).@"struct".field_names) |name| {
        @field(entries, name) = @extern(@FieldType(Entries, name), .{ .name = symbol(prefix, model, name) });
    }
    return entries;
}

comptime {
    std.debug.assert(@sizeOf(Output) == 3);
    std.debug.assert(@sizeOf(QStamp) == 3);
}
