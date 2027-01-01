//! The device models this core ships: a tag in, what the core knows of the
//! model out. The nine hand-written models (the shared example's five,
//! the cubic conductance, the two digital primitives and the line without loss) are
//! namespaces under the contract (`Device`), compiled into every kernel
//! that runs them; each production model of the build (`build/models.zig`,
//! named by `production`) is a layout record and the entries of the model
//! library (`library.zig`), so the core compiles nothing per production
//! model; a straight-line kernel of a production model is one more such
//! pair, after them. Every model has a layout record (`layoutOf`), which is all the
//! layout, staging and stamping code reads; only the evaluation dispatches
//! on the two kinds, once per batch.
//! Cites: build brief 4.4 ("Hand-write the five models"); circuit-sim-by-hand
//! `00-shared-example.md` section 2; docs/DECISIONS.md M3 and ML1.
//!
//! Contents:
//! - `pub const Kind = enum(u16)`: one tag per device model.
//! - `pub const kinds_max`: the most kinds there can be.
//! - `pub const HandWritten = enum(u16)`: the nine hand-written models, with `Kind`'s values.
//! - `pub fn Device(comptime kind: HandWritten) type`: the namespace of a hand-written model.
//! - `pub fn handWrittenOf(kind: Kind) ?HandWritten`: the hand-written model `kind` names, or null.
//! - `pub fn productionOf(kind: Kind) ?u16`: the production model `kind` names, or null.
//! - `pub fn inLanes(kind: Kind) bool`: whether it is evaluated several elements at a time.
//! - `pub fn modelOfKernel(kind: Kind) Kind`: the model whose cards a kernel serves.
//! - `pub fn nameOf(kind: Kind) [:0]const u8`
//! - `pub fn bring(model: library.Brought) error{ LibraryMismatch, TooMany }!Kind`: a model that a deck brought.
//! - `pub fn isBrought(kind: Kind) bool`
//! - `pub fn timeField(kind: Kind) ?u8`: where a deck's module has the time of a point.
//! - `pub fn kindOfProduction(index: u16) Kind`: the kind of a production model or kernel.
//! - `pub fn layoutOf(kind: Kind) *const abi.Layout`: what a model declares, as data.
//! - `pub fn propertiesOf(kind: Kind) *const Properties`: what it promises beside that.
//! - `pub fn memoryOf(kind: Kind) abi.Memory`: who reads what it keeps from point to point.
//! - `pub fn isCopies(kind: Kind) bool`: whether one of multiplier m is m side by side.
//! - `pub fn fieldOf(kind: Kind, name: []const u8) ?u8`: where it has an instance field.
//! - `pub fn entriesOf(kind: Kind) *const abi.Evaluations`: a production model's evaluation entries.

const std = @import("std");
const assert = std.debug.assert;
const abi = @import("model_abi");
const contract = @import("contract.zig");
const library = @import("library.zig");
const Properties = @import("model_properties").Properties;
const rt = @import("models/rt.zig");
const cnl = @import("models/cnl.zig");
const lrs = @import("models/lrs.zig");
const line = @import("models/line.zig");
const sql = @import("models/sql.zig");
const em1 = @import("models/em1.zig");
const cubic = @import("models/cubic.zig");
const toggle = @import("models/toggle.zig");
const nand = @import("models/nand.zig");

/// One tag per device model; a circuit batch stores its backing integer.
/// The hand-written models come first, by their `name`, then the
/// production models in name order, then their kernels, in the order a card
/// is offered to them. A model that a deck brings is a number behind them all, and no tag (`nameOf`). Adding a hand-written model is one
/// file under `models/` and one entry of `hand_written`; a production
/// model is one `.va` file under the repository's `models/`.
pub const Kind = kinds: {
    var tags: [hand_written.len + library.count][]const u8 = undefined;
    for (hand_written, 0..) |Model, index| tags[index] = Model.name;
    for (library.names, hand_written.len..) |name, index| tags[index] = name;
    break :kinds @Enum(u16, .nonexhaustive, &tags, &std.simd.iota(u16, tags.len));
};

/// The most tags there can be, those of models that decks bring among them.
pub const kinds_max = hand_written.len + library.count + library.Brought.most;

/// The nine hand-written models, with the values of their `Kind` tags:
/// what a kernel instantiates per model.
pub const HandWritten = kinds: {
    var tags: [hand_written.len][]const u8 = undefined;
    for (hand_written, &tags) |Model, *tag| tag.* = Model.name;
    break :kinds @Enum(u16, .exhaustive, &tags, &std.simd.iota(u16, tags.len));
};

/// The hand-written models, in tag order: the five of the shared example,
/// the cubic conductance of the collection's oscillator, then the digital
/// primitives (a toggle flip-flop and a NAND gate, each with its bridge) and the line without loss.
const hand_written = [_]type{ rt, cnl, lrs, sql, em1, cubic, toggle, nand, line };

/// Every hand-written model's layout record, in tag order.
const hand_layouts = list: {
    var list: [hand_written.len]abi.Layout = undefined;
    for (&list, hand_written) |*record, D| record.* = layoutFrom(D);
    break :list list;
};

/// The namespace of hand-written model `kind`: its declarations under the contract.
pub fn Device(comptime kind: HandWritten) type {
    return hand_written[@backingInt(kind)];
}

/// The hand-written model `kind` names, or null for a production model.
pub fn handWrittenOf(kind: Kind) ?HandWritten {
    const tag = @backingInt(kind);
    return if (tag < hand_written.len) @fromBackingInt(tag) else null;
}

/// The production model `kind` names, as an index of `library`, or null
/// for a hand-written model.
pub fn productionOf(kind: Kind) ?u16 {
    const tag = @backingInt(kind);
    return if (tag >= hand_written.len) @intCast(tag - hand_written.len) else null;
}

/// Whether `kind` is evaluated several elements at a time: every
/// hand-written model, and of the production models the kernels.
pub fn inLanes(kind: Kind) bool {
    const index = productionOf(kind) orelse return true;
    return library.baseOf(index) != index;
}

/// The model whose cards kernel `kind` serves; `kind` itself for a model.
pub fn modelOfKernel(kind: Kind) Kind {
    return kindOfProduction(library.baseOf(productionOf(kind) orelse return kind));
}

/// What `kind` is called, also where a deck brought it, which is no tag: `@tagName` of any other.
pub fn nameOf(kind: Kind) [:0]const u8 {
    return library.nameOf(productionOf(kind) orelse return @tagName(kind));
}

/// Takes in a model that a deck brought (`library.bring`); its kind.
pub fn bring(model: library.Brought) error{ LibraryMismatch, TooMany }!Kind {
    return kindOfProduction(try library.bring(model));
}

/// Whether a deck brought it.
pub fn isBrought(kind: Kind) bool {
    return @backingInt(kind) >= hand_written.len + library.count;
}

/// The instance field that a module of a deck's own has the time of a point in, `$abstime`; null where it asks for none. What the models of the build
/// make of it nobody reads: no deck reaches one of them that would.
pub fn timeField(kind: Kind) ?u8 {
    if (!isBrought(kind)) return null;
    const record = layoutOf(kind);
    return for (record.field_names[0..record.field_count], 0..) |name, index| {
        if (std.mem.eql(u8, std.mem.span(name), "$abstime")) break @intCast(index);
    } else null;
}

/// The kind of production model or kernel `index` of `library`.
pub fn kindOfProduction(index: u16) Kind {
    assert(index < library.count + library.Brought.most);
    return @fromBackingInt(@intCast(hand_written.len + index));
}

/// What model `kind` declares, as the plain record a production model's
/// library exports: counts, the staging order of its outputs, its charge
/// stamps, its defaults. For a hand-written model it is computed from the
/// namespace at compile time.
pub fn layoutOf(kind: Kind) *const abi.Layout {
    if (handWrittenOf(kind)) |hand| return &hand_layouts[@backingInt(hand)];
    return library.layout(productionOf(kind).?);
}

/// What the model of `kind` promises (`build/properties.zig`): asked for in place of its name. A hand-written model promises nothing.
pub fn propertiesOf(kind: Kind) *const Properties {
    return library.propertiesOf(productionOf(kind) orelse return &.{});
}

/// Who reads what the model of `kind`, or the one that kernel serves, keeps from one accepted point to the next: its record's word, but where somebody has shown
/// more of it than a compiler can (`Properties.aside`).
pub fn memoryOf(kind: Kind) abi.Memory {
    const said = layoutOf(modelOfKernel(kind)).remembers;
    return if (said != .none and propertiesOf(kind).aside) .aside else said;
}

/// Whether one instance of `kind` with a multiplier of m is m devices side by side: its record's word, or that of `Properties.copies`.
/// The diode is none, which leaks its `gmin` once and heats one resistance whatever its multiplier, nor are two resistors, which draw their mismatch by it.
pub fn isCopies(kind: Kind) bool {
    return layoutOf(modelOfKernel(kind)).copies or propertiesOf(kind).copies;
}

/// The instance field of `kind` that is called `name`; null where it has none.
pub fn fieldOf(kind: Kind, name: []const u8) ?u8 {
    const record = layoutOf(kind);
    return for (record.field_names[0..record.field_count], 0..) |own, index| {
        if (std.mem.eql(u8, std.mem.span(own), name)) break @intCast(index);
    } else null;
}

/// The evaluation entries of production model `kind`.
/// Asserts that `kind` is a production model.
pub fn entriesOf(kind: Kind) *const abi.Evaluations {
    return library.entries(productionOf(kind).?);
}

comptime {
    for (hand_written, 0..) |D, index| assert(std.mem.eql(u8, @tagName(@as(Kind, @fromBackingInt(index))), D.name));
    // `layoutFrom` converts a contract plane to the ABI's by its backing integer.
    for (@typeInfo(contract.Plane).@"enum".field_names, @typeInfo(abi.Plane).@"enum".field_names) |a, b| assert(std.mem.eql(u8, a, b));
}

// ---- private ----

/// The layout record of hand-written device `D`.
fn layoutFrom(comptime D: type) abi.Layout {
    @setEvalBranchQuota(100_000);
    const outputs = comptime contract.outputs(D);
    const staged = comptime list: {
        var list: [outputs.len]abi.Output = undefined;
        for (&list, outputs) |*into, output| into.* = .{ .plane = @fromBackingInt(@backingInt(output.plane)), .row = output.row, .column = output.column };
        break :list list;
    };
    const stamps = comptime list: {
        var list: []const abi.QStamp = &.{};
        if (contract.declares(D, .q_stamps)) for (D.q_stamps) |stamp| {
            list = list ++ [1]abi.QStamp{.{ .site = stamp.site, .row = @backingInt(stamp.row), .minus = stamp.sign == .minus }};
        };
        break :list list;
    };
    const fields = @typeInfo(D.Instance).@"struct".field_names;
    const field_defaults = comptime list: {
        var list: [fields.len]f64 = undefined;
        for (&list, fields) |*value, field| value.* = @field(D.Instance{}, field);
        break :list list;
    };
    const field_names = comptime list: {
        var list: [fields.len][*:0]const u8 = undefined;
        for (&list, fields) |*into, field| into.* = field;
        break :list list;
    };
    const state_fields = if (contract.declares(D, .State)) @typeInfo(D.State).@"struct".field_names else &[_][:0]const u8{};
    const state_defaults = comptime list: {
        var list: [state_fields.len]f64 = undefined;
        for (&list, state_fields) |*value, field| value.* = @field(D.State{}, field);
        break :list list;
    };
    const generators = comptime list: {
        var list: [contract.generatorCount(D)]abi.Generator = undefined;
        if (contract.declares(D, .noise_generators)) for (&list, D.noise_generators, 0..) |*into, generator, position| {
            into.* = .{ .name = std.fmt.comptimePrint("{s}", .{generator.name}), .row = @backingInt(generator.row), .return_row = if (generator.return_row) |row| @backingInt(row) else abi.no_row, .kind = @fromBackingInt(@backingInt(generator.kind)), .first = position };
        };
        break :list list;
    };
    return .{
        .name = std.fmt.comptimePrint("{s}", .{D.name}),
        .unknown_count = contract.unknownCount(D),
        .terminal_count = D.terminal_count,
        .row_count = contract.rowCount(D),
        .site_count = contract.siteCount(D),
        .field_count = fields.len,
        .generator_count = generators.len,
        .limits = contract.declares(D, .limit),
        // The contract does not say which an internal unknown is; the one hand-written model that has any keeps a coil's current.
        .flows = contract.allUnknowns(D) & ~((@as(contract.Mask, 1) << D.terminal_count) - 1),
        .seeds = contract.seeds(D),
        .word_count = @typeInfo(D.Model).@"struct".field_names.len,
        .state_count = state_fields.len,
        // Those with a state are digital.
        .remembers = if (state_fields.len > 0) .position else .none,
        .linearize_count = outputs.len,
        .q_stamp_count = stamps.len,
        .outputs = &staged,
        .q_stamps = stamps.ptr,
        .generators = &generators,
        .field_defaults = &field_defaults,
        .field_names = &field_names,
        .state_defaults = &state_defaults,
    };
}
