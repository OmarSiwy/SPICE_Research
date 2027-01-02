//! A value that hangs on drawn numbers and on nothing else that moves, written down once as what is computed with them: its expression read by the
//! evaluator, with each draw a number that is not known yet, in; a few operations, out, which give another run its value to the last bit without
//! its text. A kit writes `vth0 = {0.54 + switch*agauss(0,1,1)*(slope/sqrt(l*w*mult))}`: 15 words to read, and two operations on the number.
//! Cites: docs/DECISIONS.md KR16 (the values that a run moves).
//!
//! Contents:
//! - `pub const Tape = struct`: what is computed.
//!     - `pub fn value(tape: *const Tape, dice: *Dice) f64`
//! - `pub const Taping = struct`: one that is being written.
//!     - `pub fn init() Taping`
//!     - `pub fn draw(taping: *Taping, arena: Allocator, dice: *Dice, known: Builtin, given: []const f64) Allocator.Error!f64`
//!     - `pub fn done(taping: *const Taping, arena: Allocator, result: f64) Allocator.Error!?*const Tape`
//! - `pub fn of(evaluator: *const Evaluator, start: Cursor, end: u32, dice: Dice, closed: bool) Error!?*const Tape`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Builtin = @import("builtin.zig").Builtin;
const Cursor = @import("cursor.zig").Cursor;
const Dice = @import("dice.zig").Dice;
const Error = Notes.Error;
const Evaluator = @import("expression.zig").Evaluator;
const Measured = @import("measured.zig").Measured;
const Notes = @import("notes.zig").Notes;
const Owner = @import("dice.zig").Owner;
const isFollowing = @import("formula.zig").isFollowing;

/// The numbers a value draws, and the operations on them in postfix order: a `measure` is a number's row.
pub const Tape = struct {
    numbers: []const Number,
    operations: []const core.MeasureOp,

    /// The value in the run of `dice`, which draw for others from here on. It may be no finite number, as the expression may.
    pub fn value(tape: *const Tape, dice: *Dice) f64 {
        var drawn: [numbers_max]f64 = undefined;
        for (drawn[0..tape.numbers.len], tape.numbers) |*number, one| {
            dice.owner = one.owner;
            number.* = if (one.is_even) dice.even() else dice.normal();
        }
        var stack: [core.measure_stack]f64 = undefined;
        var top: usize = 0;
        for (tape.operations) |operation| {
            switch (operation) {
                .num => |number| stack[top] = number,
                .measure => |row| stack[top] = drawn[row],
                .vector => unreachable, // no formula of a wave
                .call => |one| {
                    top -= one.takes;
                    stack[top] = one.of(stack[top..][0..one.takes]);
                },
                inline .add, .sub, .mul, .div => |_, code| {
                    top -= 2;
                    const x, const y = stack[top..][0..2].*;
                    stack[top] = switch (code) {
                        .add => x + y,
                        .sub => x - y,
                        .mul => x * y,
                        else => x / y,
                    };
                },
            }
            top += 1;
        }
        assert(top == 1);
        return stack[0];
    }
};

/// A tape that is being written while an expression is read.
pub const Taping = struct {
    written: Measured,
    numbers: [numbers_max]Number = undefined,
    count: usize = 0,
    /// Whether something was drawn in a way that no tape has.
    is_broken: bool = false,

    /// Nothing written.
    pub fn init() Taping {
        return .{ .written = .{ .asker = undefined, .leafAt = noLeaf, .by_source = false } };
    }

    /// What `known`, a function that draws, comes to with the numbers `given`, in the order of operations of the evaluator.
    pub fn draw(taping: *Taping, arena: Allocator, dice: *Dice, known: Builtin, given: []const f64) Allocator.Error!f64 {
        const nominal = given[0];
        const width = switch (known) {
            .agauss => if (given[1] > 0 and given[2] > 0) given[1] / given[2] else return nominal,
            .gauss => if (given[1] > 0 and given[2] > 0) nominal * given[1] / given[2] else return nominal,
            .aunif => given[1],
            .unif => nominal * given[1],
            else => null,
        };
        if (width == null or taping.count == numbers_max or for (given) |one| {
            if (isFollowing(one)) break true;
        } else false) {
            taping.is_broken = true;
            return nominal;
        }
        const is_even = known == .aunif or known == .unif;
        taping.numbers[taping.count] = .{ .owner = dice.owner, .is_even = is_even };
        dice.owner.drawn += if (is_even) 1 else 2;
        const number = try taping.written.leaf(arena, .{ .measure = @intCast(taping.count) });
        taping.count += 1;
        return taping.written.operation(arena, .plus, nominal, try taping.written.operation(arena, .times, width.?, number));
    }

    /// The tape of `result`, in `arena`; null where there is none.
    pub fn done(taping: *const Taping, arena: Allocator, result: f64) Allocator.Error!?*const Tape {
        if (taping.is_broken or !isFollowing(result)) return null;
        const operations = taping.written.postfix(arena, result) catch |err| return if (err == error.TooLong) null else error.OutOfMemory;
        const tape = try arena.create(Tape);
        tape.* = .{ .numbers = try arena.dupe(Number, taping.numbers[0..taping.count]), .operations = operations };
        return tape;
    }
};

/// A number and for whom it is drawn.
const Number = struct { owner: Owner, is_even: bool };

/// The most numbers of one value.
const numbers_max = 8;

/// The value that `evaluator` has just read from `start` to `end`, whose numbers are drawn from `dice`, written down in its arena; null where a parameter
/// moves it too, or a way that no tape has. `closed`: as `Evaluator.formulaOf` has it.
pub fn of(evaluator: *const Evaluator, start: Cursor, end: u32, dice: Dice, closed: bool) Error!?*const Tape {
    // Of a choice both ways would be read, and one may have no value.
    if (std.mem.findScalar(u8, start.text[start.at..end], '?') != null) return null;
    var taping: Taping = .init();
    var unheard: Notes = .init(evaluator.arena);
    var own = dice;
    var again = evaluator.*;
    again.dice, again.notes, again.taping, again.moves = .{ &own, &unheard, &taping, false };
    // What it asks of its callers was noted the first time, in a list that is not this one's to grow.
    again.outside = .empty;
    var cursor = start;
    const result = again.measuredOf(&cursor, &taping.written, closed) catch |err| return if (err == error.Refused) null else err;
    return if (again.moves) null else taping.done(evaluator.arena, result);
}

// ---- private ----

fn noLeaf(_: *anyopaque, _: *Cursor, _: []const u8) Error!?core.MeasureOp {
    return null;
}
