//! ngspice's functions of a parameter's expression: their names, how many
//! arguments each takes, and what each gives. Those that draw at random give
//! their nominal value here; `Evaluator` asks the dice for the rest.
//! Cites: ngspice 47 `frontend/numparam/xpressn.c` (`mathfunction`).
//!
//! Contents:
//! - `pub const Builtin = enum`
//!     - `pub fn takes(function: Builtin) [2]usize`: the fewest and the most arguments.
//!     - `pub fn of(function: Builtin, given: []const f64) f64`
//! - `pub fn elsewhere(word: []const u8) []const u8`: what a refusal of a word of PSpice's says more.
//! - `pub const Power = enum`: how a power is written.
//! - `pub const arguments_max`
//! - `pub extern "c" fn pow(x: f64, y: f64) f64`
//! - `pub fn powerInSource(how: Power, x: f64, y: f64) f64`

const std = @import("std");

/// ngspice's functions. The last five draw at random: in a Monte Carlo here
/// too, elsewhere they give their nominal value, their first argument.
pub const Builtin = enum {
    sqr,
    sqrt,
    sin,
    cos,
    exp,
    ln,
    arctan,
    abs,
    pow,
    pwr,
    max,
    min,
    int,
    log,
    log10,
    sinh,
    cosh,
    tanh,
    ternary_fcn,
    sgn,
    ceil,
    floor,
    asin,
    acos,
    atan,
    asinh,
    acosh,
    atanh,
    tan,
    nint,
    agauss,
    gauss,
    unif,
    aunif,
    limit,

    pub fn takes(function: Builtin) [2]usize {
        return switch (function) {
            .pow, .pwr, .unif, .aunif, .limit => .{ 2, 2 },
            // ESpice takes more than two of these; ngspice reads two.
            .max, .min => .{ 2, arguments_max },
            .ternary_fcn, .agauss, .gauss => .{ 3, 3 },
            else => .{ 1, 1 },
        };
    }

    pub fn of(function: Builtin, given: []const f64) f64 {
        const x = given[0];
        return switch (function) {
            .sqr => x * x,
            .sqrt => @sqrt(x),
            .sin => @sin(x),
            .cos => @cos(x),
            .exp => @exp(x),
            .ln, .log => @log(x),
            .log10 => @log10(x),
            .arctan, .atan => std.math.atan(x),
            .abs => @abs(x),
            .pow => pow(x, given[1]),
            .pwr => pow(@abs(x), given[1]),
            .max, .min => extreme: {
                var found = x;
                for (given[1..]) |other| found = if ((other > found) == (function == .max)) other else found;
                break :extreme found;
            },
            .int => @trunc(x),
            .nint => nearest(x),
            .sinh => std.math.sinh(x),
            .cosh => std.math.cosh(x),
            .tanh => std.math.tanh(x),
            .ternary_fcn => if (x != 0) given[1] else given[2],
            .sgn => if (x > 0) 1 else if (x == 0) 0 else -1,
            .ceil => @ceil(x),
            .floor => @floor(x),
            .asin => std.math.asin(x),
            .acos => std.math.acos(x),
            .asinh => std.math.asinh(x),
            .acosh => std.math.acosh(x),
            .atanh => std.math.atanh(x),
            .tan => @tan(x),
            .agauss, .gauss, .unif, .aunif, .limit => x,
        };
    }
};

/// How a power is written: by `**` or `^`, by `pow` or by `pwr`.
pub const Power = enum { operator, pow, pwr };

/// The most arguments of a call.
pub const arguments_max = 16;

/// C's, as ngspice calls it: Zig's own is off by more in the last place.
pub extern "c" fn pow(x: f64, y: f64) f64;

/// What the refusal of `word` says behind its own words: where a word of PSpice's, which this reader has not (NL41), is read.
/// Empty for any other word.
pub fn elsewhere(word: []const u8) []const u8 {
    const told = ": it is PSpice's, and SPRack translates it";
    if (std.ascii.startsWithIgnoreCase(word, "ako:")) return told;
    for ([_][]const u8{ "if", "limit", "pwrs", "stp", "temp", "vt", "t_abs", "vswitch", "iswitch" }) |theirs| {
        if (std.ascii.eqlIgnoreCase(word, theirs)) return told;
    }
    return "";
}

/// `x` to the power `y` in a formula that follows the circuit: a negative number keeps its sign there,
/// where a parameter has the absolute value's power (`ptfuncs.c` for `xpressn.c`).
pub fn powerInSource(how: Power, x: f64, y: f64) f64 {
    if (how == .pwr) return if (x < 0) -pow(-x, y) else pow(x, y);
    if (how == .pow and x == 0) return 0;
    if (x >= 0) return pow(x, y);
    const whole = @round(y);
    return if (@abs(whole - y) <= 10 * std.math.floatEps(f64) * @abs(y)) pow(x, whole) else 0;
}

// ---- private ----

/// To the nearest whole number, a half to the even one.
fn nearest(x: f64) f64 {
    const down = @floor(x);
    const above = x - down;
    if (above != 0.5) return @round(x);
    return if (@mod(down, 2) == 0) down else down + 1;
}
