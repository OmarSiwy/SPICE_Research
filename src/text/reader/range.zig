//! Where a search may move a parameter: the arguments of its `opt1(guess, least, most, step, grid)` in; the range, and how one
//! walks in it, out. To whoever computes with the parameter it is its guess, so the evaluator reads it as any other call.
//! Cites: HSPICE's "Optimization" (the call); ESpice `docs/using/reference.md` (the grid).
//!
//! Contents:
//! - `pub const Range = struct`: where one parameter may go.
//!     - `pub fn within(range: Range, x: f64) f64`
//!     - `pub fn moved(range: Range, x: f64, by: f64) f64`
//!     - `pub fn between(range: Range, from: f64, to: f64) f64`
//!     - `pub fn beside(range: Range, x: f64) f64`
//! - `pub fn rangeOf(evaluator: *Evaluator, given: []const f64, place: Place) Error!Range`
//! - `pub fn skipQuote(cursor: *Cursor) void`

const std = @import("std");
const Cursor = @import("cursor.zig").Cursor;
const Evaluator = @import("expression.zig").Evaluator;
const Place = @import("cursor.zig").Place;
const Error = @import("notes.zig").Notes.Error;

/// Where one parameter may go. A range above zero is walked by shares of the value, `x e^by`, for sizes go by factors; one
/// with a zero in it by shares of its width.
pub const Range = struct {
    guess: f64,
    least: f64,
    most: f64,
    /// How far beside a point its slope is taken; 0 for a thousandth of its value.
    step: f64,
    /// What every value tried is a multiple of; 0 for none.
    grid: f64,

    /// `x` put onto the grid and into the range.
    pub fn within(range: Range, x: f64) f64 {
        const there = if (range.grid > 0) range.grid * @round(x / range.grid) else x;
        return std.math.clamp(there, range.least, range.most);
    }

    pub fn moved(range: Range, x: f64, by: f64) f64 {
        return range.within(if (range.least > 0) x * @exp(by) else x + by * (range.most - range.least));
    }

    /// What `moved` takes to come from `from` to `to`.
    pub fn between(range: Range, from: f64, to: f64) f64 {
        return if (range.least > 0) @log(to / from) else (to - from) / (range.most - range.least);
    }

    /// The point beside `x` its slope is taken with: above it, or below where the range ends.
    pub fn beside(range: Range, x: f64) f64 {
        const step = @max(range.step, range.grid);
        const above = if (step > 0) range.within(x + step) else range.moved(x, 1e-3);
        if (above != x) return above;
        return if (step > 0) range.within(x - step) else range.moved(x, -1e-3);
    }
};

/// The range that `given`, the arguments of the call at `place`, say: `name(guess, least, most [, step [, grid]])`. Refused
/// where they are none, and where the call is not the whole value of a parameter of the deck itself: no search moves that.
pub fn rangeOf(evaluator: *Evaluator, given: []const f64, place: Place) Error!Range {
    const files = &evaluator.outline.files;
    for (evaluator.outline.scopes.items[0].parameters.values()) |value| {
        var cursor = files.at(value);
        skipQuote(&cursor);
        if (cursor.nextPlace() != place) continue;
        _ = cursor.word();
        cursor.skipEnclosed('(', ')');
        const behind = cursor.peek();
        if (behind == 0 or std.mem.findScalar(u8, "+-*/^%\\<>=!&|?", behind) == null) break;
    } else return evaluator.refuse(.unsupported, place, "what a search moves is a .param of the deck itself, and this call all of its value: compute with that parameter in another one", .{});
    if (given.len < 3 or given.len > 5) return evaluator.refuse(.form, place, "it is 'name(guess, least, most [, step [, grid]])'", .{});
    var range: Range = .{ .guess = given[0], .least = given[1], .most = given[2], .step = if (given.len > 3) @abs(given[3]) else 0, .grid = if (given.len > 4) @abs(given[4]) else 0 };
    if (!(range.least <= range.guess and range.guess <= range.most and range.least < range.most)) return evaluator.refuse(.value, place, "a guess of {e} between {e} and {e}", .{ range.guess, range.least, range.most });
    if (range.grid > 0) {
        // Both ends come in to the grid; one that a rounding puts beside it is on it.
        range.least = range.grid * @ceil(range.least / range.grid - 1e-9);
        range.most = range.grid * @floor(range.most / range.grid + 1e-9);
        if (range.least >= range.most) return evaluator.refuse(.value, place, "this range has no two values on its grid of {e}", .{range.grid});
    }
    range.guess = range.within(range.guess);
    return range;
}

/// Passes the brace or the quote that a value may open with.
pub fn skipQuote(cursor: *Cursor) void {
    _ = cursor.take('{') or cursor.take('\'') or cursor.take('"');
}
