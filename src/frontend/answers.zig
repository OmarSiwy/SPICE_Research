//! A run's results as the deck's writer knows them: the core's results,
//! pass by pass, in; plots in the order of the deck's cards, under its own
//! names, out. The core numbers its sources and elements; the deck names
//! them. A sweep that took many passes becomes one plot, a noise sweep gives
//! its totals a plot of their own as in ngspice, a transient loses what lies
//! before its first printed time, and a `.save` keeps what it names. One that
//! names a value inside a device, `@m1[gm]`, has it worked out here, from the
//! points a run has already solved.
//! Cites: ngspice 47 `frontend/outitf.c` and `spicelib/analysis/noisean.c`
//! (what the plots and vectors are called).
//!
//! Contents:
//! - `pub const Answers = struct`
//!     - `pub const scatter_plot`: what the table of a Monte Carlo is called.
//!     - `pub fn init(evaluator: *Evaluator, arena: Allocator) Error!Answers`
//!     - `pub fn add(answers: *Answers, job: *const Job, report: *const run.Report) Allocator.Error!void`
//!     - `pub fn gather(answers: *Answers, pass: passes.Pass, cards: []const core.Measure) Allocator.Error!void`
//!     - `pub fn finish(answers: *Answers, evaluator: *Evaluator) Error![]core.Result`
//!     - `pub fn statuses(answers: *const Answers, arena: Allocator) Allocator.Error![]const Status`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const measure = @import("measure.zig");
const output = @import("output");
const run = @import("run");
const outlines = @import("outline.zig");
const passes = @import("passes.zig");
const periodic = @import("periodic.zig");
const Evaluator = @import("expression.zig").Evaluator;
const Job = @import("root.zig").Job;
const Built = @import("place.zig").Built;
const Names = @import("place.zig").Names;
const hidden = @import("place.zig").hidden;
const Notes = @import("notes.zig").Notes;
const spectra = @import("spectra.zig");
const session = @import("session.zig");
const withParameters = @import("ports.zig").withParameters;
const Result = core.Result;
const Error = Notes.Error;

/// The results of a deck's passes so far. Everything it holds lives in `arena`.
pub const Answers = struct {
    arena: Allocator,
    rows: std.ArrayList(Row) = .empty,
    /// Why the engine did not run the first query it refused.
    refusal: ?run.Refusal = null,
    /// What the `.save` cards name, and whether that is beside all the rest.
    saved: []Saved,
    all: bool,
    /// Per `.step` of a Monte Carlo its table.
    tables: std.ArrayList(Table) = .empty,

    /// What the table of a Monte Carlo is called.
    pub const scatter_plot = "Monte Carlo";

    /// No answers yet, but what the deck saves of them. `arena` keeps all that comes.
    pub fn init(evaluator: *Evaluator, arena: Allocator) Error!Answers {
        const saved, const all = try savedNames(evaluator, arena);
        return .{ .arena = arena, .saved = saved, .all = all };
    }

    /// Takes the results of one pass, whose data it copies.
    pub fn add(answers: *Answers, job: *const Job, report: *const run.Report) Allocator.Error!void {
        const arena = answers.arena;
        for (report.refusals) |refusal| answers.refusal = answers.refusal orelse refusal;
        for (report.results, report.statuses, job.asks, 0..) |result, status, ask, query| {
            if (ask.is_silent) continue;
            // The runs of one card's ports follow each other, and the last has them all behind it.
            if (ask.ports.len > 0 and query + 1 < job.asks.len and job.asks[query + 1].control == ask.control) continue;
            var named = try shown(arena, &job.built.names, if (ask.held) |held| try begun(arena, result, held) else result, ask.without);
            if (ask.ports.len > 0) {
                const parameters = try withParameters(arena, ask.ports, report.results[query + 1 - ask.ports.len ..][0..ask.ports.len], named);
                var worst = status;
                for (report.statuses[query + 1 - ask.ports.len .. query]) |one| worst = if (worst == .complete) one else worst;
                try answers.rows.append(arena, .{ .step = job.pass.step, .control = ask.control, .label = try arena.dupe(u8, job.pass.label), .status = worst, .result = parameters });
                continue;
            }
            named = try periodic.shaped(arena, ask.shape, named);
            if (ask.solves) named = try answers.withInside(job.built, result, named);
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
            if (ask.oscillates and status == .complete) try answers.rows.append(arena, .{ .step = row.step, .control = row.control, .label = row.label, .status = status, .result = try periodic.oscillation(arena, result) });
            if (std.mem.eql(u8, result.plotname, noise_plot)) if (try totals(arena, named)) |sums| {
                try answers.rows.append(arena, .{ .step = row.step, .control = row.control, .label = row.label, .status = status, .result = sums });
            };
        }
    }

    /// Puts what the run `pass`, whose passes were all added, gave into the
    /// table of its Monte Carlo: its operating point and what `cards` measure
    /// of it. What was measured and what is in the table is let go; a wave
    /// nothing measures stays, with the run in its name. A run that did not
    /// come to its end is no row of the table: it stays as it is, and says so.
    pub fn gather(answers: *Answers, pass: passes.Pass, cards: []const core.Measure) Allocator.Error!void {
        const arena = answers.arena;
        const which = pass.draw.?.run;
        const mark = if (pass.label.len > 0) try arena.print("{s}, mc={d}", .{ pass.label, which }) else try arena.print("mc={d}", .{which});
        var columns: std.ArrayList([]const u8) = .empty;
        var values: std.ArrayList(f64) = .empty;
        const measured = try arena.alloc(f64, cards.len);
        const seen = try arena.alloc(f64, cards.len);
        @memset(seen, std.math.nan(f64));
        var is_whole = true;
        for (answers.rows.items) |row| {
            if (row.step == pass.step) is_whole = is_whole and row.status == .complete;
        }
        var stays: usize = 0;
        for (answers.rows.items) |*row| {
            var goes = false;
            if (row.step == pass.step) {
                row.label = mark;
                var result = row.result;
                if (row.gathered.items.len != 0) {
                    result.data = row.gathered.items;
                    result.npoints = result.data.len / (result.varnames.len * width(result));
                }
                if (is_whole) if (std.mem.eql(u8, result.plotname, "Operating Point")) {
                    if (!answers.all) result = try kept(arena, result, answers.saved);
                    if (columns.items.len == 0) {
                        try columns.appendSlice(arena, result.varnames);
                        try values.appendSlice(arena, result.data);
                    }
                    goes = true;
                } else if (measure.analysisOf(result)) |analysis| {
                    for (cards) |card| goes = goes or card.analysis == analysis;
                    if (goes) output.measureValues(cards, analysis, result, measured);
                    if (goes) for (cards, measured, seen) |card, value, *into| if (card.analysis == analysis) {
                        into.* = value;
                    };
                };
            }
            if (goes) continue;
            answers.rows.items[stays] = row.*;
            stays += 1;
        }
        answers.rows.items.len = stays;
        if (!is_whole or columns.items.len + cards.len == 0) return;
        for (cards, seen) |card, value| {
            try columns.append(arena, card.name);
            try values.append(arena, value);
        }
        const table = for (answers.tables.items) |*known| {
            if (std.mem.eql(u8, known.label, pass.label)) break known;
        } else new: {
            try answers.tables.append(arena, .{ .label = pass.label, .control = pass.scatter, .step = pass.step, .varnames = try std.mem.concat(arena, []const u8, &.{ &.{"run"}, columns.items }) });
            break :new &answers.tables.items[answers.tables.items.len - 1];
        };
        assert(table.varnames.len == values.items.len + 1);
        try table.data.append(arena, @floatFromInt(which));
        try table.data.appendSlice(arena, values.items);
    }

    /// The plots of every pass added, steps first and then the deck's cards
    /// in order, each named with its step and holding what the `.save` cards
    /// name. A name they save and no plot has is said in the notes.
    pub fn finish(answers: *Answers, evaluator: *Evaluator) Error![]Result {
        const arena = answers.arena;
        for (evaluator.outline.controls.items, 0..) |control, row| if (control.kind == .four or control.kind == .fft) {
            try answers.addSpectra(evaluator, &try spectra.read(evaluator, arena, @intCast(row)));
        };
        for (answers.tables.items) |table| try answers.rows.append(arena, .{
            .step = table.step,
            .control = table.control,
            .label = table.label,
            .status = .complete,
            .is_table = true,
            .result = .{ .plotname = scatter_plot, .varnames = table.varnames, .is_complex = false, .npoints = table.data.items.len / table.varnames.len, .data = table.data.items },
        });
        std.mem.sort(Row, answers.rows.items, {}, Row.before);
        const results = try arena.alloc(Result, answers.rows.items.len);
        for (results, answers.rows.items) |*into, row| {
            into.* = row.result;
            if (row.gathered.items.len != 0) into.data = row.gathered.items;
            into.npoints = if (into.varnames.len == 0) 0 else into.data.len / (into.varnames.len * width(into.*));
            if (!answers.all and !row.is_table) into.* = try kept(arena, into.*, answers.saved);
            if (row.label.len != 0) into.plotname = try arena.print("{s} ({s})", .{ into.plotname, row.label });
        }
        for (answers.saved) |one| {
            if (one.found or results.len == 0) continue;
            const files = &evaluator.outline.files;
            if (one.column[0] != '@') {
                try evaluator.notes.warn(files, .unknown, one.place, "nothing called '{s}' to save", .{one.column});
            } else if (one.offers) |offers| {
                var list: std.ArrayList(u8) = .empty;
                for (offers) |offer| try list.print(arena, " {s}", .{offer});
                _ = std.ascii.lowerString(list.items, list.items);
                try evaluator.notes.warn(files, .unsupported, one.place, "'{s}' is not given: its model names{s}", .{ one.column, if (offers.len == 0) " no value of its own" else list.items });
            } else try evaluator.notes.warn(files, .unsupported, one.place, "'{s}' is not given: it is no transistor or diode of an '.op', '.dc' or '.tran'", .{one.column});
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

    /// `named` and, behind its columns, the saved values inside the devices
    /// of `built`, each worked out at every point of `solved`: the same
    /// result as the core gave it, a scale at most and then every unknown.
    fn withInside(answers: *Answers, built: *const Built, solved: Result, named: Result) Allocator.Error!Result {
        const arena = answers.arena;
        const scale = solved.varnames.len - built.circuit.unknown_count;
        var result = named;
        for (answers.saved) |*one| {
            if (one.column[0] != '@' or !std.mem.endsWith(u8, one.column, "]")) continue;
            const open = std.mem.findScalar(u8, one.column, '[') orelse continue;
            const batch_row, const instance = built.names.find(one.column[1..open]) orelse continue;
            const batch = built.circuit.batches[batch_row];
            const offers = device.insideOf(batch);
            one.offers = offers;
            const row = for (offers, 0..) |offer, at| {
                if (std.ascii.eqlIgnoreCase(std.mem.span(offer), one.column[open + 1 .. one.column.len - 1])) break at;
            } else continue;
            one.found = true;
            const stride = result.varnames.len;
            result.varnames = try std.mem.concat(arena, []const u8, &.{ result.varnames, &.{one.column} });
            const data = try arena.alloc(f64, result.npoints * (stride + 1));
            // The arena takes the last of its blocks back.
            const values = try arena.alloc(f64, offers.len * result.npoints);
            defer arena.free(values);
            try device.inside(arena, batch, instance, .{ .data = solved.data, .stride = solved.varnames.len, .first = scale }, values);
            for (0..result.npoints, values[row * result.npoints ..][0..result.npoints]) |point, value| {
                @memcpy(data[point * (stride + 1) ..][0..stride], result.data[point * stride ..][0..stride]);
                data[point * (stride + 1) + stride] = value;
            }
            result.data = data;
        }
        return result;
    }

    /// The spectra `card` asks of its transient, a set a step.
    fn addSpectra(answers: *Answers, evaluator: *Evaluator, card: *const spectra.Card) Error!void {
        for (0..answers.rows.items.len) |at| {
            const row = answers.rows.items[at];
            // One that broke off has no last period, and says so itself.
            if (row.control != card.over or row.status != .complete) continue;
            const made = try spectra.plots(answers.arena, card, row.result);
            for (made) |plot| try answers.rows.append(answers.arena, .{ .step = row.step, .control = card.control, .label = row.label, .status = row.status, .result = plot });
            if (made.len == 0) try evaluator.notes.warn(&evaluator.outline.files, .unknown, card.place, "no spectrum: the transient has no such output, or begins after the stretch does", .{});
        }
    }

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

/// A Monte Carlo at one combination of the `.step` cards: a row a run, the run first.
const Table = struct { label: []const u8, control: u32, step: u32, varnames: []const []const u8, data: std.ArrayList(f64) = .empty };

const Row = struct {
    step: u32,
    control: u32,
    label: []const u8,
    status: Status,
    result: Result,
    /// The points of a sweep of several passes, in place of the result's own.
    gathered: std.ArrayList(f64) = .empty,
    /// A Monte Carlo's, which holds what is saved already.
    is_table: bool = false,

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

/// A name of a `.save` card as a column, where it stands, and whether a plot
/// has it. For a value inside a device that is there, what its model names.
const Saved = struct { column: []const u8, place: @import("cursor.zig").Place, found: bool = false, offers: ?[]const [*:0]const u8 = null };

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
    if (std.mem.find(u8, result.plotname, "oise") != null or std.mem.find(u8, result.plotname, "NOISE") != null) copy = try parted(arena, names, copy);
    copy.varnames = try rename(arena, names, copy.varnames);
    copy.plotname = try arena.dupe(u8, result.plotname);
    return copy;
}

/// A noise with its parts as ngspice has them: the core's are squares, ngspice's in the unit of the whole; and behind
/// them per element the whole of its parts, `onoise_d1`.
fn parted(arena: Allocator, names: *const Names, result: Result) Allocator.Error!Result {
    const stride = result.varnames.len;
    // Per column the element it is a part of, counted from one.
    const owners = try arena.alloc(usize, stride);
    @memset(owners, 0);
    var elements: std.StringArrayHashMapUnmanaged(void) = .empty;
    const varnames = try arena.dupe([]const u8, result.varnames);
    for (result.varnames, owners, varnames) |column, *owner, *varname| {
        const found = names.of(std.mem.cutPrefix(u8, column, "onoise.") orelse column) orelse continue;
        if (found.part.len == 0) continue;
        owner.* = (try elements.getOrPut(arena, try arena.dupe(u8, found.name))).index + 1;
        varname.* = try arena.print("onoise_{s}_{s}", .{ found.name, found.part });
    }
    const wide = stride + elements.count();
    const data = try arena.alloc(f64, result.npoints * wide);
    for (0..result.npoints) |point| {
        const row = data[point * wide ..][0..wide];
        @memcpy(row[0..stride], result.data[point * stride ..][0..stride]);
        @memset(row[stride..], 0);
        for (owners, 0..) |owner, column| if (owner > 0) {
            row[stride + owner - 1] += row[column];
            row[column] = @sqrt(row[column]);
        };
        for (row[stride..]) |*whole| whole.* = @sqrt(whole.*);
    }
    const wholes = try arena.alloc([]const u8, elements.count());
    for (wholes, elements.keys()) |*whole, element| whole.* = try arena.print("onoise_{s}", .{element});
    var copy = result;
    copy.varnames = try std.mem.concat(arena, []const u8, &.{ varnames, wholes });
    copy.data = data;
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
        'v', 'e', 'b' => true,
        // Its own, or that of the wire before a coupled one, whose second is the wire's volts'.
        'l' => std.mem.eql(u8, found.part, "0"),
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
        else if (std.mem.cutSuffix(u8, column, "#input_impedance")) |source|
            try arena.print("{s}#input_impedance", .{if (names.of(source)) |found| found.name else source})
        else if (names.of(column)) |found|
            // A sensitivity: the element, or one of its values.
            if (found.part.len == 0 or std.mem.startsWith(u8, column, "lrs.")) try arena.dupe(u8, found.name) else try arena.print("{s}:{s}", .{ found.name, found.part })
        else
            try arena.dupe(u8, column);
    }
    return renamed;
}

/// A transient whose nodes started where they were told, all others at zero:
/// its row at time zero with the values of `held`, and for the rest those of
/// its first step, to which the sources have jumped by then. A measurement
/// would take the jump for an edge, and ngspice prints no such row.
fn begun(arena: Allocator, result: Result, held: []const session.Nodeset) Allocator.Error!Result {
    if (result.npoints < 2) return result;
    const stride = result.varnames.len;
    const data = try arena.dupe(f64, result.data);
    for (data[1..stride], data[stride + 1 ..][0 .. stride - 1]) |*first, next| first.* = next;
    for (held) |one| data[1 + one.node.index()] = one.volts;
    var copy = result;
    copy.data = data;
    return copy;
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

/// What the `.save` cards name, and whether every column is kept: where they
/// name nothing, or `all`. Of a `.print` and a `.meas` only what is inside a
/// device is read, the one thing a plot has not got by itself.
fn savedNames(evaluator: *Evaluator, arena: Allocator) Error!struct { []Saved, bool } {
    var list: std.ArrayList(Saved) = .empty;
    var all = false;
    var names_some = false;
    for (evaluator.outline.controls.items) |control| if (control.kind == .save or control.kind == .print or control.kind == .measure) {
        var cursor = evaluator.outline.files.at(control.rest);
        while (cursor.peek() != 0) {
            const place = cursor.place();
            // ngspice's `@m1[id]`: a current, a slope or a voltage inside a device.
            if (cursor.insideName()) |word| {
                names_some = names_some or control.kind == .save;
                const column = try arena.dupe(u8, word);
                _ = std.ascii.lowerString(column, column);
                for (list.items) |known| {
                    if (std.mem.eql(u8, known.column, column)) break;
                } else try list.append(arena, .{ .column = column, .place = place });
                continue;
            }
            if (control.kind != .save) {
                cursor.at += 1;
                continue;
            }
            names_some = true;
            if (cursor.take(',')) continue;
            const word = cursor.word();
            if (std.ascii.eqlIgnoreCase(word, "all")) {
                all = true;
                continue;
            }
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
    all = all or !names_some;
    // Beside `all`, only what is inside a device has to be looked for.
    if (all) for (list.items) |*one| {
        one.found = one.column[0] != '@';
    };
    return .{ list.items, all };
}

/// `result` with its first column, where that is a scale, and the columns
/// `saved` names; marks those found. A result that has none of them, like
/// a noise spectrum, stays whole.
fn kept(arena: Allocator, result: Result, saved: []Saved) Allocator.Error!Result {
    var columns: std.ArrayList(usize) = .empty;
    for (saved) |*one| for (result.varnames, 0..) |name, at| if (std.mem.eql(u8, name, one.column) or isBare(name, one.column) or isSideband(name, one.column)) {
        if (std.mem.findScalar(usize, columns.items, at) == null) try columns.append(arena, at);
        one.found = true;
    };
    if (columns.items.len == 0) return result;
    const is_scale = result.npoints != 1 or !std.mem.eql(u8, result.plotname, "Operating Point");
    if (is_scale and columns.items[0] != 0) try columns.insert(arena, 0, 0);
    return picked(arena, result, columns.items);
}

/// Whether `column`, a name read as a node's voltage, is of a column that is no voltage: `s_1_1`, `onoise_spectrum`.
fn isBare(name: []const u8, column: []const u8) bool {
    return column.len == name.len + "v()".len and column[0] == 'v' and std.mem.eql(u8, name, column[2 .. column.len - 1]);
}

/// Whether `name` is `column` at one of its sidebands: `v(out)_h-1`.
fn isSideband(name: []const u8, column: []const u8) bool {
    return std.mem.startsWith(u8, name, column) and std.mem.startsWith(u8, name[column.len..], "_h");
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
