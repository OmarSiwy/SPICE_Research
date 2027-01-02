//! The text of a deck, read: its files in; which cards belong to which body
//! (`walk`, `outline`), the elements of a body as columns (`template`), and
//! what an expression is worth in the names of a frame (`expression`) out. A
//! stage each a file, and none of them knows a circuit: what a card means is
//! the netlist's.
//! Cites: docs/FRONTEND.md; ESpice `docs/using/reference.md`, `dialects.md`.
//!
//! Contents, from the bytes up:
//! - `pub const index`, `pub const number`, `pub const names`: words and cards by bit masks, numbers as ngspice reads them, names as keys.
//! - `pub const files`, `pub const cursor`, `pub const notes`: a deck's files, one card read byte by byte, what is said to the user.
//! - `pub const outline`, `pub const walk`, `pub const template`: the structure, the walk that finds it, a body's elements.
//! - `pub const builtin`, `pub const dice`, `pub const variation`, `pub const range`, `pub const expression`: ngspice's functions, drawn numbers, what strays by a block, the range of a search, the evaluator.
//! - `pub const formula`, `pub const polynomial`: an expression that follows the circuit, written down.
//! - `pub const measured`: an expression that computes with results, written down.
//! - `pub const noted`, `pub const tape`: the values that a draw or a step reaches, and one without its text.
//! - `pub const passes`: how often a deck runs, and with what changed.

/// Where the words and the cards of a text are.
pub const index = @import("index.zig");
/// A number as ngspice reads it.
pub const number = @import("number.zig");
/// Names as numbers.
pub const names = @import("names.zig");
/// The files of a deck.
pub const files = @import("files.zig");
/// One card read byte by byte.
pub const cursor = @import("cursor.zig");
/// What a reader tells its user.
pub const notes = @import("notes.zig");
/// A deck's structure as rows.
pub const outline = @import("outline.zig");
/// The walk over the dot cards that gives it.
pub const walk = @import("walk.zig");
/// The elements of one body as columns.
pub const template = @import("template.zig");
/// ngspice's functions of a parameter's expression.
pub const builtin = @import("builtin.zig");
/// Numbers drawn at random for a Monte Carlo.
pub const dice = @import("dice.zig");
/// The rows of a `.variation` block.
pub const variation = @import("variation.zig");
/// Where a search may move a parameter.
pub const range = @import("range.zig");
/// The value of an expression in the names of a frame.
pub const expression = @import("expression.zig");
/// What an expression that follows the circuit computes.
pub const formula = @import("formula.zig");
/// The polynomial of a POLY.
pub const polynomial = @import("polynomial.zig");
/// What an expression over results computes.
pub const measured = @import("measured.zig");
/// The values that a draw or a step reaches.
pub const noted = @import("noted.zig");
/// A value that hangs on drawn numbers alone, without its text.
pub const tape = @import("tape.zig");
/// How often a deck runs, and with what changed.
pub const passes = @import("passes.zig");

// ---- tests ----

test {
    _ = index;
    _ = number;
    _ = names;
    _ = files;
    _ = cursor;
    _ = expression;
    _ = walk;
    _ = template;
    _ = builtin;
    _ = dice;
    _ = @import("brought.zig");
}
