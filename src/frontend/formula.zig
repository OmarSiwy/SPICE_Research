//! What an expression that follows the circuit computes, written down while
//! the evaluator reads it: operations on numbers and on each other in; the
//! tape that `models/bsource.va` runs, of the value or of the charge whose
//! slope it is, out. A value that follows the circuit is a NaN no arithmetic
//! makes, whose lower half is the row of the operation that gives it, so the
//! evaluator goes on computing with plain numbers.
//! Cites: `models/bsource.va` (the operations, their numbers, what one card
//! holds); ngspice 47 `spicelib/parser/ptfuncs.c` (`PTpowerH`, `PTpower`,
//! `PTpwr`) and `inpptree.c` (its functions); docs/DECISIONS.md NL19.
//!
//! Contents:
//! - `pub const Code = enum(u8)`: an operation, numbered as `bsource.va` has it.
//! - `pub const unwritten: f64`: what follows the circuit and has no row.
//! - `pub fn isFollowing(value: f64) bool`
//! - `pub const Control = struct`: what a formula follows.
//! - `pub const Tape = struct`: what one card is given.
//! - `pub const Formula = struct`
//!     - `pub fn record(formula: *Formula, arena: Allocator, code: Code, of: []const f64) Allocator.Error!f64`
//!     - `pub fn voltage(formula: *Formula, arena: Allocator, plus: Key, minus: Key) Allocator.Error!f64`
//!     - `pub fn current(formula: *Formula, arena: Allocator, element: Key) Allocator.Error!f64`
//!     - `pub fn table(formula: *Formula, arena: Allocator, x: f64, width: f64, pairs: []const f64) Allocator.Error!f64`
//!     - `pub fn power(formula: *Formula, arena: Allocator, base: f64, exponent: f64) Allocator.Error!?f64`
//!     - `pub fn call(formula: *Formula, arena: Allocator, function: Builtin, given: []const f64) Allocator.Error!?f64`
//!     - `pub fn charge(formula: *Formula, arena: Allocator, farads: f64, plus: Key, minus: Key) Allocator.Error!?f64`
//!     - `pub fn largest(formula: *const Formula, arena: Allocator, value: f64) Allocator.Error!?f64`
//!     - `pub fn replace(formula: *Formula, arena: Allocator, part: f64, row: usize, more: f64) Allocator.Error!void`
//!     - `pub fn atZero(formula: *const Formula, arena: Allocator, value: f64) Allocator.Error!f64`
//!     - `pub fn tape(formula: *const Formula, arena: Allocator, value: f64) (Allocator.Error || error{TooLong})!Tape`
//! - `pub const controls_max`: the nodes one card follows.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const device = @import("device");
const names = @import("names.zig");
const Builtin = @import("builtin.zig").Builtin;
const powerInSource = @import("builtin.zig").powerInSource;
const Key = names.Key;

/// The nodes one card of `bsource.va` follows.
pub const controls_max = 8;

/// What follows the circuit with no row to give it: anything read where nothing is written down. What takes one is one.
pub const unwritten: f64 = @bitCast(mark << 32 | std.math.maxInt(u32));

/// An operation. Numbers as in `models/bsource.va`, whose text says what each does to the stack.
pub const Code = enum(u8) {
    number = 0,
    volts = 1,
    across = 2,
    minus = 3,
    not = 4,
    plus = 5,
    less = 6,
    times = 7,
    over = 8,
    /// Its base times itself, `of[1]` times in all; keeps the base's sign.
    whole_power = 9,
    /// Of the base's absolute value, to the number `of[1]`.
    power = 10,
    below = 12,
    above = 13,
    at_most = 14,
    at_least = 15,
    equal = 16,
    unequal = 17,
    both = 18,
    either = 19,
    select = 20,
    sqrt = 21,
    abs = 22,
    min = 23,
    max = 24,
    exp = 25,
    ln = 26,
    log10 = 27,
    sin = 28,
    cos = 29,
    tan = 30,
    atan = 31,
    tanh = 32,
    floor = 33,
    ceil = 34,
    /// Its operand on the line through the pairs of table `of[1]`.
    table = 37,
    cosh = 38,
    sinh = 39,
    /// Of the base's absolute value, to the number `of[1]`, with the base's sign.
    signed_power = 40,

    /// What it makes of numbers; what it follows is zero, and a table no number.
    fn of(code: Code, given: [3]f64) f64 {
        const x, const y, const z = given;
        return switch (code) {
            .number, .across => 0,
            .volts => y,
            .minus => -x,
            .not => @floatFromInt(@intFromBool(x == 0)),
            .plus => x + y,
            .less => x - y,
            .times => x * y,
            .over => x / y,
            .whole_power, .signed_power => powerInSource(.pwr, x, y),
            .power => powerInSource(.pwr, @abs(x), y),
            .below => @floatFromInt(@intFromBool(x < y)),
            .above => @floatFromInt(@intFromBool(x > y)),
            .at_most => @floatFromInt(@intFromBool(x <= y)),
            .at_least => @floatFromInt(@intFromBool(x >= y)),
            .equal => @floatFromInt(@intFromBool(x == y)),
            .unequal => @floatFromInt(@intFromBool(x != y)),
            .both => @floatFromInt(@intFromBool(x != 0 and y != 0)),
            .either => @floatFromInt(@intFromBool(x != 0 or y != 0)),
            .select => if (x != 0) y else z,
            .min => @min(x, y),
            .max => @max(x, y),
            inline .sqrt, .abs, .exp, .ln, .log10, .sin, .cos, .tan, .atan, .tanh, .floor, .ceil, .cosh, .sinh => |same| @field(Builtin, @tagName(same)).of(&.{x}),
            .table => std.math.nan(f64),
        };
    }

    /// How many values it takes.
    fn arity(code: Code) u8 {
        return switch (code) {
            .number, .volts, .across => 0,
            .minus, .not, .whole_power, .power, .signed_power, .table, .cosh, .sinh, .sqrt, .abs, .exp, .ln, .log10, .sin, .cos, .tan, .atan, .tanh, .floor, .ceil => 1,
            .plus, .less, .times, .over, .below, .above, .at_most, .at_least, .equal, .unequal, .both, .either, .min, .max => 2,
            .select => 3,
        };
    }
};

/// What a formula follows: the volts of a node or the amperes through an element, by its name; or what a part of the formula comes to, by
/// its row of `Variant.inner`.
pub const Control = struct { name: Key, what: enum { volts, amperes, part } = .volts };

/// What one card is given: its parameters, and what each of its control nodes is.
pub const Tape = struct { parameters: []device.Parameter, controls: []const Control };

/// The operations of one expression, each after those it takes.
pub const Formula = struct {
    steps: std.ArrayList(Step) = .empty,
    /// What it follows; a step of `volts` or `across` has their rows.
    controls: std.ArrayList(Control) = .empty,
    /// What its steps of `table` read: a corner's width over the shorter line beside it, then the pairs, from left to right.
    tables: std.ArrayList([]const f64) = .empty,

    /// `of`: numbers, or values that follow the circuit.
    const Step = struct { code: Code, of: [3]f64 = @splat(0) };

    /// Writes one operation down; the value it gives.
    pub fn record(formula: *Formula, arena: Allocator, code: Code, of: []const f64) Allocator.Error!f64 {
        assert(of.len <= 3);
        var step: Step = .{ .code = code };
        @memcpy(step.of[0..of.len], of);
        try formula.steps.append(arena, step);
        return @bitCast(mark << 32 | @as(u64, formula.steps.items.len - 1));
    }

    /// The volts of `plus` over `minus`.
    pub fn voltage(formula: *Formula, arena: Allocator, plus: Key, minus: Key) Allocator.Error!f64 {
        const a, const b = .{ named(plus), named(minus) };
        if (a == b) return 0;
        if (b == ground) return formula.record(arena, .volts, &.{try formula.controlRow(arena, .{ .name = a })});
        if (a == ground) return formula.record(arena, .minus, &.{try formula.voltage(arena, minus, plus)});
        return formula.record(arena, .across, &.{ try formula.controlRow(arena, .{ .name = a }), try formula.controlRow(arena, .{ .name = b }) });
    }

    /// The amperes through `element`, from its first node to its second.
    pub fn current(formula: *Formula, arena: Allocator, element: Key) Allocator.Error!f64 {
        return formula.record(arena, .volts, &.{try formula.controlRow(arena, .{ .name = element, .what = .amperes })});
    }

    /// The line through `pairs`, from left to right, at `x`, as ngspice's TABLE has it: past its ends their values, and each
    /// corner a parabola over `width` of the shorter line beside it.
    pub fn table(formula: *Formula, arena: Allocator, x: f64, width: f64, pairs: []const f64) Allocator.Error!f64 {
        assert(pairs.len >= 2 and pairs.len % 2 == 0);
        if (pairs.len == 2) return pairs[1];
        if (pairs.len > 2 * pairs_max) {
            // Two tables that meet in the middle of a line, and not at a corner, which is as round as its neighbours are far. Each
            // stands still past that point, and there both are what is taken off again.
            const joint = 2 * (pairs_max - 2);
            const middle = 0.5 * (pairs[joint] + pairs[joint + 2]);
            const left = try formula.table(arena, try formula.record(arena, .min, &.{ x, middle }), width, pairs[0 .. joint + 4]);
            const right = try formula.table(arena, try formula.record(arena, .max, &.{ x, middle }), width, pairs[joint..]);
            return formula.record(arena, .plus, &.{ try formula.record(arena, .plus, &.{ left, right }), -0.5 * (pairs[joint + 1] + pairs[joint + 3]) });
        }
        try formula.tables.append(arena, try std.mem.concat(arena, f64, &.{ &.{width}, pairs }));
        return formula.record(arena, .table, &.{ x, @floatFromInt(formula.tables.items.len - 1) });
    }

    /// `base ^ exponent` as ngspice's sources have it: a whole exponent keeps the base's sign, beside any other a
    /// negative base gives 0. Null for an exponent that follows the circuit over a base that may be negative.
    pub fn power(formula: *Formula, arena: Allocator, base: f64, exponent: f64) Allocator.Error!?f64 {
        if (isFollowing(exponent)) {
            if (isFollowing(base) or base <= 0) return null;
            return try formula.record(arena, .exp, &.{try formula.record(arena, .times, &.{ @log(base), exponent })});
        }
        const whole = @round(exponent);
        if (@abs(whole - exponent) > 10 * std.math.floatEps(f64) * @abs(exponent)) {
            const root = try formula.record(arena, .power, &.{ base, exponent });
            return try formula.record(arena, .select, &.{ try formula.record(arena, .below, &.{ base, 0 }), 0, root });
        }
        if (whole < 0) return try formula.record(arena, .over, &.{ 1, (try formula.power(arena, base, -whole)).? });
        if (whole == 0) return 1;
        if (whole == 1) return base;
        if (whole <= 16) return try formula.record(arena, .whole_power, &.{ base, whole });
        if (@mod(whole, 2) == 0) return try formula.record(arena, .power, &.{ base, whole });
        return try formula.record(arena, .times, &.{ base, try formula.record(arena, .power, &.{ base, whole - 1 }) });
    }

    /// A function of what follows the circuit; null for one that has no operations here.
    pub fn call(formula: *Formula, arena: Allocator, function: Builtin, given: []const f64) Allocator.Error!?f64 {
        const x = given[0];
        const direct: ?Code = switch (function) {
            .sqrt => .sqrt,
            .sin => .sin,
            .cos => .cos,
            .tan => .tan,
            .exp => .exp,
            .ln, .log => .ln,
            .log10 => .log10,
            .arctan, .atan => .atan,
            .abs => .abs,
            .tanh => .tanh,
            .sinh => .sinh,
            .cosh => .cosh,
            .floor => .floor,
            .ceil => .ceil,
            else => null, // else: made of several below, or not at all
        };
        if (direct) |code| return try formula.record(arena, code, &.{x});
        switch (function) {
            .sqr => return try formula.record(arena, .times, &.{ x, x }),
            .pow => return formula.power(arena, x, given[1]),
            .stp => return try formula.record(arena, .above, &.{ x, 0 }),
            .pwr, .pwrs => return if (isFollowing(given[1])) null else try formula.record(arena, .signed_power, &.{ x, given[1] }),
            .min, .max => {
                var found = x;
                for (given[1..]) |other| found = try formula.record(arena, if (function == .min) .min else .max, &.{ found, other });
                return found;
            },
            .ternary_fcn, .@"if" => return try formula.record(arena, .select, given),
            .limit => {
                if (given.len == 2) return null;
                const ends = [2]f64{ try formula.extreme(arena, .min, given[1], given[2]), try formula.extreme(arena, .max, given[1], given[2]) };
                return try formula.record(arena, .max, &.{ try formula.record(arena, .min, &.{ x, ends[1] }), ends[0] });
            },
            .sgn => return try formula.record(arena, .less, &.{ try formula.record(arena, .above, &.{ x, 0 }), try formula.record(arena, .below, &.{ x, 0 }) }),
            .asin, .acos => {
                const side = try formula.record(arena, .sqrt, &.{try formula.record(arena, .less, &.{ 1, try formula.record(arena, .times, &.{ x, x }) })});
                const angle = try formula.record(arena, .atan, &.{try formula.record(arena, .over, &.{ x, side })});
                return if (function == .asin) angle else try formula.record(arena, .less, &.{ 0.5 * std.math.pi, angle });
            },
            .asinh, .acosh => {
                const size = if (function == .asinh) try formula.record(arena, .abs, &.{x}) else x;
                const square = try formula.record(arena, .times, &.{ x, x });
                const side = try formula.record(arena, .sqrt, &.{try formula.record(arena, if (function == .asinh) .plus else .less, &.{ square, 1 })});
                const log = try formula.record(arena, .ln, &.{try formula.record(arena, .plus, &.{ size, side })});
                return if (function == .acosh) log else try formula.record(arena, .times, &.{ (try formula.call(arena, .sgn, given)).?, log });
            },
            .atanh => {
                const ratio = try formula.record(arena, .over, &.{ try formula.record(arena, .plus, &.{ 1, x }), try formula.record(arena, .less, &.{ 1, x }) });
                return try formula.record(arena, .times, &.{ 0.5, try formula.record(arena, .ln, &.{ratio}) });
            },
            else => return null, // else: the statistics, and what rounds to a whole number
        }
    }

    /// The charge of `farads` between `plus` and `minus`: its integral over their voltage from 0. Null where it is not
    /// a sum of whole powers of that voltage and of `tanh` of lines in it, or follows another voltage.
    pub fn charge(formula: *Formula, arena: Allocator, farads: f64, plus: Key, minus: Key) Allocator.Error!?f64 {
        const shape = formula.shapeOf(farads, .{ named(plus), named(minus) }, 0) orelse return null;
        const volts = try formula.voltage(arena, plus, minus);
        var sum: f64 = 0;
        var degree: usize = shape.powers.len;
        while (degree > 0) {
            degree -= 1;
            const share = shape.powers[degree] / @as(f64, @floatFromInt(degree + 1));
            if (!isFollowing(sum) and sum == 0 and share == 0) continue;
            const inner = if (share == 0) sum else if (!isFollowing(sum) and sum == 0) share else try formula.record(arena, .plus, &.{ share, sum });
            sum = try formula.record(arena, .times, &.{ volts, inner });
        }
        for (shape.steps[0..shape.count]) |step| {
            // `ln cosh u` is `|u| + ln(1 + exp(-2 |u|)) - ln 2`, which no voltage overflows. The number makes it 0 at 0 V.
            const line = try formula.record(arena, .abs, &.{try formula.record(arena, .plus, &.{ step.offset, try formula.record(arena, .times, &.{ step.slope, volts }) })});
            const tail = try formula.record(arena, .exp, &.{try formula.record(arena, .times, &.{ -2, line })});
            const log = try formula.record(arena, .plus, &.{ line, try formula.record(arena, .ln, &.{try formula.record(arena, .plus, &.{ 1, tail })}) });
            const rest = @abs(step.offset) + @log(1 + @exp(-2 * @abs(step.offset)));
            const part = try formula.record(arena, .times, &.{ step.height / step.slope, try formula.record(arena, .less, &.{ log, rest }) });
            sum = if (!isFollowing(sum) and sum == 0) part else try formula.record(arena, .plus, &.{ sum, part });
        }
        return sum;
    }

    /// The part of `value` with the most operations that one card has room for; null where every part is one alone.
    pub fn largest(formula: *const Formula, arena: Allocator, value: f64) Allocator.Error!?f64 {
        const top: u32 = @truncate(@as(u64, @bitCast(value)));
        const is_read = try arena.alloc(bool, top + 1);
        @memset(is_read, false);
        is_read[top] = true;
        var best: ?f64 = null;
        var most: u32 = 1;
        // Operands stand before what takes them.
        var row = top + 1;
        while (row > 0) {
            row -= 1;
            if (!is_read[row]) continue;
            const step = &formula.steps.items[row];
            // What only follows is no part: taken out it would be the same again.
            if (step.code == .volts or step.code == .across) continue;
            for (step.of[0..@max(1, step.code.arity())]) |operand| if (isFollowing(operand)) {
                is_read[@as(u32, @truncate(@as(u64, @bitCast(operand))))] = true;
            };
            if (row == top) continue;
            const part: f64 = @bitCast(mark << 32 | @as(u64, row));
            var writer: Writer = .{ .formula = formula };
            writer.put(part, 0) catch continue;
            // It is to have room for a number less than itself; a table, which has numbers for all of a card, starts at none (`atZero`).
            const is_full = writer.count + 2 > steps_max or writer.number_count == numbers_max;
            if (writer.count <= most or (is_full and step.code != .table)) continue;
            best, most = .{ part, writer.count };
        }
        return best;
    }

    /// Puts the volts of the node of row `row` of `Variant.inner`, and `more`, in the place of `part`, wherever it is read.
    pub fn replace(formula: *Formula, arena: Allocator, part: f64, row: usize, more: f64) Allocator.Error!void {
        const at = try formula.controlRow(arena, .{ .name = row, .what = .part });
        formula.steps.items[@as(u32, @truncate(@as(u64, @bitCast(part))))] = .{ .code = .volts, .of = .{ at, more, 0 } };
    }

    /// What `value` is where all it follows is zero, as every solution starts; 0 where that is no number, or so large that
    /// taking it off and adding it again would cost digits.
    pub fn atZero(formula: *const Formula, arena: Allocator, value: f64) Allocator.Error!f64 {
        const top: u32 = @truncate(@as(u64, @bitCast(value)));
        const found = try arena.alloc(f64, top + 1);
        for (found, formula.steps.items[0..found.len]) |*into, step| {
            var of = step.of;
            for (&of) |*operand| if (isFollowing(operand.*)) {
                operand.* = found[@as(u32, @truncate(@as(u64, @bitCast(operand.*))))];
            };
            into.* = step.code.of(of);
        }
        return if (@abs(found[top]) < 1e6) found[top] else 0;
    }

    /// The card's parameters for `value`, one operation a step, its operands before it, and the numbers they name; and what it follows.
    pub fn tape(formula: *const Formula, arena: Allocator, value: f64) (Allocator.Error || error{TooLong})!Tape {
        var writer: Writer = .{ .formula = formula };
        try writer.put(value, 0);
        assert(writer.depth == 1);
        var parameters: std.ArrayList(device.Parameter) = .empty;
        try parameters.append(arena, .{ .name = "n_ops", .value = @floatFromInt(writer.count) });
        for (writer.steps[0..writer.count], 0..) |step, k| for (step, spelled.steps[k]) |part, name| {
            if (part != 0) try parameters.append(arena, .{ .name = name, .value = @floatFromInt(part) });
        };
        for (writer.numbers[0..writer.number_count], spelled.numbers[0..writer.number_count]) |number, name| {
            if (number != 0) try parameters.append(arena, .{ .name = name, .value = number });
        }
        const controls = try arena.alloc(Control, writer.control_count);
        for (controls, writer.controls[0..controls.len]) |*control, at| control.* = formula.controls.items[at];
        return .{ .parameters = parameters.items, .controls = controls };
    }

    // ---- private ----

    fn extreme(formula: *Formula, arena: Allocator, code: Code, a: f64, b: f64) Allocator.Error!f64 {
        if (isFollowing(a) or isFollowing(b)) return formula.record(arena, code, &.{ a, b });
        return if (code == .min) @min(a, b) else @max(a, b);
    }

    fn controlRow(formula: *Formula, arena: Allocator, control: Control) Allocator.Error!f64 {
        const at = for (formula.controls.items, 0..) |known, at| {
            if (std.meta.eql(known, control)) break at;
        } else at: {
            try formula.controls.append(arena, control);
            break :at formula.controls.items.len - 1;
        };
        return @floatFromInt(at);
    }

    fn stepOf(formula: *const Formula, value: f64) *const Step {
        assert(isFollowing(value));
        return &formula.steps.items[@as(u32, @truncate(@as(u64, @bitCast(value))))];
    }

    /// What `value` is of the voltage between the nodes `own`.
    fn shapeOf(formula: *const Formula, value: f64, own: [2]Key, nested: u32) ?Shape {
        if (nested == steps_max) return null;
        var shape: Shape = .{};
        if (!isFollowing(value)) {
            shape.powers[0] = value;
            return shape;
        }
        const step = formula.stepOf(value);
        switch (step.code) {
            .volts, .across => {
                const first = formula.controls.items[@intFromFloat(step.of[0])];
                if (first.what != .volts) return null;
                const plus = first.name;
                const minus = if (step.code == .volts) ground else formula.controls.items[@intFromFloat(step.of[1])].name;
                shape.powers[1] = if (plus == own[0] and minus == own[1]) 1 else if (plus == own[1] and minus == own[0]) -1 else return null;
                return shape;
            },
            else => {}, // else: made of others
        }
        const x = formula.shapeOf(step.of[0], own, nested + 1) orelse return null;
        const y: Shape = if (step.code.arity() == 2) formula.shapeOf(step.of[1], own, nested + 1) orelse return null else .{};
        return switch (step.code) {
            .minus => x.scaled(-1),
            .plus => x.plus(y),
            .less => x.plus(y.scaled(-1)),
            .times => if (x.isNumber()) y.scaled(x.powers[0]) else if (y.isNumber()) x.scaled(y.powers[0]) else x.times(y),
            .over => if (y.isNumber() and y.powers[0] != 0) x.scaled(1 / y.powers[0]) else null,
            .whole_power => power: {
                var made = x;
                for (1..@intFromFloat(step.of[1])) |_| made = made.times(x) orelse break :power null;
                break :power made;
            },
            .tanh => {
                if (x.count != 0 or !std.mem.allEqual(f64, x.powers[2..], 0)) return null;
                if (x.powers[1] == 0) shape.powers[0] = std.math.tanh(x.powers[0]) else {
                    shape.steps[0] = .{ .height = 1, .slope = x.powers[1], .offset = x.powers[0] };
                    shape.count = 1;
                }
                return shape;
            },
            else => null, // else: no integral is written down for it
        };
    }
};

/// What one card of `bsource.va` holds.
const steps_max = 64;
const numbers_max = 32;
/// The pairs of a table one card has numbers for, beside the width of its corners.
const pairs_max = (numbers_max - 1) / 2;
const stack_max = 16;
/// The reference node, by the name every spelling of it gets here.
const ground = names.of("0");

/// The upper half of a value that follows the circuit.
const mark: u64 = 0x7ff8_766f;

/// A sum of whole powers of a voltage, the constant first, and of steps `height tanh(slope v + offset)`.
const Shape = struct {
    powers: [9]f64 = @splat(0),
    steps: [4]struct { height: f64, slope: f64, offset: f64 } = undefined,
    count: u8 = 0,

    fn isNumber(shape: Shape) bool {
        return shape.count == 0 and std.mem.allEqual(f64, shape.powers[1..], 0);
    }

    fn scaled(shape: Shape, by: f64) Shape {
        var made = shape;
        for (&made.powers) |*power| power.* *= by;
        for (made.steps[0..made.count]) |*step| step.height *= by;
        return made;
    }

    fn plus(shape: Shape, other: Shape) ?Shape {
        if (shape.count + other.count > shape.steps.len) return null;
        var made = shape;
        for (&made.powers, other.powers) |*power, more| power.* += more;
        for (other.steps[0..other.count]) |step| {
            made.steps[made.count] = step;
            made.count += 1;
        }
        return made;
    }

    /// Of two that have no steps; null past the last power.
    fn times(shape: Shape, other: Shape) ?Shape {
        if (shape.count + other.count != 0) return null;
        var made: Shape = .{};
        for (shape.powers, 0..) |a, i| for (other.powers, 0..) |b, j| {
            if (a * b == 0) continue;
            if (i + j >= made.powers.len) return null;
            made.powers[i + j] += a * b;
        };
        return made;
    }
};

/// The names `bsource.va`'s arrays have on a card: VerA writes `[` and `]` as `Z5b` and `Z5d`.
const spelled = struct {
    const steps: [steps_max][3][]const u8 = steps: {
        @setEvalBranchQuota(100_000);
        var list: [steps_max][3][]const u8 = undefined;
        for (&list, 0..) |*step, k| for (step, .{ "op_code", "op_a", "op_b" }) |*name, array| {
            name.* = std.fmt.comptimePrint("{s}Z5b{d}Z5d", .{ array, k });
        };
        break :steps list;
    };
    const numbers: [numbers_max][]const u8 = numbers: {
        @setEvalBranchQuota(100_000);
        var list: [numbers_max][]const u8 = undefined;
        for (&list, 0..) |*name, k| name.* = std.fmt.comptimePrint("constsZ5b{d}Z5d", .{k});
        break :numbers list;
    };
};

/// A tape being written, and how high its stack stands.
const Writer = struct {
    formula: *const Formula,
    steps: [steps_max][3]u32 = undefined,
    count: u32 = 0,
    numbers: [numbers_max]f64 = undefined,
    controls: [controls_max]u32 = undefined,
    control_count: u32 = 0,
    number_count: u32 = 0,
    depth: u32 = 0,

    /// Leaves `value` on the stack. A step `nested` deep has as many above it still to write.
    fn put(writer: *Writer, value: f64, nested: u32) error{TooLong}!void {
        if (nested == steps_max) return error.TooLong;
        if (!isFollowing(value)) return writer.step(.number, try writer.number(value), 0);
        const from = writer.formula.stepOf(value);
        for (from.of[0..from.code.arity()]) |operand| try writer.put(operand, nested + 1);
        switch (from.code) {
            .volts => {
                try writer.step(.volts, try writer.control(from.of[0]), 0);
                if (from.of[1] == 0) return;
                try writer.step(.number, try writer.number(from.of[1]), 0);
                return writer.step(.plus, 0, 0);
            },
            .across => return writer.step(from.code, try writer.control(from.of[0]), try writer.control(from.of[1])),
            .whole_power => return writer.step(from.code, @intFromFloat(from.of[1]), 0),
            .power, .signed_power => return writer.step(from.code, try writer.number(from.of[1]), 0),
            .table => {
                const table = writer.formula.tables.items[@intFromFloat(from.of[1])];
                if (writer.number_count + table.len > numbers_max) return error.TooLong;
                @memcpy(writer.numbers[writer.number_count..][0..table.len], table);
                writer.number_count += @intCast(table.len);
                return writer.step(from.code, writer.number_count - @as(u32, @intCast(table.len)), @intCast(table.len / 2));
            },
            else => return writer.step(from.code, 0, 0), // else: it takes its operands from the stack alone
        }
    }

    fn step(writer: *Writer, code: Code, a: u32, b: u32) error{TooLong}!void {
        if (writer.count == steps_max) return error.TooLong;
        writer.steps[writer.count] = .{ @backingInt(code), a, b };
        writer.count += 1;
        writer.depth = writer.depth + 1 - code.arity();
        if (writer.depth > stack_max) return error.TooLong;
    }

    /// The number that row `row` of the formula's controls has on the card.
    fn control(writer: *Writer, row: f64) error{TooLong}!u32 {
        const wanted: u32 = @intFromFloat(row);
        if (std.mem.findScalar(u32, writer.controls[0..writer.control_count], wanted)) |known| return @intCast(known);
        if (writer.control_count == controls_max) return error.TooLong;
        writer.controls[writer.control_count] = wanted;
        writer.control_count += 1;
        return writer.control_count - 1;
    }

    fn number(writer: *Writer, value: f64) error{TooLong}!u32 {
        for (writer.numbers[0..writer.number_count], 0..) |known, at| {
            if (@as(u64, @bitCast(known)) == @as(u64, @bitCast(value))) return @intCast(at);
        }
        if (writer.number_count == numbers_max) return error.TooLong;
        writer.numbers[writer.number_count] = value;
        writer.number_count += 1;
        return writer.number_count - 1;
    }
};

/// Whether `value` follows the circuit and is no number: a row of a formula, or `unwritten`.
pub fn isFollowing(value: f64) bool {
    return @as(u64, @bitCast(value)) >> 32 == mark;
}

// ---- private ----

/// `node`, or the one name of the reference node.
fn named(node: Key) Key {
    return if (names.isGround(node)) ground else node;
}
