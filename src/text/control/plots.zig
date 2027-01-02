//! What only cuts and turns a plot of the core: a result in, one like it out, with other columns, points or phases. And the names of
//! its columns: how a deck writes an output, and what the column is called.
//! Cites: ngspice 47 `spicelib/analysis/noisean.c` (the integrated noise).
//!
//! Contents:
//! - `pub const exponential_plot`: what ESpice calls the plot of a `.matex`.
//! - `pub const totals_plot`, `pub const total_columns`: the integrated noise, and what of the curves it is the root of.
//! - `pub fn width(result: Result) usize`
//! - `pub fn columnOf(evaluator: *const Evaluator, arena: Allocator, letter: u8, name: []const u8) Allocator.Error![]const u8`
//! - `pub fn outputNames(evaluator: *const Evaluator, cursor: *Cursor, at: Place, letter: u8) Error![2]Called`
//! - `pub fn writtenAt(text: []const u8) struct { []const u8, bool }`
//! - `pub fn picked(arena: Allocator, result: Result, columns: []const usize) Allocator.Error!Result`
//! - `pub fn turn(result: Result, degrees: f64) void`
//! - `pub fn printed(result: Result, from: f64) Result`
//! - `pub fn withShares(arena: Allocator, spectrum: Result) Allocator.Error!Result`
//! - `pub fn totals(arena: Allocator, named: Result) Allocator.Error!struct { Result, ?Result }`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Result = core.Result;
const Called = @import("reader").cursor.Called;
const Cursor = @import("reader").cursor.Cursor;
const Place = @import("reader").cursor.Place;
const Error = @import("reader").notes.Notes.Error;
const Evaluator = @import("reader").expression.Evaluator;
const isElement = @import("reader").passes.isElement;
const keyOf = @import("reader").names.of;
const unlettered = @import("netlist").naming.unlettered;

/// What ESpice calls the plot of a `.matex`.
pub const exponential_plot = "MATEX Transient Analysis";

/// What ngspice calls the plot of a noise's totals.
pub const totals_plot = "Integrated Noise";

/// Per total the column of the curves that has its square, summed from the band's start to each frequency.
pub const total_columns = [_][2][]const u8{ .{ "onoise_integral", "onoise_total" }, .{ "inoise_integral", "inoise_total" } };

/// The columns of the core's noise before its parts: the frequency, the output's and the input's density, and the integrals of their squares.
const leading = 5;

/// The doubles of one value of a result.
pub fn width(result: Result) usize {
    return if (result.is_complex) 2 else 1;
}

/// The column of node or source `name`: `v(out)`, `i(vdd)`, in small letters; of `i(v.x1.v2)` it is `i(x1.v2)`, but where the deck, a
/// flattened one, has an element of its own by the whole name.
pub fn columnOf(evaluator: *const Evaluator, arena: Allocator, letter: u8, name: []const u8) Allocator.Error![]const u8 {
    const bare = if (letter == 'i') unlettered(name) else name;
    const made = try arena.print("{c}({s})", .{ letter, if (bare.len < name.len and isElement(evaluator, keyOf(name))) name else bare });
    return std.ascii.lowerString(made, made);
}

/// The nodes of the output at `at`, or its source: `(a)` or `(a,b)` behind `letter`, as they are written; an empty word for no
/// second. Refused for a letter that is neither `v` nor `i`.
pub fn outputNames(evaluator: *const Evaluator, cursor: *Cursor, at: Place, letter: u8) Error![2]Called {
    const is_output = (letter == 'v' or letter == 'i') and cursor.take('(');
    const first = cursor.called();
    const has_second = cursor.take(',');
    const second = if (has_second) cursor.called() else @TypeOf(first){ .at = at, .word = "" };
    const is_named = is_output and first.word.len != 0 and has_second == (second.word.len != 0);
    if (is_named and cursor.take(')')) return .{ first, second };
    const written, const is_whole = writtenAt(cursor.text[at.at..cursor.end]);
    if (written.len == 0) return evaluator.refuse(.form, at, "an output is missing here: 'v(node)', 'v(node,node)' or 'i(source)'", .{});
    if (is_named and !is_whole) return evaluator.refuse(.form, at, "'{s}' lacks its ')'", .{written});
    return evaluator.refuse(.form, at, "'{s}' is no output: one is 'v(node)', 'v(node,node)' or 'i(source)'", .{written});
}

/// The word `text` begins with, to where its brackets close, blanks in them too, and whether they do; to its first blank where not.
pub fn writtenAt(text: []const u8) struct { []const u8, bool } {
    var depth: u32 = 0;
    var blank: ?usize = null;
    const end = for (text, 0..) |byte, nth| switch (byte) {
        '(', '{' => depth += 1,
        ')', '}' => {
            if (depth == 0 and nth != 0) break nth;
            depth -|= 1;
        },
        ' ', '\t', '\r', '\n', '\'', '"' => {
            if (depth == 0) break nth;
            blank = blank orelse nth;
        },
        else => {},
    } else if (depth == 0) text.len else blank orelse text.len;
    return .{ text[0..end], depth == 0 };
}

/// A copy of `result` that holds its columns `columns`, in that order. Of points on a disk the copy lies there too, and there is none where the columns are all of them.
pub fn picked(arena: Allocator, result: Result, columns: []const usize) Allocator.Error!Result {
    const each = width(result);
    const stride = result.varnames.len * each;
    const names = try arena.alloc([]const u8, columns.len);
    for (names, columns) |*name, at| name.* = result.varnames[at];
    var copy = result;
    copy.varnames = names;
    if (result.spool != null and columns.len == result.varnames.len and for (columns, 0..) |at, into| {
        if (at != into) break false;
    } else true) return copy;
    const wide = names.len * each;
    const block = if (result.spool == null) result.npoints else @max(1, core.Spool.block_bytes / (@sizeOf(f64) * @max(1, wide)));
    const rows = try arena.alloc(f64, block * wide);
    var stream = if (result.spool) |spool| spool.begin() orelse return error.OutOfMemory else null;
    var first: usize = 0;
    while (first < result.npoints) : (first += block) {
        const from = result.data[first * stride ..][0 .. @min(block, result.npoints - first) * stride];
        switch (each) {
            inline 1, 2 => |numbers| for (0..from.len / stride) |point| for (columns, 0..) |at, into| {
                rows[(point * names.len + into) * numbers ..][0..numbers].* = from[point * stride + at * numbers ..][0..numbers].*;
            },
            else => unreachable,
        }
        if (stream) |*made| if (made.put(rows[0 .. from.len / stride * wide])) result.spool.?.letGo(from) else {
            made.drop();
            return error.OutOfMemory;
        };
    }
    copy.data = if (stream) |*made| made.end(&.{}) orelse return error.OutOfMemory else rows;
    return copy;
}

/// Turns every value but the frequency by `degrees`.
pub fn turn(result: Result, degrees: f64) void {
    const angle = degrees * std.math.pi / 180.0;
    const data = @constCast(result.data); // a copy of `shown`'s
    const stride = 2 * result.varnames.len;
    for (0..data.len / 2) |at| {
        if (2 * at % stride == 0) continue;
        const re, const im = data[2 * at ..][0..2].*;
        data[2 * at ..][0..2].* = .{ re * @cos(angle) - im * @sin(angle), re * @sin(angle) + im * @cos(angle) };
    }
}

/// `result` from the first point at `from` on.
pub fn printed(result: Result, from: f64) Result {
    const stride = result.varnames.len * width(result);
    var first: usize = 0;
    while (first < result.npoints and result.data[first * stride] < from) first += 1;
    var cut = result;
    cut.data = result.data[first * stride ..];
    cut.npoints = result.npoints - first;
    return cut;
}

/// `spectrum`, a noise of the core's, and where it has its parts two rows behind its own: what each adds to the integral of the output's square over the band,
/// and to that of the input's. So they are named and summed with it, and `totals` takes them off. Together they are what the core has: from one
/// frequency to the next each has its share of that by a power law of its own, as ngspice integrates it (ngspice 47 `ninteg.c`).
pub fn withShares(arena: Allocator, spectrum: Result) Allocator.Error!Result {
    const stride, const own = .{ spectrum.varnames.len, spectrum.npoints * spectrum.varnames.len };
    if (stride == leading or spectrum.npoints < 2) return spectrum;
    const data = try arena.alloc(f64, own + 2 * stride);
    @memcpy(data[0..own], spectrum.data);
    @memset(data[own..], 0);
    // Most parts of a large circuit are never heard: where each four begins of which one is, and the last few columns.
    const Four = @Vector(4, f64);
    var heard: std.ArrayList(u32) = .empty;
    const whole_fours = leading + (stride - leading) / 4 * 4;
    var first: usize = leading;
    while (first < whole_fours) : (first += 4) {
        var sum: Four = @splat(0);
        for (0..spectrum.npoints) |point| sum += spectrum.data[point * stride + first ..][0..4].*;
        if (@reduce(.Add, sum) != 0) try heard.append(arena, @intCast(first));
    }
    const grown = try arena.alloc(f64, stride);
    for (1..spectrum.npoints) |point| {
        const from, const to = .{ spectrum.data[(point - 1) * stride ..][0..stride], spectrum.data[point * stride ..][0..stride] };
        // The gain's square, by which the input's is less than the output's.
        const gains = [2][2]f64{ .{ 1, 1 }, .{ (from[1] / from[2]) * (from[1] / from[2]), (to[1] / to[2]) * (to[1] / to[2]) } };
        for (gains, 0..) |gain, row| {
            const ends = [2]f64{ from[0] / gain[0], to[0] / gain[1] };
            const into = data[own + row * stride ..][0..stride];
            if (!std.math.isFinite(ends[0] + ends[1])) {
                // Behind a gain of nothing every part is infinite, as the whole is.
                @memset(into[leading..], std.math.inf(f64));
                continue;
            }
            var sums: Four = @splat(0);
            for (heard.items) |at| {
                const share = underLaw(4, ends, from[at..][0..4].*, to[at..][0..4].*);
                grown[at..][0..4].* = share;
                sums += share;
            }
            var sum = @reduce(.Add, sums);
            for (whole_fours..stride) |at| {
                grown[at] = underLaw(1, ends, from[at..][0..1].*, to[at..][0..1].*)[0];
                sum += grown[at];
            }
            const scale = if (sum == 0) 0 else (to[leading - 2 + row] - from[leading - 2 + row]) / sum;
            for (heard.items) |at| into[at..][0..4].* = @as(Four, into[at..][0..4].*) + @as(Four, grown[at..][0..4].*) * @as(Four, @splat(scale));
            for (into[whole_fours..], grown[whole_fours..]) |*sum_of, share| sum_of.* += share * scale;
        }
    }
    var copy = spectrum;
    copy.npoints += 2;
    copy.data = data;
    return copy;
}

/// The curves of `named`, a noise as `withShares` and then `shown` give it, and ngspice's `Integrated Noise`: the root of the output's and the input's noise over the
/// whole band, and behind them of each part that `named` has. Null for that of a run without two points.
pub fn totals(arena: Allocator, named: Result) Allocator.Error!struct { Result, ?Result } {
    const stride = named.varnames.len;
    const has_parts = stride > leading and named.npoints > 2;
    var curves = named;
    if (has_parts) {
        curves.npoints -= 2;
        curves.data = named.data[0 .. curves.npoints * stride];
    }
    if (curves.npoints < 2) return .{ curves, null };
    const last = curves.data[(curves.npoints - 1) * stride ..];
    const count = total_columns.len * if (has_parts) 1 + stride - leading else 1;
    var varnames: std.ArrayList([]const u8) = try .initCapacity(arena, count);
    var data: std.ArrayList(f64) = try .initCapacity(arena, count);
    for (total_columns) |pair| {
        const at = for (named.varnames, 0..) |column, at| {
            if (std.mem.eql(u8, column, pair[0])) break at;
        } else return .{ curves, null };
        varnames.appendAssumeCapacity(pair[1]);
        data.appendAssumeCapacity(@sqrt(last[at]));
    }
    if (has_parts) for (named.varnames[leading..], leading..) |column, at| for (total_columns, 0..) |pair, row| {
        varnames.appendAssumeCapacity(try std.mem.concat(arena, u8, &.{ pair[1], column["onoise".len..] }));
        data.appendAssumeCapacity(named.data[(curves.npoints + row) * stride + at]);
    };
    return .{ curves, .{ .plotname = totals_plot, .varnames = varnames.items, .is_complex = false, .npoints = 1, .data = data.items } };
}

// ---- private ----

/// The integrals, but for a factor of them all, between two frequencies of squares that are `from` and `to` there and powers of the frequency between:
/// the logarithmic mean of the squares times `ends`, the frequencies. Its series in `((b - a) / (b + a))^2` is right to 1e-6 up to 0.14, three points a decade of white noise.
fn underLaw(comptime lanes: usize, ends: [2]f64, from: @Vector(lanes, f64), to: @Vector(lanes, f64)) @Vector(lanes, f64) {
    const V = @Vector(lanes, f64);
    const a, const b = .{ from * @as(V, @splat(ends[0])), to * @as(V, @splat(ends[1])) };
    const both = a + b;
    const apart = (b - a) / @max(both, @as(V, @splat(std.math.floatMin(f64))));
    const w = apart * apart;
    if (@reduce(.Max, w) > 0.14) {
        var exact: [lanes]f64 = undefined;
        for (&exact, @as([lanes]f64, a), @as([lanes]f64, b)) |*mean, x, y| mean.* = if (x == y) x else if (x > 0 and y > 0) (y - x) / @log(y / x) else (x + y) / 2;
        return exact;
    }
    var series: V = @splat(1.0 / 11.0);
    inline for ([_]comptime_float{ 9, 7, 5, 3, 1 }) |order| series = series * w + @as(V, @splat(1.0 / order));
    return @as(V, @splat(0.5)) * both / series;
}
