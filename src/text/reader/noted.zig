//! The values that a draw or a step reaches, noted as they are read: each with where it is written, what it is drawn for and the
//! frame it is read in, in; the list out. What becomes of a value says whoever asked for it (`Into`); who makes another circuit
//! of the list is `netlist/reached.zig`.
//! Cites: docs/DECISIONS.md KR16.
//!
//! Contents:
//! - `pub const Into = union(enum)`: what becomes of a value.
//! - `pub const Entry = struct`: a value noted.
//! - `pub const Noted = struct`: the list.
//!     - `pub fn note(noted: *Noted, frame: *Frame, entry: Entry) Allocator.Error!void`
//!     - `pub fn count(noted: *const Noted) usize`
//!     - `pub fn rankOf(noted: *Noted, frame: *Frame) Allocator.Error!u32`

const std = @import("std");
const Allocator = std.mem.Allocator;
const Frame = @import("expression.zig").Frame;
const Owner = @import("dice.zig").Owner;
const Stray = @import("dice.zig").Stray;
const Place = @import("cursor.zig").Place;
const Tape = @import("tape.zig").Tape;

/// What becomes of a value. A place in a list that is still being made is resolved once it stands (`netlist/reached.zig`).
pub const Into = union(enum) {
    /// Nobody has said.
    none,
    /// Nothing: its model leaves the parameter out.
    nothing,
    /// The parameter in row `row` of the frame that a call makes.
    argument: struct { frame: *Frame, row: u32 },
    geometry: u32,
    parameter: []const u8,
    /// Parameter `name` of a device's card, or of every card of a `.model`, told by where it stands.
    card: struct { card: u32, name: []const u8 },
    model: struct { model: *const anyopaque, name: []const u8 },
    /// The value of a resistor, a capacitor or a source; then where the elaborator keeps it, `factor` times it.
    value,
    element: struct { at: usize, factor: f64 },
    /// All the numbers of row `formula` of `netlist/reached.zig`'s formulas.
    formula: u32,
};

/// A value noted: where its expression stands, null where it is the plain number `value`; what it is drawn for, what it came to,
/// and what becomes of it once it is multiplied `scales` times by the option's scale. `strays`: how,
/// one after the other, once it is read. `tape`: the same value without its text, for a run that draws.
pub const Entry = struct { place: ?Place, owner: Owner = .{}, value: f64, into: Into = .none, scales: u8 = 0, frame: u32 = 0, strays: []const Stray = &.{}, tape: ?*const Tape = null };

/// What was noted, in the order it was read.
pub const Noted = struct {
    arena: std.heap.ArenaAllocator,
    entries: std.ArrayList(Entry) = .empty,
    /// Every frame an entry is read in, and those around it before it.
    frames: std.ArrayList(*Frame) = .empty,
    ranks: std.AutoHashMapUnmanaged(*const Frame, u32) = .empty,

    /// Notes a value that is read in `frame`.
    pub fn note(noted: *Noted, frame: *Frame, entry: Entry) Allocator.Error!void {
        var own = entry;
        own.frame = try noted.rankOf(frame);
        try noted.entries.append(noted.arena.allocator(), own);
    }

    /// How many are noted: what comes behind belongs to what is read from here on.
    pub fn count(noted: *const Noted) usize {
        return noted.entries.items.len;
    }

    /// The place of `frame` in `frames`, where it is put with those around it when it is new.
    pub fn rankOf(noted: *Noted, frame: *Frame) Allocator.Error!u32 {
        if (noted.ranks.get(frame)) |rank| return rank;
        if (frame.up) |up| _ = try noted.rankOf(up);
        const arena = noted.arena.allocator();
        const rank: u32 = @intCast(noted.frames.items.len);
        try noted.frames.append(arena, frame);
        try noted.ranks.put(arena, frame, rank);
        return rank;
    }
};
