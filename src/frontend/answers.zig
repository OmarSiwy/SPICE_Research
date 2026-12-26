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
//!     - `pub fn fresh(answers: *const Answers, arena: Allocator) Allocator.Error!Answers`
//!     - `pub fn settled(answers: *const Answers, arena: Allocator, known: []const Table) Allocator.Error!Answers`
//!     - `pub fn take(answers: *Answers, others: Answers) Allocator.Error!void`
//!     - `pub fn add(answers: *Answers, job: *const Job, report: *const run.Report) Allocator.Error!void`
//!     - `pub fn gather(answers: *Answers, pass: passes.Pass, cards: []const core.Measure) Allocator.Error!void`
//!     - `pub fn addSpectra(answers: *Answers, files: *const Files, notes: *Notes, card: *const spectra.Card) Allocator.Error!void`
//!     - `pub fn finish(answers: *Answers, evaluator: *Evaluator) Error![]core.Result`
//!     - `pub fn networks(answers: *const Answers, arena: Allocator, results: []const Result) Allocator.Error![]const ports.Network`
//!     - `pub fn measures(answers: *const Answers, arena: Allocator) Allocator.Error![]const []const core.Measure`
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
const naming = @import("naming.zig");
const Evaluator = @import("expression.zig").Evaluator;
const Files = @import("files.zig").Files;
const Job = @import("root.zig").Job;
const Built = @import("place.zig").Built;
const Notes = @import("notes.zig").Notes;
const spectra = @import("spectra.zig");
const session = @import("session.zig");
const ports = @import("ports.zig");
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

    /// No answers yet, to the same questions, in `arena`: for a run beside others.
    pub fn fresh(answers: *const Answers, arena: Allocator) Allocator.Error!Answers {
        return .{ .arena = arena, .saved = try arena.dupe(Saved, answers.saved), .all = answers.all };
    }

    /// A copy of what these hold in `arena`. A table that `known` has already keeps no names of its own.
    pub fn settled(answers: *const Answers, arena: Allocator, known: []const Table) Allocator.Error!Answers {
        var copy = answers.*;
        copy.arena = arena;
        copy.saved = try arena.dupe(Saved, answers.saved);
        copy.rows = .empty;
        for (answers.rows.items) |row| {
            var own = row;
            own.label = try arena.dupe(u8, row.label);
            own.gathered = .empty;
            if (row.gathered.items.len != 0) try own.gathered.appendSlice(arena, row.gathered.items);
            own.result.plotname = try arena.dupe(u8, row.result.plotname);
            own.result.varnames = try namesIn(arena, row.result.varnames);
            own.result.data = try arena.dupe(f64, row.result.data);
            own.ohms = try arena.dupe(f64, row.ohms);
            try copy.rows.append(arena, own);
        }
        copy.tables = .empty;
        for (answers.tables.items) |table| {
            var own = table;
            own.data = .empty;
            try own.data.appendSlice(arena, table.data.items);
            for (known) |one| {
                if (!std.mem.eql(u8, one.label, table.label)) continue;
                own.label, own.varnames = .{ one.label, one.varnames };
                break;
            } else {
                own.label = try arena.dupe(u8, table.label);
                own.varnames = try namesIn(arena, table.varnames);
            }
            try copy.tables.append(arena, own);
        }
        return copy;
    }

    /// Puts `others`, what the passes after these came to, behind them. They live in the same arena.
    pub fn take(answers: *Answers, others: Answers) Allocator.Error!void {
        const arena = answers.arena;
        answers.refusal = answers.refusal orelse others.refusal;
        try answers.rows.appendSlice(arena, others.rows.items);
        for (answers.saved, others.saved) |*one, other| {
            one.found = one.found or other.found;
            one.offers = one.offers orelse other.offers;
        }
        for (others.tables.items) |table| {
            for (answers.tables.items) |*known| {
                if (!std.mem.eql(u8, known.label, table.label)) continue;
                assert(known.varnames.len == table.varnames.len);
                try known.data.appendSlice(arena, table.data.items);
                break;
            } else try answers.tables.append(arena, table);
        }
    }

    /// Takes the results of one pass, whose data it copies.
    pub fn add(answers: *Answers, job: *const Job, report: *const run.Report) Allocator.Error!void {
        const arena = answers.arena;
        for (report.refusals) |refusal| answers.refusal = answers.refusal orelse refusal;
        for (report.results, report.statuses, job.asks, 0..) |result, status, ask, query| {
            // The runs of one card's ports follow each other, and the last has them all behind it.
            if (ask.ports.len > 0 and query + 1 < job.asks.len and job.asks[query + 1].control == ask.control) continue;
            var named = try naming.shown(arena, &job.built.names, if (ask.held) |held| try begun(arena, result, held) else result, ask.without);
            if (ask.ports.len > 0) {
                const parameters = try ports.withParameters(arena, ask.ports, report.results[query + 1 - ask.ports.len ..][0..ask.ports.len], named);
                const ohms = try arena.alloc(f64, ask.ports.len);
                for (ohms, ask.ports) |*into, port| into.* = port.ohms;
                var worst = status;
                for (report.statuses[query + 1 - ask.ports.len .. query]) |one| worst = if (worst == .complete) one else worst;
                try answers.rows.append(arena, .{ .step = job.pass.step, .control = ask.control, .label = try arena.dupe(u8, job.pass.label), .status = worst, .result = parameters, .ohms = ohms });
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
                    result.npoints = result.data.len / (result.varnames.len * naming.width(result));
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

    /// The spectra `card` asks of its transient, a set a step.
    pub fn addSpectra(answers: *Answers, files: *const Files, notes: *Notes, card: *const spectra.Card) Allocator.Error!void {
        for (0..answers.rows.items.len) |at| {
            const row = answers.rows.items[at];
            // One that broke off has no last period, and says so itself.
            if (row.control != card.over or row.status != .complete) continue;
            const made = try spectra.plots(answers.arena, card, row.result);
            for (made) |plot| try answers.rows.append(answers.arena, .{ .step = row.step, .control = card.control, .label = row.label, .status = row.status, .result = plot });
            if (made.len == 0) try notes.warn(files, .unknown, card.place, "no spectrum: the transient has no such output, or begins after the stretch does", .{});
        }
    }

    /// The plots of every pass added, steps first and then the deck's cards
    /// in order, each named with its step and holding what the `.save` cards
    /// name. A name they save and no plot has is said in the notes.
    pub fn finish(answers: *Answers, evaluator: *Evaluator) Error![]Result {
        const arena = answers.arena;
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
            into.npoints = if (into.varnames.len == 0) 0 else into.data.len / (into.varnames.len * naming.width(into.*));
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

    /// The table of every `.sp`, whole, once `finish` has put the rows in order; `results` is what it returned.
    pub fn networks(answers: *const Answers, arena: Allocator, results: []const Result) Allocator.Error![]const ports.Network {
        var list: std.ArrayList(ports.Network) = .empty;
        for (answers.rows.items, results) |row, named| if (row.ohms.len > 0) {
            try list.append(arena, .{ .table = row.result, .ohms = row.ohms });
            list.items[list.items.len - 1].table.plotname = named.plotname;
        };
        return list.items;
    }

    /// Per plot `finish` returns, in their order, what the deck measures by the values of its step.
    pub fn measures(answers: *const Answers, arena: Allocator) Allocator.Error![]const []const core.Measure {
        const list = try arena.alloc([]const core.Measure, answers.rows.items.len);
        for (list, answers.rows.items) |*into, row| into.* = row.measures;
        return list;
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
        var rows: std.ArrayList(u32) = .empty;
        var asked: std.ArrayList([]const u8) = .empty;
        for (answers.saved, 0..) |one, row| {
            if (one.column[0] != '@' or !std.mem.endsWith(u8, one.column, "]")) continue;
            const open = std.mem.findScalar(u8, one.column, '[') orelse continue;
            try rows.append(arena, @intCast(row));
            try asked.append(arena, one.column[1..open]);
        }
        if (rows.items.len == 0) return named;
        const places = try built.names.find(arena, asked.items);
        var columns: std.ArrayList([]const u8) = try .initCapacity(arena, rows.items.len);
        const points = named.npoints;
        const worked_out = try arena.alloc(f64, rows.items.len * points);
        for (rows.items, asked.items, places) |row, name, place| {
            const batch_row, const instance = place orelse continue;
            const one = &answers.saved[row];
            const batch = built.circuit.batches[batch_row];
            const offers = device.insideOf(batch);
            one.offers = offers;
            const which = for (offers, 0..) |offer, at| {
                if (std.ascii.eqlIgnoreCase(std.mem.span(offer), one.column["@[".len + name.len .. one.column.len - 1])) break at;
            } else continue;
            one.found = true;
            const values = try arena.alloc(f64, offers.len * points);
            // The arena takes the last of its blocks back.
            defer arena.free(values);
            try device.inside(arena, batch, instance, .{ .data = solved.data, .stride = solved.varnames.len, .first = scale }, values);
            @memcpy(worked_out[columns.items.len * points ..][0..points], values[which * points ..][0..points]);
            columns.appendAssumeCapacity(one.column);
        }
        const stride = named.varnames.len;
        const wide = stride + columns.items.len;
        const data = try arena.alloc(f64, points * wide);
        for (0..points) |point| {
            @memcpy(data[point * wide ..][0..stride], named.data[point * stride ..][0..stride]);
            for (data[point * wide + stride ..][0..columns.items.len], 0..) |*into, column| into.* = worked_out[column * points + point];
        }
        var result = named;
        result.varnames = try std.mem.concat(arena, []const u8, &.{ named.varnames, columns.items });
        result.data = data;
        return result;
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
    /// An `.sp`'s: its ports' impedances.
    ohms: []const f64 = &.{},
    /// What the deck measures, by the values of this step or run.
    measures: []const core.Measure = &.{},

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

fn namesIn(arena: Allocator, names: []const []const u8) Allocator.Error![]const []const u8 {
    const own = try arena.alloc([]const u8, names.len);
    for (own, names) |*into, name| into.* = try arena.dupe(u8, name);
    return own;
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
    const stride = result.varnames.len * naming.width(result);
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
    var inside: std.StringHashMapUnmanaged(void) = .empty;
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
                if (!(try inside.getOrPut(arena, column)).found_existing) try list.append(arena, .{ .column = column, .place = place });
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
    var asked: naming.Asked = .{};
    const firsts = try arena.alloc(u32, saved.len);
    for (saved, firsts, 0..) |one, *first, row| first.* = try asked.put(arena, one.column, @intCast(row));
    // Of each column every row that asks for it, the row first: they stand in the order they are asked for.
    var hits: std.ArrayList([2]u32) = .empty;
    var bare: std.ArrayList(u8) = .empty;
    for (result.varnames, 0..) |name, column| {
        const at: u32 = @intCast(column);
        if (asked.get(name)) |row| try hits.append(arena, .{ row, at });
        // A voltage and a current end so, and are neither of the two below.
        if (std.mem.endsWith(u8, name, ")")) continue;
        // A name read as a node's voltage, of a column that is no voltage: `s_1_1`, `onoise_spectrum`.
        bare.clearRetainingCapacity();
        try bare.print(arena, "v({s})", .{name});
        if (asked.get(bare.items)) |row| try hits.append(arena, .{ row, at });
        // One of the sidebands of what is asked for: `v(out)_h0`.
        var from: usize = 0;
        while (std.mem.findPos(u8, name, from, "_h")) |cut| : (from = cut + 1) {
            if (asked.get(name[0..cut])) |row| try hits.append(arena, .{ row, at });
        }
    }
    std.mem.sort([2]u32, hits.items, {}, isEarlier);
    var columns: std.ArrayList(usize) = .empty;
    var is_taken: std.DynamicBitSetUnmanaged = try .initEmpty(arena, result.varnames.len);
    var is_met: std.DynamicBitSetUnmanaged = try .initEmpty(arena, saved.len);
    for (hits.items) |hit| {
        is_met.set(hit[0]);
        if (is_taken.isSet(hit[1])) continue;
        is_taken.set(hit[1]);
        try columns.append(arena, hit[1]);
    }
    for (saved, firsts) |*one, first| one.found = one.found or is_met.isSet(first);
    if (columns.items.len == 0) return result;
    const is_scale = result.npoints != 1 or !std.mem.eql(u8, result.plotname, "Operating Point");
    if (is_scale and columns.items[0] != 0) try columns.insert(arena, 0, 0);
    return naming.picked(arena, result, columns.items);
}

/// Whether hit `a`, the row that asks and the column, stands before `b`.
fn isEarlier(_: void, a: [2]u32, b: [2]u32) bool {
    return if (a[0] != b[0]) a[0] < b[0] else a[1] < b[1];
}
