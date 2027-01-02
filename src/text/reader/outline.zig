//! A deck's structure as rows: which cards belong to which body, and where
//! each parameter, function, model, subcircuit and control card is defined.
//! Places only: no value is read and no element looked at, so that a
//! process kit of a thousand models costs what finding its dot cards costs.
//! `walk.zig` fills it; every stage after reads it.
//! Cites: ngspice 47 `spicelib/parser/inpmkmod.c` (the first of two models of
//! a name holds) and `inpgmod.c` (`name.1`, `name.2` are bins of `name`).
//!
//! Contents:
//! - `pub const none: u32`: no row.
//! - `pub const Stretch = struct`: element cards that follow each other.
//! - `pub const Function = struct`, `pub const Model = struct`
//! - `pub const Bins = struct`: the models one name may mean.
//! - `pub const Scope = struct`: the deck's body or a subcircuit's.
//! - `pub const Answer = struct`, `pub const Set = struct`: which branches of a body are read.
//! - `pub const Control = struct`, `Control.Kind = enum`: a dot card the later stages read.
//!     - `pub fn isOfSpread(control: Control) bool`
//! - `pub const Outline = struct`
//!     - `pub fn copied(outline: *const Outline, arena: std.mem.Allocator) std.mem.Allocator.Error!*Outline`
//!     - `pub fn about(outline: *const Outline, kind: Control.Kind, row: u32) ?u32`
//!     - `pub fn hasSpread(outline: *const Outline) bool`
//!     - `pub fn subcircuit(outline: *const Outline, scope: u32, name: Key) ?u32`

const std = @import("std");
const cursor = @import("cursor.zig");
const Files = @import("files.zig").Files;
const Key = @import("names.zig").Key;
const Module = @import("brought.zig").Module;
const Place = cursor.Place;
const Variation = @import("variation.zig").Variation;

/// No row of whatever table is asked.
pub const none = std.math.maxInt(u32);

/// Cards `first .. last` of a piece, all of them elements.
pub const Stretch = struct { piece: u32, first: u32, last: u32 };

/// A `.func`: its arguments and where its body stands.
pub const Function = struct { arguments: []const Key, body: Place };

/// A `.model`: its name, where its type stands and the next bin of its name. `is_module`: no card of the deck, but one that a module it brings has
/// by itself, until a card of the same name is read.
pub const Model = struct { name: Key, place: Place, scope: u32, next: u32 = none, is_module: bool = false };

/// The model named exactly, and the first and last of its bins; rows of `Outline.models`.
pub const Bins = struct { exact: u32 = none, first: u32 = none, last: u32 = none };

/// A body of cards: row 0 is the deck's own, every other a `.subckt`'s.
pub const Scope = struct {
    /// The body it is written in; `none` for the deck's.
    up: u32,
    /// The name's place on its card, and the nodes the card lists.
    place: Place,
    ports: []const Key = &.{},
    stretches: std.ArrayList(Stretch) = .empty,
    /// Where each parameter's value stands. A call may give any of them another,
    /// whether the subcircuit's own card defines it or a `.param` inside: ngspice
    /// makes the two one (`frontend/inpcom.c`, `inp_add_params_to_subckt`).
    parameters: std.AutoArrayHashMapUnmanaged(Key, Place) = .empty,
    functions: std.AutoHashMapUnmanaged(Key, Function) = .empty,
    models: std.AutoHashMapUnmanaged(Key, Bins) = .empty,
    subcircuits: std.AutoHashMapUnmanaged(Key, u32) = .empty,
    /// The `.ic` and `.nodeset` cards of a subcircuit; the deck's own are among `Outline.controls`.
    starts: std.ArrayList(Control) = .empty,
    /// Whether an `.if` stands in it: which of its cards are read hangs on the values of a call, and it is read again for each
    /// set of answers (`walk.answered`), a body of its own.
    has_choices: bool = false,
    sets: std.ArrayList(Set) = .empty,
};

/// How a condition turned out, and what a body is where all of `answers` do so.
pub const Answer = struct { condition: Place, holds: bool };
pub const Set = struct { answers: []const Answer, scope: u32 };

/// A dot card of the deck's own body that asks for something.
pub const Control = struct {
    kind: Kind,
    /// The card, and the first byte after its keyword.
    card: Place,
    rest: Place,

    pub const Kind = enum { option, temperature, initial, nodeset, save, probe, print, measure, step, op, dc, ac, tran, noise, tf, sens, pz, sp, pss, hb, pac, hbac, pnoise, hbnoise, ptdnoise, pxf, hbxf, trannoise, four, fft, moments, scatter, optimize, dcmatch, dcsens, acmatch };

    /// Whether it asks how far an answer spreads: such a card runs the deck with numbers of its own.
    pub fn isOfSpread(control: Control) bool {
        return control.kind == .dcmatch or control.kind == .dcsens or control.kind == .acmatch;
    }
};

/// The structure of one deck. Lives in the deck's arena.
pub const Outline = struct {
    files: Files = .{},
    title: []const u8 = "",
    scopes: std.ArrayList(Scope) = .empty,
    models: std.ArrayList(Model) = .empty,
    controls: std.ArrayList(Control) = .empty,
    globals: std.ArrayList(Key) = .empty,
    /// Whether every node and current is kept whatever the deck's own `.save` cards name: one stands in a body.
    keeps_all: bool = false,
    /// The modules that the deck brings (`.hdl`), by their names: a `.model` whose type is one of them is of it, whatever else is called so.
    modules: std.AutoHashMapUnmanaged(Key, Module) = .empty,
    /// The most nodes an N names: of the built-in models, or of a module that has more.
    widest: u32 = 5,
    /// How the condition of each `.if` and `.elseif` that was asked turned out, in the deck's order: two walks of one deck with
    /// the same answers are the same outline.
    turns: std.ArrayList(bool) = .empty,
    /// The random numbers these conditions asked for that may matter.
    drawn: u64 = 0,
    /// What the `.variation` blocks draw.
    variations: std.ArrayList(Variation) = .empty,

    /// A copy for one who adds bodies to it beside others: what it grows by is its own, all else the same memory.
    pub fn copied(outline: *const Outline, arena: std.mem.Allocator) std.mem.Allocator.Error!*Outline {
        const own = try arena.create(Outline);
        own.* = outline.*;
        own.files = try outline.files.copied(arena);
        own.scopes = try outline.scopes.clone(arena);
        own.models = try outline.models.clone(arena);
        for (own.scopes.items) |*scope| scope.sets = try scope.sets.clone(arena);
        return own;
    }

    /// The card of `kind` that the one in row `row` of `controls` is about: the last above it, else the first; null where there is none.
    pub fn about(outline: *const Outline, kind: Control.Kind, row: u32) ?u32 {
        var found: ?u32 = null;
        for (outline.controls.items, 0..) |one, at| if (one.kind == kind and (found == null or at < row)) {
            found = @intCast(at);
        };
        return found;
    }

    /// Whether a card of the deck asks for a spread.
    pub fn hasSpread(outline: *const Outline) bool {
        return for (outline.controls.items) |control| {
            if (control.isOfSpread()) break true;
        } else false;
    }

    /// The body `name` calls from inside `scope`: the nearest one out that defines it.
    pub fn subcircuit(outline: *const Outline, scope: u32, name: Key) ?u32 {
        var at = scope;
        while (at != none) : (at = outline.scopes.items[at].up) {
            if (outline.scopes.items[at].subcircuits.get(name)) |found| return found;
        }
        return null;
    }
};
