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
//! - `pub const numbers`: the numbers that a deck draws, and how others are given in their place.
//! - `pub const Error`
//! - `pub const Within = struct`: what one pass works the deck's cards out with.
//! - `pub const Deck = struct`: a netlist read.
//!     - `pub fn deinit(deck: *Deck) void`
//!     - `pub fn title(deck: *const Deck) []const u8`
//!     - `pub fn searches(deck: *const Deck) bool`
//!     - `pub fn passes(deck: *Deck, arena: Allocator, notes: *Notes) Error![]const Pass`
//!     - `pub fn measures(deck: *Deck, arena: Allocator, notes: *Notes, pass: Pass) Error![]const core.Measure`
//!     - `pub fn under(deck: *Deck, arena: Allocator, notes: *Notes, pass: Pass) Error!Within`
//!     - `pub fn build(deck: *Deck, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, pass: Pass) Error!Job`
//!     - `pub fn buildNoting(deck: *Deck, reached: *Reached, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, pass: Pass) Error!Job`
//!     - `pub fn buildFrom(deck: *Deck, reached: *const Reached, noted: *const Job, gpa: Allocator, notes: *Notes, machine: *const plan.machine.Machine, pass: Pass) Error!?Job`
//!     - `pub fn simulate(deck: *Deck, memory: *run.Memory, arena: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, setup: anytype) (Error || run.Error)!Simulated`
//! - `pub const groupsIn`: how many of a deck's passes, steps, runs or stretches of a sweep, may go side by side.
//! - `pub const aheadIn`: what the first of a deck's passes is built in ahead of the others.
//! - `pub const checkRoom`: whether what a deck asks for has room, before it runs.
//! - `pub const Simulated = struct`: a deck's answers.
//!     - `pub fn printFits(simulated: *const Simulated, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//!     - `pub fn printCauses(simulated: *const Simulated, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//!     - `pub fn printMeasures(simulated: *const Simulated, writer: *std.Io.Writer) std.Io.Writer.Error!void`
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
const exec = @import("exec");
const output = @import("output");
const plan = @import("plan");
const run = @import("run");
pub const numbers = @import("reader").dice;
const Dice = numbers.Dice;
const elaborate = @import("netlist").elaborate;
const expression = @import("reader").expression;
const groups = @import("groups.zig");
const measure = @import("measure.zig");
const options = @import("options.zig");
const outlines = @import("reader").outline;
const passes_module = @import("reader").passes;
const place = @import("netlist").place;
const session = @import("session.zig");
const room = @import("room.zig");
const runs = @import("runs.zig");
const search = @import("search.zig");
const spreading = @import("spread.zig");
const causes_module = @import("causes.zig");
const walk = @import("reader").walk;
const Files = @import("reader").files.Files;
const Template = @import("reader").template.Template;
pub const Reached = @import("netlist").reached.Reached;
const Network = @import("netlist").ports.Network;
pub const Notes = @import("reader").notes.Notes;
pub const Note = @import("reader").notes.Note;
pub const Code = @import("reader").notes.Code;
pub const Answers = @import("answers.zig").Answers;
pub const hidden = place.hidden;
/// How many steps and runs a deck's passes are.
pub const groupsIn = groups.count;
/// What the first of a deck's passes is built in ahead of the others.
pub const aheadIn = runs.aheadIn;
/// Whether what a deck asks for has room, before it runs.
pub const checkRoom = room.check;

pub const Pass = passes_module.Pass;

/// `Refused`, and the notes say why; or no memory.
pub const Error = Notes.Error;

/// What one pass works the deck's cards out with.
pub const Within = struct { branch: Branch, evaluator: expression.Evaluator, asked: options.Asked };

/// A netlist read: its text, its words and its structure. Building it reads
/// what the analyses use of it.
pub const Deck = struct {
    /// Of `gpa`; every table and text of the deck lives here.
    arena: std.heap.ArenaAllocator,
    outline: *outlines.Outline,
    /// Per body its elements, once it was called.
    templates: *std.ArrayList(?*const Template),
    /// For the files that only a branch of an `.if` includes.
    io: std.Io,
    /// The deck as its other branches have it, those a pass took.
    others: std.ArrayList(Branch) = .empty,
    /// The first of `passes` built already, by a caller who had a question of its circuit: `simulate` runs it in place of
    /// one of its own. Built in what `aheadIn` says. Not of a deck that `searches`, whose first pass has other values once it has searched.
    ahead: ?Job = null,
    /// The workers a build may wake for `crewed` cards or more where its pool has fewer. One, but where nothing runs beside the build.
    crew: u32 = 1,
    /// From how many nodes on a transient of a deck that saves nothing by name has the columns alone that its `.four`, `.fft` and `.meas` name, where they name
    /// any. For a caller who writes no file and shows nothing else of so large a circuit; whoever reads the plots leaves it, and has every column.
    shown_from: u32 = std.math.maxInt(u32),

    /// Frees the deck. A job built from it lives on, but for the one built ahead.
    pub fn deinit(deck: *Deck) void {
        if (deck.ahead) |*job| job.deinit();
        deck.arena.deinit();
        deck.* = undefined;
    }

    /// The first line of the netlist.
    pub fn title(deck: *const Deck) []const u8 {
        return deck.outline.title;
    }

    /// Whether a card asks for a search or a spread: their runs go side by side, more of them than any machine has cores.
    pub fn searches(deck: *const Deck) bool {
        return deck.outline.has_spread or for (deck.outline.controls.items) |control| {
            if (control.kind == .optimize) break true;
        } else false;
    }

    /// The runs the deck's cards ask for: one, or more where a `.step` or a
    /// sweep of more than one source asks for the circuit anew. In `arena`.
    /// What a search moves has its guess here, and its own runs are not among them.
    pub fn passes(deck: *Deck, arena: Allocator, notes: *Notes) Error![]const Pass {
        var frame: expression.Frame = try .init(arena, deck.outline, 0, null, .unread);
        var evaluator: expression.Evaluator = .{ .outline = deck.outline, .notes = notes, .arena = arena, .frame = &frame };
        try session.asksAny(&evaluator);
        return passes_module.whole(&evaluator, deck, try passes_module.stepsOf(&evaluator, deck));
    }

    /// The deck's `.meas` cards as `pass` has them, for `output.printMeasures`. In `arena`.
    pub fn measures(deck: *Deck, arena: Allocator, notes: *Notes, pass: Pass) Error![]const core.Measure {
        var within = try deck.under(arena, notes, pass);
        const cards = try measure.list(&within.evaluator, arena);
        try notes.settled();
        return cards;
    }

    /// The deck as `pass` has it: the branches of its `.if` cards, its options, and an evaluator in which a value is the
    /// pass's. Every card is worked out with one of these, or it keeps the first step's values. In `arena`.
    pub fn under(deck: *Deck, arena: Allocator, notes: *Notes, pass: Pass) Error!Within {
        const dice = try arena.create(Dice);
        dice.* = .{ .draw = pass.draw orelse .{ .run = 0 } };
        const branch = try deck.branchOf(arena, notes, pass, dice);
        const frame = try arena.create(expression.Frame);
        frame.* = try .init(arena, branch.outline, 0, null, .unread);
        passes_module.give(frame, branch.outline, pass.overrides);
        var within: Within = .{
            .branch = branch,
            .evaluator = .{ .outline = branch.outline, .notes = notes, .arena = arena, .frame = frame, .dice = if (pass.draw != null) dice else null },
            .asked = undefined,
        };
        within.asked = try options.read(&within.evaluator);
        const settings = &within.asked.settings;
        settings.starts = settings.starts or pass.starts_given;
        for (pass.overrides) |override| if (override.target == .temperature) {
            settings.temperature = override.value;
        };
        if (!(settings.temperature > elaborate.absolute_zero)) return notes.refuse(&deck.outline.files, .value, deck.outline.scopes.items[0].place, "a temperature of {d} degrees", .{settings.temperature});
        within.evaluator.temperature = settings.temperature;
        return within;
    }

    /// The branch of the deck that `pass` takes: this deck's own, or one walked anew where a condition turns out otherwise.
    /// `dice` counts what the conditions drew.
    fn branchOf(deck: *Deck, arena: Allocator, notes: *Notes, pass: Pass, dice: *Dice) Error!Branch {
        const own: Branch = .{ .outline = deck.outline, .templates = deck.templates };
        const moves = for (pass.overrides) |override| {
            if (override.target == .parameter) break true;
        } else pass.draw != null;
        if (!moves or deck.outline.turns.items.len == 0) return own;
        // ponytail: a walk over the dot cards a pass; a look at the conditions alone if a kit with thousands of them is ever stepped.
        const there = try deck.walked(arena, notes, pass);
        dice.count += there.drawn;
        const taken = there.turns.items;
        if (std.mem.eql(bool, taken, deck.outline.turns.items)) return own;
        for (deck.others.items) |other| if (std.mem.eql(bool, taken, other.outline.turns.items)) return other;
        const kept = deck.arena.allocator();
        const outline = try deck.walked(kept, notes, pass);
        const mine, const theirs = .{ deck.outline.controls.items, outline.controls.items };
        for (0..@max(mine.len, theirs.len)) |row| {
            if (row < mine.len and row < theirs.len and mine[row].card == theirs[row].card) continue;
            const card = if (row < theirs.len) theirs[row].card else mine[row].card;
            return notes.refuse(&outline.files, .unsupported, card, "an analysis or option card in an .if that a step turns ({s}): these are the whole deck's, so put it outside, or make it two decks", .{pass.label});
        }
        const templates = try kept.create(std.ArrayList(?*const Template));
        templates.* = .empty;
        try deck.others.append(kept, .{ .outline = outline, .templates = templates });
        return deck.others.items[deck.others.items.len - 1];
    }

    /// The deck's structure as `pass` has it, in `arena`; its files are the deck's.
    fn walked(deck: *const Deck, arena: Allocator, notes: *Notes, pass: Pass) Error!*outlines.Outline {
        var pool = exec.Pool.init(arena, deck.io, 1) catch return error.OutOfMemory;
        defer pool.deinit(arena);
        const outline = try arena.create(outlines.Outline);
        outline.* = .{ .files = try deck.outline.files.copied(arena) };
        try walk.walkWithin(outline, arena, deck.io, &pool, notes, deck.outline.scopes.items[0].place.file, pass);
        return outline;
    }

    /// The circuit of one pass of the deck and the session of its analysis
    /// cards. The caller owns the job, which `gpa` holds, and must `deinit`
    /// it; `gpa` is asked by every worker of `pool` at once. The job borrows
    /// `machine`.
    pub fn build(deck: *Deck, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, pass: Pass) Error!Job {
        // What only the way there needs goes when it is over.
        var way: std.heap.ArenaAllocator = .init(gpa);
        defer way.deinit();
        return deck.buildIn(&way, null, gpa, pool, notes, machine, pass);
    }

    /// `build`, and in `reached`, whose arena has the way there, which values of it another run of the deck may change.
    pub fn buildNoting(deck: *Deck, reached: *Reached, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, pass: Pass) Error!Job {
        return deck.buildIn(&reached.noted.arena, reached, gpa, pool, notes, machine, pass);
    }

    fn buildIn(deck: *Deck, way: *std.heap.ArenaAllocator, reached: ?*Reached, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, pass: Pass) Error!Job {
        var kept: std.heap.ArenaAllocator = .init(gpa);
        errdefer kept.deinit();
        const within = try deck.under(way.allocator(), notes, pass);
        var asked = within.asked;
        var elaborator: elaborate.Elaborator = .{
            .arena = way.allocator(),
            .kept = kept.allocator(),
            .deck = deck.arena.allocator(),
            .gpa = gpa,
            .pool = pool,
            .outline = within.branch.outline,
            .io = deck.io,
            .templates = within.branch.templates,
            .evaluator = within.evaluator,
            .settings = .{},
            .cards = .{ .arena = way.allocator() },
        };
        if (reached != null) {
            // What the options asked for is worked out again, for it did not say whether it moves.
            const frame = elaborator.evaluator.frame;
            try frame.note(way.allocator());
            @memset(frame.states, .unread);
            passes_module.give(frame, within.branch.outline, pass.overrides);
            elaborator.evaluator.reached = &reached.?.noted;
        }
        asked.settings.overrides = pass.overrides;
        asked.settings.rests = asked.settings.rests and pass.part != .moving;
        // A pass without a transient has its sources at rest.
        if (pass.part == .resting or pass.control != outlines.none) asked.settings.clock = null;
        elaborator.settings = asked.settings;
        elaborator.cards.noise = asked.settings.noise;
        elaborator.cards.gmin, elaborator.cards.nominal = .{ asked.settings.gmin, asked.settings.nominal };
        try elaborator.run();
        defer elaborator.cards.release(gpa);
        const waking = if (elaborator.cards.rows.items.len >= crewed and pool.workerCount() < deck.crew) deck.crew else 0;
        var crew: ?exec.Pool = if (waking > 0) exec.Pool.init(gpa, deck.io, waking) catch null else null;
        defer if (crew) |*woken| woken.deinit(gpa);
        try elaborator.cards.prepare(gpa, if (crew) |*woken| woken else pool, &elaborator.evaluator);

        const built = try kept.allocator().create(place.Built);
        built.* = try place.build(gpa, &elaborator);
        errdefer built.circuit.deinit();
        if (reached) |noted| {
            noted.settings = asked.settings;
            // Another branch of the deck has its own tables.
            noted.is_whole = noted.is_whole and elaborator.outline == deck.outline;
            try noted.settle(&elaborator, &built.circuit, built.card_parts);
        }
        elaborator.evaluator.reached = null;
        elaborator.evaluator.arena = kept.allocator();
        var asks, const cards, const initial = try session.session(&elaborator.evaluator, &asked, built, machine, pass, deck.shown_from);
        asks.title = try kept.allocator().dupe(u8, asks.title);
        return .{ .arena = kept, .built = built, .session = asks, .asks = cards, .initial = initial, .pass = pass, .drawn = if (within.evaluator.dice) |dice| dice.count else 0 };
    }

    /// The job of `pass`, made of `noted`, for which `reached` was noted: of a run of the same deck with other numbers. Null
    /// where it has to be built whole: another branch of the deck, other options, a value that does not fit the circuit. It
    /// borrows `noted`; else as `build`.
    pub fn buildFrom(deck: *Deck, reached: *const Reached, noted: *const Job, gpa: Allocator, notes: *Notes, machine: *const plan.machine.Machine, pass: Pass) Error!?Job {
        if (!reached.is_whole or pass.part != noted.pass.part) return null;
        var kept: std.heap.ArenaAllocator = .init(gpa);
        errdefer kept.deinit();
        const arena = kept.allocator();
        var within = try deck.under(arena, notes, pass);
        var asked = within.asked;
        asked.settings.overrides = pass.overrides;
        asked.settings.rests = asked.settings.rests and pass.part != .moving;
        if (pass.part == .resting or pass.control != outlines.none) asked.settings.clock = null;
        const built = try arena.create(place.Built);
        const made = if (within.branch.outline == deck.outline and reached.isUnder(asked.settings)) try reached.builtOf(arena, &within.evaluator, noted.built) else null;
        built.* = made orelse {
            kept.deinit();
            return null;
        };
        var asks, const cards, const initial = try session.session(&within.evaluator, &asked, built, machine, pass, deck.shown_from);
        asks.title = try arena.dupe(u8, asks.title);
        return .{ .arena = kept, .built = built, .session = asks, .asks = cards, .initial = initial, .pass = pass, .drawn = if (within.evaluator.dice) |dice| dice.count else 0 };
    }

    /// Runs every pass of the deck and returns its plots as its writer knows
    /// them, in `arena`: the whole way from a deck to its answers for a caller
    /// that has nothing to add between. One that asks `advise` first builds
    /// the pass itself. The steps of a `.step` and the runs of an `.mc` go side
    /// by side (`runs.zig`), with the same bytes at any number of workers.
    /// `setup` is given every job before it runs, to pin or change its session, by several workers at once; where it has a
    /// field `alone`, no run is given more workers than that, and the others are for runs beside it; so are
    /// `arena` and the system behind `memory` asked. `memory` keeps its blocks from run to run.
    pub fn simulate(deck: *Deck, memory: *run.Memory, arena: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine, setup: anytype) (Error || run.Error)!Simulated {
        var frame: expression.Frame = try .init(arena, deck.outline, 0, null, .unread);
        var evaluator: expression.Evaluator = .{ .outline = deck.outline, .notes = notes, .arena = arena, .frame = &frame };
        var answers: Answers = try .init(&evaluator, arena);
        const setting: runs.Setting = .{ .memory = memory, .arena = arena, .io = io, .pool = pool, .machine = machine };
        try session.asksAny(&evaluator);
        const steps = try passes_module.stepsOf(&evaluator, deck);
        const fits = try search.fitted(deck, setting, notes, setup, steps, &answers);
        const all = try passes_module.whole(&evaluator, deck, steps);
        const told = try runs.all(deck, setting, notes, setup, all, &answers);
        if (all[0].scatter != outlines.none and told.drawn == 0 and all[0].draw.?.sigma == 0) {
            try notes.warn(&deck.outline.files, .unsettled, deck.outline.controls.items[all[0].scatter].card, "nothing is drawn in this deck, and every run is the same: a kit has a switch for it ('.param mc_mm_switch=1', 'sw_stat_mismatch=1')", .{});
        }
        const causes = try spreading.all(deck, setting, notes, setup, steps, all, &answers);
        const results = try answers.finish(&evaluator);
        return .{ .title = try arena.dupe(u8, deck.title()), .results = results, .statuses = try answers.statuses(arena), .networks = try answers.networks(arena, results), .measures = try answers.measures(arena), .wholes = try answers.wholes(arena), .fits = fits, .causes = causes, .refusal = answers.refusal, .folded = answers.folded };
    }
};

/// The answers of a deck: its plots, and per plot how its run ended.
pub const Simulated = struct {
    title: []const u8,
    results: []core.Result,
    statuses: []const @typeInfo(@FieldType(run.Report, "statuses")).pointer.child,
    /// Per plot what the `.meas` cards ask of it, by the values of its step.
    measures: []const []const core.Measure,
    /// The same plots before the `.save` cards cut them, which is what the `.meas` cards read.
    wholes: []const core.Result,
    /// What the deck's search came to, one a step; the plots are of the values it found.
    fits: []const search.Fit,
    /// What the cards about a spread came to, step by step.
    causes: []const causes_module.Told,
    /// The port parameters of every `.sp`, whole.
    networks: []const Network,
    /// Why the engine did not run the first analysis it refused; `advise.printRefusal` says it in words.
    refusal: ?run.Refusal,
    /// How many elements the circuit has and how many were run, where equal parts were run once.
    folded: ?run.Sizes,

    /// Prints what the deck's search came to, a parameter and a result a line.
    pub fn printFits(simulated: *const Simulated, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (simulated.fits) |*fit| try fit.write(writer);
    }

    /// Prints how far the outputs of the `.dcmatch`, `.dcsens` and `.acmatch` cards spread, and the numbers that make the most of it.
    pub fn printCauses(simulated: *const Simulated, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (simulated.causes) |*told| try told.write(writer);
    }

    /// Prints what the deck measures of each plot, as ngspice prints it.
    pub fn printMeasures(simulated: *const Simulated, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        for (simulated.results, simulated.wholes, simulated.measures) |result, whole, cards| {
            const analysis = measure.analysisOf(result) orelse continue;
            for (cards) |card| if (card.analysis == analysis) break else {} else continue;
            if (std.mem.findScalar(u8, result.plotname, '(')) |at| try writer.print("{s}\n", .{result.plotname[at..]});
            try output.printMeasures(writer, writer, cards, analysis, whole);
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

    /// Writes every plot to `destination`, in order. Touchstone and CITI hold port parameters alone: they get those of
    /// every `.sp`, and `NotSParameterData` says there is none.
    pub fn write(simulated: *const Simulated, gpa: Allocator, io: std.Io, destination: output.Selection) output.Session.Error!void {
        var writer: output.Session = try .init(gpa, destination);
        defer writer.deinit();
        if (destination.format == .touchstone or destination.format == .citi) {
            if (simulated.networks.len == 0) return error.NotSParameterData;
            var plots: std.heap.ArenaAllocator = .init(gpa);
            defer plots.deinit();
            for (simulated.networks) |*network| try writer.publish(io, try network.plot(plots.allocator(), simulated.title));
        } else for (simulated.results) |result| try writer.publish(io, .{ .title = simulated.title, .result = result });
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

/// A deck as the conditions of its `.if` cards leave it: its structure, and per body its elements, once it was called.
const Branch = struct { outline: *outlines.Outline, templates: *std.ArrayList(?*const Template) };

/// The cards from which a build wakes its `Deck.crew`. To wake four costs 1 ms and a card takes a worker 5 us: of the 87 ms that build
/// `logic_10k` with 9,732 cards four save 36, and eight 40 (28 December 2026, the machine shared).
const crewed = 1000;

/// Reads the netlist at `path` and every file it includes, on `pool`. The
/// caller owns the deck and must `deinit` it. Errors: `Refused`, the notes
/// say why; the system's where `path` itself cannot be read.
pub fn read(gpa: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, path: []const u8) (Error || Files.Error)!Deck {
    var deck = try begun(gpa, io);
    errdefer deck.arena.deinit();
    const main = try deck.outline.files.open(deck.arena.allocator(), io, pool, path);
    try walk.walk(deck.outline, deck.arena.allocator(), io, pool, notes, main);
    return deck;
}

/// The same for a netlist in memory, known as `path`, from whose folder it
/// includes files. `text` is copied.
pub fn readText(gpa: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, path: []const u8, text: []const u8) Error!Deck {
    var deck = try begun(gpa, io);
    errdefer deck.arena.deinit();
    const main = try deck.outline.files.add(deck.arena.allocator(), pool, path, text);
    try walk.walk(deck.outline, deck.arena.allocator(), io, pool, notes, main);
    return deck;
}

// ---- private ----

/// A deck of no file.
fn begun(gpa: Allocator, io: std.Io) Allocator.Error!Deck {
    var deck: Deck = .{ .arena = .init(gpa), .outline = undefined, .templates = undefined, .io = io };
    errdefer deck.arena.deinit();
    deck.outline = try deck.arena.allocator().create(outlines.Outline);
    deck.outline.* = .{};
    deck.templates = try deck.arena.allocator().create(std.ArrayList(?*const Template));
    deck.templates.* = .empty;
    return deck;
}

// ---- tests ----

test {
    _ = @import("curve.zig");
    _ = @import("groups.zig");
    _ = @import("restless.zig");
    _ = @import("runs.zig");
}
