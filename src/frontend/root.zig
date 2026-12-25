//! A netlist in, a circuit of the core and the session its analysis cards
//! ask for out: a front end like any other. It uses the core's public
//! modules alone, nothing of the core knows it, and it has done its work
//! before the first iteration, so a circuit read here runs as one built by
//! hand does. Another front end takes its place by building a `Circuit` and
//! a `run.Session` its own way (docs/EXTENDING.md, "A front end").
//! The language is ngspice's as ESpice reads it. What the engine cannot run
//! is refused with its file and line, never left out in silence.
//!
//! In stages, each a file: the text to words and cards by bit masks
//! (`index`), the dot cards to a structure (`walk`), a body's elements to
//! columns (`template`), bodies and parameters to values (`elaborate`), the
//! devices' cards on the pool (`cards`), everything into the core's builder
//! (`place`), the options and the analysis cards to a session (`options`,
//! `session`).
//! Cites: docs/FRONTEND.md; ESpice `docs/using/reference.md`, `dialects.md`.
//!
//! Contents:
//! - `pub const Notes`, `pub const Note`, `pub const Code`: what is said to the user.
//! - `pub const Pass`: one run of a deck.
//! - `pub const Answers`: the results of a deck's passes as its writer knows them.
//! - `pub const hidden`: opens the names of nodes the deck does not have.
//! - `pub const Error`
//! - `pub const Deck = struct`: a netlist read.
//!     - `pub fn deinit(deck: *Deck) void`
//!     - `pub fn title(deck: *const Deck) []const u8`
//!     - `pub fn passes(deck: *Deck, arena: Allocator, notes: *Notes) Error![]const Pass`
//!     - `pub fn measures(deck: *Deck, arena: Allocator, notes: *Notes) Error![]const core.Measure`
//!     - `pub fn build(deck: *Deck, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, pass: Pass) Error!Job`
//!     - `pub fn simulate(deck: *Deck, memory: *run.Memory, arena: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, setup: anytype) (Error || run.Error)!Simulated`
//! - `pub const Simulated = struct`: a deck's answers.
//!     - `pub fn printMeasures(simulated: *const Simulated, writer: *std.Io.Writer, cards: []const core.Measure) std.Io.Writer.Error!void`
//!     - `pub fn printSpreads(simulated: *const Simulated, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//!     - `pub fn write(simulated: *const Simulated, gpa: Allocator, io: std.Io, destination: output.Selection) output.Session.Error!void`
//! - `pub const Spread = struct`: how a column of a Monte Carlo is spread.
//!     - `pub fn of(table: core.Result, column: usize) Spread`
//! - `pub const Job = struct`: a circuit to run and what to ask of it.
//!     - `pub fn deinit(job: *Job) void`
//! - `pub fn read(gpa: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, path: []const u8) (Error || Files.Error)!Deck`
//! - `pub fn readText(gpa: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, path: []const u8, text: []const u8) Error!Deck`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const output = @import("output");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");
const Dice = @import("dice.zig").Dice;
const elaborate = @import("elaborate.zig");
const expression = @import("expression.zig");
const measure = @import("measure.zig");
const options = @import("options.zig");
const outlines = @import("outline.zig");
const passes_module = @import("passes.zig");
const periodic = @import("periodic.zig");
const place = @import("place.zig");
const session = @import("session.zig");
const starts = @import("starts.zig");
const walk = @import("walk.zig").walk;
const Files = @import("files.zig").Files;
const Template = @import("template.zig").Template;
pub const Notes = @import("notes.zig").Notes;
pub const Note = @import("notes.zig").Note;
pub const Code = @import("notes.zig").Code;
pub const Answers = @import("answers.zig").Answers;
pub const hidden = place.hidden;

pub const Pass = passes_module.Pass;

/// `Refused`, and the notes say why; or no memory.
pub const Error = Notes.Error;

/// A netlist read: its text, its words and its structure. Building it reads
/// what the analyses use of it.
pub const Deck = struct {
    /// Of `gpa`; every table and text of the deck lives here.
    arena: std.heap.ArenaAllocator,
    outline: *outlines.Outline,
    /// Per body its elements, once it was called.
    templates: []?*const Template,

    /// Frees the deck. A job built from it lives on.
    pub fn deinit(deck: *Deck) void {
        deck.arena.deinit();
        deck.* = undefined;
    }

    /// The first line of the netlist.
    pub fn title(deck: *const Deck) []const u8 {
        return deck.outline.title;
    }

    /// The runs the deck's cards ask for: one, or more where a `.step` or a
    /// sweep of more than one source asks for the circuit anew. In `arena`.
    pub fn passes(deck: *Deck, arena: Allocator, notes: *Notes) Error![]const Pass {
        var frame: expression.Frame = try .init(arena, deck.outline, 0, null, .unread);
        var evaluator: expression.Evaluator = .{ .outline = deck.outline, .notes = notes, .arena = arena, .frame = &frame };
        try session.asksAny(&evaluator);
        return passes_module.list(&evaluator);
    }

    /// The deck's `.meas` cards, for `output.printMeasures`. In `arena`.
    pub fn measures(deck: *Deck, arena: Allocator, notes: *Notes) Error![]const core.Measure {
        var frame: expression.Frame = try .init(arena, deck.outline, 0, null, .unread);
        var evaluator: expression.Evaluator = .{ .outline = deck.outline, .notes = notes, .arena = arena, .frame = &frame };
        const cards = try measure.list(&evaluator, arena);
        try notes.settled();
        return cards;
    }

    /// The circuit of one pass of the deck and the session of its analysis
    /// cards. The caller owns the job, which `gpa` holds, and must `deinit`
    /// it; `gpa` is asked by every worker of `pool` at once. The job borrows
    /// `machine`.
    pub fn build(deck: *Deck, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, pass: Pass) Error!Job {
        // What only the way there needs goes when it is over.
        var way: std.heap.ArenaAllocator = .init(gpa);
        defer way.deinit();
        var kept: std.heap.ArenaAllocator = .init(gpa);
        errdefer kept.deinit();
        var frame: expression.Frame = try .init(way.allocator(), deck.outline, 0, null, .unread);
        for (pass.overrides) |override| if (override.target == .parameter) {
            const row = deck.outline.scopes.items[0].parameters.getIndex(override.name).?;
            frame.values[row] = override.value;
            frame.states[row] = .known;
        };
        var dice: Dice = .{ .draw = pass.draw orelse .{ .run = 0 } };
        var elaborator: elaborate.Elaborator = .{
            .arena = way.allocator(),
            .kept = kept.allocator(),
            .deck = deck.arena.allocator(),
            .gpa = gpa,
            .pool = pool,
            .outline = deck.outline,
            .templates = deck.templates,
            .evaluator = .{ .outline = deck.outline, .notes = notes, .arena = way.allocator(), .frame = &frame, .dice = if (pass.draw != null) &dice else null },
            .settings = .{},
            .cards = .{ .arena = way.allocator() },
        };
        var asked = try options.read(&elaborator.evaluator);
        for (pass.overrides) |override| if (override.target == .temperature) {
            asked.settings.temperature = override.value;
        };
        if (!(asked.settings.temperature > elaborate.absolute_zero)) return notes.refuse(&deck.outline.files, .value, deck.outline.scopes.items[0].place, "a temperature of {d} degrees Celsius", .{asked.settings.temperature});
        asked.settings.overrides = pass.overrides;
        asked.settings.rests = asked.settings.rests and pass.part != .moving;
        // A pass without a transient has its sources at rest.
        if (pass.part == .resting or pass.control != outlines.none) asked.settings.clock = null;
        elaborator.settings = asked.settings;
        elaborator.cards.noise = asked.settings.noise;
        elaborator.evaluator.temperature = asked.settings.temperature;
        try elaborator.run();
        defer elaborator.cards.release(gpa);
        try elaborator.cards.prepare(gpa, pool, &elaborator.evaluator);

        const built = try kept.allocator().create(place.Built);
        built.* = try place.build(gpa, &elaborator);
        errdefer built.circuit.deinit();
        elaborator.evaluator.arena = kept.allocator();
        var asks, const cards, const initial = try session.session(&elaborator.evaluator, &asked, built, machine, pass);
        asks.title = try kept.allocator().dupe(u8, asks.title);
        return .{ .arena = kept, .built = built, .session = asks, .asks = cards, .initial = initial, .pass = pass, .drawn = dice.count };
    }

    /// Runs every pass of the deck one after the other and returns its plots
    /// as its writer knows them, in `arena`: the whole way from a deck to its
    /// answers for a caller that has nothing to add between. One that asks
    /// `advise` first builds the pass itself. `setup` is given every job
    /// before it runs, to pin or change its session; `memory` keeps its blocks
    /// from run to run.
    pub fn simulate(deck: *Deck, memory: *run.Memory, arena: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, setup: anytype) (Error || run.Error)!Simulated {
        const gpa = memory.allocator();
        var frame: expression.Frame = try .init(arena, deck.outline, 0, null, .unread);
        var evaluator: expression.Evaluator = .{ .outline = deck.outline, .notes = notes, .arena = arena, .frame = &frame };
        var answers: Answers = try .init(&evaluator, arena);
        const all = try deck.passes(arena, notes);
        const measured: []const core.Measure = if (all[0].draw != null) try deck.measures(arena, notes) else &.{};
        var drawn: u64 = 0;
        for (all, 0..) |whole, row| {
            var part = whole.part;
            while (true) {
                var pass = whole;
                pass.part = part;
                var job = try deck.build(gpa, pool, notes, machine, pass);
                defer job.deinit();
                drawn += job.drawn;
                if (part == .all and job.built.parted) {
                    part = .resting;
                    continue;
                }
                if (job.session.queries.len != 0) {
                    // How a card's periods are found is the card's to say.
                    const steady = job.session.overrides.steady;
                    setup.prepare(&job.session);
                    job.session.overrides.steady = steady;
                    if (try periodic.findStarts(gpa, job.arena.allocator(), io, pool, &job.session, job.initial)) |still| {
                        const card = deck.outline.controls.items[job.asks[still].control].card;
                        return notes.refuse(&deck.outline.files, .value, card, "the node this card names does not swing: let go from rest it stays there, or it takes far longer than the frequency given says", .{});
                    }
                    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), @intCast(job.session.queries.len * run.rows_per_query));
                    defer ledger.deinit(gpa);
                    // The report's own tables go with the pass: `add` copies what stays.
                    var passing: std.heap.ArenaAllocator = .init(gpa);
                    defer passing.deinit();
                    if (pass.step == 0) try saySilent(deck, notes, &job, try run.omittedNoise(passing.allocator(), job.session));
                    const report = try run.run(gpa, passing.allocator(), io, pool, &ledger, job.session);
                    try sayHeld(deck, notes, &job, &report);
                    try answers.add(&job, &report);
                    try sayLoop(deck, notes, &job, &report);
                    if (report.adrift.len != 0) try sayAdrift(deck, notes, &job, report.adrift);
                    if (report.undecided.cells > 0) try sayUndecided(deck, notes, &job, report.undecided.cells, report.undecided.node);
                }
                if (part != .resting) break;
                part = .moving;
            }
            memory.settle();
            if (whole.draw != null and (row + 1 == all.len or all[row + 1].step != whole.step)) try answers.gather(whole, measured);
        }
        if (all[0].draw) |draw| if (drawn == 0 and draw.sigma == 0) {
            try notes.warn(&deck.outline.files, .unsettled, deck.outline.controls.items[all[0].scatter].card, "nothing is drawn in this deck, and every run is the same: a kit has a switch for it ('.param mc_mm_switch=1', 'sw_stat_mismatch=1')", .{});
        };
        const results = try answers.finish(&evaluator);
        return .{ .title = try arena.dupe(u8, deck.title()), .results = results, .statuses = try answers.statuses(arena), .refusal = answers.refusal };
    }
};

/// The answers of a deck: its plots, and per plot how its run ended.
pub const Simulated = struct {
    title: []const u8,
    results: []core.Result,
    statuses: []const @typeInfo(@FieldType(run.Report, "statuses")).pointer.child,
    /// Why the engine did not run the first analysis it refused; `advise.printRefusal` says it in words.
    refusal: ?run.Refusal,

    /// Prints what `cards` measure of each plot, as ngspice prints it.
    pub fn printMeasures(simulated: *const Simulated, writer: *std.Io.Writer, cards: []const core.Measure) std.Io.Writer.Error!void {
        for (simulated.results) |result| {
            const analysis = measure.analysisOf(result) orelse continue;
            for (cards) |card| if (card.analysis == analysis) break else {} else continue;
            if (std.mem.findScalar(u8, result.plotname, '(')) |at| try writer.print("{s}\n", .{result.plotname[at..]});
            try output.printMeasures(writer, writer, cards, analysis, result, null, null);
        }
    }

    /// Prints how each column of a Monte Carlo is spread: its mean, its sigma, and its ends with the runs that gave them.
    pub fn printSpreads(simulated: *const Simulated, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (simulated.results) |table| {
            if (!std.mem.startsWith(u8, table.plotname, Answers.scatter_plot)) continue;
            try writer.print("\n{s}: {d} runs\n  {s:<24} {s:<14} {s:<14} {s:<22} {s}\n", .{ table.plotname, table.npoints, "", "mean", "sigma", "least (run)", "greatest (run)" });
            for (table.varnames[1..], 1..) |name, column| {
                const told: Spread = .of(table, column);
                var ends: [2][32]u8 = undefined;
                const least = std.fmt.bufPrint(&ends[0], "{e:.6} ({d})", .{ told.least, told.least_run }) catch unreachable;
                const greatest = std.fmt.bufPrint(&ends[1], "{e:.6} ({d})", .{ told.greatest, told.greatest_run }) catch unreachable;
                try writer.print("  {s:<24} {e:<14.6} {e:<14.6} {s:<22} {s}\n", .{ name, told.mean, told.sigma, least, greatest });
            }
        }
    }

    /// Writes every plot to `destination`, in order.
    pub fn write(simulated: *const Simulated, gpa: Allocator, io: std.Io, destination: output.Selection) output.Session.Error!void {
        var writer: output.Session = try .init(gpa, destination);
        defer writer.deinit();
        for (simulated.results) |result| try writer.publish(io, .{ .title = simulated.title, .result = result });
        try writer.finish(io);
    }
};

/// How a column of a Monte Carlo's table is spread.
pub const Spread = struct {
    mean: f64,
    /// Of the sample: over one run less than there are. Not a number for a single run.
    sigma: f64,
    least: f64,
    greatest: f64,
    least_run: u32,
    greatest_run: u32,

    /// Of `column` of `table`, whose first is the run.
    pub fn of(table: core.Result, column: usize) Spread {
        const stride = table.varnames.len;
        var spread: Spread = .{ .mean = 0, .sigma = 0, .least = std.math.inf(f64), .greatest = -std.math.inf(f64), .least_run = 0, .greatest_run = 0 };
        // The mean and the squares about it, run by run (Welford): no sum grows large beside what is left of it.
        for (0..table.npoints) |row| {
            const value = table.data[row * stride + column];
            const which: u32 = @intFromFloat(table.data[row * stride]);
            const step = value - spread.mean;
            spread.mean += step / @as(f64, @floatFromInt(row + 1));
            spread.sigma += step * (value - spread.mean);
            if (value < spread.least) spread.least, spread.least_run = .{ value, which };
            if (value > spread.greatest) spread.greatest, spread.greatest_run = .{ value, which };
        }
        spread.sigma = @sqrt(spread.sigma / @as(f64, @floatFromInt(table.npoints -| 1)));
        return spread;
    }
};

/// A circuit and the session that asks what a pass of its deck asks, for
/// `advise.ask` and `run.run`.
pub const Job = struct {
    arena: std.heap.ArenaAllocator,
    built: *place.Built,
    /// Its options, pins and destination are the caller's to change.
    session: run.Session,
    /// Per query the card it is of.
    asks: []const session.Ask,
    /// What the deck's `.ic` cards hold.
    initial: []const session.Nodeset,
    /// How many numbers were drawn for it that may matter.
    drawn: u64,
    pass: Pass,

    /// Frees the circuit and the session's tables. No report outlives it that borrows them.
    pub fn deinit(job: *Job) void {
        job.built.circuit.deinit();
        job.arena.deinit();
        job.* = undefined;
    }
};

/// Reads the netlist at `path` and every file it includes, on `pool`. The
/// caller owns the deck and must `deinit` it. Errors: `Refused`, the notes
/// say why; the system's where `path` itself cannot be read.
pub fn read(gpa: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, path: []const u8) (Error || Files.Error)!Deck {
    var deck = try begun(gpa);
    errdefer deck.arena.deinit();
    const main = try deck.outline.files.open(deck.arena.allocator(), io, pool, path);
    try finish(&deck, io, pool, notes, main);
    return deck;
}

/// The same for a netlist in memory, known as `path`, from whose folder it
/// includes files. `text` is copied.
pub fn readText(gpa: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, path: []const u8, text: []const u8) Error!Deck {
    var deck = try begun(gpa);
    errdefer deck.arena.deinit();
    const main = try deck.outline.files.add(deck.arena.allocator(), pool, path, text);
    try finish(&deck, io, pool, notes, main);
    return deck;
}

// ---- private ----

/// A deck of no file.
fn begun(gpa: Allocator) Allocator.Error!Deck {
    var deck: Deck = .{ .arena = .init(gpa), .outline = undefined, .templates = &.{} };
    errdefer deck.arena.deinit();
    deck.outline = try deck.arena.allocator().create(outlines.Outline);
    deck.outline.* = .{};
    return deck;
}

/// Walks file `main` of `deck` and makes room for what is read of each body.
fn finish(deck: *Deck, io: std.Io, pool: *exec.Pool, notes: *Notes, main: u32) Error!void {
    try walk(deck.outline, deck.arena.allocator(), io, pool, notes, main);
    deck.templates = try deck.arena.allocator().alloc(?*const Template, deck.outline.scopes.items.len);
    @memset(deck.templates, null);
}

/// Names, per card about noise, the kinds of it that its analysis leaves out.
fn saySilent(deck: *const Deck, notes: *Notes, job: *const Job, silent: []const []const device.Omission) Allocator.Error!void {
    for (silent, job.asks) |omissions, asked| {
        if (omissions.len == 0) continue;
        const arena = notes.arena.allocator();
        var named: std.ArrayList(u8) = .empty;
        for (omissions, 0..) |one, at| {
            for (omissions[0..at]) |known| {
                if (std.mem.eql(u8, known.model, one.model) and std.mem.eql(u8, known.source, one.source)) break;
            } else try named.print(arena, "{s} {s} of {s}", .{ if (named.items.len > 0) "," else "", one.source, one.model });
        }
        try notes.warn(&deck.outline.files, .ignored, deck.outline.controls.items[asked.control].card, "this noise has no part of{s}, where a model's card gives any: the true noise is larger", .{named.items});
    }
}

/// Refuses the deck where its `.ic` has a node at volts that it cannot have.
fn sayHeld(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Error!void {
    for (report.refusals) |refusal| if (refusal) |why| if (why == .held) {
        const card = for (deck.outline.controls.items) |control| {
            if (control.kind == .initial) break control.card;
        } else unreachable; // nothing else asks for a node to be held
        const name = job.built.circuit.nodeName(.from(why.held.node.index()));
        if (std.math.isNan(why.held.stands)) return notes.refuse(&deck.outline.files, .value, card, "the .ic has v({s}) at {d:.4} V, and a controlled source gives it its volts: leave it out, or start with 'uic'", .{ name, why.held.asked });
        return notes.refuse(&deck.outline.files, .value, card, "the .ic has v({s}) at {d:.4} V, and a source, or a node of the .ic behind a coil, has it at {d:.4} V when the transient starts", .{ name, why.held.asked, why.held.stands });
    };
}

/// Names a coil that has no current of its own at rest, where an analysis of `job` failed: the likely reason, and one a
/// user can mend.
fn sayLoop(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void {
    for (report.statuses) |status| {
        if (status != .complete) break;
    } else return;
    const loop = try starts.loopOf(notes.arena.allocator(), job.built) orelse return;
    const card = deck.outline.controls.items[job.asks[0].control].card;
    if (loop.source) |source| {
        try notes.warn(&deck.outline.files, .unsettled, card, "{s} lies straight across {s}: at rest a coil is a wire, and nothing limits the current. Give it its resistance in series, or start a transient with 'uic'", .{ loop.coil, source });
    } else try notes.warn(&deck.outline.files, .unsettled, card, "{s} closes a loop of coils and sources alone: at rest a coil is a wire, and nothing says how the current divides. Give it its resistance in series, or start a transient with 'uic'", .{loop.coil});
}

/// Names the first of `nodes`, which no DC current reaches, and says what their level is worth.
fn sayAdrift(deck: *const Deck, notes: *Notes, job: *const Job, nodes: []const core.UnknownId) Allocator.Error!void {
    const arena = notes.arena.allocator();
    var named: std.ArrayList(u8) = .empty;
    for (nodes[0..@min(nodes.len, 8)]) |node| try named.print(arena, " {s}", .{job.built.circuit.nodeName(.from(node.index()))});
    if (nodes.len > 8) try named.print(arena, " and {d} more", .{nodes.len - 8});
    try notes.warn(&deck.outline.files, .unsettled, deck.outline.controls.items[job.asks[0].control].card, "no DC current reaches{s}: such a node stands where its capacitors divide the voltage when all start without charge, and an operating point fails where it has none", .{named.items});
}

/// Says that an operating point has cells between two states, and how a user chooses.
fn sayUndecided(deck: *const Deck, notes: *Notes, job: *const Job, cells: u32, node: u32) Allocator.Error!void {
    const name = if (node < job.built.circuit.nodeCount()) job.built.circuit.nodeName(.from(node)) else "inside a device";
    try notes.warn(&deck.outline.files, .unsettled, deck.outline.controls.items[job.asks[0].control].card, "cells of this operating point balanced between two states: {d} (first: {s}); a transient from here may fall either way; give a .nodeset or .ic to choose", .{ cells, name });
}

// ---- tests ----

test {
    _ = @import("index.zig");
    _ = @import("number.zig");
    _ = @import("names.zig");
    _ = @import("cursor.zig");
    _ = @import("files.zig");
    _ = @import("expression.zig");
    _ = @import("walk.zig");
    _ = @import("template.zig");
    _ = @import("source.zig");
    _ = @import("models.zig");
}
