//! The production models as the core reads them: the model names of the build
//! (`production`) in; per model its entries in the model library, declared from
//! the ABI's one description (`model_abi`), its layout checked once at start, and
//! the calls the device module makes through them out (a card, an instance's
//! values, the collapse, one chunk of a batch). The library is what the model
//! compiler wrote, compiled once (`build/models.zig`, docs/DECISIONS.md ML18,
//! ML19); a core call is one per chunk of a batch, through a table indexed by model.
//! A model may have straight-line kernels, each serving the cards of one
//! shape (`build/shapes.zig`): a kernel is a production model of its own
//! here, after the models, with its own layout and evaluation entries. A
//! card is prepared for its model; `prepare` then asks the model's kernels
//! in order, and the first that admits the card fills its table behind the
//! card's words, so the words alone say what evaluates them (`served`).
//! A deck may bring models of its own (`bring`): a library that the front end opened while the
//! program ran, behind all of the build's, without a kernel and without a promise.
//! Cites: docs/DECISIONS.md M4, M8 and ML1 to ML4; docs/DEVICE_INTERFACE.md section 9.
//!
//! Contents:
//! - `pub const Parameter = struct`: one named card or instance value.
//! - `pub const CardError = error`: why a card or an instance value is refused.
//! - `pub const Brought = struct`: a model that a deck brought; `pub const mark`, `pub const most`.
//! - `pub const count`: the production models of the build and their kernels.
//! - `pub const names`: their names, in `device.Kind` order.
//! - `pub const Merges = struct`: what a card leaves of a model's unknowns.
//! - `pub fn bring(model: Brought) error{ LibraryMismatch, TooMany }!u16`: takes one in.
//! - `pub fn nameOf(index: u16) [:0]const u8`
//! - `pub fn entries(index: u16) *const abi.Evaluations`: the library's evaluation entries of one of them.
//! - `pub fn baseOf(index: u16) u16`: the model a kernel serves cards of, or the model itself.
//! - `pub fn propertiesOf(index: u16) *const Properties`: what its model promises.
//! - `pub fn served(index: u16, card: []const f64) u16`: what evaluates a prepared card.
//! - `pub fn cardWords(index: u16) usize`: the words a card is prepared in.
//! - `pub fn keptWords(index: u16, card: []const f64) usize`: how many of them are ever read.
//! - `pub fn layout(index: u16) *const abi.Layout`: what the model declares.
//! - `pub fn check(index: u16, record: *const abi.Layout) error{LibraryMismatch}!void`: a layout against this core.
//! - `pub fn prepare(index: u16, card: []f64, parameters: []const Parameter, geometry: []const Parameter) CardError!void`, in two halves:
//!     - `pub fn begin(index: u16, card: []f64, parameters: []const Parameter) CardError!void`
//!     - `pub fn finish(index: u16, card: []f64, geometry: []const Parameter) CardError!void`
//! - `pub fn value(index: u16, card: []const f64, name: []const u8) CardError!f64`: a prepared card's parameter.
//! - `pub fn same(index: u16, a: []const f64, b: []const f64) bool`: whether two prepared cards hold the same values.
//! - `pub fn change(index: u16, card: []f64, name: []const u8, to: f64) CardError!void`: a prepared card with one parameter moved.
//! - `pub fn changeAll(index: u16, card: []f64, parameters: []const Parameter) CardError!void`: a prepared card with several moved.
//! - `pub fn setGmin(index: u16, card: []f64, siemens: f64) CardError!void`: a prepared card under another `gmin`.
//! - `pub fn example(index: u16, card: []f64) CardError!void`: a card a model or kernel evaluates.
//! - `pub fn withoutKernel(index: u16, card: []f64) void`: hands a card back to its model.
//! - `pub fn instance(index: u16, fields: []f64, parameters: []const Parameter) CardError!void`
//! - `pub fn merges(index: u16, card: []const f64, buffer: []u8) Merges`
//! - `pub fn insideOf(index: u16) []const [*:0]const u8`: the values a model names of itself.
//! - `pub fn inside(index: u16, card: []const f64, inputs: []const [*]const f64, outputs: []const [*]f64, count_of_points: usize) void`: those of one instance.

const std = @import("std");
const assert = std.debug.assert;
const abi = @import("model_abi");
const production = @import("production");
const model_properties = @import("model_properties");
const Properties = model_properties.Properties;

/// One value by name: a parameter as the model's source spells it, in any
/// case as SPICE reads it. An integer parameter takes an integral value.
/// `$temperature` (the device's, kelvin; 300.15 when not given), `$tnom`
/// (degrees Celsius; 27), `$gmin` (siemens; 1e-12) and `$reltol` (1e-3) are the simulator's,
/// for `Cards.set_simparam`: any model takes them, whether it reads them or not.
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
    /// A parameter that is an integer, where a real one is needed.
    NotReal,
    /// A changed parameter the card's own set-up writes over: an alias of it
    /// was given, which wins.
    Overridden,
    /// The linked library's layout is not the one this core was built
    /// against (`check`): a mislinked library, refused before any card.
    LibraryMismatch,
};

/// What a card leaves of a model's unknowns. `roots`: per unknown, the unknown
/// it merges into, itself when none. `grounded`: a bit per unknown held at
/// ground, every member of a set of merged ones or none.
pub const Merges = struct {
    roots: []const u8,
    grounded: u64,

    fn eql(a: Merges, b: Merges) bool {
        return a.grounded == b.grounded and std.mem.eql(u8, a.roots, b.roots);
    }
};

/// A model that a deck brought: its entries, found in a library that was opened while the program runs. `name` is what the core calls it, `module `
/// and the model's own behind it: no model of the build is called so, whatever a deck calls its own. What it points at outlives the program's use of it.
pub const Brought = struct {
    name: [:0]const u8,
    evaluations: abi.Evaluations,
    cards: abi.Cards,
    inside: abi.Inside,

    /// What opens every `name`, and the most of them that the decks of one process bring.
    pub const mark = "module ";
    pub const most = 256;
};

/// The production models of the build and, after them, their kernels.
pub const count = production.names.len + production.kernels.len;
/// Their names, in `device.Kind` order.
pub const names: [count][:0]const u8 = list: {
    var list: [count][:0]const u8 = undefined;
    for (list[0..production.names.len], production.names) |*into, name| into.* = name;
    for (list[production.names.len..], production.kernels) |*into, kernel| into.* = kernel.name;
    break :list list;
};

/// How many production models the build has.
const model_count: usize = production.names.len;

/// The most models and kernels there can be: behind those of the build stand the models that decks of this process bring, which are
/// filled in while a deck is read, before any circuit names them, and never taken out: a library that was opened stays open.
// ponytail: one list a process, under the caller's lock; a row is let go with its deck if a program ever reads hundreds of them.
const indices_max = count + Brought.most;
var brought_count: u16 = 0;
/// What those are called.
var brought_names: [Brought.most][:0]const u8 = undefined;

/// Every model's and kernel's evaluation entries: of the build as declared externals,
/// resolved at link time against the model library, or in the same
/// compilation for a release.
var table: [indices_max]abi.Evaluations = list: {
    @setEvalBranchQuota(10_000 * (count + 1));
    var list: [indices_max]abi.Evaluations = undefined;
    for (list[0..count], names) |*model, name| model.* = abi.externs(abi.Evaluations, "", name);
    break :list list;
};

/// Every model's card entries; a kernel has none of its own.
var cards: [indices_max]abi.Cards = list: {
    @setEvalBranchQuota(10_000 * (count + 1));
    var list: [indices_max]abi.Cards = undefined;
    for (list[0..model_count], production.names) |*model, name| model.* = abi.externs(abi.Cards, "", name);
    break :list list;
};

/// Every model's own values; a kernel has its model's.
var insides: [indices_max]abi.Inside = list: {
    @setEvalBranchQuota(10_000 * (count + 1));
    var list: [indices_max]abi.Inside = undefined;
    for (list[0..model_count], production.names) |*model, name| model.* = abi.externs(abi.Inside, "", name);
    break :list list;
};

/// Every model's promises.
const promised: [model_count]Properties = list: {
    @setEvalBranchQuota(100_000 * (count + 1));
    var list: [model_count]Properties = undefined;
    for (&list, production.names) |*model, name| model.* = model_properties.of(name);
    break :list list;
};

/// What a model that a deck brought promises: nothing, for nobody has judged it.
const unjudged: Properties = .{};

/// The model whose cards a kernel serves, and how it admits one.
const Kernel = struct { model: u16, admission: abi.Admission };

/// Every kernel, in the order a card is offered to them.
const kernels: [production.kernels.len]Kernel = list: {
    @setEvalBranchQuota(10_000 * (count + 1));
    var list: [production.kernels.len]Kernel = undefined;
    for (&list, production.kernels) |*into, kernel| {
        const model = for (production.names, 0..) |name, index| {
            if (std.mem.eql(u8, name, kernel.model)) break index;
        } else unreachable; // the build makes kernels of its own models
        into.* = .{ .model = model, .admission = abi.externs(abi.Admission, "", kernel.name) };
    }
    break :list list;
};

/// Takes in `model`, which a deck brought, and returns its index: behind the models of the build and their kernels. Errors: `LibraryMismatch` where
/// its layout is not this core's, `TooMany` past `Brought.most`.
/// One caller at a time, and before anybody is told of the index. Asserts that its name opens with `Brought.mark`.
pub fn bring(model: Brought) error{ LibraryMismatch, TooMany }!u16 {
    assert(model.name.len > Brought.mark.len and model.name[Brought.mark.len - 1] == ' ');
    if (brought_count == Brought.most) return error.TooMany;
    const index: u16 = @intCast(count + brought_count);
    brought_names[brought_count], table[index], cards[index], insides[index] = .{ model.name, model.evaluations, model.cards, model.inside };
    brought_count += 1;
    errdefer brought_count -= 1;
    try check(index, layout(index));
    return index;
}

/// What production model or kernel `index` is called.
/// Asserts that it exists.
pub fn nameOf(index: u16) [:0]const u8 {
    assert(index < count + brought_count);
    return if (index < count) names[index] else brought_names[index - count];
}

/// The model kernel `index` serves cards of; `index` for a model.
/// Asserts that it exists.
pub fn baseOf(index: u16) u16 {
    return if (isModel(index)) index else kernelAt(index).model;
}

/// What the model that production model or kernel `index` is, or serves, promises beside its layout: its line of `build/properties.zig`.
/// Asserts that it exists.
pub fn propertiesOf(index: u16) *const Properties {
    const model = baseOf(index);
    return if (model < model_count) &promised[model] else &unjudged;
}

/// The words of a prepared card of model `index`: the library's own, one
/// that says which kernel serves the card, and room for the largest table
/// among the model's kernels or what the model prepares for itself.
/// Asserts that `index` is a model.
pub fn cardWords(index: u16) usize {
    assert(isModel(index));
    var room = ownRoom(index);
    for (kernels, model_count..) |kernel, at| {
        if (kernel.model == index) room = @max(room, layout(@intCast(at)).word_count);
    }
    return @as(usize, layout(index).word_count) + 1 + room;
}

/// How many words a circuit has to hold of the prepared `card` of model `index`: its table is that of the
/// kernel that serves it, or the model's own, and the room for a larger one is left out.
/// Asserts that `card` is a card `prepare` made.
pub fn keptWords(index: u16, card: []const f64) usize {
    const by = served(index, card);
    return @as(usize, layout(index).word_count) + 1 + if (by == index) ownRoom(index) else layout(by).word_count;
}

/// What evaluates the prepared `card` of model `index`: the kernel that
/// admitted it, or the model itself.
/// Asserts that `card` is a card `prepare` made, whole or its `keptWords`.
pub fn served(index: u16, card: []const f64) u16 {
    assert(card.len > layout(index).word_count and card.len <= cardWords(index));
    const answer = card[layout(index).word_count];
    if (answer == 0) return index;
    const at: u16 = @intFromFloat(answer);
    assert(baseOf(at) == index);
    assert(at != index);
    return at;
}

/// The library's evaluation entries of production model or kernel `index`.
/// Asserts that it exists.
pub fn entries(index: u16) *const abi.Evaluations {
    assert(index < count + brought_count);
    return &table[index];
}

/// What production model or kernel `index` declares.
/// Asserts that the model exists.
pub fn layout(index: u16) *const abi.Layout {
    return entries(index).layout;
}

/// Checks `record` as the layout of model `index` against this core: the
/// ABI version, the record and chunk sizes, the name, and the bounds of
/// every list the core indexes with it. `prepare` runs it on the library's
/// record first, so a mislinked library fails before its first card.
/// `error.LibraryMismatch` names the failure.
/// Asserts that the model exists.
pub fn check(index: u16, record: *const abi.Layout) error{LibraryMismatch}!void {
    if (record.version != abi.version or record.layout_bytes != @sizeOf(abi.Layout) or record.chunk_bytes != @sizeOf(abi.Chunk)) return error.LibraryMismatch;
    const own = nameOf(index);
    if (!std.mem.eql(u8, std.mem.span(record.name), if (index < count) own else own[Brought.mark.len..])) return error.LibraryMismatch;
    if (record.unknown_count > 64 or record.terminal_count > record.unknown_count) return error.LibraryMismatch;
    if (record.linearize_count < @as(u32, record.row_count) + record.site_count) return error.LibraryMismatch;
    // What is said of a model's charge sites by their numbers has to be so of this library's, and which node they return to has to be known.
    const promises = propertiesOf(index);
    switch (promises.bounded_by) {
        .sites => |sites| if (index < model_count and record.bounding_states[0] == abi.no_row and sites.first + sites.count > record.site_count) return error.LibraryMismatch,
        .nodes_but_return => if (record.return_row == abi.no_row) return error.LibraryMismatch,
        .nodes => {},
    }
    if (index < model_count and promises.stores.first + promises.stores.count > record.site_count) return error.LibraryMismatch;
    if (record.return_row != abi.no_row and record.return_row >= record.unknown_count) return error.LibraryMismatch;
    if (record.reference != abi.no_row and (record.reference >= record.unknown_count or record.floating >> @intCast(record.reference) & 1 == 0)) return error.LibraryMismatch;
    // A state that nobody is said to read would be read in silence by an analysis that has none.
    if ((record.state_count == 0) != (record.remembers == .none)) return error.LibraryMismatch;
    if (record.jumped != abi.no_state and record.jumped >= record.state_count) return error.LibraryMismatch;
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
/// defaults, then prepared by the model's own `derive`, checks and `setup`;
/// and behind them which kernel serves it (`served`) with that kernel's table.
/// Cost: one pass of the model's set-up code, and one short program per
/// kernel asked.
/// Asserts that `card` holds `cardWords(index)` words.
pub fn prepare(index: u16, card: []f64, parameters: []const Parameter, geometry: []const Parameter) CardError!void {
    try begin(index, card, parameters);
    try finish(index, card, geometry);
}

/// The first half of `prepare`, which looks each name up among a thousand: a copy of these words is where every
/// card of the same `parameters` may `finish` from.
pub fn begin(index: u16, card: []f64, parameters: []const Parameter) CardError!void {
    try check(index, layout(index));
    assert(card.len == cardWords(index));
    @memset(card, 0);
    cards[index].initialize(card.ptr);
    try set(index, card, parameters);
}

/// The second half of `prepare`, on the words `begin` left.
pub fn finish(index: u16, card: []f64, geometry: []const Parameter) CardError!void {
    assert(card.len == cardWords(index));
    try set(index, card, geometry);
    try refused(cards[index].finish(card.ptr));
    for (kernels, model_count..) |kernel, at| {
        if (kernel.model == index and try admits(@intCast(at), card)) return;
    }
    withoutKernel(index, card);
}

/// Writes into `card` a prepared card that `index` evaluates: for a kernel
/// one it was generated on, for a model its defaults, though a kernel would serve them.
/// Asserts that `card` holds the model's `cardWords`.
pub fn example(index: u16, card: []f64) CardError!void {
    const model = baseOf(index);
    if (model == index) {
        try prepare(index, card, &.{}, &.{});
        return withoutKernel(index, card);
    }
    assert(card.len == cardWords(model));
    @memset(card, 0);
    try refused(kernelAt(index).admission.example(card.ptr));
    if (!try admits(index, card)) return error.LibraryMismatch;
}

/// The value of parameter `name` (any case) on the prepared `card` of model or kernel `index`.
/// Errors: `UnknownParameter`, `NotReal`.
/// Asserts that it exists.
pub fn value(index: u16, card: []const f64, name: []const u8) CardError!f64 {
    var read: f64 = undefined;
    try refused(cards[baseOf(index)].value(card.ptr, name.ptr, name.len, &read));
    return read;
}

/// Whether two prepared cards of model or kernel `index` hold the same
/// values, whichever of them were given and whichever derived.
pub fn same(index: u16, a: []const f64, b: []const f64) bool {
    const model = baseOf(index);
    assert(a.len > layout(model).word_count and b.len == a.len);
    return cards[model].same(a.ptr, b.ptr);
}

/// Makes the prepared `card`, which model or kernel `index` evaluates, the
/// card with `name` at `to` and every other parameter as given: set, finished
/// and offered to the same kernel again. The unknowns it merges must stay the
/// ones they were, for a circuit is built on them. Errors, after which the
/// card is not to be used: `prepare`'s; `ShapeParameter` for a card of other
/// merges or another kernel's; `Overridden`.
/// Asserts that the card is one of that model's or kernel's.
pub fn change(index: u16, card: []f64, name: []const u8, to: f64) CardError!void {
    return changeAll(index, card, &.{.{ .name = name, .value = to }});
}

/// `change` of several parameters together, finished once: a later value of a name wins.
pub fn changeAll(index: u16, card: []f64, parameters: []const Parameter) CardError!void {
    assert(served(baseOf(index), card) == index);
    return move(index, card, parameters, null);
}

/// Has the prepared `card` of model or kernel `index` read `siemens` as the
/// simulator's `gmin`: written, finished and offered to the same kernel
/// again. A card given a `gmin` parameter of its own keeps that. Errors, after
/// which the card is not to be used: `change`'s of its shape.
/// Asserts that the card is one of that model's or kernel's.
pub fn setGmin(index: u16, card: []f64, siemens: f64) CardError!void {
    return move(index, card, &.{}, siemens);
}

/// Makes the model itself evaluate the prepared `card`, whatever kernel
/// admitted it: the path every kernel is held against.
/// Asserts that `card` is a card `prepare` made for model `index`, with room for what that prepares.
pub fn withoutKernel(index: u16, card: []f64) void {
    assert(card.len > @as(usize, layout(index).word_count) + ownRoom(index));
    @memset(card[layout(index).word_count..], 0);
    cards[index].prepare(card.ptr);
}

/// Writes into `fields` the instance values of model or kernel `index`:
/// VerA's defaults, then `parameters` by name.
/// Asserts that `fields` holds the layout's `field_count` values.
pub fn instance(index: u16, fields: []f64, parameters: []const Parameter) CardError!void {
    const model = &cards[baseOf(index)];
    assert(fields.len == layout(index).field_count);
    @memcpy(fields, layout(index).field_defaults[0..fields.len]);
    for (parameters) |parameter| try refused(model.instance(fields.ptr, parameter.name.ptr, parameter.name.len, parameter.value));
}

/// The merges of a batch of model or kernel `index` with the prepared
/// `card`, VerA's `collapse` and `collapse_ground`; written into `buffer`, which the result borrows. A
/// kernel's unknowns are what its cards leave unmerged. Cost: one
/// evaluation of the model's collapse, nothing for a kernel.
/// Asserts that `buffer` holds one entry per unknown, and that every
/// unknown merges into a lower one that merges into nothing.
pub fn merges(index: u16, card: []const f64, buffer: []u8) Merges {
    assert(buffer.len == layout(index).unknown_count);
    var held: u64 = 0;
    if (isModel(index)) held = cards[index].collapse(card.ptr, buffer.ptr) else for (buffer, 0..) |*root, unknown| {
        root.* = @intCast(unknown);
    }
    if (std.debug.runtime_safety) for (buffer, 0..) |root, unknown| {
        assert(root <= unknown);
        assert(buffer[root] == root);
    };
    var roots: u64 = 0;
    for (buffer, 0..) |root, unknown| roots |= (held >> @intCast(unknown) & 1) << @intCast(root);
    var grounded: u64 = 0;
    for (buffer, 0..) |root, unknown| grounded |= (roots >> @intCast(root) & 1) << @intCast(unknown);
    return .{ .roots = buffer, .grounded = grounded };
}

/// The values the model of `index`, a model or a kernel, names of itself, as its source spells them.
pub fn insideOf(index: u16) []const [*:0]const u8 {
    const names_of = insides[baseOf(index)].names;
    return names_of.list[0..names_of.count];
}

/// Writes the values model `index` names of itself (`insideOf`) at `count`
/// points: `inputs` holds a column of `count` values per unknown of the
/// model, instance field and state field, `outputs` one per value.
/// Asserts that `index` is a model and no kernel.
pub fn inside(index: u16, card: []const f64, inputs: []const [*]const f64, outputs: []const [*]f64, count_of_points: usize) void {
    const record = layout(index);
    assert(isModel(index));
    assert(inputs.len == @as(usize, record.unknown_count) + record.field_count + record.state_count);
    assert(outputs.len == insideOf(index).len);
    insides[index].values(&.{ .inputs = inputs.ptr, .outputs = outputs.ptr, .card = card.ptr, .first = 0, .end = count_of_points });
}

// ---- private ----

/// Whether `index` is a model, not a kernel of one.
/// Asserts that it exists.
fn isModel(index: u16) bool {
    assert(index < count + brought_count);
    return index < model_count or index >= count;
}

/// The words that model `index` prepares for its own evaluations.
fn ownRoom(index: u16) u32 {
    return layout(index).prepared_words -| (layout(index).word_count + 1);
}

/// Kernel `index`. A build may have none, and an empty table is not indexed.
fn kernelAt(index: u16) *const Kernel {
    if (kernels.len == 0) unreachable;
    return &kernels[index - model_count];
}

/// Sets `parameters` of `card` in their order. A name with a `$` is the simulator's own, which a model need not ask for.
fn set(index: u16, card: []f64, parameters: []const Parameter) CardError!void {
    const model = &cards[index];
    for (parameters) |parameter| {
        const own = if (std.mem.eql(u8, parameter.name, "$temperature")) parameter.name else std.mem.cutPrefix(u8, parameter.name, "$") orelse {
            try refused(model.set(card.ptr, parameter.name.ptr, parameter.name.len, parameter.value));
            continue;
        };
        const status = model.set_simparam(card.ptr, own.ptr, own.len, parameter.value);
        if (status != .unknown_parameter) try refused(status);
    }
}

/// Writes `parameters`, and `gmin` where it is given, into the prepared `card` and prepares it again for the same evaluation.
/// A kernel admits a card only with every decision it was generated on, its merges among them; of a model's own card they are compared.
fn move(index: u16, card: []f64, parameters: []const Parameter, gmin: ?f64) CardError!void {
    const model = baseOf(index);
    assert(card.len > layout(model).word_count);
    var before: [64]u8 = undefined;
    var after: [64]u8 = undefined;
    const unknowns = layout(model).unknown_count;
    const was: ?Merges = if (index == model) merges(model, card, before[0..unknowns]) else null;
    try set(model, card, parameters);
    if (gmin) |siemens| try set(model, card, &.{.{ .name = "$gmin", .value = siemens }});
    try refused(cards[model].finish(card.ptr));
    for (parameters, 1..) |parameter, behind| {
        const is_last = for (parameters[behind..]) |later| {
            if (std.ascii.eqlIgnoreCase(later.name, parameter.name)) break false;
        } else true;
        if (is_last and try value(index, card, parameter.name) != parameter.value) return error.Overridden;
    }
    if (was) |given| {
        cards[model].prepare(card.ptr);
        if (!given.eql(merges(model, card, after[0..unknowns]))) return error.ShapeParameter;
    } else if (!try admits(index, card)) return error.ShapeParameter;
}

/// Whether kernel `index` serves the prepared `card`, which then says so
/// and holds its table.
fn admits(index: u16, card: []f64) error{LibraryMismatch}!bool {
    try check(index, layout(index));
    const words = layout(baseOf(index)).word_count;
    if (!kernelAt(index).admission.admit(card.ptr, card[words + 1 ..].ptr)) return false;
    card[words] = @floatFromInt(index);
    return true;
}

/// `status` as an error.
fn refused(status: abi.Status) CardError!void {
    return switch (status) {
        .ok => {},
        .unknown_parameter => error.UnknownParameter,
        .not_an_integer => error.NotAnInteger,
        .out_of_range => error.OutOfRange,
        .not_real => error.NotReal,
        .structure => error.ShapeParameter,
    };
}
