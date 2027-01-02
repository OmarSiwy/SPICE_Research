//! ngspice's functions of a parameter's expression: their names, how many
//! arguments each takes, and what each gives. Those that draw at random give
//! their nominal value here; `Evaluator` asks the dice for the rest.
//! Cites: ngspice 47 `frontend/numparam/xpressn.c` (`mathfunction`).
//!
//! Contents:
//! - `pub const Builtin = enum`
//!     - `pub fn isDrawn(known: Builtin) bool`
//!     - `pub fn takes(function: Builtin) [2]usize`: the fewest and the most arguments.
//!     - `pub fn of(function: Builtin, given: []const f64) f64`
//! - `pub fn elsewhere(word: []const u8) []const u8`: what a refusal of a word of PSpice's says more.
//! - `pub const Power = enum`: how a power is written.
//! - `pub const arguments_max`
//! - `pub fn pow(x: f64, y: f64) f64`
//! - `pub fn powerInSource(how: Power, x: f64, y: f64) f64`

const std = @import("std");
const builtin = @import("builtin");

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

    /// Whether it asks for a number drawn at random.
    pub fn isDrawn(known: Builtin) bool {
        return switch (known) {
            .agauss, .gauss, .aunif, .unif, .limit => true,
            else => false,
        };
    }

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

/// C's, as ngspice calls it: Zig's own is off by more in the last place, and VerA's parts from it in one result of 1,300.
/// glibc keeps it in a library of its own, which takes 0.1 ms to load: the first power of a deck asks for it, no start does.
pub fn pow(x: f64, y: f64) f64 {
    const library = struct {
        extern "c" fn pow(x: f64, y: f64) f64;
        var loaded: std.atomic.Value(?*const fn (f64, f64) callconv(.c) f64) = .init(null);
    };
    if (comptime !builtin.target.isGnuLibC()) return library.pow(x, y);
    const power = library.loaded.load(.monotonic) orelse load: {
        // Two threads at once are given the same library and the same address.
        const handle = std.c.dlopen("libm.so.6", .{ .LAZY = true }) orelse @panic("the C library has no libm.so.6");
        const power: *const fn (f64, f64) callconv(.c) f64 = @ptrCast(std.c.dlsym(handle, "pow").?);
        library.loaded.store(power, .monotonic);
        break :load power;
    };
    return power(x, y);
}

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

// ---- tests ----

test "a power is the C library's to the last bit" {
    // Oracle: C's `pow`, linked into this program, on bases and exponents drawn over 26 decades.
    const linked = struct {
        extern "c" fn pow(x: f64, y: f64) f64;
    };
    var random: std.Random.DefaultPrng = .init(20261228);
    const source = random.random();
    for (0..20_000) |_| {
        const x = @exp(60 * (source.float(f64) - 0.5));
        const y = 20 * (source.float(f64) - 0.5);
        try std.testing.expectEqual(@as(u64, @bitCast(linked.pow(x, y))), @as(u64, @bitCast(pow(x, y))));
    }
}
