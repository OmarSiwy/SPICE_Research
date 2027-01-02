//! How far an answer spreads and who makes it: the `.dcmatch`, `.dcsens` and `.acmatch` cards of a deck in; its sigma, how far that may be off, what lies
//! three sigmas out, and a column a number drawn, out. Everything is read from circuits that are solved to their ends as a run of an `.mc` is: nobody
//! works out a derivative.
//! *Moves.* The undrawn circuit first. Then each number that the deck draws is moved a third of its sigma down and up, all others at rest, a run each: what
//! the two answers lie apart is its column, and all the columns are one direction u among the numbers.
//! *Circuits.* An answer that bends, jumps or stands at a rail still goes, for the most part, by one sum of the numbers, t = u z. So whole circuits are
//! drawn, every number of them, and put at chosen places t: z = t u + (1 - u u') w, w what a run of an `.mc` draws. Mean, sigma and the ends are read from
//! their answers over t (`curve.zig`), eight more at a time until sigma is known.
//! *Nodes that are loud.* An output at a rail does not move, and says nothing of who would take it from there; the nodes before it do. A node that spreads
//! by more than a thermal voltage gives a direction of its own, and the one that puts the answers in the best order is kept.
//!
//! The method's own rules, which every change keeps:
//! - No system is solved but the circuit's own, as it stands: none transposed, and no table of transfers from devices to the output is kept.
//! - What a single move does to a device's current or charge is neither worked out nor kept: of a run the answers are read.
//! - No weight of a number is fitted to runs. Each comes from the two runs in which that number alone moved.
//! - Every number is drawn with the deck's own sigma.
//! - A column is a number drawn: those of one device are not summed into one.
//! - The moves give a direction and the columns. Sigma is read from whole circuits.
//!
//! Cites: K. H. Leung, R. Spence, "Multiparameter large-change sensitivity analysis and systematic exploration", IEEE Trans. Circuits Syst. 22 (1975), 796
//! (one parameter moved at a time by a finite amount); P. Glasserman, P. Heidelberger, P. Shahabuddin, "Asymptotically optimal importance sampling and
//! stratification for pricing path-dependent options", Math. Finance 9 (1999), 117 (drawing at chosen places along one direction); HSPICE's `.DCMATCH`,
//! `.DCSENS` and `.ACMATCH` as ESpice has them (`docs/using/analyses.md`).
//!
//! Contents:
//! - `pub const Told = struct`: what a card came to.
//!     - `pub fn write(told: *const Told, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub fn isOf(kind: outlines.Control.Kind) bool`
//! - `pub fn readRest(evaluator: *Evaluator, cursor: *Cursor) Error!void`
//! - `pub fn all(deck: *Deck, setting: runs.Setting, notes: *Notes, setup: anytype, steps: []const Pass, passes: []const Pass, answers: *Answers) (Error || run.Error)![]const Told`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const run = @import("run");
const curve = @import("curve.zig");
const dice = @import("reader").dice;
const drawn = @import("netlist").drawn;
const names_module = @import("reader").names;
const outlines = @import("reader").outline;
const passes_module = @import("reader").passes;
const plots = @import("plots.zig");
const runs = @import("runs.zig");
const Answers = @import("answers.zig").Answers;
const Crew = @import("crew.zig").Crew;
const Cursor = @import("reader").cursor.Cursor;
const Deck = @import("root.zig").Deck;
const Evaluator = @import("reader").expression.Evaluator;
const Nominal = @import("nominal.zig").Nominal;
const Notes = @import("reader").notes.Notes;
const Pass = passes_module.Pass;
const Place = @import("reader").cursor.Place;
const Taken = passes_module.Taken;
const Error = Notes.Error;

/// What a card came to, as it is printed beside its plot.
pub const Told = struct {
    /// The card as it is written, and which step of the deck it is of.
    card: []const u8,
    label: []const u8,
    /// The most of them that are printed, by rank, and the part of sigma^2 that each makes.
    causes: []const Cause,
    drawn: u32,
    /// Runs in all, and whole circuits among them.
    runs: u32,
    circuits: u32,
    /// Of an output at rest; null for a card that has no one sigma.
    spread: ?struct { mean: f64, sigma: f64, off: f64, ends: [2]f64 },

    /// A number that is drawn: its name, what the output moves by per sigma of it, and its part of the whole.
    pub const Cause = struct { name: []const u8, value: f64, share: f64 };

    /// Prints them, a cause a line.
    pub fn write(told: *const Told, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print("\n{s}{s}{s}: {d} number{s} drawn, {d} moves, {d} whole circuits\n", .{ told.card, if (told.label.len > 0) ", " else "", told.label, told.drawn, if (told.drawn == 1) "" else "s", told.runs - told.circuits, told.circuits });
        if (told.spread) |spread| {
            try writer.print("  {s:<24} {e:.6}\n  {s:<24} {e:.6} (known to {d:.1}%)\n", .{ "mean", spread.mean, "sigma", spread.sigma, 100 * spread.off });
            try writer.print("  {s:<24} {e:.6}\n  {s:<24} {e:.6}\n", .{ "at -3 sigmas", spread.ends[0], "at +3 sigmas", spread.ends[1] });
        }
        if (told.causes.len == 0) return;
        try writer.print("  {s:<24} {s:<14} {s}\n", .{ "by", "per sigma", "part" });
        for (told.causes) |cause| try writer.print("  {s:<24} {e:<14.6} {d:.1}%\n", .{ cause.name, cause.value, 100 * cause.share });
    }
};

/// A card and the output it is about.
const Card = struct { row: u32, kind: outlines.Control.Kind, place: Place, written: []const u8, output: passes_module.Output };

/// How far a normal number is moved: a third of its sigma keeps a comparator's output off its rails.
const reach = 1.0 / 3.0;

/// A node that spreads by more volts than this, a thermal voltage, can carry a transistor out of the region in which it rests.
const loud = 25e-3;

/// How many nodes are looked at for a direction of their own, and how many directions are tried: beside an output that moves, and in place of one that does not.
const loud_max = 40;
const directions = [2]u32{ 2, 4 };

/// The error of sigma that is enough, and the most whole circuits that are spent on it.
const enough = 0.0125;
const circuits_max = 256;

/// Of a small signal the circuits that serve all its frequencies, the most of them, and how many come at a time.
const small_first = 16;
const small_max = 64;

/// The most numbers that are moved one by one: their runs then take some 9,000 circuits' time, and `.mc` is the shorter way.
const numbers_max = 4096;

/// From how many on that is said.
const numbers_told = 1000;

/// How many moves go in one lot, whose runs are in memory together.
const lot = 512;

/// The causes that are printed; the plot has them all.
const printed_max = 10;

/// Whether `kind` is a card of this file.
pub fn isOf(kind: outlines.Control.Kind) bool {
    return kind == .dcmatch or kind == .dcsens or kind == .acmatch;
}

/// Reads what stands behind the output on such a card: HSPICE's words about its listing. Every cause is given out, so they do nothing.
pub fn readRest(evaluator: *Evaluator, cursor: *Cursor) Error!void {
    while (cursor.item()) |item| {
        const Word = enum { threshold, file, interval, virtual_sensitivity, virtual_sens, sens_threshold, perturbation, groupbydevice };
        _ = std.meta.stringToEnum(Word, std.mem.sliceTo(&spelledOf(evaluator, item), 0)) orelse return evaluator.refuse(.form, item.place, "behind the output of this card 'name=value' of HSPICE's listing may stand, and nothing else", .{});
        cursor.skipUnbroken();
        try evaluator.notes.once(&evaluator.outline.files, .ignored, item.place, "what this says of a listing does nothing: every cause has its column");
    }
}

/// Answers the cards of this kind for each of `steps`, and puts their plots among `answers`, behind what `passes`, the deck's own runs, gave.
pub fn all(deck: *Deck, setting: runs.Setting, notes: *Notes, setup: anytype, steps: []const Pass, passes: []const Pass, answers: *Answers) (Error || run.Error)![]const Told {
    for (deck.outline.controls.items) |control| {
        if (isOf(control.kind)) break;
    } else return &.{};
    var told: std.ArrayList(Told) = .empty;
    var crew: Crew = .{ .system = setting.memory.system };
    defer crew.deinit();
    for (steps) |step| {
        var way: std.heap.ArenaAllocator = .init(setting.memory.system);
        defer way.deinit();
        var study: Study(@TypeOf(setup)) = .{ .deck = deck, .setting = setting, .setup = setup, .notes = notes, .answers = answers, .way = way.allocator(), .pass = step, .told = &told, .names = .{ .arena = way.allocator() }, .nominal = .{ .pass = step, .kept = .{ .gpa = setting.memory.system } } };
        defer study.nominal.deinit();
        study.setting.crew = &crew;
        // The rows of a step stand together.
        study.pass.step = for (passes) |pass| {
            if (std.mem.eql(u8, pass.label, step.label)) break pass.step;
        } else unreachable;
        try study.answer();
    }
    return told.items;
}

// ---- private ----

/// The cards of one step.
fn Study(comptime Setup: type) type {
    return struct {
        deck: *Deck,
        setting: runs.Setting,
        setup: Setup,
        notes: *Notes,
        answers: *Answers,
        /// Until the step is over.
        way: Allocator,
        pass: Pass,
        told: *std.ArrayList(Told),
        cards: []const Card = &.{},
        outputs: []const passes_module.Output = &.{},
        names: dice.Names,
        /// The undrawn circuit, which every run starts at.
        nominal: Nominal,
        seed: u64 = 1,
        by_units: bool = false,
        /// What the undrawn circuit answers, per number what it answers moved down and up, and by how many sigmas each was moved.
        rest: Taken = .{},
        moved: []const [2]Taken = &.{},
        reaches: []const f64 = &.{},
        labels: []const []const u8 = &.{},
        /// How many circuits were drawn: the next one's place among the runs of an `.mc`; and runs that came to no answer.
        circuits: u32 = 0,
        lost: u32 = 0,

        const Self = @This();

        fn answer(study: *Self) (Error || run.Error)!void {
            const arena = study.setting.arena;
            var within = try study.deck.under(study.way, study.notes, study.pass);
            study.cards = try cardsOf(&within.evaluator, arena);
            const outputs = try study.way.alloc(passes_module.Output, study.cards.len);
            for (outputs, study.cards) |*output, card| output.* = card.output;
            study.outputs = outputs;
            if (try passes_module.seedOf(&within.evaluator)) |seed| study.seed = seed;
            try study.settle();
            const d = study.names.rows.count();
            const first = study.cards[0].place;
            if (d > numbers_max) return study.refuse(first, "{d} numbers are drawn, and this card moves each by itself in two runs of the whole circuit: more than {d} take longer than '.mc 400', which knows a sigma to 3.5%", .{ d, numbers_max });
            if (d > numbers_told) try study.notes.warn(&study.deck.outline.files, .ignored, first, "{d} numbers are drawn, and each is moved by itself: {d} runs, where '.mc 400' knows a sigma to 3.5%, without who makes it", .{ d, 2 * d });
            try study.move();
            for (study.cards, 0..) |*card, which| switch (card.kind) {
                .dcmatch => try study.atRest(card, which),
                .dcsens => try study.columnsAlone(card, which),
                else => try study.small(card, which),
            };
            if (study.lost > 0) try study.notes.warn(&study.deck.outline.files, .unsettled, first, "{d} of the circuits that were moved or drawn came to no answer, and are left out", .{study.lost});
        }

        /// Solves the undrawn circuit, and has it say which numbers it draws.
        fn settle(study: *Self) (Error || run.Error)!void {
            const deck = study.deck;
            const place = study.cards[0].place;
            const system = study.setting.memory.system;
            {
                // What the deck has to say is said by one that is read for it.
                var whole = study.still();
                whole.draw.?.names = null;
                var job = try deck.build(system, study.setting.pool, study.notes, study.setting.machine, whole);
                job.deinit();
            }
            study.nominal.pass = study.still();
            try study.nominal.stand(deck, &study.setting, study.setup);
            if (study.names.rows.count() == 0 and study.names.idle == 0) {
                for (study.cards) |card| if (card.kind == .acmatch) return study.refuse(card.place, "nothing is drawn in this deck: say how far its values stray, by 'agauss(...)' in them or by a '.variation'", .{});
                try study.notes.warn(&deck.outline.files, .ignored, place, "this deck does not say how far its values stray: each source strays by 1 V or 1 A and each resistor by 1 ohm here. Say it by 'agauss(...)' in a value or by a '.variation'", .{});
                study.by_units = true;
                study.nominal.deinit();
                study.nominal = .{ .pass = study.still(), .kept = .{ .gpa = system } };
                var job = try deck.build(system, study.setting.pool, study.notes, study.setting.machine, study.still());
                job.deinit();
                study.names.rows.clearRetainingCapacity();
                try study.nominal.stand(deck, &study.setting, study.setup);
            }
            if (study.names.is_short) return error.OutOfMemory;
            if (study.names.rows.count() == 0) try study.notes.warn(&deck.outline.files, .unsettled, place, "nothing is drawn in this deck, for what it draws is multiplied by zero: a kit has a switch for it ('.param mc_mm_switch=1', 'sw_stat_mismatch=1')", .{});
            study.labels = if (study.nominal.reached) |*reached| try drawn.namesOf(study.setting.arena, reached, &study.names) else &.{};
            // Another job than the noted one would not fit its list.
            if (!study.nominal.kept.serves()) if (study.nominal.reached) |*reached| {
                reached.noted.arena.deinit();
                study.nominal.reached = null;
            };
            study.setting.nominal = &study.nominal;
            study.setting.seen = .{};
        }

        /// The pass of the undrawn circuit.
        fn still(study: *Self) Pass {
            var pass = study.pass;
            pass.draw = .{ .seed = study.seed, .run = 0, .is_still = true, .by_units = study.by_units, .names = &study.names };
            pass.trial = .{ .kinds = .initMany(&.{ .dcmatch, .dcsens, .acmatch }), .into = &.{} };
            return pass;
        }

        /// Runs the undrawn circuit with each of `given`, side by side; what each answers, all nodes where `has_nodes`, in `way`. One that comes to none
        /// has no values.
        fn answersOf(study: *Self, given: []const dice.Given, has_nodes: bool) (Error || run.Error)![]Taken {
            const deck = study.deck;
            const taken = try study.way.alloc(Taken, given.len);
            for (0..std.math.divCeil(usize, given.len, lot) catch unreachable) |k| {
                const from = k * lot;
                const count = @min(lot, given.len - from);
                var passing: std.heap.ArenaAllocator = .init(study.setting.memory.system);
                defer passing.deinit();
                const arena = passing.allocator();
                const steps = try arena.alloc(Pass, count);
                for (steps, taken[from..][0..count], given[from..][0..count]) |*step, *into, *own| {
                    into.* = .{ .arena = study.way, .outputs = study.outputs, .has_nodes = has_nodes };
                    step.* = study.still();
                    step.draw.?.names = null;
                    step.draw.?.given = own;
                    step.trial.?.taken = into;
                }
                // What a moved or a drawn circuit has to say goes unheard, as in an `.mc` after the first.
                var unheard: Notes = .init(study.setting.memory.system);
                defer unheard.deinit();
                var setting = study.setting;
                setting.arena, setting.at_a_time = .{ arena, @intCast(count) };
                var frame: @import("reader").expression.Frame = try .init(arena, deck.outline, 0, null, .unread);
                var evaluator: Evaluator = .{ .outline = deck.outline, .notes = &unheard, .arena = arena, .frame = &frame };
                var answers = try study.answers.fresh(arena);
                _ = try runs.all(deck, setting, &unheard, study.setup, try passes_module.whole(&evaluator, deck, steps), &answers);
            }
            for (taken) |one| study.lost += @intFromBool(!one.isWhole());
            return taken;
        }

        /// Moves every number by itself.
        fn move(study: *Self) (Error || run.Error)!void {
            const d = study.names.rows.count();
            const given = try study.way.alloc(dice.Given, 1 + 2 * d);
            given[0] = .{ .names = &study.names };
            const reaches = try study.way.alloc(f64, d);
            for (study.names.rows.values(), reaches, 0..) |number, *own, k| {
                const at: f64, own.* = switch (number.kind) {
                    .normal => .{ reach, reach },
                    // As many sigmas of an even number, whose sigma is its half width over the root of three.
                    .even => .{ comptime evenAt(reach / @sqrt(3.0)), reach },
                    .side => .{ 1, 1 },
                };
                given[1 + 2 * k] = .{ .names = &study.names, .row = @intCast(k), .at = -at };
                given[2 + 2 * k] = .{ .names = &study.names, .row = @intCast(k), .at = at };
            }
            const taken = try study.answersOf(given, true);
            study.reaches, study.rest, study.moved = .{ reaches, taken[0], @ptrCast(taken[1..]) };
            if (!study.rest.isWhole()) return study.refuse(study.cards[0].place, "the undrawn circuit has no operating point or no small signal: an '.op' of this deck says why", .{});
        }

        /// What value `at` of output `which` moves by per sigma of each number, in `into`; the length of it.
        fn slopes(study: *const Self, which: usize, at: usize, into: []f64) f64 {
            var squares: f64 = 0;
            for (into, study.moved, study.reaches) |*slope, pair, own| {
                slope.* = if (pair[0].isWhole() and pair[1].isWhole()) (pair[1].values[which][at] - pair[0].values[which][at]) / (2 * own) else 0;
                squares += slope.* * slope.*;
            }
            return @sqrt(squares);
        }

        /// `.dcsens`: the columns.
        fn columnsAlone(study: *Self, card: *const Card, which: usize) Error!void {
            const columns = try study.way.alloc(f64, study.moved.len);
            const length = study.slopes(which, 0, columns);
            const causes = try study.causesOf(columns, length);
            try study.plot(card, "DC Sensitivity", null, causes);
            try study.say(card, causes, 0, null);
        }

        /// `.dcmatch`: the columns, and sigma from whole circuits.
        fn atRest(study: *Self, card: *const Card, which: usize) (Error || run.Error)!void {
            const way = study.way;
            const d = study.moved.len;
            const columns = try way.alloc(f64, d);
            const line = study.slopes(which, 0, columns);
            const causes = try study.causesOf(columns, line);
            const y0 = study.rest.values[which][0];
            if (d == 0) {
                try study.plot(card, "DC Mismatch", 0, causes);
                return study.say(card, causes, 0, .{ .mean = y0, .sigma = 0, .off = 0, .ends = .{ y0, y0 } });
            }
            const found = try study.directionsOf(columns, line);
            var points: std.ArrayList([]const f64) = .empty;
            var ys: std.ArrayList(f64) = .empty;
            for (found.ways) |u| try study.drawAt(&curve.first, u, &points);
            try study.readAt(which, points.items, &ys);
            // Whether the answers leave the line that the moves foretold.
            var off: f64 = 0;
            var foretold: f64 = 0;
            for (points.items, ys.items) |z, y| {
                const due = dot(z, columns);
                off += if (std.math.isFinite(y)) (y - y0 - due) * (y - y0 - due) else 0;
                foretold += due * due;
            }
            const is_bent = off > 0.1 * foretold or found.is_dead;
            var chosen: usize = 0;
            if (is_bent) {
                var least = std.math.inf(f64);
                for (found.ways, 0..) |u, k| {
                    const left = try (try study.pointsOf(points.items, ys.items, u)).disorder(way, false);
                    if (left < least) least, chosen = .{ left, k };
                }
            }
            const u = found.ways[chosen];
            // The others' do not stand as a normal spread's would along u.
            const n = curve.first.len;
            std.mem.copyForwards([]const f64, points.items[0..n], points.items[chosen * n ..][0..n]);
            std.mem.copyForwards(f64, ys.items[0..n], ys.items[chosen * n ..][0..n]);
            points.shrinkRetainingCapacity(n);
            ys.shrinkRetainingCapacity(n);
            const reading = while (true) {
                const at = try study.pointsOf(points.items, ys.items, u);
                if (at.t.len < 6) return study.refuse(card.place, "most of the circuits that were drawn have no operating point: '.mc 100' shows which", .{});
                const reading = try at.read(way, if (is_bent) 0 else line);
                if (reading.off < enough and points.items.len >= @as(usize, if (is_bent) 2 * n else n) or points.items.len >= circuits_max) break reading;
                var chance: [n]f64 = undefined;
                for (&chance, 0..) |*one, k| one.* = dice.below(dice.normalOf(study.seed, study.circuits + @as(u32, @intCast(k)), .{ .hash = card.row }));
                var places: [n]f64 = undefined;
                try at.next(way, &reading, &chance, &places);
                const before = points.items.len;
                try study.drawAt(&places, u, &points);
                try study.readAt(which, points.items[before..], &ys);
            };
            const files = &study.deck.outline.files;
            if (reading.off >= enough) try study.notes.warn(files, .unsettled, card.place, "after {d} circuits this sigma is known to {d:.0}% and no closer: few of them make most of it", .{ points.items.len, 100 * reading.off });
            const ratio = line * line / (reading.sigma * reading.sigma);
            if (chosen > 0 or found.is_dead) {
                try study.notes.warn(files, .unsettled, card.place, "the output hardly moves with any number by itself, as one that stands at a limit; so the columns are parts of sigma by what moves v({s})", .{found.names[chosen]});
                // Signed as the answers go along u.
                const sign: f64 = if (reading.at(3) < reading.at(-3)) -1 else 1;
                for (columns, u) |*column, part| column.* = sign * part * reading.sigma;
                @memcpy(causes, try study.causesOf(columns, reading.sigma));
            } else if (@abs(ratio - 1) > 0.05) try study.notes.warn(files, .unsettled, card.place, "the squares of the columns add up to {d:.0}% of sigma's: the causes act together, and no one alone makes its part", .{100 * ratio});
            const ends = [2]f64{ reading.at(-3), reading.at(3) };
            try study.plot(card, "DC Mismatch", 3 * reading.sigma, causes);
            try study.say(card, causes, @intCast(ys.items.len), .{ .mean = reading.mean, .sigma = reading.sigma, .off = reading.off, .ends = .{ @min(ends[0], ends[1]), @max(ends[0], ends[1]) } });
        }

        /// The directions to draw along: the output's own, `columns` of the length `line`, and those of loud nodes that it does not carry along; or these alone,
        /// where the output stands still beside them.
        fn directionsOf(study: *const Self, columns: []const f64, line: f64) Allocator.Error!struct { ways: []const []const f64, names: []const []const u8, is_dead: bool } {
            const way = study.way;
            const nodes = study.rest.nodes.len;
            const lines = try way.alloc(f64, nodes);
            @memset(lines, 0);
            for (study.moved, study.reaches) |pair, own| if (pair[0].isWhole() and pair[1].isWhole()) {
                for (lines, pair[0].nodes, pair[1].nodes) |*sum, down, up| sum.* += (up - down) * (up - down) / (4 * own * own);
            };
            var largest: f64 = 0;
            var order: std.ArrayList(u32) = .empty;
            for (lines, study.rest.names, 0..) |*sum, name, k| {
                sum.* = @sqrt(sum.*);
                if (name[0] != 'v') continue;
                largest = @max(largest, sum.*);
                if (sum.* > loud) try order.append(way, @intCast(k));
            }
            std.mem.sort(u32, order.items, lines, louder);
            const is_dead = order.items.len > 0 and line < 1e-3 * largest;
            var ways: std.ArrayList([]const f64) = .empty;
            var names: std.ArrayList([]const u8) = .empty;
            if (!is_dead) {
                const u = try way.dupe(f64, columns);
                for (u) |*part| part.* /= @max(line, 1e-300);
                try ways.append(way, u);
                try names.append(way, "");
            }
            for (order.items[0..@min(loud_max, order.items.len)]) |node| {
                if (ways.items.len == directions[@intFromBool(is_dead)]) break;
                const u = try way.alloc(f64, columns.len);
                for (u, study.moved, study.reaches) |*part, pair, own| {
                    part.* = if (pair[0].isWhole() and pair[1].isWhole()) (pair[1].nodes[node] - pair[0].nodes[node]) / (2 * own * lines[node]) else 0;
                }
                for (ways.items) |other| {
                    const along = dot(u, other);
                    if (lines[node] * @sqrt(@max(0, 1 - along * along)) <= loud) break;
                } else {
                    try ways.append(way, u);
                    const name = study.rest.names[node];
                    try names.append(way, if (name.len > 3) name[2 .. name.len - 1] else name);
                }
            }
            return .{ .ways = ways.items, .names = names.items, .is_dead = is_dead };
        }

        /// Puts whole circuits at the places `t` along `u` behind `points`: the numbers that a run of an `.mc` draws, moved along u to their place.
        fn drawAt(study: *Self, t: []const f64, u: []const f64, points: *std.ArrayList([]const f64)) Allocator.Error!void {
            for (t) |at| {
                const z = try study.drawOne();
                const missing = at - dot(z, u);
                for (z, u) |*own, part| own.* += missing * part;
                try points.append(study.way, z);
            }
        }

        fn drawOne(study: *Self) Allocator.Error![]f64 {
            const z = try study.way.alloc(f64, study.names.rows.count());
            for (z, study.names.rows.keys()) |*own, owner| own.* = dice.normalOf(study.seed, study.circuits, owner);
            study.circuits += 1;
            return z;
        }

        /// What output `which` at rest is in each of the circuits `points`, behind `ys`: no number where a circuit has no answer.
        fn readAt(study: *Self, which: usize, points: []const []const f64, ys: *std.ArrayList(f64)) (Error || run.Error)!void {
            const given = try study.way.alloc(dice.Given, points.len);
            for (given, points) |*own, z| own.* = .{ .names = &study.names, .all = z };
            for (try study.answersOf(given, false)) |one| try ys.append(study.way, if (one.isWhole()) one.values[which][0] else std.math.nan(f64));
        }

        fn pointsOf(study: *const Self, points: []const []const f64, ys: []const f64, u: []const f64) Allocator.Error!curve.Points {
            const t = try study.way.alloc(f64, points.len);
            for (t, points) |*at, z| at.* = dot(z, u);
            return .of(study.way, t, ys);
        }

        /// `.acmatch`: one set of circuits for all frequencies and all four columns. Each has a direction of its own, and the circuits are read by it.
        fn small(study: *Self, card: *const Card, which: usize) (Error || run.Error)!void {
            const way = study.way;
            const arena = study.setting.arena;
            const d = study.moved.len;
            const sweep = study.rest.values[which];
            const count = sweep.len / 3;
            const width = 2 * (1 + parts + d);
            const data = try arena.alloc(f64, count * width);
            @memset(data, 0);
            const ys = try way.alloc(std.ArrayList(f64), parts * count);
            @memset(ys, .empty);
            var zs: std.ArrayList([]const f64) = .empty;
            const columns = try way.alloc(f64, d);
            var worst: f64 = 0;
            while (d > 0) {
                const before = zs.items.len;
                for (0..small_first / 2) |_| {
                    const z = try study.drawOne();
                    const turned = try way.dupe(f64, z);
                    for (turned) |*own| own.* = -own.*;
                    try zs.appendSlice(way, &.{ z, turned });
                }
                const given = try way.alloc(dice.Given, zs.items.len - before);
                for (given, zs.items[before..]) |*own, z| own.* = .{ .names = &study.names, .all = z };
                for (try study.answersOf(given, false)) |one| for (ys, 0..) |*list, k| {
                    try list.append(way, if (one.isWhole()) partOf(one.values[which][k / parts * 3 ..][1..3], sweep[k / parts * 3 ..][1..3], k % parts) else std.math.nan(f64));
                };
                worst = 0;
                for (ys, 0..) |list, k| {
                    const at = k / parts * 3;
                    const line = study.partSlopes(which, at, k % parts, columns);
                    if (line == 0) continue;
                    for (columns) |*part| part.* /= line;
                    const points = try study.pointsOf(zs.items, list.items, columns);
                    if (points.t.len < 6) return study.refuse(card.place, "most of the circuits that were drawn have no small signal: '.mc 100' shows which", .{});
                    const reading = try points.read(way, line);
                    data[k / parts * width + 2 * (1 + k % parts)] = reading.sigma;
                    worst = @max(worst, reading.off);
                }
                if (worst < enough or zs.items.len >= small_max) break;
            }
            var squares = try way.alloc(f64, d);
            @memset(squares, 0);
            for (0..count) |k| {
                data[k * width] = sweep[3 * k];
                for (study.moved, study.reaches, 0..) |pair, own, j| if (pair[0].isWhole() and pair[1].isWhole()) {
                    for (0..2) |part| data[k * width + 2 * (1 + parts + j) + part] = (pair[1].values[which][3 * k + 1 + part] - pair[0].values[which][3 * k + 1 + part]) / (2 * own);
                    squares[j] = @max(squares[j], std.math.hypot(data[k * width + 2 * (1 + parts + j)], data[k * width + 2 * (1 + parts + j) + 1]));
                };
            }
            // The largest first, by where in the sweep it is largest.
            const order = try way.alloc(u32, d);
            for (order, 0..) |*own, j| own.* = @intCast(j);
            std.mem.sort(u32, order, squares, louder);
            const sorted = try arena.dupe(f64, data);
            for (0..count) |k| for (order, 0..) |from, to| {
                @memcpy(sorted[k * width + 2 * (1 + parts + to) ..][0..2], data[k * width + 2 * (1 + parts + from) ..][0..2]);
            };
            const varnames = try arena.alloc([]const u8, 1 + parts + d);
            @memcpy(varnames[0 .. 1 + parts], &[_][]const u8{ "frequency", "acm_mag", "acm_phase", "acm_re", "acm_im" });
            for (varnames[1 + parts ..], order) |*name, from| name.* = study.labels[from];
            if (worst >= enough) try study.notes.warn(&study.deck.outline.files, .unsettled, card.place, "after {d} circuits the worst of these sigmas is known to {d:.0}% and no closer", .{ zs.items.len, 100 * worst });
            try study.add(card, .{ .plotname = "AC Mismatch", .varnames = varnames, .is_complex = true, .npoints = count, .data = sorted });
            try study.say(card, &.{}, @intCast(zs.items.len), null);
        }

        /// `slopes` of part `part` of the small signal at value `at` of output `which`.
        fn partSlopes(study: *const Self, which: usize, at: usize, part: usize, into: []f64) f64 {
            const still_at = study.rest.values[which][at..][1..3];
            var squares: f64 = 0;
            for (into, study.moved, study.reaches) |*slope, pair, own| {
                slope.* = if (pair[0].isWhole() and pair[1].isWhole()) (partOf(pair[1].values[which][at..][1..3], still_at, part) - partOf(pair[0].values[which][at..][1..3], still_at, part)) / (2 * own) else 0;
                squares += slope.* * slope.*;
            }
            return @sqrt(squares);
        }

        /// The causes by rank, `columns` of the length `length`, in the answers' arena.
        fn causesOf(study: *const Self, columns: []const f64, length: f64) Allocator.Error![]Told.Cause {
            const causes = try study.setting.arena.alloc(Told.Cause, columns.len);
            for (causes, columns, study.labels) |*cause, column, name| cause.* = .{ .name = name, .value = column, .share = column * column / @max(length * length, 1e-300) };
            std.mem.sort(Told.Cause, causes, {}, struct {
                fn before(_: void, a: Told.Cause, b: Told.Cause) bool {
                    return @abs(a.value) > @abs(b.value);
                }
            }.before);
            return causes;
        }

        /// One point: three sigmas, where the card has them, and a column a cause.
        fn plot(study: *Self, card: *const Card, name: []const u8, total: ?f64, causes: []const Told.Cause) Allocator.Error!void {
            const arena = study.setting.arena;
            const ahead = @intFromBool(total != null);
            const varnames = try arena.alloc([]const u8, ahead + causes.len);
            const data = try arena.alloc(f64, varnames.len);
            if (total) |value| varnames[0], data[0] = .{ "total_3sigma", value };
            for (varnames[ahead..], data[ahead..], causes) |*varname, *value, cause| varname.*, value.* = .{ cause.name, cause.value };
            try study.add(card, .{ .plotname = name, .varnames = varnames, .is_complex = false, .npoints = 1, .data = data });
        }

        fn add(study: *Self, card: *const Card, result: core.Result) Allocator.Error!void {
            try study.answers.addSpread(study.pass, card.row, result);
        }

        fn say(study: *Self, card: *const Card, causes: []const Told.Cause, circuits: u32, spread: @FieldType(Told, "spread")) Allocator.Error!void {
            try study.told.append(study.setting.arena, .{ .card = card.written, .label = study.pass.label, .causes = causes[0..@min(printed_max, causes.len)], .drawn = @intCast(study.moved.len), .runs = @intCast(2 * study.moved.len + circuits), .circuits = circuits, .spread = spread });
        }

        fn refuse(study: *const Self, place: Place, comptime format: []const u8, arguments: anytype) Error {
            return study.notes.refuse(&study.deck.outline.files, .unsettled, place, format, arguments);
        }
    };
}

/// The columns of an `.acmatch` that are sigmas: of the size, of the phase in degrees, of the real and of the imaginary part.
const parts = 4;

/// Part `part` of the small signal `y`, which is `rest` in the undrawn circuit: a phase is told from there.
fn partOf(y: *const [2]f64, rest: *const [2]f64, part: usize) f64 {
    return switch (part) {
        0 => std.math.hypot(y[0], y[1]),
        // The angle between the two, so that none goes around.
        1 => std.math.atan2(y[1] * rest[0] - y[0] * rest[1], y[0] * rest[0] + y[1] * rest[1]) * (180.0 / std.math.pi),
        else => y[part - 2],
    };
}

/// The deck's cards of this kind.
fn cardsOf(evaluator: *Evaluator, arena: Allocator) Error![]const Card {
    var cards: std.ArrayList(Card) = .empty;
    const outline = evaluator.outline;
    for (outline.controls.items, 0..) |control, row| if (isOf(control.kind)) {
        var cursor = outline.files.at(control.rest);
        const at = cursor.nextPlace();
        const word = cursor.word();
        const letter = if (word.len == 1) std.ascii.toLower(word[0]) else 0;
        const one, const other = try plots.outputNames(evaluator, &cursor, at, letter);
        var columns: [2][]const u8 = .{ "", "" };
        for (&columns, [_][]const u8{ one.word, other.word }) |*column, name| {
            if (name.len > 0 and !(letter == 'v' and names_module.isGround(names_module.of(name)))) column.* = try plots.columnOf(evaluator, arena, letter, name);
        }
        const text = outline.files.at(control.card);
        const written = try arena.dupe(u8, text.text[text.at..cursor.at]);
        try cards.append(arena, .{ .row = @intCast(row), .kind = control.kind, .place = control.card, .written = written, .output = .{ .control = if (control.kind == .acmatch) @intCast(row) else null, .columns = columns } });
    };
    return cards.items;
}

fn spelledOf(evaluator: *const Evaluator, item: @import("reader").cursor.Item) [32]u8 {
    var buffer: [32]u8 = @splat(0);
    if (item.key == 0) return buffer;
    const word = evaluator.outline.files.wordAt(item.place);
    _ = std.ascii.lowerString(&buffer, word[0..@min(word.len, buffer.len - 1)]);
    return buffer;
}

fn louder(lines: []const f64, a: u32, b: u32) bool {
    return if (lines[a] != lines[b]) lines[a] > lines[b] else a < b;
}

fn dot(a: []const f64, b: []const f64) f64 {
    var sum: f64 = 0;
    for (a, b) |x, y| sum += x * y;
    return sum;
}

/// The normal number under which the part `(1 + share) / 2` of its spread lies, by Newton's iteration.
fn evenAt(comptime share: f64) f64 {
    var z: f64 = share;
    for (0..20) |_| z -= (2 * dice.below(z) - 1 - share) / (2 * @exp(-z * z / 2) / @sqrt(2 * std.math.pi));
    return z;
}
