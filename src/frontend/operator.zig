//! The operators of an expression: a cursor in; the operator there, how tightly it binds and what it makes of two numbers out.
//! Cites: ngspice 47 `frontend/numparam/xpressn.c` (the order they bind in, `**` and `^` of the size of what is raised).
//!
//! Contents:
//! - `pub const Binding = enum(u8)`
//! - `pub const Operator = enum`
//!     - `pub fn binding(operator: Operator) ?Binding`, `pub fn bytes(operator: Operator) u32`
//! - `pub fn operatorAt(from: *Cursor, closed: bool) Operator`
//! - `pub fn apply(operator: Operator, x: f64, y: f64) f64`

const Cursor = @import("cursor.zig").Cursor;
const pow = @import("builtin.zig").pow;

/// How tightly an operator binds, the tightest first.
pub const Binding = enum(u8) { power, product, sum, comparison, both, either };

/// An operator as it is written; `question` opens the two values of a choice.
pub const Operator = enum {
    power,
    times,
    over,
    remainder,
    whole,
    plus,
    minus,
    equal,
    unequal,
    less,
    greater,
    at_most,
    at_least,
    both,
    either,
    question,
    none,

    /// What it binds like; null for what is no operation on two numbers.
    pub fn binding(operator: Operator) ?Binding {
        return switch (operator) {
            .power => .power,
            .times, .over, .remainder, .whole => .product,
            .plus, .minus => .sum,
            .equal, .unequal, .less, .greater, .at_most, .at_least => .comparison,
            .both => .both,
            .either => .either,
            .question, .none => null,
        };
    }

    /// The bytes of its spelling; `^` is the one of two, and so is the `&` or `|` that ngspice's own formulas take once for two.
    pub fn bytes(operator: Operator) u32 {
        return switch (operator) {
            .equal, .unequal, .at_most, .at_least => 2,
            else => 1,
        };
    }
};

/// The operator at the cursor, which moves past the blanks before it and,
/// for `**`, past its first star; it stays where it is where there is none.
/// In a bare expression one that a blank parts from what is before it and
/// not from what follows opens a new value.
pub fn operatorAt(from: *Cursor, closed: bool) Operator {
    var copy = from.*;
    const cursor = &copy;
    const parted = cursor.text[cursor.at] <= ' ';
    const byte = cursor.peek();
    const next = if (byte == 0) 0 else cursor.text[cursor.at + 1];
    const operator: Operator = switch (byte) {
        '^' => .power,
        '*' => if (next == '*') .power else .times,
        '/' => .over,
        '%' => .remainder,
        '\\' => .whole,
        '+' => .plus,
        '-' => .minus,
        '=' => if (next == '=') .equal else .none,
        '!' => if (next == '=') .unequal else .none,
        '<' => if (next == '=') .at_most else if (next == '>') .unequal else .less,
        '>' => if (next == '=') .at_least else .greater,
        '&' => .both,
        '|' => .either,
        '?' => .question,
        else => .none,
    };
    const starred = byte == '*' and operator == .power;
    const after = cursor.text[cursor.at + operator.bytes() + @intFromBool(starred)];
    // Only a sign can open a value.
    if (operator == .none or (!closed and parted and after > ' ' and (operator == .plus or operator == .minus))) return .none;
    cursor.at += @intFromBool(starred);
    from.* = copy;
    return operator;
}

/// What `operator` makes of `x` and `y`. Asserts that it is one on two numbers.
pub fn apply(operator: Operator, x: f64, y: f64) f64 {
    return switch (operator) {
        .power => pow(@abs(x), y),
        .times => x * y,
        .over => x / y,
        .remainder => x - y * @trunc(x / y),
        .whole => @trunc(@abs(x / y)),
        .plus => x + y,
        .minus => x - y,
        .equal => truth(x == y),
        .unequal => truth(x != y),
        .less => truth(x < y),
        .greater => truth(x > y),
        .at_most => truth(x <= y),
        .at_least => truth(x >= y),
        .both => truth(x != 0 and y != 0),
        .either => truth(x != 0 or y != 0),
        .question, .none => unreachable,
    };
}

// ---- private ----

fn truth(holds: bool) f64 {
    return @floatFromInt(@intFromBool(holds));
}
