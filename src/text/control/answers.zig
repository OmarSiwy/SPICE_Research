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
//!     - `pub const scatter_plot`: what the table of a Monte Carlo is called.
//!     - `pub fn init(evaluator: *Evaluator, arena: Allocator) Error!Answers`
//!     - `pub fn fresh(answers: *const Answers, arena: Allocator) Allocator.Error!Answers`
//!     - `pub fn settled(answers: *const Answers, arena: Allocator, known: []const Table) Allocator.Error!Answers`
//!     - `pub fn take(answers: *Answers, others: Answers) Allocator.Error!void`
//!     - `pub fn add(answers: *Answers, job: *const Job, report: *const run.Report) Allocator.Error!void`
//!     - `pub fn gather(answers: *Answers, pass: passes.Pass, cards: []const core.Measure) Allocator.Error!void`
//!     - `pub fn read(answers: *const Answers, cards: []const core.Measure, into: []f64) Allocator.Error!void`
//!     - `pub fn clear(answers: *Answers) void`, `pub fn release(answers: *const Answers, report: *const run.Report) void`
//!     - `pub fn rowsRead(answers: *const Answers, arena: Allocator, cards: []const core.Measure, values: []const f64, of: []const []const u32, into: ?[][]const u32) Allocator.Error!bool`
//!     - `pub fn give(answers: *const Answers, taken: *passes.Taken) Allocator.Error!void`
//!     - `pub fn addSpread(answers: *Answers, pass: passes.Pass, control: u32, measured: []const core.Measure, result: Result) Allocator.Error!void`
//!     - `pub fn addSpectra(answers: *Answers, files: *const Files, notes: *Notes, card: *const spectra.Card) Allocator.Error!void`
//!     - `pub fn addMoments(answers: *Answers, card: *const moments.Card) Allocator.Error!void`
//!     - `pub fn finish(answers: *Answers, evaluator: *Evaluator) Error![]core.Result`
//!     - `pub fn networks(answers: *const Answers, arena: Allocator, results: []const Result) Allocator.Error![]const ports.Network`
//!     - `pub fn measures(answers: *const Answers, arena: Allocator) Allocator.Error![]const []const core.Measure`
//!     - `pub fn wholes(answers: *const Answers, arena: Allocator) Allocator.Error![]const Result`
//!     - `pub fn statuses(answers: *const Answers, arena: Allocator) Allocator.Error![]const Status`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const measure = @import("measure.zig");
const output = @import("output");
const run = @import("run");
const outlines = @import("reader").outline;
const passes = @import("reader").passes;
const periodic = @import("periodic.zig");
const shown = @import("shown.zig").shown;
const Evaluator = @import("reader").expression.Evaluator;
const Files = @import("reader").files.Files;
const Job = @import("root.zig").Job;
const Built = @import("netlist").place.Built;
const Notes = @import("reader").notes.Notes;
const spectra = @import("spectra.zig");
const moments = @import("moments.zig");
const plots = @import("plots.zig");
const savings = @import("saved.zig");
const session = @import("session.zig");
const ports = @import("netlist").ports;
const Result = core.Result;
const Error = Notes.Error;

/// The results of a deck's passes so far. Everything it holds lives in `arena`.
pub const Answers = struct {
    arena: Allocator,
    rows: std.ArrayList(Row) = .empty,
    /// Why the engine did not run the first query it refused.
    refusal: ?run.Refusal = null,
    /// What became of the circuit's elements in the first run that had equal ones once.
    folded: ?run.Sizes = null,
    /// What the `.save` cards name, and whether that is beside all the rest.
    saved: []savings.Saved,
    all: bool,
    /// Per `.step` of a Monte Carlo its table.
    tables: std.ArrayList(Table) = .empty,
    /// The disk that the runs' points may lie on, as the last of them had it.
    spool: ?*core.Spool = null,

    /// What the table of a Monte Carlo is called.
    pub const scatter_plot = "Monte Carlo";

    /// No answers yet, but what the deck saves of them. `arena` keeps all that comes.
    pub fn init(evaluator: *Evaluator, arena: Allocator) Error!Answers {
        const saved, const all = try savings.read(evaluator, arena);
        return .{ .arena = arena, .saved = saved, .all = all };
    }

    /// No answers yet, to the same questions, in `arena`: for a run beside others.
    pub fn fresh(answers: *const Answers, arena: Allocator) Allocator.Error!Answers {
        return .{ .arena = arena, .saved = try arena.dupe(savings.Saved, answers.saved), .all = answers.all };
    }

    /// A copy of what these hold in `arena`. A table that `known` has already keeps no names of its own.
    pub fn settled(answers: *const Answers, arena: Allocator, known: []const Table) Allocator.Error!Answers {
        var copy = answers.*;
        copy.arena = arena;
        copy.saved = try arena.dupe(savings.Saved, answers.saved);
        copy.rows = .empty;
        for (answers.rows.items) |row| {
            var own = row;
            own.label = try arena.dupe(u8, row.label);
            own.gathered = .empty;
            if (row.gathered.items.len != 0) try own.gathered.appendSlice(arena, row.gathered.items);
            own.result = try core.Spool.keep(answers.spool, arena, row.result);
            own.result.plotname = try arena.dupe(u8, row.result.plotname);
            own.result.varnames = try namesIn(arena, row.result.varnames);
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

    /// Puts `others`, what the passes after these came to, behind them: other steps, or more points of this one's sweeps. They live in the same arena.
    pub fn take(answers: *Answers, others: Answers) Allocator.Error!void {
        const arena = answers.arena;
        answers.refusal = answers.refusal orelse others.refusal;
        answers.folded = answers.folded orelse others.folded;
        for (others.rows.items) |row| if (!try answers.extend(row)) try answers.rows.append(arena, row);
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
        answers.spool = job.session.spool;
        for (report.refusals) |refusal| answers.refusal = answers.refusal orelse refusal;
        answers.folded = answers.folded orelse report.folded;
        for (report.results, report.statuses, job.asks, 0..) |result, status, ask, query| {
            // The runs of one card's ports follow each other, and the last has them all behind it.
            if (ask.ports.len > 0 and query + 1 < job.asks.len and job.asks[query + 1].control == ask.control) continue;
            const is_noise = std.mem.eql(u8, result.plotname, noise_plot);
            var named = try shown(arena, &job.built.names, if (is_noise) try plots.withShares(arena, result) else result, ask.parts);
            const sums = if (is_noise) sums: {
                named, const sums = try plots.totals(arena, named);
                break :sums sums;
            } else null;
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
            if (ask.solves) named = try savings.withInside(arena, answers.saved, job.built, result, named);
            if (named.is_complex and ask.phase != 0) plots.turn(named, ask.phase);
            // The sources of one small signal about a period follow each other.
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
            if (ask.from > 0) row.result = plots.printed(named, ask.from);
            try answers.rows.append(arena, row);
            if (ask.oscillates and status == .complete) try answers.rows.append(arena, .{ .step = row.step, .control = row.control, .label = row.label, .status = status, .result = try periodic.oscillation(arena, result) });
            if (sums) |whole| try answers.rows.append(arena, .{ .step = row.step, .control = row.control, .label = row.label, .status = status, .result = whole });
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
                var result = row.whole();
                if (is_whole) if (std.mem.eql(u8, result.plotname, "Operating Point")) {
                    result = try savings.kept(arena, result, answers.saved, answers.all);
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
                } else if (std.mem.eql(u8, result.plotname, plots.totals_plot)) for (cards) |card| {
                    goes = goes or card.analysis == .noise;
                };
            }
            if (goes) {
                row.giveBack();
                continue;
            }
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

    /// Forgets the results, and gives the disk back that they lie on.
    pub fn clear(answers: *Answers) void {
        for (answers.rows.items) |*row| row.giveBack();
        answers.rows.clearRetainingCapacity();
    }

    /// Gives the disk back that points of `report` lie on which these results, added from it, did not take over as they lie.
    pub fn release(answers: *const Answers, report: *const run.Report) void {
        for (report.results) |result| if (result.spool) |spool| {
            const first, const last = .{ @intFromPtr(result.data.ptr), @intFromPtr(result.data.ptr) + @sizeOf(f64) * result.data.len };
            for (answers.rows.items) |row| {
                if (@intFromPtr(row.result.data.ptr) >= first and @intFromPtr(row.result.data.ptr) < last) break;
            } else spool.giveBack(result.data);
        };
    }

    /// What `cards` measure of these results `into` a value a card: not a number for one that finds nothing, or whose
    /// analysis did not come to its end.
    pub fn read(answers: *const Answers, cards: []const core.Measure, into: []f64) Allocator.Error!void {
        const values = try answers.arena.alloc(f64, cards.len);
        for (answers.rows.items) |*row| if (row.status == .complete) if (measure.analysisOf(row.result)) |analysis| {
            output.measureValues(cards, analysis, row.whole(), values);
            for (cards, values, into) |card, value, *there| if (card.analysis == analysis) {
                there.* = value;
            };
        };
    }

    /// Whether what `cards` measured, `values`, was read at rows of its sweeps that stand side by side in the whole ones, of which `of` says per
    /// card of the deck which were solved, none for all; and in `into`, where it is asked, which rows of each a point a little beside this one
    /// needs, none for all of them, in `arena`.
    pub fn rowsRead(answers: *const Answers, arena: Allocator, cards: []const core.Measure, values: []const f64, of: []const []const u32, into: ?[][]const u32) Allocator.Error!bool {
        var stands = true;
        for (answers.rows.items) |*row| {
            const analysis = measure.analysisOf(row.result) orelse continue;
            if (analysis != .ac and analysis != .noise) continue;
            const result = row.whole();
            const is_read = try arena.alloc(bool, result.npoints);
            @memset(is_read, false);
            const solved = if (of.len > 0) of[row.control] else &.{};
            const is_told = row.status == .complete and output.measureRows(cards, analysis, result, values, solved, is_read);
            stands = stands and (is_told or solved.len == 0);
            const needed = &(into orelse continue)[row.control];
            var rows: std.ArrayList(u32) = .empty;
            if (is_told) for (is_read, 0..) |is, at| if (is) try rows.append(arena, @intCast(at));
            needed.* = rows.items;
        }
        return stands;
    }

    /// What these hold of the outputs that a circuit of a spread is asked for; nothing where one of them is not there whole.
    pub fn give(answers: *const Answers, taken: *passes.Taken) Allocator.Error!void {
        const values = try taken.arena.alloc([]const f64, taken.outputs.len);
        for (values, taken.outputs) |*into, asked| {
            const row = for (answers.rows.items) |*row| {
                if (if (asked.control) |control| row.control == control else std.mem.eql(u8, row.result.plotname, "Operating Point")) break row;
            } else return;
            const result = row.whole();
            if (row.status != .complete or result.npoints == 0) return;
            const stride = result.varnames.len * plots.width(result);
            const told = try taken.arena.alloc(f64, if (asked.control == null) 1 else 3 * result.npoints);
            @memset(told, 0);
            if (asked.control != null) for (0..result.npoints) |k| {
                told[3 * k] = result.data[k * stride];
            };
            for (asked.columns, [_]f64{ 1, -1 }) |name, sign| if (name.len > 0) {
                const at = for (result.varnames, 0..) |known, at| {
                    if (std.mem.eql(u8, known, name)) break at;
                } else return;
                if (asked.control == null) told[0] += sign * result.data[at] else for (0..result.npoints) |k| for (0..2) |part| {
                    told[3 * k + 1 + part] += sign * result.data[k * stride + 2 * at + part];
                };
            };
            into.* = told;
            if (!taken.has_nodes or asked.control != null or taken.nodes.len > 0) continue;
            var names: std.ArrayList([]const u8) = .empty;
            var nodes: std.ArrayList(f64) = .empty;
            for (result.varnames, result.data) |name, volts| if (name[0] == 'v') {
                try names.append(taken.arena, name);
                try nodes.append(taken.arena, volts);
            };
            taken.nodes, taken.names = .{ nodes.items, try namesIn(taken.arena, names.items) };
        }
        for (values) |value| for (value) |one| if (!std.math.isFinite(one)) return;
        taken.values = values;
    }

    /// Puts `result` among them, which the card in row `control` has of the spread of `pass`; the deck measures `measured` of it.
    pub fn addSpread(answers: *Answers, pass: passes.Pass, control: u32, measured: []const core.Measure, result: Result) Allocator.Error!void {
        try answers.rows.append(answers.arena, .{ .step = pass.step, .control = control, .label = pass.label, .status = .complete, .is_table = true, .result = result, .measures = measured });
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

    /// The states of its transient that `card` asks for, a plot a moment. A run that broke off has none, and says so itself.
    pub fn addMoments(answers: *Answers, card: *const moments.Card) Allocator.Error!void {
        for (0..answers.rows.items.len) |at| {
            var row = answers.rows.items[at];
            if (row.control != card.over or row.status != .complete) continue;
            const label = row.label;
            row.control = card.control;
            for (card.times) |time| {
                row.result = try moments.at(answers.arena, answers.rows.items[at].result, time) orelse continue;
                row.label = try std.mem.concat(answers.arena, u8, &.{ label, if (label.len == 0) "" else ", ", try moments.nameOf(answers.arena, time) });
                try answers.rows.append(answers.arena, row);
            }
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
            into.* = row.whole();
            if (!row.is_table) into.* = try savings.kept(arena, into.*, answers.saved, answers.all);
            if (row.label.len != 0) into.plotname = try arena.print("{s} ({s})", .{ into.plotname, row.label });
        }
        if (results.len != 0) try savings.sayMissing(evaluator, arena, answers.saved);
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

    /// The plots `finish` returns, in their order, with every column that was run: what is measured need not be saved.
    pub fn wholes(answers: *const Answers, arena: Allocator) Allocator.Error![]const Result {
        const list = try arena.alloc(Result, answers.rows.items.len);
        for (list, answers.rows.items) |*into, *row| into.* = row.whole();
        return list;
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
        row.is_swept = true;
        try row.gathered.appendSlice(arena, row.result.data);
        if (!try answers.extend(row)) try answers.rows.append(arena, row);
    }

    /// Puts the points of `row`, a sweep's of several passes, behind those there are of it; false where there are none, or it is no such sweep.
    fn extend(answers: *Answers, row: Row) Allocator.Error!bool {
        if (!row.is_swept) return false;
        var at = answers.rows.items.len;
        // The rows of its step are the last ones.
        while (at > 0 and answers.rows.items[at - 1].step == row.step) {
            at -= 1;
            const known = &answers.rows.items[at];
            if (known.control != row.control) continue;
            try known.gathered.appendSlice(answers.arena, row.gathered.items);
            if (row.status != .complete) known.status = row.status;
            return true;
        }
        return false;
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
    /// Whether it is of a sweep of several passes, whose points are `gathered` in place of the result's own.
    is_swept: bool = false,
    gathered: std.ArrayList(f64) = .empty,
    /// A Monte Carlo's, which holds what is saved already.
    is_table: bool = false,
    /// An `.sp`'s: its ports' impedances.
    ohms: []const f64 = &.{},
    /// What the deck measures, by the values of this step or run.
    measures: []const core.Measure = &.{},

    /// Its result, a sweep of several passes with the points of all.
    fn whole(row: *const Row) Result {
        var result = row.result;
        if (row.gathered.items.len != 0) result.data = row.gathered.items;
        result.npoints = if (result.varnames.len == 0) 0 else result.data.len / (result.varnames.len * plots.width(result));
        return result;
    }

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

    fn giveBack(row: *const Row) void {
        if (row.result.spool) |spool| spool.giveBack(row.result.data);
    }

    fn before(_: void, a: Row, b: Row) bool {
        return if (a.step != b.step) a.step < b.step else a.control < b.control;
    }
};

// ---- private ----

fn namesIn(arena: Allocator, names: []const []const u8) Allocator.Error![]const []const u8 {
    const own = try arena.alloc([]const u8, names.len);
    for (own, names) |*into, name| into.* = try arena.dupe(u8, name);
    return own;
}
