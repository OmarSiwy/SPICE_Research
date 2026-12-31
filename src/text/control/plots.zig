//! What only cuts and turns a plot of the core: a result in, one like it out, with other columns, points or phases. And the names of
//! its columns: how a deck writes an output, and what the column is called.
//! Cites: ngspice 47 `spicelib/analysis/noisean.c` (the integrated noise).
//!
//! Contents:
//! - `pub const totals_plot`, `pub const total_columns`: the integrated noise, and what of the curves it is the root of.
//! - `pub fn width(result: Result) usize`
//! - `pub fn columnOf(arena: Allocator, letter: u8, name: []const u8) Allocator.Error![]const u8`
//! - `pub fn outputNames(evaluator: *const Evaluator, cursor: *Cursor, at: Place, letter: u8) Error![2]Called`
//! - `pub fn writtenAt(text: []const u8) struct { []const u8, bool }`
//! - `pub fn picked(arena: Allocator, result: Result, columns: []const usize) Allocator.Error!Result`
//! - `pub fn turn(result: Result, degrees: f64) void`
//! - `pub fn begun(arena: Allocator, result: Result, kept: []const core.UnknownId, held: []const session.Nodeset) Allocator.Error!Result`
//! - `pub fn printed(result: Result, from: f64) Result`
//! - `pub fn totals(arena: Allocator, spectrum: Result) Allocator.Error!?Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const Result = core.Result;
const session = @import("session.zig");
const Called = @import("../reader/cursor.zig").Called;
const Cursor = @import("../reader/cursor.zig").Cursor;
const Place = @import("../reader/cursor.zig").Place;
const Error = @import("../reader/notes.zig").Notes.Error;
const Evaluator = @import("../reader/expression.zig").Evaluator;

/// What ngspice calls the plot of a noise's totals.
pub const totals_plot = "Integrated Noise";

/// Per total the column of the curves that has its square, summed from the band's start to each frequency.
pub const total_columns = [_][2][]const u8{ .{ "onoise_integral", "onoise_total" }, .{ "inoise_integral", "inoise_total" } };

/// The doubles of one value of a result.
pub fn width(result: Result) usize {
    return if (result.is_complex) 2 else 1;
}

/// The column of node or source `name`: `v(out)`, `i(vdd)`, in small letters.
pub fn columnOf(arena: Allocator, letter: u8, name: []const u8) Allocator.Error![]const u8 {
    const made = try arena.print("{c}({s})", .{ letter, name });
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

/// A copy of `result` that holds its columns `columns`, in that order.
pub fn picked(arena: Allocator, result: Result, columns: []const usize) Allocator.Error!Result {
    const each = width(result);
    const stride = result.varnames.len * each;
    const names = try arena.alloc([]const u8, columns.len);
    const data = try arena.alloc(f64, result.npoints * names.len * each);
    for (names, columns) |*name, at| name.* = result.varnames[at];
    switch (each) {
        inline 1, 2 => |numbers| for (0..result.npoints) |point| for (columns, 0..) |at, into| {
            data[(point * names.len + into) * numbers ..][0..numbers].* = result.data[point * stride + at * numbers ..][0..numbers].*;
        },
        else => unreachable,
    }
    var copy = result;
    copy.varnames = names;
    copy.data = data;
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

/// A transient whose nodes started where they were told, all others at zero:
/// its row at time zero with the values of `held`, and for the rest those of
/// its first step, to which the sources have jumped by then. A measurement
/// would take the jump for an edge, and ngspice prints no such row. `kept`
/// are the unknowns it has columns of, none for all.
pub fn begun(arena: Allocator, result: Result, kept: []const core.UnknownId, held: []const session.Nodeset) Allocator.Error!Result {
    if (result.npoints < 2) return result;
    const stride = result.varnames.len;
    const data = try arena.dupe(f64, result.data);
    for (data[1..stride], data[stride + 1 ..][0 .. stride - 1]) |*first, next| first.* = next;
    for (held) |one| {
        const column = if (kept.len == 0) one.node.index() else std.mem.findScalar(core.UnknownId, kept, .from(one.node.index())) orelse continue;
        data[1 + column] = one.volts;
    }
    var copy = result;
    copy.data = data;
    return copy;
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

/// ngspice's `Integrated Noise`: the root of the output's and the input's
/// noise over the whole band. Null for a run without a point.
pub fn totals(arena: Allocator, spectrum: Result) Allocator.Error!?Result {
    if (spectrum.npoints < 2) return null;
    const stride = spectrum.varnames.len;
    const last = spectrum.data[(spectrum.npoints - 1) * stride ..];
    const names = try arena.alloc([]const u8, total_columns.len);
    const data = try arena.alloc(f64, total_columns.len);
    for (total_columns, names, data) |pair, *name, *value| {
        const at = for (spectrum.varnames, 0..) |column, at| {
            if (std.mem.eql(u8, column, pair[0])) break at;
        } else return null;
        name.* = pair[1];
        value.* = @sqrt(last[at]);
    }
    return .{ .plotname = totals_plot, .varnames = names, .is_complex = false, .npoints = 1, .data = data };
}
