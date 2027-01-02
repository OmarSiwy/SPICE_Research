//! The value of an expression: its text and the names in scope in, a number
//! out, read and computed in one pass. No tree is kept: a deck evaluates each
//! of its expressions once per different set of parameters, and reading a
//! handful of words again costs less than a tree would to build.
//! A parameter is evaluated when it is first asked for, so that cards may
//! define them in any order, and once.
//! Cites: ngspice 47 `frontend/numparam/xpressn.c`: `formula` (binding from
//! the tightest: `^`, then `* / % \`, `+ -`, comparisons, `&&`, `||`, `?:`,
//! each to the left; `-2^2` is `0 - 2^2`), `operate` (`x^y` is `|x|^y`),
//! `mathfunction`, and its dictionary, which looks a name up in the caller's
//! body where the called one does not define it. ESpice
//! `docs/using/dialects.md`: the statistical functions give their nominal value.
//!
//! Contents:
//! - `pub const sign_note`: what is said of a minus that ngspice reads otherwise.
//! - `pub const State = enum(u8)`: how far a parameter is.
//! - `pub const Argument = struct`: a name and its value.
//! - `pub const Frame = struct`: the parameters of one body, called once.
//!     - `pub fn init(arena: Allocator, outline: *const Outline, scope: u32, up: ?*Frame, state: State) Allocator.Error!Frame`
//!     - `pub fn note(frame: *Frame, arena: Allocator) Allocator.Error!void`
//! - `pub const Caller = struct`: where an evaluator stood.
//! - `pub const Evaluator = struct`
//!     - `pub fn value(evaluator: *Evaluator, cursor: *Cursor) Error!f64`
//!     - `pub fn formulaOf(evaluator: *Evaluator, cursor: *Cursor, into: *Formula, closed: bool) Error!f64`
//!     - `pub fn measuredOf(evaluator: *Evaluator, cursor: *Cursor, into: *Measured, closed: bool) Error!f64`
//!     - `pub fn notedCount(evaluator: *const Evaluator) usize`
//!     - `pub fn becomes(evaluator: *Evaluator, into: Into, scales: u8) void`
//!     - `pub fn noneLeft(evaluator: *Evaluator, cursor: *Cursor) Error!void`
//!     - `pub fn parameter(evaluator: *Evaluator, name: Key, place: Place) Error!f64`
//!     - `pub fn movesIn(evaluator: *Evaluator, frame: *Frame, name: Key, place: Place) Error!bool`
//!     - `pub fn knowsModel(evaluator: *const Evaluator, name: Key) bool`, `pub fn knowsParameter(evaluator: *const Evaluator, name: Key) bool`
//!     - `pub fn enter(evaluator: *Evaluator, frame: *Frame) Caller`
//!     - `pub fn leave(evaluator: *Evaluator, caller: Caller) void`
//!     - `pub fn refuse(evaluator: *const Evaluator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error`
//!     - `pub fn drawFor(evaluator: *Evaluator, what: What, name: Key) ?Owner`: what is drawn next is for `name`.
//!     - `pub fn giveBack(evaluator: *Evaluator, before: ?Owner) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const cursors = @import("cursor.zig");
const builtins = @import("builtin.zig");
const Builtin = builtins.Builtin;
const arguments_max = builtins.arguments_max;
const names = @import("names.zig");
const number = @import("number.zig");
const operators = @import("operator.zig");
const Binding = operators.Binding;
const Operator = operators.Operator;
const operatorAt = operators.operatorAt;
const apply = operators.apply;
const outlines = @import("outline.zig");
const Code = @import("notes.zig").Code;
const Notes = @import("notes.zig").Notes;
const formulas = @import("formula.zig");
const Formula = formulas.Formula;
const isFollowing = formulas.isFollowing;
const unwritten = formulas.unwritten;
const Cursor = cursors.Cursor;
const Dice = @import("dice.zig").Dice;
const Owner = @import("dice.zig").Owner;
const Into = @import("noted.zig").Into;
const Measured = @import("measured.zig").Measured;
const Noted = @import("noted.zig").Noted;
const rangeOf = @import("range.zig").rangeOf;
const What = @import("dice.zig").What;
const tapes = @import("tape.zig");
const Place = cursors.Place;
const Key = names.Key;
const Outline = outlines.Outline;
const Error = Notes.Error;

/// Said of the first formula ngspice has another number for.
pub const sign_note = "a minus between an operator and a power is the power's here, 1+-2**2 is -3, and in ngspice outside of a source's formula it is not: 5 there. " ++
    "Both read 1+(-2**2) as -3 and 1+(-2)**2 as 5";

/// How far a parameter of a frame is. An `absent` one is not
/// there yet for the values its body is called with: they mean the caller's.
pub const State = enum(u8) { unread, reading, known, absent };

/// A name and what it is worth.
pub const Argument = struct { name: Key, value: f64 };

/// The parameters of one body as one call of it sees them, or a function's
/// arguments; what it does not define, the frame that called it may.
pub const Frame = struct {
    /// The row of `Outline.scopes`, or `none` for a function's arguments.
    scope: u32,
    up: ?*Frame,
    values: []f64 = &.{},
    states: []State = &.{},
    /// Per parameter whether its value hangs on a number that is drawn or on a step (`noted.zig`); empty where nobody asks.
    moved: []bool = &.{},
    arguments: []const Argument = &.{},
    /// The path of the call, for what is drawn in it (`dice.zig`).
    path: u64 = 0,

    /// The frame of a call of `scope`, every parameter in `state`.
    pub fn init(arena: Allocator, outline: *const Outline, scope: u32, up: ?*Frame, state: State) Allocator.Error!Frame {
        const count = outline.scopes.items[scope].parameters.count();
        const frame: Frame = .{ .scope = scope, .up = up, .values = try arena.alloc(f64, count), .states = try arena.alloc(State, count) };
        @memset(frame.states, state);
        return frame;
    }

    /// Has the frame say which of its parameters move, none of them so far.
    pub fn note(frame: *Frame, arena: Allocator) Allocator.Error!void {
        frame.moved = try arena.alloc(bool, frame.states.len);
        @memset(frame.moved, false);
    }
};

/// The frames an evaluator stood in before it entered another.
pub const Caller = struct { frame: *Frame, watched: ?*Frame };

/// Reads expressions in the names of a frame.
pub const Evaluator = struct {
    outline: *const Outline,
    notes: *Notes,
    arena: Allocator,
    frame: *Frame,
    /// In degrees Celsius: what `temper` is.
    temperature: f64 = 27,
    /// How many expressions enclose the one at hand.
    depth: u32 = 0,
    /// The frame whose outside is watched: what a name not its own was
    /// worth goes to `outside`.
    watched: ?*Frame = null,
    outside: std.ArrayList(Argument) = .empty,
    /// Where the value at hand last asked for a voltage or a current, and
    /// whether it took a power that ngspice's parameters have otherwise.
    probe: ?Place = null,
    is_by_source: bool = false,
    /// Where what follows the circuit, or a result, is written down; null where a value may not follow either.
    writes: ?Sink = null,
    /// The numbers of this run of a Monte Carlo; null for a deck that has none.
    dice: ?*Dice = null,
    /// Whether the value read last hangs on a number that is drawn or on a step, and where such values are noted; null where nobody
    /// asks, and `moves` then says nothing.
    moves: bool = false,
    reached: ?*Noted = null,
    /// Where what is drawn is written down in place of a number.
    taping: ?*tapes.Taping = null,

    /// The value at the cursor, which moves past it: a number, a name, or an
    /// expression in braces, in quotes or bare. A bare one goes on over an
    /// operator that touches what is before it or stands between blanks, so
    /// that in `0.1 -0.2` there are two values. One that follows a voltage or
    /// a current is refused, but where that stands in products with a zero.
    pub fn value(evaluator: *Evaluator, cursor: *Cursor) Error!f64 {
        return if (evaluator.reached) |reached| evaluator.noted(reached, cursor, null, false) else evaluator.read(cursor, null, false);
    }

    /// `value`, which may follow the circuit: then it is a row of `into`, where what it computes is written down.
    /// `closed`: a bare expression goes on over blanks, as a source's does.
    pub fn formulaOf(evaluator: *Evaluator, cursor: *Cursor, into: *Formula, closed: bool) Error!f64 {
        return if (evaluator.reached) |reached| evaluator.noted(reached, cursor, .{ .circuit = into }, closed) else evaluator.read(cursor, .{ .circuit = into }, closed);
    }

    /// `value`, which may compute with results: then it is a row of `into`.
    pub fn measuredOf(evaluator: *Evaluator, cursor: *Cursor, into: *Measured, closed: bool) Error!f64 {
        return evaluator.read(cursor, .{ .results = into }, closed);
    }

    /// Says what becomes of the value read last, where that is noted: `scales` times by the option's scale.
    pub fn becomes(evaluator: *Evaluator, into: Into, scales: u8) void {
        const reached = evaluator.reached orelse return;
        if (!evaluator.moves) return;
        const last = &reached.entries.items[reached.entries.items.len - 1];
        last.into, last.scales = .{ into, scales };
    }

    /// How many values are noted.
    pub fn notedCount(evaluator: *const Evaluator) usize {
        return if (evaluator.reached) |reached| reached.count() else 0;
    }

    /// `read`, noted where it moves.
    fn noted(evaluator: *Evaluator, reached: *Noted, cursor: *Cursor, into: ?Sink, closed: bool) Error!f64 {
        evaluator.moves = false;
        _ = cursor.peek();
        const before = cursor.*;
        const dice: ?Dice = if (evaluator.dice) |dice| dice.* else null;
        const result = try evaluator.read(cursor, into, closed);
        if (evaluator.moves) {
            const tape = if (dice != null and into == null) try tapes.of(evaluator, before, cursor.at, dice.?, closed) else null;
            try reached.note(evaluator.frame, .{ .place = before.place(), .owner = if (dice) |own| own.owner else .{}, .value = result, .tape = tape });
        }
        return result;
    }

    fn read(evaluator: *Evaluator, cursor: *Cursor, into: ?Sink, closed: bool) Error!f64 {
        const outer = .{ evaluator.probe, evaluator.is_by_source, evaluator.writes };
        defer evaluator.probe, evaluator.is_by_source, evaluator.writes = outer;
        evaluator.probe, evaluator.is_by_source, evaluator.writes = .{ null, false, into };
        _ = cursor.peek();
        const start = cursor.*;
        const undrawn = if (evaluator.dice) |dice| dice.* else null;
        const result = if (closed) try evaluator.formula(cursor, true) else try evaluator.enclosed(cursor);
        // An R or a C whose formula asks for no voltage is worked out as a parameter is.
        if (evaluator.is_by_source and !closed and evaluator.probe == null) {
            cursor.* = start;
            if (undrawn) |dice| evaluator.dice.?.* = dice;
            return evaluator.read(cursor, null, false);
        }
        // What follows the circuit is no finite number either, and has its own word below.
        if (!isFollowing(result) and !std.math.isFinite(result)) {
            return evaluator.refuse(.value, start.place(), "this comes to {d}, and nothing can be worked out with that: a division by zero, a root or a logarithm that has no value, or a number past 1e308", .{result});
        }
        const probe = evaluator.probe orelse return result;
        if (isFollowing(result) and into == null) return evaluator.refuse(.unsupported, probe, "a value that follows a voltage or a current of the circuit is not built here", .{});
        return result;
    }

    /// `value`, which may follow the circuit.
    fn enclosed(evaluator: *Evaluator, cursor: *Cursor) Error!f64 {
        const place = cursor.place();
        const close: u8 = switch (cursor.peek()) {
            '{' => '}',
            '\'' => '\'',
            '"' => '"',
            else => return evaluator.formula(cursor, false),
        };
        cursor.at += 1;
        // ngspice drops the double quotes inside braces; decks write them around all of it.
        const quoted = close == '}' and cursor.take('"');
        const result = try evaluator.formula(cursor, true);
        if ((quoted and !cursor.take('"')) or !cursor.take(close)) return evaluator.refuse(.expression, place, "the expression has no closing {c}, or something in it that is no operator", .{close});
        return result;
    }

    /// What `name` is worth in the evaluator's frame, `place` being where it is asked for.
    pub fn parameter(evaluator: *Evaluator, name: Key, place: Place) Error!f64 {
        var out = false;
        var at: ?*Frame = evaluator.frame;
        while (at) |frame| : (at = frame.up) {
            for (frame.arguments) |argument| if (argument.name == name) return argument.value;
            const row = if (frame.scope == outlines.none) null else evaluator.outline.scopes.items[frame.scope].parameters.getIndex(name);
            if (row) |found| if (frame.states[found] != .absent) {
                const result = try evaluator.settle(frame, found, place);
                if (out) try evaluator.outside.append(evaluator.arena, .{ .name = name, .value = result });
                return result;
            };
            out = out or frame == evaluator.watched;
        }
        if (name == comptime names.of("temper")) {
            if (!std.math.isNan(evaluator.temperature)) return evaluator.temperature;
            return evaluator.refuse(.unknown, place, "no temperature stands yet where an .if is decided, as in ngspice: ask a parameter, and set the temperature by it", .{});
        }
        return evaluator.refuse(.unknown, place, "no parameter is called '{s}'{s}", .{ evaluator.spelled(place), builtins.elsewhere(evaluator.spelled(place)) });
    }

    /// Whether what `name` is worth in `frame` hangs on a number that is drawn or on a step.
    pub fn movesIn(evaluator: *Evaluator, frame: *Frame, name: Key, place: Place) Error!bool {
        const outer = evaluator.moves;
        const caller = evaluator.enter(frame);
        defer {
            evaluator.leave(caller);
            evaluator.moves = outer;
        }
        // Nobody watches what is only looked at.
        evaluator.watched = null;
        evaluator.moves = false;
        _ = try evaluator.parameter(name, place);
        return evaluator.moves;
    }

    /// Whether `name` is a `.model`, or the bins of one, to the evaluator's frame.
    pub fn knowsModel(evaluator: *const Evaluator, name: Key) bool {
        var at: ?*Frame = evaluator.frame;
        while (at) |frame| : (at = frame.up) {
            if (frame.scope != outlines.none and evaluator.outline.scopes.items[frame.scope].models.contains(name)) return true;
        }
        return false;
    }

    /// Whether `name` is a parameter to the evaluator's frame.
    pub fn knowsParameter(evaluator: *const Evaluator, name: Key) bool {
        var at: ?*Frame = evaluator.frame;
        while (at) |frame| : (at = frame.up) {
            if (frame.scope != outlines.none and evaluator.outline.scopes.items[frame.scope].parameters.contains(name)) return true;
        }
        return name == comptime names.of("temper");
    }

    /// Reads in the names of `frame` from here on, until `leave` is given what
    /// this returns. What is asked for outside the watched frame is no
    /// longer watched: it is the same whoever asks.
    pub fn enter(evaluator: *Evaluator, frame: *Frame) Caller {
        const caller: Caller = .{ .frame = evaluator.frame, .watched = evaluator.watched };
        if (frame != evaluator.watched) evaluator.watched = null;
        evaluator.frame = frame;
        return caller;
    }

    /// Goes back to where `enter` left.
    pub fn leave(evaluator: *Evaluator, caller: Caller) void {
        evaluator.frame = caller.frame;
        evaluator.watched = caller.watched;
    }

    /// Says why the deck cannot run, of a card of its own files; always an error, for `return`.
    pub fn refuse(evaluator: *const Evaluator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error {
        return evaluator.notes.refuse(&evaluator.outline.files, code, place, format, arguments);
    }

    // ---- private ----

    /// The value of row `row` of `frame`, evaluated in that frame when nobody asked before.
    fn settle(evaluator: *Evaluator, frame: *Frame, row: usize, place: Place) Error!f64 {
        switch (frame.states[row]) {
            .known => {
                if (evaluator.reached != null) evaluator.moves = evaluator.moves or (frame.moved[row] and evaluator.counts());
                return frame.values[row];
            },
            .reading => return evaluator.refuse(.expression, place, "'{s}' is defined by itself", .{evaluator.spelled(place)}),
            .unread => {},
            .absent => unreachable, // `parameter` passed it by
        }
        frame.states[row] = .reading;
        // Whether it moves is its own to say, also where who asks first multiplies it by zero.
        const outer, const silent = .{ evaluator.moves, if (evaluator.dice) |dice| dice.silent else 0 };
        evaluator.moves = false;
        if (evaluator.dice) |dice| dice.silent = dice.zeros;
        defer {
            if (evaluator.dice) |dice| dice.silent = silent;
            evaluator.moves = outer or (evaluator.moves and evaluator.counts());
        }
        const caller = evaluator.enter(frame);
        defer evaluator.leave(caller);
        const parameters = &evaluator.outline.scopes.items[frame.scope].parameters;
        const before = evaluator.drawFor(.parameter, parameters.keys()[row]);
        defer evaluator.giveBack(before);
        var cursor = evaluator.outline.files.at(parameters.values()[row]);
        // All that stands behind it is its value: SkyWater writes `x = {nominal} + switch*agauss(..)`.
        frame.values[row] = try evaluator.read(&cursor, null, true);
        try evaluator.noneLeft(&cursor);
        frame.states[row] = .known;
        if (evaluator.reached != null) frame.moved[row] = evaluator.moves;
        return frame.values[row];
    }

    /// Whether what is read is multiplied by no zero within the parameter that is worked out.
    fn counts(evaluator: *const Evaluator) bool {
        const dice = evaluator.dice orelse return true;
        assert(dice.zeros >= dice.silent);
        return dice.zeros == dice.silent;
    }

    fn formula(evaluator: *Evaluator, cursor: *Cursor, closed: bool) Error!f64 {
        // A sign that opens it stands between a zero and all it is a product of: `-7\2` is -3, where `(-7)\2` is 3.
        const sign = cursor.peek();
        return evaluator.choice(cursor, closed, if (sign == '-' or sign == '+') 0 else null);
    }

    /// `formula`, its first operand `given` or the next. A sign behind a `?` or a `:` opens nothing.
    fn choice(evaluator: *Evaluator, cursor: *Cursor, closed: bool, given: ?f64) Error!f64 {
        evaluator.depth += 1;
        defer evaluator.depth -= 1;
        if (evaluator.depth > depth_max) return evaluator.refuse(.expression, cursor.place(), "expressions are nested or parameters chained more than {d} deep", .{depth_max});
        const condition = try evaluator.operations(cursor, closed, .either, given);
        if (operatorAt(cursor, closed) != .question) return condition;
        cursor.at += 1;
        const yes = try evaluator.choice(cursor, closed, null);
        if (!cursor.take(':')) return evaluator.refuse(.expression, cursor.place(), "a '?' without its ':'", .{});
        const no = try evaluator.choice(cursor, closed, null);
        if (isFollowing(condition)) return evaluator.followed(.select, &.{ condition, yes, no });
        return if (condition != 0) yes else no;
    }

    /// The operations that bind at least as tightly as `loosest`, from the
    /// left; the first operand is `given`, or the next.
    fn operations(evaluator: *Evaluator, cursor: *Cursor, closed: bool, loosest: Binding, given: ?f64) Error!f64 {
        var left = given orelse try evaluator.operand(cursor, closed);
        while (true) {
            const operator = operatorAt(cursor, closed);
            const binding = operator.binding() orelse return left;
            if (@backingInt(binding) > @backingInt(loosest)) return left;
            if (!closed and (operator == .remainder or operator == .whole)) {
                return evaluator.refuse(.expression, cursor.place(), "ngspice reads the number before this alone: put the expression in braces", .{});
            }
            cursor.at += operator.bytes();
            if ((operator == .both or operator == .either) and cursor.text[cursor.at] == cursor.text[cursor.at - 1]) cursor.at += 1;
            // What a zero multiplies is drawn, for a parameter keeps it, but it moves nothing.
            const is_moot = operator == .times and left == 0;
            if (evaluator.dice) |dice| dice.zeros += @intFromBool(is_moot);
            defer if (evaluator.dice) |dice| {
                dice.zeros -= @intFromBool(is_moot);
            };
            const right = if (binding == .power)
                try evaluator.operand(cursor, closed)
            else
                try evaluator.operations(cursor, closed, @fromBackingInt(@backingInt(binding) - 1), null);
            left = if (isFollowing(left) or isFollowing(right))
                try evaluator.fold(operator, left, right, cursor.place())
            else if (operator == .power and evaluator.isSource())
                evaluator.powerInSource(.operator, left, right)
            else
                apply(operator, left, right);
        }
    }

    fn operand(evaluator: *Evaluator, cursor: *Cursor, closed: bool) Error!f64 {
        const place = cursor.nextPlace();
        // A run of signs is no nesting: each is taken here.
        var negative = false;
        var is_signed = false;
        var inverted: ?bool = null;
        const plain = while (true) switch (cursor.peek()) {
            '-' => {
                negative = !negative;
                is_signed = true;
                cursor.at += 1;
            },
            '+' => cursor.at += 1,
            '!' => {
                if (negative) return evaluator.refuse(.expression, cursor.place(), "a '!' after a '-'", .{});
                inverted = !(inverted orelse false);
                cursor.at += 1;
            },
            '(' => {
                cursor.at += 1;
                const inner = try evaluator.formula(cursor, true);
                if (!cursor.take(')')) return evaluator.refuse(.expression, cursor.place(), "a '(' without its ')'", .{});
                break inner;
            },
            '{', '\'', '"' => break try evaluator.enclosed(cursor),
            '0'...'9', '.' => break number.read(cursor.text, &cursor.at) orelse return evaluator.refuse(.expression, cursor.place(), "a point without a digit", .{}),
            else => break try evaluator.named(cursor),
        };
        // A minus is of the power behind it, wherever it stands: `2*-3^2` is -18, as in ngspice's sources and in mathematics.
        const result = if (!is_signed) plain else powers: {
            evaluator.depth += 1;
            defer evaluator.depth -= 1;
            if (evaluator.depth > depth_max) return evaluator.refuse(.expression, cursor.place(), "expressions are nested or parameters chained more than {d} deep", .{depth_max});
            // A value that asks for no voltage is read again as a parameter's (`read`), and it is said there.
            var ahead = cursor.*;
            if (operatorAt(&ahead, closed) == .power) if (evaluator.isSource()) {
                evaluator.is_by_source = true;
            } else try evaluator.notes.once(&evaluator.outline.files, .expression, place, sign_note);
            break :powers try evaluator.operations(cursor, closed, .power, plain);
        };
        if (isFollowing(result)) {
            const signed = if (negative) try evaluator.followed(.minus, &.{result}) else result;
            const odd = inverted orelse return signed;
            const not = try evaluator.followed(.not, &.{signed});
            return if (odd) not else evaluator.followed(.not, &.{not});
        }
        const signed = if (negative) -result else result;
        return if (inverted) |odd| @floatFromInt(@intFromBool((signed == 0) == odd)) else signed;
    }

    /// A parameter, or a call.
    fn named(evaluator: *Evaluator, cursor: *Cursor) Error!f64 {
        const place = cursor.place();
        const start = cursor.at;
        while (isName(cursor.text[cursor.at], cursor.at == start)) cursor.at += 1;
        const name = if (cursor.at == start) 0 else names.key(cursor.text, start, cursor.at);
        if (evaluator.writes) |into| if (into == .results and !evaluator.isArgument(name)) {
            const behind = cursor.*;
            if (try into.results.leafAt(into.results.asker, cursor, cursor.text[start..cursor.at])) |op| return into.results.leaf(evaluator.arena, op);
            cursor.* = behind;
        };
        if (name == 0) return evaluator.refuse(.expression, place, "a value is missing", .{});
        if (cursor.text[cursor.at] != '(' and (cursor.peek() != '(' or !isFunction(evaluator, name))) return evaluator.parameter(name, place);
        assert(cursor.take('('));
        const probes = [_]Key{ comptime names.of("v"), comptime names.of("i") };
        if (std.mem.findScalar(Key, &probes, name) != null and evaluator.function(name) == null) {
            evaluator.probe = place;
            if (evaluator.writes) |into| {
                if (into == .results) return evaluator.refuse(.expression, place, "'{s}(' is a curve, and this is worked out once: give what you want of it a .meas of its own and name that", .{evaluator.spelled(place)});
                const written = into.circuit;
                const first = cursor.name();
                const is_voltage = name == probes[0];
                const minus = if (is_voltage and cursor.take(',')) cursor.name() else comptime names.of("0");
                if (first == 0 or minus == 0 or !cursor.take(')')) return evaluator.refuse(.expression, place, "'v' takes a node or two, 'i' a voltage source", .{});
                return if (is_voltage) written.voltage(evaluator.arena, first, minus) else written.current(evaluator.arena, first);
            }
            // Nodes and sources, no expression.
            cursor.at -= 1;
            cursor.skipEnclosed('(', ')');
            if (cursor.text[cursor.at - 1] != ')') return evaluator.refuse(.expression, place, "a call without its ')'", .{});
            return unwritten;
        }
        var arguments: [arguments_max]f64 = undefined;
        var count: usize = 0;
        while (!cursor.take(')')) {
            if (count > 0 and !cursor.take(',')) return evaluator.refuse(.expression, cursor.place(), "a call without its ')'", .{});
            if (count == arguments_max) return evaluator.refuse(.expression, cursor.place(), "a call of more than {d} arguments", .{arguments_max});
            arguments[count] = try evaluator.formula(cursor, true);
            count += 1;
        }
        return evaluator.call(name, arguments[0..count], place);
    }

    fn isFunction(evaluator: *Evaluator, name: Key) bool {
        return builtin(name) != null or evaluator.function(name) != null;
    }

    fn call(evaluator: *Evaluator, name: Key, arguments: []const f64, place: Place) Error!f64 {
        const written = evaluator.spelled(place);
        const own = evaluator.function(name) orelse {
            const known = builtin(name) orelse {
                // `opt1(guess, least, most)`: a search moves it, and until then it is the guess.
                if (std.ascii.startsWithIgnoreCase(written, "opt")) return (try rangeOf(evaluator, arguments, place)).guess;
                return evaluator.refuse(.unknown, place, "no function is called '{s}'{s}", .{ written, builtins.elsewhere(written) });
            };
            const least, const most = known.takes();
            if (arguments.len < least or arguments.len > most) return evaluator.refuse(.expression, place, "'{s}' takes {d} arguments, not {d}{s}", .{ written, least, arguments.len, if (arguments.len == 3) builtins.elsewhere(written) else "" });
            for (arguments) |argument| if (isFollowing(argument)) {
                const into = evaluator.writes orelse return unwritten;
                if (evaluator.taping) |taping| taping.is_broken = taping.is_broken or known.isDrawn();
                if (into == .results) return into.results.call(evaluator.arena, known, arguments);
                return try into.circuit.call(evaluator.arena, known, arguments) orelse evaluator.refuse(.unsupported, place, "'{s}' of what follows the circuit is not built", .{written});
            };
            if (evaluator.isSource()) switch (known) {
                .pow => return evaluator.powerInSource(.pow, arguments[0], arguments[1]),
                .pwr => return evaluator.powerInSource(.pwr, arguments[0], arguments[1]),
                else => {},
            };
            return try evaluator.drawn(known, arguments) orelse known.of(arguments);
        };
        if (own.arguments.len != arguments.len) return evaluator.refuse(.expression, place, "'{s}' takes {d} arguments, not {d}", .{ written, own.arguments.len, arguments.len });
        var given: [arguments_max]Argument = undefined;
        for (given[0..arguments.len], own.arguments, arguments) |*into, argument, worth| into.* = .{ .name = argument, .value = worth };
        var frame: Frame = .{ .scope = outlines.none, .up = evaluator.frame, .arguments = given[0..arguments.len], .path = evaluator.frame.path };
        const caller = evaluator.frame;
        defer evaluator.frame = caller;
        evaluator.frame = &frame;
        evaluator.depth += 1;
        defer evaluator.depth -= 1;
        var body = evaluator.outline.files.at(own.body);
        const result = try evaluator.formula(&body, true);
        try evaluator.noneLeft(&body);
        return result;
    }

    /// A power inside what may follow the circuit, by the rules of ngspice's sources.
    fn powerInSource(evaluator: *Evaluator, how: builtins.Power, x: f64, y: f64) f64 {
        evaluator.is_by_source = evaluator.is_by_source or x <= 0;
        return builtins.powerInSource(how, x, y);
    }

    /// Refuses what stands behind a value that took all it could, unless that is the next `key=` of the card.
    pub fn noneLeft(evaluator: *Evaluator, cursor: *Cursor) Error!void {
        const left = cursor.item() orelse return;
        const word = evaluator.outline.files.wordAt(left.place);
        if (left.key == 0 and !std.ascii.startsWithIgnoreCase(word, "params")) return evaluator.refuse(.expression, left.place, "'{s}' stands behind a value and is no part of it", .{word});
    }

    /// What `known` draws, null where it is none that does or nothing is drawn. As in `xpressn.c`: a spread of zero
    /// or less is none.
    fn drawn(evaluator: *Evaluator, known: Builtin, given: []const f64) Error!?f64 {
        const dice = evaluator.dice orelse return null;
        if (!known.isDrawn()) return null;
        if (evaluator.taping) |taping| {
            if (evaluator.writes != null) return try taping.draw(evaluator.arena, dice, known, given);
            // A parameter that nobody had asked for.
            taping.is_broken = true;
        }
        const nominal = given[0];
        const before = dice.owner.drawn;
        defer evaluator.moves = evaluator.moves or (dice.owner.drawn != before and evaluator.counts());
        return switch (known) {
            .agauss => if (given[1] > 0 and given[2] > 0) nominal + given[1] / given[2] * dice.normal() else nominal,
            .gauss => if (given[1] > 0 and given[2] > 0) nominal + nominal * given[1] / given[2] * dice.normal() else nominal,
            .aunif => nominal + given[1] * dice.even(),
            .unif => nominal + nominal * given[1] * dice.even(),
            .limit => if (given.len == 3) null else if (dice.isAbove()) nominal + given[1] else nominal - given[1],
            else => null,
        };
    }

    /// From here on what is drawn is for `name` of the evaluator's frame, until `giveBack` is given what this returns.
    pub fn drawFor(evaluator: *Evaluator, what: What, name: Key) ?Owner {
        return if (evaluator.dice) |dice| dice.own(evaluator.frame.path, what, name) else null;
    }

    /// What is drawn is for whoever it was for before.
    pub fn giveBack(evaluator: *Evaluator, before: ?Owner) void {
        if (evaluator.dice) |dice| dice.owner = before.?;
    }

    /// Whether powers are those of a source's formula.
    fn isSource(evaluator: *const Evaluator) bool {
        const into = evaluator.writes orelse return false;
        return into == .circuit or into.results.by_source;
    }

    /// Whether `name` is an argument of the function that is worked out.
    fn isArgument(evaluator: *const Evaluator, name: Key) bool {
        for (evaluator.frame.arguments) |argument| if (argument.name == name) return true;
        return false;
    }

    /// An operation on a value that follows the circuit or a result: a row where it is written down, else what says that it follows.
    fn followed(evaluator: *Evaluator, comptime code: formulas.Code, of: []const f64) Error!f64 {
        return switch (evaluator.writes orelse return unwritten) {
            .circuit => |into| into.record(evaluator.arena, code, of),
            .results => |into| into.step(evaluator.arena, code, of),
        };
    }

    /// `x operator y`, one of which follows the circuit, or a result: with results it is done as with numbers. Of the circuit
    /// nothing is left where a product or a quotient has a zero, for a voltage is finite; what a one or a zero does not
    /// change is left as it is, as `inpptree.c`'s `mkb` does.
    fn fold(evaluator: *Evaluator, operator: Operator, x: f64, y: f64, place: Place) Error!f64 {
        if (evaluator.writes) |into| if (into == .results) return into.results.operation(evaluator.arena, operator, x, y);
        const code: formulas.Code = switch (operator) {
            .times => if (x == 0 or y == 0) return 0 else if (x == 1) return y else if (y == 1) return x else .times,
            .over => if (x == 0) return 0 else if (y == 1) return x else .over,
            .plus => if (x == 0) return y else if (y == 0) return x else .plus,
            .minus => if (x == 0) return evaluator.followed(.minus, &.{y}) else if (y == 0) return x else .less,
            .equal => .equal,
            .unequal => .unequal,
            .less => .below,
            .greater => .above,
            .at_most => .at_most,
            .at_least => .at_least,
            .both => .both,
            .either => .either,
            .power => {
                const into = evaluator.writes orelse return unwritten;
                return try into.circuit.power(evaluator.arena, x, y) orelse evaluator.refuse(.unsupported, place, "a power to what follows the circuit, of a base that may be negative, is not built", .{});
            },
            .remainder, .whole => {
                if (evaluator.writes == null) return unwritten;
                return evaluator.refuse(.unsupported, place, "a remainder or a whole quotient of what follows the circuit is not built", .{});
            },
            .question, .none => unreachable,
        };
        return if (evaluator.writes) |into| into.circuit.record(evaluator.arena, code, &.{ x, y }) else unwritten;
    }

    /// The `.func` of `name` that the evaluator's frame reaches.
    fn function(evaluator: *Evaluator, name: Key) ?outlines.Function {
        var at: ?*Frame = evaluator.frame;
        while (at) |frame| : (at = frame.up) {
            if (frame.scope == outlines.none) continue;
            if (evaluator.outline.scopes.items[frame.scope].functions.get(name)) |found| return found;
        }
        return null;
    }

    /// The name at `place` as the deck writes it.
    fn spelled(evaluator: *Evaluator, place: Place) []const u8 {
        const cursor = evaluator.outline.files.at(place);
        var end = cursor.at;
        while (isName(cursor.text[end], end == cursor.at)) end += 1;
        return cursor.text[cursor.at..end];
    }
};

/// Where an expression is written down that follows the circuit, or that computes with its results.
const Sink = union(enum) { circuit: *Formula, results: *Measured };

/// The most expressions inside each other, parameters that name each other
/// counted: each takes about a kilobyte of stack.
const depth_max = 500;

// ---- private ----

fn builtin(name: Key) ?Builtin {
    return std.meta.stringToEnum(Builtin, names.spelled(&name));
}

/// A byte of a name; its first is no digit and no point.
fn isName(byte: u8, first: bool) bool {
    return std.ascii.isAlphabetic(byte) or byte == '_' or (!first and (std.ascii.isDigit(byte) or std.mem.findScalar(u8, ".#@[]$", byte) != null));
}

// ---- tests ----

const testing = std.testing;
const exec = @import("exec");
const walk = @import("walk.zig").walk;

/// A deck in memory walked, for the tests: its outline and what was said.
const Walked = struct {
    arena: std.heap.ArenaAllocator,
    notes: Notes,
    outline: Outline = .{},

    fn init(walked: *Walked, body: []const u8) !void {
        walked.* = .{ .arena = .init(testing.allocator), .notes = .init(testing.allocator) };
        errdefer walked.deinit();
        var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
        defer pool.deinit(testing.allocator);
        const arena = walked.arena.allocator();
        try walk(&walked.outline, arena, testing.io, &pool, &walked.notes, try walked.outline.files.add(arena, &pool, "deck", body));
    }

    fn deinit(walked: *Walked) void {
        walked.notes.deinit();
        walked.arena.deinit();
    }

    /// The value of the deck's parameter `name`.
    fn worth(walked: *Walked, name: []const u8) !f64 {
        const arena = walked.arena.allocator();
        var frame: Frame = try .init(arena, &walked.outline, 0, null, .unread);
        var evaluator: Evaluator = .{ .outline = &walked.outline, .notes = &walked.notes, .arena = arena, .frame = &frame };
        return evaluator.parameter(names.of(name), .{ .at = 0, .file = 0 });
    }
};

test "expressions bind and round as ngspice's formula does" {
    // Oracle: each value worked by hand from `xpressn.c`, and ngspice 47's own
    // but for three of them (`research/frontend/expressions.py`).
    // `k * 2` stands before another value on its card, so it ends at the blank (NL22).
    const cases = [_]struct { []const u8, f64 }{
        .{ "{1+2*3}", 7 },               .{ "{(1+2)*3}", 9 },           .{ "'2^3^2'", 64 },
        .{ "{-2^2}", -4 },               .{ "{2*-3}", -6 },             .{ "{2**3}", 8 },
        .{ "{2*-3**2}", -18 },           .{ "{1+-3^2}", -8 },           .{ "{1--3**2}", 10 },
        .{ "{1/-2**2}", -0.25 },         .{ "{2**-2**2}", 0.0625 },     .{ "{--3**2}", 9 },
        .{ "{2*-3**2*3}", -54 },         .{ "{2*+3**2}", 18 },          .{ "{2**-1}", 0.5 },
        .{ "{0 ? 1/0 : 4}", 4 },         .{ "{min(1/0, 5)}", 5 },       .{ "-3**2", -9 },
        .{ "{(-2)^3}", 8 },              .{ "{pow(-2,3)}", -8 },        .{ "{pwr(-2,3)}", 8 },
        .{ "{7%4}", 3 },                 .{ "{-7\\2}", -3 },            .{ "{1k+1}", 1001 },
        .{ "{1 ? 2 : 3}", 2 },           .{ "{0 ? 1 : 0 ? 2 : 3}", 3 }, .{ "{1<2 && 2<1 || 1}", 1 },
        .{ "{!0+1}", 2 },                .{ "{max(1,2)-min(1,2)}", 1 }, .{ "{ternary_fcn(1,5,6)}", 5 },
        .{ "{nint(2.5)+nint(3.5)}", 6 }, .{ "{int(-1.7)}", -1 },        .{ "{sgn(-3)}", -1 },
        .{ "{agauss(5,1,3)}", 5 },       .{ "2*k", 6 },                 .{ "k*2", 6 },
        .{ "k * 2", 3 },                 .{ "{k == 3}", 1 },            .{ "{k != 3}", 0 },
        .{ "{twice(k)+later}", 13 },     .{ "{twice(twice(1))}", 4 },   .{ "{temper}", 27 },
        .{ "{sum(1, 2)}", 3 },           .{ "{1.5meg/1k}", 1500 },      .{ "{ln(exp(2))}", 2 },
        .{ "{1 +\n+ 2}", 3 },            .{ "{sqrt(16)*(2 > 1)}", 4 },  .{ "1u", 1e-6 },
    };
    for (cases) |case| {
        const body = try std.mem.concat(testing.allocator, u8, &.{ "t\n.param x=", case[0], " y=1\n.param k = 3\n.func twice(a) {2*a}\n.param sum(a,b)='a+b'\n.param later={k+4}\n" });
        defer testing.allocator.free(body);
        var walked: Walked = undefined;
        try walked.init(body);
        defer walked.deinit();
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectEqual(case[1], try walked.worth("x"));
        try testing.expectEqual(@as(f64, 1), try walked.worth("y"));
    }
}

test "bare values part where a blank stands before a sign and none after it" {
    // Oracle: ngspice's own reading of `.dc v1 2 -2 -0.5` and `pwl(0 -1 1n -2)`: a value a word.
    var walked: Walked = undefined;
    try walked.init("t\n.param x=2 -2 -0.5*2 +3 -(1+1) 7\n");
    defer walked.deinit();
    const arena = walked.arena.allocator();
    var frame: Frame = try .init(arena, &walked.outline, 0, null, .unread);
    var evaluator: Evaluator = .{ .outline = &walked.outline, .notes = &walked.notes, .arena = arena, .frame = &frame };
    var cursor = walked.outline.files.at(.{ .at = 11, .file = 0 });
    for ([_]f64{ 2, -2, -1, 3, -2, 7 }) |wanted| try testing.expectEqual(wanted, try evaluator.value(&cursor));
    try testing.expectEqual(@as(u8, 0), cursor.peek());
}

test "what cannot be evaluated is refused with its place" {
    // Oracle: by hand; ngspice stops at each of these too.
    const cases = [_]struct { []const u8, @import("notes.zig").Code }{
        .{ "{1+}", .expression },  .{ "{(1+2}", .expression }, .{ "{1 2}", .expression },      .{ "{nobody}", .unknown },
        .{ "{x+1}", .expression }, .{ "{f(1)}", .unknown },    .{ "{sin(1,2)}", .expression }, .{ "{1 ? 2}", .expression },
        .{ "{ln(-1)}", .value },   .{ "{1/0}", .value },       .{ "{-1/(1-1)}", .value },      .{ "{sqrt(-4)}", .value },
        .{ "{0/0}", .value },      .{ "1e400", .value },       .{ "{asin(2)}", .value },
    };
    for (cases) |case| {
        const body = try std.mem.concat(testing.allocator, u8, &.{ "t\n\n.param x=", case[0], "\n" });
        defer testing.allocator.free(body);
        var walked: Walked = undefined;
        try walked.init(body);
        defer walked.deinit();
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectError(error.Refused, walked.worth("x"));
        try testing.expectEqual(case[1], walked.notes.rows.items[0].code);
        try testing.expectEqual(@as(u32, 3), walked.notes.rows.items[0].line);
    }
}

test "expressions as deep as a file is long are refused, not a stack overflow" {
    // Oracle: the depth is ten thousand by construction.
    const opens: [10_000]u8 = @splat('(');
    const signs: [10_000][4]u8 = @splat("1**-".*);
    for ([_][]const u8{ &opens, std.mem.sliceAsBytes(&signs) }) |deep| {
        const body = try std.mem.concat(testing.allocator, u8, &.{ "t\n.param x={", deep, "1}\n" });
        defer testing.allocator.free(body);
        var walked: Walked = undefined;
        try walked.init(body);
        defer walked.deinit();
        try testing.expectError(error.Refused, walked.worth("x"));
    }
}
