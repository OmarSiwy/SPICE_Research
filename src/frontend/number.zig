//! A number as ngspice reads it: text in, its value and where it ends out.
//! ngspice does not round correctly: it gathers every digit in a double and
//! multiplies by a power of ten, so `0.1` is `1 * pow(10, -1)`. The same
//! arithmetic here gives the same bits.
//! Cites: ngspice 47 `spicelib/parser/inpeval.c`, `INPevaluate`.
//!
//! Contents:
//! - `pub fn read(text: [*]const u8, at: *u32) ?f64`

const std = @import("std");

/// An exponent past which every value is zero or infinite.
const exponent_max: i32 = 100_000;

/// The largest power of ten kept: C's `pow` is infinite from 309 and zero below -323.
const power_max = 330;

/// C's `pow(10, k)` for `k` from `-power_max`. glibc's is the nearest double
/// but for two powers, one unit above it (checked against it by the tests).
const powers: [2 * power_max + 1]f64 = table: {
    @setEvalBranchQuota(4_000_000);
    var list: [2 * power_max + 1]f64 = undefined;
    for (&list, 0..) |*power, k| power.* = std.fmt.parseFloat(f64, std.fmt.comptimePrint("1e{d}", .{@as(i32, k) - power_max})) catch unreachable;
    for ([_]usize{ 23, 210 }) |k| list[k + power_max] = std.math.nextAfter(f64, list[k + power_max], std.math.inf(f64));
    break :table list;
};

/// The number at `text[at.*]`, `at` moved past it and past the letters that
/// follow it (`10pF`); null, `at` where it was, when no number is there. The
/// text must end in a byte that is no letter and no digit.
pub fn read(text: [*]const u8, at: *u32) ?f64 {
    var i = at.*;
    const negative = text[i] == '-';
    i += @intFromBool(negative or text[i] == '+');
    if (!std.ascii.isDigit(text[i]) and !(text[i] == '.' and std.ascii.isDigit(text[i + 1]))) return null;
    const first = i;
    var whole: u64 = 0;
    while (std.ascii.isDigit(text[i])) : (i += 1) whole = whole *% 10 +% (text[i] - '0');
    var exponent: i32 = 0;
    if (text[i] == '.') {
        i += 1;
        const point = i;
        while (std.ascii.isDigit(text[i])) : (i += 1) whole = whole *% 10 +% (text[i] - '0');
        exponent = -@as(i32, @intCast(@min(i - point, exponent_max)));
    }
    // Up to fifteen digits are the same in a double and in an integer.
    var mantissa: f64 = if (i - first <= 15) @floatFromInt(whole) else gathered(text[first..i]);
    if (text[i] | 0x20 == 'e' or text[i] | 0x20 == 'd') {
        i += 1;
        const down = text[i] == '-';
        i += @intFromBool(down or text[i] == '+');
        var power: i32 = 0;
        while (std.ascii.isDigit(text[i])) : (i += 1) power = @min(power * 10 + (text[i] - '0'), exponent_max);
        exponent += if (down) -power else power;
    }
    switch (text[i] | 0x20) {
        't' => exponent += 12,
        'g' => exponent += 9,
        'k' => exponent += 3,
        'u' => exponent -= 6,
        'n' => exponent -= 9,
        'p' => exponent -= 12,
        'f' => exponent -= 15,
        'a' => exponent -= 18,
        'm' => if (text[i + 1] | 0x20 == 'e' and text[i + 2] | 0x20 == 'g') {
            exponent += 6;
        } else if (text[i + 1] | 0x20 == 'i' and text[i + 2] | 0x20 == 'l') {
            exponent -= 6;
            mantissa *= 25.4;
        } else {
            exponent -= 3;
        },
        else => {},
    }
    while (std.ascii.isAlphabetic(text[i])) i += 1;
    at.* = i;
    // A zero stays one where ngspice multiplies it by an infinite power.
    const value = if (exponent == 0 or mantissa == 0) mantissa else mantissa * powers[@intCast(std.math.clamp(exponent, -power_max, power_max) + power_max)];
    return if (negative) -value else value;
}

// ---- private ----

/// The digits of a long number gathered in a double, as ngspice does, each step rounded.
fn gathered(digits: []const u8) f64 {
    @branchHint(.cold);
    var sum: f64 = 0;
    for (digits) |byte| {
        if (byte != '.') sum = 10 * sum + @as(f64, @floatFromInt(byte)) - '0';
    }
    return sum;
}

// ---- tests ----

const testing = std.testing;

/// `INPevaluate` transcribed line by line, C's `pow` and all: the oracle of
/// `read`. It gathers in a double from the first digit on.
fn evaluate(token: [:0]const u8) f64 {
    var here: usize = 0;
    var sign: f64 = 1;
    if (token[here] == '+') here += 1 else if (token[here] == '-') {
        here += 1;
        sign = -1;
    }
    var mantis: f64 = 0;
    var expo1: i32 = 0;
    var expo2: i32 = 0;
    var expsgn: i32 = 1;
    while (std.ascii.isDigit(token[here])) : (here += 1) mantis = 10 * mantis + @as(f64, @floatFromInt(token[here])) - '0';
    if (token[here] == 0) return mantis * sign;
    if (token[here] == '.') {
        here += 1;
        if (token[here] == 0) return mantis * sign;
        while (std.ascii.isDigit(token[here])) : (here += 1) {
            mantis = 10 * mantis + @as(f64, @floatFromInt(token[here])) - '0';
            expo1 -= 1;
        }
    }
    if (std.mem.findScalar(u8, "EeDd", token[here]) != null and token[here] != 0) {
        here += 1;
        if (token[here] == '+') here += 1 else if (token[here] == '-') {
            here += 1;
            expsgn = -1;
        }
        while (std.ascii.isDigit(token[here])) : (here += 1) expo2 = 10 * expo2 + token[here] - '0';
    }
    const rest = token[here..];
    if (std.ascii.startsWithIgnoreCase(rest, "meg")) expo1 += 6 else if (std.ascii.startsWithIgnoreCase(rest, "mil")) {
        expo1 -= 6;
        mantis *= 25.4;
    } else if (rest.len > 0) expo1 += switch (std.ascii.toLower(rest[0])) {
        't' => 12,
        'g' => 9,
        'k' => 3,
        'u' => -6,
        'n' => -9,
        'p' => -12,
        'f' => -15,
        'a' => -18,
        'm' => -3,
        else => 0,
    };
    return sign * mantis * pow(10, @floatFromInt(expo1 + expsgn * expo2));
}

/// C's, which ngspice calls.
extern "c" fn pow(x: f64, y: f64) f64;

fn expectRead(token: [:0]const u8) !void {
    var padded: [96]u8 = @splat('\n');
    @memcpy(padded[0..token.len], token);
    var at: u32 = 0;
    const value = read(&padded, &at) orelse return error.NoNumber;
    errdefer std.debug.print("{s}: {e} is not {e}\n", .{ token, value, evaluate(token) });
    try testing.expectEqual(@as(u64, @bitCast(evaluate(token))), @as(u64, @bitCast(value)));
}

test "read takes ngspice's suffixes, exponents and long digits to the last bit" {
    // Oracle: `evaluate`, ngspice's own function transcribed, on C's `pow`.
    for ([_][:0]const u8{ "0", "1", "-1.8", "+3", ".5", "5.", "1k", "1.5MEG", "3mil", "2m", "10pF", "1e-9", "1d-3", "2E+3k", "1e-6u", "7t", "4g", "6a", "8f", "0.1", "1.3e-06", "0.4e-6", "123456789012345678901", "0.12345678901234567890123", "1.0000000000000002e-3" }) |token| try expectRead(token);
}

test "one number spelled two ways is two doubles, as in ngspice" {
    // Oracle: ngspice 47, `print @n1[ngate]` of a BSIM4 card with each spelling: above 1e23 its model takes the
    // value as one per cubic metre, so `ngate=1e+23` is 1e17 there and `ngate=1.0e+23` stays 1e23. `1e+23` is one
    // times C's `pow(10, 23)`, which is a unit above; `1.0e+23` is ten times `pow(10, 22)`, which is exact.
    for ([_]struct { [:0]const u8, u64 }{ .{ "1e+23\n", 0x44b52d02c7e14af7 }, .{ "1.0e+23\n", 0x44b52d02c7e14af6 } }) |case| {
        var at: u32 = 0;
        const value = read(case[0].ptr, &at).?;
        try testing.expectEqual(case[1], @as(u64, @bitCast(value)));
        try testing.expectEqual(case[1] & 1 == 1, value > 1.0e23);
    }
}

test "read gives ngspice's bits on random numbers" {
    // Oracle: as above.
    var random: std.Random.DefaultPrng = .init(20261223);
    const source = random.random();
    var buffer: [64]u8 = undefined;
    // A zero times an infinite power is ngspice's NaN and this file's zero: no mantissa here is zero.
    const suffixes = [_][]const u8{ "", "", "k", "meg", "u", "n", "p", "f", "a", "m", "g", "t", "mil", "uF" };
    for (0..200_000) |_| {
        const suffix = suffixes[source.uintLessThan(usize, suffixes.len)];
        const digits = 1 + source.uintLessThan(u64, std.math.pow(u64, 10, source.uintAtMost(u64, 17)));
        const token = if (source.boolean())
            try std.fmt.bufPrintSentinel(&buffer, "{d}.{d}e{d}{s}", .{ digits, source.int(u16), if (source.boolean()) source.intRangeAtMost(i32, -25, 25) else source.intRangeAtMost(i32, -345, 330), suffix }, 0)
        else
            try std.fmt.bufPrintSentinel(&buffer, "{d}.{d}{s}", .{ source.int(u8), digits, suffix }, 0);
        try expectRead(token);
    }
}

test "read leaves what is no number where it stands" {
    // Oracle: by hand; ngspice asks for a digit, or a point and then its digits.
    for ([_][:0]const u8{ "abc\n", "-\n", ".\n", ".end\n", "+x\n", "{a}\n" }) |token| {
        var at: u32 = 0;
        try testing.expectEqual(@as(?f64, null), read(token.ptr, &at));
        try testing.expectEqual(@as(u32, 0), at);
    }
}
