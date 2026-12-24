//! A run's results as the deck's writer knows them: the core's results,
//! pass by pass, in; plots in the order of the deck's cards, under its own
//! names, out. The core numbers its sources and elements; the deck names
//! them. A sweep that took many passes becomes one plot, a noise sweep gives
//! its totals a plot of their own as in ngspice, a transient loses what lies
//! before its first printed time, and a `.save` keeps what it names.
//! Cites: ngspice 47 `frontend/outitf.c` and `spicelib/analysis/noisean.c`
//! (what the plots and vectors are called).
//!
//! Contents:
//! - `pub const Answers = struct`
//!     - `pub fn add(answers: *Answers, job: *const Job, report: *const run.Report) Allocator.Error!void`
//!     - `pub fn finish(answers: *Answers, evaluator: *Evaluator) Error![]core.Result`
//!     - `pub fn statuses(answers: *const Answers, arena: Allocator) Allocator.Error![]const Status`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const run = @import("run");
const outlines = @import("outline.zig");
const passes = @import("passes.zig");
const Evaluator = @import("expression.zig").Evaluator;
const Job = @import("root.zig").Job;
const Names = @import("place.zig").Names;
const hidden = @import("place.zig").hidden;
const Notes = @import("notes.zig").Notes;
const Result = core.Result;
const Error = Notes.Error;

/// The results of a deck's passes so far. Everything it holds lives in `arena`.
pub const Answers = struct {
    arena: Allocator,
    rows: std.ArrayList(Row) = .empty,
    /// Why the engine did not run the first query it refused.
    refusal: ?run.Refusal = null,

    /// Takes the results of one pass, whose data it copies.
    pub fn add(answers: *Answers, job: *const Job, report: *const run.Report) Allocator.Error!void {
        const arena = answers.arena;
        for (report.refusals) |refusal| answers.refusal = answers.refusal orelse refusal;
        for (report.results, report.statuses, job.asks, 0..) |result, status, ask, query| {
            var named = try shown(arena, &job.built.names, result, ask.without);
            if (named.is_complex and ask.phase != 0) turn(named, ask.phase);
            // The sources of one small-signal sweep follow each other.
            if (query > 0 and job.asks[query - 1].control == ask.control and named.is_complex) {
                const sum = &answers.rows.items[answers.rows.items.len - 1];
                if (status != .complete) sum.status = status;
                try sum.addTo(arena, named);
                continue;
            }
            if (ask.scale.len != 0 and !job.pass.point) {
                const renamed = try arena.dupe([]const u8, named.varnames);
                renamed[0] = try arena.dupe(u8, ask.scale);
                named.varnames = renamed;
            }
            var row: Row = .{ .step = job.pass.step, .control = ask.control, .label = try arena.dupe(u8, job.pass.label), .status = status, .result = named };
            if (job.pass.control != outlines.none) {
                try answers.join(job, row);
                continue;
            }
            if (ask.from > 0) row.result = printed(named, ask.from);
            try answers.rows.append(arena, row);
            if (std.mem.eql(u8, result.plotname, noise_plot)) if (try totals(arena, named)) |sums| {
                try answers.rows.append(arena, .{ .step = row.step, .control = row.control, .label = row.label, .status = status, .result = sums });
            };
        }
    }

    /// The plots of every pass added, steps first and then the deck's cards
    /// in order, each named with its step and holding what the `.save` cards
    /// name. A name they save and no plot has is said in the notes.
    pub fn finish(answers: *Answers, evaluator: *Evaluator) Error![]Result {
        const arena = answers.arena;
        std.mem.sort(Row, answers.rows.items, {}, Row.before);
        const saved = try savedNames(evaluator, arena);
        const found = try arena.alloc(bool, saved.len);
        @memset(found, false);
        const results = try arena.alloc(Result, answers.rows.items.len);
        for (results, answers.rows.items) |*into, row| {
            into.* = row.result;
            if (row.gathered.items.len != 0) into.data = row.gathered.items;
            into.npoints = if (into.varnames.len == 0) 0 else into.data.len / (into.varnames.len * width(into.*));
            if (saved.len != 0) into.* = try kept(arena, into.*, saved, found);
            if (row.label.len != 0) into.plotname = try arena.print("{s} ({s})", .{ into.plotname, row.label });
        }
        for (saved, found) |one, was| {
            if (was or results.len == 0) continue;
            const files = &evaluator.outline.files;
            // ngspice's `@m1[id]`: a current, a slope or a voltage inside a device.
            if (std.mem.startsWith(u8, one.column, "v(@")) {
                try evaluator.notes.warn(files, .unsupported, one.place, "'{s}' is not given: the engine hands out no quantity inside a device", .{one.column[2 .. one.column.len - 1]});
            } else try evaluator.notes.warn(files, .unknown, one.place, "nothing called '{s}' to save", .{one.column});
        }
        return results;
    }

    /// The statuses of the plots `finish` returns, in their order.
    pub fn statuses(answers: *const Answers, arena: Allocator) Allocator.Error![]const Status {
        const list = try arena.alloc(Status, answers.rows.items.len);
        for (list, answers.rows.items) |*into, row| into.* = row.status;
        return list;
    }

    // ---- private ----

    /// Puts the points of a sweep's pass behind those of its earlier ones.
    fn join(answers: *Answers, job: *const Job, given: Row) Allocator.Error!void {
        const arena = answers.arena;
        var row = given;
        if (job.pass.point) {
            const names = try arena.alloc([]const u8, given.result.varnames.len + 1);
            names[0] = try arena.dupe(u8, job.asks[0].scale);
            @memcpy(names[1..], given.result.varnames);
            const data = try arena.alloc(f64, if (given.result.data.len == 0) 0 else given.result.data.len + 1);
            if (data.len != 0) {
                data[0] = job.pass.at;
                @memcpy(data[1..], given.result.data);
            }
            row.result = .{ .plotname = "DC transfer characteristic", .varnames = names, .is_complex = false, .npoints = 1, .data = data };
        }
        for (answers.rows.items) |*known| if (known.step == row.step and known.control == row.control) {
            try known.gathered.appendSlice(arena, row.result.data);
            if (row.status != .complete) known.status = row.status;
            return;
        };
        try row.gathered.appendSlice(arena, row.result.data);
        try answers.rows.append(arena, row);
    }
};

const Status = @typeInfo(@FieldType(run.Report, "statuses")).pointer.child;

const noise_plot = "Noise Spectral Density Curves";

const Row = struct {
    step: u32,
    control: u32,
    label: []const u8,
    status: Status,
    result: Result,
    /// The points of a sweep of several passes, in place of the result's own.
    gathered: std.ArrayList(f64) = .empty,

    /// Adds the response to another source, frequency by frequency.
    fn addTo(row: *Row, arena: Allocator, other: Result) Allocator.Error!void {
        const stride = 2 * other.varnames.len;
        const sum = try arena.dupe(f64, row.result.data);
        // Two sweeps of one card differ in length only where one of them failed.
        const count = @min(sum.len, other.data.len);
        for (sum[0..count], other.data[0..count], 0..) |*into, value, at| {
            // The frequency, the first column, is the same in both.
            if (at % stride >= 2) into.* += value;
        }
        row.result.data = sum;
    }

    fn before(_: void, a: Row, b: Row) bool {
        return if (a.step != b.step) a.step < b.step else a.control < b.control;
    }
};

/// A name of a `.save` card as a column, and where it stands.
const Saved = struct { column: []const u8, place: @import("cursor.zig").Place };

// ---- private ----

/// The doubles of one value of a result.
fn width(result: Result) usize {
    return if (result.is_complex) 2 else 1;
}

/// A copy of `result` with the deck's names in place of the core's numbers
/// and without the columns that are the reader's own or start with `without`.
fn shown(arena: Allocator, names: *const Names, result: Result, without: []const u8) Allocator.Error!Result {
    var columns: std.ArrayList(usize) = .empty;
    for (result.varnames, 0..) |column, at| {
        if (std.mem.findScalar(u8, column, hidden) != null) continue;
        if (without.len > 0 and std.mem.startsWith(u8, column, without)) continue;
        // A coil is its inductance: what else the core's has, its deck did not write.
        if (std.mem.startsWith(u8, column, "lrs.") and !std.mem.endsWith(u8, column, ".l")) continue;
        const inside = std.mem.cutSuffix(u8, std.mem.cutPrefix(u8, column, "i(") orelse "", ")") orelse "";
        if (inside.len == 0 or isCurrent(names.of(inside))) try columns.append(arena, at);
    }
    var copy = try picked(arena, result, columns.items);
    copy.varnames = try rename(arena, names, copy.varnames);
    copy.plotname = try arena.dupe(u8, result.plotname);
    return copy;
}

/// Whether an unknown of `element` is a current its deck can ask for: that
/// of a voltage source, of a coil, of an E, of a B that gives volts or of an H's output. What else a
/// device solves for inside is its own.
fn isCurrent(element: ?Names.Part) bool {
    const found = element orelse return false;
    if (found.drives) return false;
    const leaf = found.name[if (std.mem.findScalarLast(u8, found.name, '.')) |point| point + 1 else 0..];
    return switch (leaf[0]) {
        'v', 'l', 'e', 'b' => true,
        // Its first unknown is the current it follows.
        'h' => std.mem.eql(u8, found.part, "1"),
        else => false,
    };
}

/// Turns every value but the frequency by `degrees`.
fn turn(result: Result, degrees: f64) void {
    const angle = degrees * std.math.pi / 180.0;
    const data = @constCast(result.data); // a copy of `shown`'s
    const stride = 2 * result.varnames.len;
    for (0..data.len / 2) |at| {
        if (2 * at % stride == 0) continue;
        const re, const im = data[2 * at ..][0..2].*;
        data[2 * at ..][0..2].* = .{ re * @cos(angle) - im * @sin(angle), re * @sin(angle) + im * @cos(angle) };
    }
}

/// The columns of a result with the deck's names in place of the core's numbers.
fn rename(arena: Allocator, names: *const Names, columns: []const []const u8) Allocator.Error![]const []const u8 {
    const renamed = try arena.alloc([]const u8, columns.len);
    for (renamed, columns) |*into, column| {
        into.* = if (std.mem.cutPrefix(u8, column, "i(")) |rest|
            if (names.of(std.mem.cutSuffix(u8, rest, ")") orelse rest)) |found| try arena.print("i({s})", .{found.name}) else try arena.dupe(u8, column)
        else if (std.mem.cutPrefix(u8, column, "onoise.")) |rest| contribution: {
            const found = names.of(rest) orelse break :contribution try arena.dupe(u8, column);
            const part = try arena.dupe(u8, found.part);
            // `white(rd)` is `rd`, as ngspice calls it.
            break :contribution try arena.print("onoise_{s}_{s}", .{ found.name, part });
        } else if (std.mem.cutSuffix(u8, column, "#input_impedance")) |source|
            try arena.print("{s}#input_impedance", .{if (names.of(source)) |found| found.name else source})
        else if (names.of(column)) |found|
            // A sensitivity: the element, or one of its values.
            if (found.part.len == 0 or std.mem.startsWith(u8, column, "lrs.")) try arena.dupe(u8, found.name) else try arena.print("{s}:{s}", .{ found.name, found.part })
        else
            try arena.dupe(u8, column);
    }
    return renamed;
}

/// `result` from the first point at `from` on.
fn printed(result: Result, from: f64) Result {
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
fn totals(arena: Allocator, spectrum: Result) Allocator.Error!?Result {
    if (spectrum.npoints < 2) return null;
    const stride = spectrum.varnames.len;
    const last = spectrum.data[(spectrum.npoints - 1) * stride ..];
    const columns = [_][2][]const u8{ .{ "onoise_integral", "onoise_total" }, .{ "inoise_integral", "inoise_total" } };
    const names = try arena.alloc([]const u8, columns.len);
    const data = try arena.alloc(f64, columns.len);
    for (columns, names, data) |pair, *name, *value| {
        const at = for (spectrum.varnames, 0..) |column, at| {
            if (std.mem.eql(u8, column, pair[0])) break at;
        } else return null;
        name.* = pair[1];
        value.* = @sqrt(last[at]);
    }
    return .{ .plotname = "Integrated Noise", .varnames = names, .is_complex = false, .npoints = 1, .data = data };
}

/// What the `.save` cards name; empty where they name nothing or `all`.
fn savedNames(evaluator: *Evaluator, arena: Allocator) Error![]const Saved {
    var list: std.ArrayList(Saved) = .empty;
    for (evaluator.outline.controls.items) |control| if (control.kind == .save) {
        var cursor = evaluator.outline.files.at(control.rest);
        while (cursor.peek() != 0) {
            if (cursor.take(',')) continue;
            const place = cursor.place();
            const word = cursor.word();
            if (std.ascii.eqlIgnoreCase(word, "all")) return &.{};
            if (word.len == 0) return evaluator.notes.refuse(&evaluator.outline.files, .form, place, "a name to save is missing", .{});
            // A name alone is a node's voltage, `v1#branch` a current; `v(a,b)`
            // keeps both, and `v(a)/10` keeps `v(a)`, as ngspice does.
            const current = std.mem.cutSuffix(u8, word, "#branch");
            const enclosed = cursor.take('(');
            const letter: u8 = if (enclosed) std.ascii.toLower(word[0]) else if (current != null) 'i' else 'v';
            var name = if (enclosed) cursor.word() else current orelse word;
            if (!enclosed and word[0] == '/' or word[0] == '*') continue;
            while (name.len != 0) {
                const column = try arena.print("{c}({s})", .{ letter, name });
                try list.append(arena, .{ .column = std.ascii.lowerString(column, column), .place = place });
                name = if (enclosed and cursor.take(',')) cursor.word() else "";
            }
            if (enclosed and !cursor.take(')')) return evaluator.notes.refuse(&evaluator.outline.files, .form, place, "a '(' without its ')'", .{});
        }
    };
    return list.items;
}

/// `result` with its first column, where that is a scale, and the columns
/// `saved` names; marks those `found`. A result that has none of them, like
/// a noise spectrum, stays whole.
fn kept(arena: Allocator, result: Result, saved: []const Saved, found: []bool) Allocator.Error!Result {
    var columns: std.ArrayList(usize) = .empty;
    for (saved, found) |one, *was| for (result.varnames, 0..) |name, at| if (std.mem.eql(u8, name, one.column)) {
        if (std.mem.findScalar(usize, columns.items, at) == null) try columns.append(arena, at);
        was.* = true;
    };
    if (columns.items.len == 0) return result;
    const is_scale = result.npoints != 1 or !std.mem.eql(u8, result.plotname, "Operating Point");
    if (is_scale and columns.items[0] != 0) try columns.insert(arena, 0, 0);
    return picked(arena, result, columns.items);
}

/// A copy of `result` that holds its columns `columns`, in that order.
fn picked(arena: Allocator, result: Result, columns: []const usize) Allocator.Error!Result {
    const each = width(result);
    const stride = result.varnames.len * each;
    const names = try arena.alloc([]const u8, columns.len);
    const data = try arena.alloc(f64, result.npoints * names.len * each);
    for (names, columns) |*name, at| name.* = result.varnames[at];
    for (0..result.npoints) |point| for (columns, 0..) |at, into| {
        @memcpy(data[(point * names.len + into) * each ..][0..each], result.data[point * stride + at * each ..][0..each]);
    };
    var copy = result;
    copy.varnames = names;
    copy.data = data;
    return copy;
}
