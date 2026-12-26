//! What is in a transient by frequency: the `.four` and `.fft` cards and a
//! transient's points in, tables of harmonics or bins and the figures drawn
//! from them out. Between two points of the transient a curve is the line
//! that joins them, as in ngspice, so a spectrum is as clean as the steps are
//! short: a sine of `n` points a period is off by `(2 pi / n)^2 / 8`.
//! `.four` is ngspice's sum over 200 samples of the last period. `.fft` is
//! HSPICE's: a power of two of samples of any stretch, through a window, each
//! bin the size of the cosine that would make it.
//! Cites: ngspice 47 `frontend/fourier.c` (`fourier`, `CKTfour`); F. J.
//! Harris, "On the use of windows for harmonic analysis with the discrete
//! Fourier transform", Proc. IEEE 66 (1978), 51-83; the converter figures of
//! IEEE Std 1241.
//!
//! Contents:
//! - `pub const Card = struct`: what a card asks.
//! - `pub const Output = struct`: a curve, or the difference of two.
//! - `pub const Window = enum`
//! - `pub fn read(evaluator: *Evaluator, arena: Allocator, row: u32) Error!Card`
//! - `pub fn plots(arena: Allocator, card: *const Card, transient: core.Result) Allocator.Error![]const core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const names = @import("names.zig");
const outlines = @import("outline.zig");
const Code = @import("notes.zig").Code;
const Cursor = @import("cursor.zig").Cursor;
const Evaluator = @import("expression.zig").Evaluator;
const Notes = @import("notes.zig").Notes;
const Place = @import("cursor.zig").Place;
const Result = core.Result;
const Error = Notes.Error;

/// A `.four` or a `.fft`.
pub const Card = struct {
    /// The rows of the card and of the transient it is about, in `Outline.controls`.
    control: u32,
    over: u32,
    /// The card, for what is said of it.
    place: Place,
    outputs: []const Output,
    is_fft: bool,
    /// The fundamental in hertz; 0: the largest bin of an `.fft`.
    fundamental: f64 = 0,
    /// Of a `.four`: the last harmonic of its table.
    harmonics: u32 = 9,
    /// Of an `.fft`: the stretch, the transient's own ends where none is given.
    start: ?f64 = null,
    stop: ?f64 = null,
    samples: u32 = 1024,
    /// Whether the largest bin becomes one.
    is_normal: bool = true,
    window: Window = .rect,
    alfa: f64 = 3,
};

/// A column of the transient, less a second where one is named; and what the deck calls it.
pub const Output = struct { name: []const u8, columns: [2][]const u8 };

/// HSPICE's names. The cosine sums are Harris' and Blackman's, all reach both edges.
pub const Window = enum { rect, bart, hann, hamm, black, harris, kaiser };

/// ngspice's `fourgridsize`.
const grid = 200;

/// The most samples of an `.fft`.
const samples_max = 1 << 24;

const Complex = std.math.Complex(f64);

/// Reads row `row` of the deck's controls, a `.four` or a `.fft`. It is about the last transient above it, else the first.
pub fn read(evaluator: *Evaluator, arena: Allocator, row: u32) Error!Card {
    const controls = evaluator.outline.controls.items;
    const control = controls[row];
    var over: ?u32 = null;
    for (controls, 0..) |one, at| if (one.kind == .tran and (over == null or at < row)) {
        over = @intCast(at);
    };
    var card: Card = .{ .control = row, .place = control.card, .outputs = &.{}, .is_fft = control.kind == .fft, .over = over orelse
        return refuse(evaluator, .form, control.card, "a spectrum is of a transient, and the deck has no .tran", .{}) };
    var end: f64 = undefined;
    {
        var cursor = evaluator.outline.files.at(controls[card.over].rest);
        _ = try evaluator.value(&cursor);
        end = try evaluator.value(&cursor);
    }
    var outputs: std.ArrayList(Output) = .empty;
    var cursor = evaluator.outline.files.at(control.rest);
    if (!card.is_fft) {
        card.fundamental = try evaluator.value(&cursor);
        if (!(card.fundamental > 0) or !std.math.isFinite(card.fundamental)) return refuse(evaluator, .value, control.card, "a fundamental of {d} hertz", .{card.fundamental});
        if (1 / card.fundamental > end * (1 + 1e-9)) return refuse(evaluator, .value, control.card, "a period of {e} s is longer than the transient", .{1 / card.fundamental});
    }
    while (cursor.peek() != 0) {
        if (cursor.take(',')) continue;
        const at = cursor.place();
        if (!card.is_fft and std.ascii.isDigit(cursor.peek())) {
            const count = try evaluator.value(&cursor);
            if (!(count >= 1 and count < grid / 2)) return refuse(evaluator, .value, at, "{d} harmonics: 1 to {d}, of {d} samples a period", .{ count, grid / 2 - 1, grid });
            card.harmonics = @intFromFloat(count);
            continue;
        }
        const before = cursor;
        const item = cursor.item() orelse break;
        if (item.key != 0) {
            if (!card.is_fft) return refuse(evaluator, .unsupported, at, "'{s}' of a .four is not read", .{names.spelled(&item.key)});
            try setting(evaluator, &cursor, &card, names.spelled(&item.key), at, end);
            continue;
        }
        cursor = before;
        try outputs.append(arena, try outputAt(evaluator, arena, &cursor));
    }
    if (outputs.items.len == 0) return refuse(evaluator, .form, control.card, "an output is missing: 'v(node)', 'v(node,node)' or 'i(source)'", .{});
    card.outputs = outputs.items;
    return card;
}

/// The plots of `card` over `transient`, a run to its end: a table an output
/// and what is drawn from them. An output the transient does not have, or a
/// stretch before its first point, gives none. In `arena`.
pub fn plots(arena: Allocator, card: *const Card, transient: Result) Allocator.Error![]const Result {
    var made: std.ArrayList(Result) = .empty;
    if (transient.npoints < 2) return &.{};
    const stride = transient.varnames.len;
    const last = transient.data[(transient.npoints - 1) * stride];
    const from, const span, const count = if (card.is_fft) stretch: {
        const start = card.start orelse transient.data[0];
        const stop = @min(card.stop orelse last, last);
        break :stretch .{ start, stop - start, card.samples };
    } else .{ last - 1 / card.fundamental, 1 / card.fundamental, grid };
    // The first moments a rounding may lie before the first point.
    if (!(span > 0) or from < transient.data[0] - 1e-9 * span) return &.{};
    const values = try arena.alloc(f64, count);
    var distortions: std.ArrayList(f64) = .empty;
    var measured: std.ArrayList([]const u8) = .empty;
    for (card.outputs) |output| {
        if (!sample(transient, output, from, span, values)) continue;
        if (card.is_fft) {
            const bins = try transformed(arena, card, values);
            try made.append(arena, try binsOf(arena, card, output.name, bins, span));
            // Through a window a tone is several bins, and which are its noise is a matter of taste.
            if (card.window == .rect) try made.append(arena, try figuresOf(arena, card, output.name, bins, span));
        } else {
            const table, const distortion = try harmonicsOf(arena, card, output.name, values);
            try made.append(arena, table);
            try distortions.append(arena, distortion);
            try measured.append(arena, output.name);
        }
    }
    if (measured.items.len > 0) try made.append(arena, .{ .plotname = "Total Harmonic Distortion in Percent", .varnames = measured.items, .is_complex = false, .npoints = 1, .data = distortions.items });
    return made.items;
}

// ---- private ----

fn refuse(evaluator: *Evaluator, code: Code, at: Place, comptime format: []const u8, arguments: anytype) Error {
    return evaluator.notes.refuse(&evaluator.outline.files, code, at, format, arguments);
}

/// `key`'s value at the cursor into the `.fft` `card`.
fn setting(evaluator: *Evaluator, cursor: *Cursor, card: *Card, key: []const u8, at: Place, end: f64) Error!void {
    const Key = enum { np, window, alfa, format, start, from, stop, to, freq };
    switch (std.meta.stringToEnum(Key, key) orelse return refuse(evaluator, .unsupported, at, "'{s}' of an .fft is not read", .{key})) {
        .np => {
            const count = try evaluator.value(cursor);
            if (!(count >= 4 and count <= samples_max)) return refuse(evaluator, .value, at, "{d} samples: 4 to {d}", .{ count, samples_max });
            card.samples = std.math.ceilPowerOfTwoAssert(u32, @intFromFloat(@ceil(count)));
        },
        .window => {
            const word = cursor.name();
            card.window = std.meta.stringToEnum(Window, names.spelled(&word)) orelse return refuse(evaluator, .unsupported, at, "no window is called '{s}': rect, bart, hann, hamm, black, harris, kaiser", .{names.spelled(&word)});
        },
        .alfa => card.alfa = try evaluator.value(cursor),
        .format => card.is_normal = switch (cursor.name()) {
            names.of("norm") => true,
            names.of("unorm") => false,
            else => return refuse(evaluator, .form, at, "a format is 'norm' or 'unorm'", .{}),
        },
        .start, .from => card.start = try evaluator.value(cursor),
        .stop, .to => {
            const stop = try evaluator.value(cursor);
            if (!(stop <= end * (1 + 1e-9))) return refuse(evaluator, .value, at, "it would stop at {e} s, after the transient", .{stop});
            card.stop = stop;
        },
        .freq => card.fundamental = try evaluator.value(cursor),
    }
}

/// `v(a)`, `v(a,b)` or `i(source)`.
fn outputAt(evaluator: *Evaluator, arena: Allocator, cursor: *Cursor) Error!Output {
    const at = cursor.place();
    const word = cursor.word();
    const letter = if (word.len == 1) std.ascii.toLower(word[0]) else 0;
    if ((letter != 'v' and letter != 'i') or !cursor.take('(')) return refuse(evaluator, .form, at, "an output is 'v(node)', 'v(node,node)' or 'i(source)'", .{});
    var parts: [2][]const u8 = .{ cursor.word(), "" };
    if (cursor.take(',')) parts[1] = cursor.word();
    if (parts[0].len == 0 or !cursor.take(')')) return refuse(evaluator, .form, at, "an output is 'v(node)', 'v(node,node)' or 'i(source)'", .{});
    const name = try if (parts[1].len == 0) arena.print("{c}({s})", .{ letter, parts[0] }) else arena.print("{c}({s},{s})", .{ letter, parts[0], parts[1] });
    var output: Output = .{ .name = std.ascii.lowerString(name, name), .columns = .{ "", "" } };
    for (&output.columns, parts) |*column, part| if (part.len > 0 and !names.isGround(names.of(part))) {
        const made = try arena.print("{c}({s})", .{ letter, part });
        column.* = std.ascii.lowerString(made, made);
    };
    return output;
}

/// Fills `values` with `output` at evenly spaced moments of `[from, from + span)`; false where the transient has no such column.
fn sample(transient: Result, output: Output, from: f64, span: f64, values: []f64) bool {
    const stride = transient.varnames.len;
    @memset(values, 0);
    for (output.columns, [_]f64{ 1, -1 }) |name, sign| {
        if (name.len == 0) continue;
        const column = for (transient.varnames, 0..) |one, at| {
            if (std.mem.eql(u8, one, name)) break at;
        } else return false;
        var after: usize = 1;
        for (values, 0..) |*value, row| {
            const time = from + span * @as(f64, @floatFromInt(row)) / @as(f64, @floatFromInt(values.len));
            while (after + 1 < transient.npoints and transient.data[after * stride] < time) after += 1;
            const low = transient.data[(after - 1) * stride ..][0..stride];
            const high = transient.data[after * stride ..][0..stride];
            const share = if (high[0] > low[0]) std.math.clamp((time - low[0]) / (high[0] - low[0]), 0, 1) else 1;
            value.* += sign * (low[column] + (high[column] - low[column]) * share);
        }
    }
    return true;
}

/// `CKTfour`: the table of harmonics, and the distortion in percent.
fn harmonicsOf(arena: Allocator, card: *const Card, name: []const u8, values: []const f64) Allocator.Error!struct { Result, f64 } {
    const varnames = [_][]const u8{ "harmonic", "frequency", "magnitude", "phase_deg", "normalized_magnitude", "normalized_phase_deg" };
    const rows = card.harmonics + 1;
    const data = try arena.alloc(f64, rows * varnames.len);
    var distortion: f64 = 0;
    for (0..rows) |harmonic| {
        var sine: f64 = 0;
        var cosine: f64 = 0;
        for (values, 0..) |value, at| {
            const turn = 2 * std.math.pi * @as(f64, @floatFromInt(harmonic * at % values.len)) / @as(f64, @floatFromInt(values.len));
            sine += value * @sin(turn);
            cosine += value * @cos(turn);
        }
        const share = 2 / @as(f64, @floatFromInt(values.len));
        const row = data[harmonic * varnames.len ..][0..varnames.len];
        const order: f64 = @floatFromInt(harmonic);
        row.* = .{ order, order * card.fundamental, std.math.hypot(sine, cosine) * share, std.math.radiansToDegrees(std.math.atan2(cosine, sine)), 0, 0 };
        if (harmonic == 0) {
            row[2] = cosine * share / 2;
            row[3] = 0;
            continue;
        }
        const first = data[varnames.len..][0..varnames.len];
        row[4] = row[2] / first[2];
        row[5] = row[3] - first[3];
        if (harmonic > 1) distortion += row[4] * row[4];
    }
    const plotname = if (card.outputs.len == 1) "Fourier Analysis" else try arena.print("Fourier Analysis {s}", .{name});
    return .{ .{ .plotname = plotname, .varnames = try arena.dupe([]const u8, &varnames), .is_complex = false, .npoints = rows, .data = data }, 100 * @sqrt(distortion) };
}

/// The bins of `values` through the card's window, zero to half the samples, each the cosine that would make it.
fn transformed(arena: Allocator, card: *const Card, values: []const f64) Allocator.Error![]const Complex {
    const bins = try arena.alloc(Complex, values.len);
    var sum: f64 = 0;
    for (bins, values, 0..) |*bin, value, at| {
        const share = weight(card.window, card.alfa, at, values.len);
        sum += share;
        bin.* = .init(share * value, 0);
    }
    transform(bins);
    for (bins[1..]) |*bin| bin.* = .init(bin.re * 2 / sum, bin.im * 2 / sum);
    bins[0] = .init(bins[0].re / sum, 0);
    return bins[0 .. values.len / 2 + 1];
}

/// Sample `at` of `count` through `window`, whose two ends are the first and the last sample.
fn weight(window: Window, alfa: f64, at: usize, count: usize) f64 {
    // From -1 to 1 over the samples.
    const x = 2 * @as(f64, @floatFromInt(at)) / @as(f64, @floatFromInt(count - 1)) - 1;
    const terms: []const f64 = switch (window) {
        .rect => return 1,
        .bart => return 1 - @abs(x),
        .kaiser => return bessel(std.math.pi * alfa * @sqrt(@max(0, 1 - x * x))) / bessel(std.math.pi * alfa),
        .hann => &.{ 0.5, 0.5 },
        .hamm => &.{ 0.54, 0.46 },
        .black => &.{ 0.42323, 0.49755, 0.07922 },
        .harris => &.{ 0.35875, 0.48829, 0.14128, 0.01168 },
    };
    var sum: f64 = 0;
    for (terms, 0..) |term, order| sum += term * @cos(std.math.pi * @as(f64, @floatFromInt(order)) * x);
    return sum;
}

/// The modified Bessel function of the first kind and order zero, by its series.
fn bessel(x: f64) f64 {
    var sum: f64 = 1;
    var term: f64 = 1;
    var order: f64 = 1;
    while (term > 1e-17 * sum) : (order += 1) {
        assert(order < 1e4);
        term *= (x / (2 * order)) * (x / (2 * order));
        sum += term;
    }
    return sum;
}

/// The discrete Fourier transform of `values`, a power of two of them, in place (Cooley and Tukey, radix two).
fn transform(values: []Complex) void {
    assert(std.math.isPowerOfTwo(values.len));
    const bits = std.math.log2_int(usize, values.len);
    for (0..values.len) |at| {
        const mirror = @bitReverse(at) >> @intCast(@bitSizeOf(usize) - @as(u32, bits));
        if (at < mirror) std.mem.swap(Complex, &values[at], &values[mirror]);
    }
    var half: usize = 1;
    while (half < values.len) : (half *= 2) for (0..half) |at| {
        const turn = -std.math.pi * @as(f64, @floatFromInt(at)) / @as(f64, @floatFromInt(half));
        const factor: Complex = .init(@cos(turn), @sin(turn));
        var low = at;
        while (low < values.len) : (low += 2 * half) {
            const high = values[low + half].mul(factor);
            values[low + half] = values[low].sub(high);
            values[low] = values[low].add(high);
        }
    };
}

fn binsOf(arena: Allocator, card: *const Card, name: []const u8, bins: []const Complex, span: f64) Allocator.Error!Result {
    var top: f64 = 0;
    for (bins) |bin| top = @max(top, bin.magnitude());
    const scale = if (card.is_normal and top > 0) 1 / top else 1;
    const data = try arena.alloc(f64, 4 * bins.len);
    for (bins, 0..) |bin, at| data[4 * at ..][0..4].* = .{ @as(f64, @floatFromInt(at)) / span, 0, bin.re * scale, bin.im * scale };
    return .{ .plotname = try arena.print("FFT Analysis {s}", .{name}), .varnames = try arena.dupe([]const u8, &.{ "frequency", name }), .is_complex = true, .npoints = bins.len, .data = data };
}

/// What a data sheet says of a converter: the harmonics, the noise and both together against the fundamental,
/// the bits they leave, and the largest of all other bins. The zero bin is in none.
fn figuresOf(arena: Allocator, card: *const Card, name: []const u8, bins: []const Complex, span: f64) Allocator.Error!Result {
    var first: usize = 1;
    for (bins[1..], 1..) |bin, at| if (bin.magnitude() > bins[first].magnitude()) {
        first = at;
    };
    if (card.fundamental > 0) first = std.math.clamp(@as(usize, @intFromFloat(@round(@min(card.fundamental * span, 1e9)))), 1, bins.len - 1);
    var harmonics: f64 = 0;
    var noise: f64 = 0;
    var spur: f64 = 0;
    for (bins[1..], 1..) |bin, at| if (at != first) {
        const power = bin.squaredMagnitude();
        if (at % first == 0) harmonics += power else noise += power;
        spur = @max(spur, power);
    };
    const signal = bins[first].squaredMagnitude();
    const both = decibels(signal, harmonics + noise);
    return .{
        .plotname = try arena.print("FFT Figures {s}", .{name}),
        .varnames = try arena.dupe([]const u8, &.{ "fundamental", "thd_percent", "snr_db", "sndr_db", "enob_bits", "sfdr_db" }),
        .is_complex = false,
        .npoints = 1,
        .data = try arena.dupe(f64, &.{ @as(f64, @floatFromInt(first)) / span, 100 * @sqrt(harmonics / signal), decibels(signal, noise), both, (both - 1.76) / 6.02, decibels(signal, spur) }),
    };
}

fn decibels(signal: f64, other: f64) f64 {
    return 10 * @log10(signal / other);
}
