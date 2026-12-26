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
//! A model may have straight-line kernels, each serving the cards of one
//! shape (`src/vera/kernel.zig`): a kernel is a production model of its own
//! here, after the models, with its own layout and evaluation entries. A
//! card is prepared for its model; `prepare` then asks the model's kernels
//! in order, and the first that admits the card fills its table behind the
//! card's words, so the words alone say what evaluates them (`served`).
//! BSIM-IMG and BSIM-CMG have never run here: they declare `setupInstance`,
//! which the library's half refuses by name. Missing is a way out for the
//! fatal status their evaluation writes into its instance, after which every
//! row is zero: one evaluation when a card is finished, and a `CardError`
//! that names it (docs/DECISIONS.md VK10).
//! Cites: docs/DECISIONS.md M4, M8 and ML1 to ML4; docs/DEVICE_INTERFACE.md section 9.
//!
//! Contents:
//! - `pub const Parameter = struct`: one named card or instance value.
//! - `pub const CardError = error`: why a card or an instance value is refused.
//! - `pub const count`: the production models of the build and their kernels.
//! - `pub const names`: their names, in `device.Kind` order.
//! - `pub const Merges = struct`: what a card leaves of a model's unknowns.
//! - `pub fn entries(index: u16) *const abi.Evaluations`: the library's evaluation entries of one of them.
//! - `pub fn baseOf(index: u16) u16`: the model a kernel serves cards of, or the model itself.
//! - `pub fn hasKernels(index: u16) bool`: whether its model has kernels.
//! - `pub fn served(index: u16, card: []const f64) u16`: what evaluates a prepared card.
//! - `pub fn cardWords(index: u16) usize`: the words of a prepared card.
//! - `pub fn layout(index: u16) *const abi.Layout`: what the model declares.
//! - `pub fn check(index: u16, record: *const abi.Layout) error{LibraryMismatch}!void`: a layout against this core.
//! - `pub fn prepare(index: u16, card: []f64, parameters: []const Parameter, geometry: []const Parameter) CardError!void`
//! - `pub fn value(index: u16, card: []const f64, name: []const u8) CardError!f64`: a prepared card's parameter.
//! - `pub fn same(index: u16, a: []const f64, b: []const f64) bool`: whether two prepared cards hold the same values.
//! - `pub fn change(index: u16, card: []f64, name: []const u8, to: f64) CardError!void {
    assert(served(baseOf(index), card) == index);
    return move(index, card, name, to);
}

/// Has the prepared `card` of model or kernel `index` read `siemens` as the
/// simulator's `gmin`: written, finished and offered to the same kernel
/// again. A card given a `gmin` parameter of its own keeps that. Errors, after
/// which the card is not to be used: `change`'s of its shape.
/// Asserts that the card is one of that model's or kernel's.
pub fn setGmin(index: u16, card: []f64, siemens: f64) CardError!void {
    return move(index, card, null, siemens);
}

/// Makes the model itself evaluate the prepared `card`, whatever kernel
/// admitted it: the path every kernel is held against.
/// Asserts that `card` is a card `prepare` made for model `index`.
pub fn withoutKernel(index: u16, card: []f64) void {
    assert(card.len == cardWords(index));
    @memset(card[layout(index).word_count..], 0);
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
    if (index < model_count) held = cards[index].collapse(card.ptr, buffer.ptr) else for (buffer, 0..) |*root, unknown| {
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
    assert(index < model_count);
    assert(inputs.len == @as(usize, record.unknown_count) + record.field_count + record.state_count);
    assert(outputs.len == insideOf(index).len);
    insides[index].values(&.{ .inputs = inputs.ptr, .outputs = outputs.ptr, .card = card.ptr, .first = 0, .end = count_of_points });
}

// ---- private ----

/// Kernel `index`. A build may have none, and an empty table is not indexed.
fn kernelAt(index: u16) *const Kernel {
    if (kernels.len == 0) unreachable;
    return &kernels[index - model_count];
}

/// Sets parameter `name` of the prepared `card` to `to`, or without a name the simulator's `gmin`: `change` and `setGmin`.
fn move(index: u16, card: []f64, name: ?[]const u8, to: f64) CardError!void {
    const model = baseOf(index);
    assert(card.len == cardWords(model));
    var before: [64]u8 = undefined;
    var after: [64]u8 = undefined;
    const unknowns = layout(model).unknown_count;
    const was = merges(model, card, before[0..unknowns]);
    if (name) |of| try refused(cards[model].set(card.ptr, of.ptr, of.len, to)) else cards[model].set_gmin(card.ptr, to);
    try refused(cards[model].finish(card.ptr));
    if (name) |of| if (try value(index, card, of) != to) return error.Overridden;
    if (!was.eql(merges(model, card, after[0..unknowns]))) return error.ShapeParameter;
    if (index != model and !try admits(index, card)) return error.ShapeParameter;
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
        .shape => error.ShapeParameter,
        .out_of_range => error.OutOfRange,
        .not_real => error.NotReal,
    };
}
