//! A search: a `.dc`, `.ac` or `.tran` card with `sweep optimize=` in; out the values of the deck's parameters at which its
//! measurements are nearest to their goals, with which the deck then runs. It is a loop over what a `.step` does: a
//! generation is a list of points, each the deck with other values, and they go side by side on every core (`runs.zig`). A
//! point hangs on its values alone and no number is drawn, so the bytes hang on no number of workers.
//! *Least squares* go down from the deck's own values and from the best of a spread over the ranges (`climb.zig`). *A
//! section* finds where one result passes and where it fails, eight times nearer a generation.
//! Cites: HSPICE's "Optimization" and "Using Bisection" (the cards); ESpice `docs/using/reference.md` (the grid).
//!
//! Contents:
//! - `pub const Fit = struct`: what a search came to.
//!     - `pub fn write(fit: *const Fit, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub fn rangeOf(evaluator: *Evaluator, given: []const f64, place: Place) Error!Range`
//! - `pub fn read(evaluator: *Evaluator, arena: Allocator, row: usize) Error!Card`
//! - `pub fn fitted(deck: *Deck, setting: runs.Setting, notes: *Notes, setup: anytype, steps: []Pass, answers: *const Answers) (Error || run.Error)![]const Fit`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const run = @import("run");
const climbs = @import("climb.zig");
const measure = @import("measure.zig");
const names = @import("../reader/names.zig");
const outlines = @import("../reader/outline.zig");
const passes = @import("../reader/passes.zig");
const runs = @import("runs.zig");
const Answers = @import("answers.zig").Answers;
const Called = @import("../reader/cursor.zig").Called;
const Climb = climbs.Climb;
const Crew = @import("crew.zig").Crew;
const Deck = @import("../root.zig").Deck;
const Evaluator = @import("../reader/expression.zig").Evaluator;
const Goal = measure.Goal;
const Nominal = @import("nominal.zig").Nominal;
const Notes = @import("../reader/notes.zig").Notes;
const Pass = passes.Pass;
const Place = @import("../reader/cursor.zig").Place;
const Range = climbs.Range;
const Error = Notes.Error;

/// What a search came to.
pub const Fit = struct {
    card: Card,
    /// Which step of the deck it is of, as its plots say it.
    label: []const u8,
    /// The values found, one a parameter, and what the results measure there.
    at: []const f64,
    values: []const f64,
    score: f64,
    runs: u32,
    generations: u32,
    stop: climbs.Stop,

    /// Prints how it ended, and every parameter and every result beside its goal, a line each.
    pub fn write(fit: *const Fit, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        const card = &fit.card;
        try writer.print("\nOptimization ({s}): {d} runs in {d} generations\n", .{ fit.label, fit.runs, fit.generations });
        try writer.writeAll(switch (fit.stop) {
            .met => "  completed: every goal is met\n",
            .settled => "  completed: what is left to gain is under relin or relout\n",
            .limit => "  stopped at a limit: the goals are not reachable inside the ranges\n",
            .itropt => "  incomplete: itropt generations are over\n",
            .no_change => "  failed: both ends of the range pass, or both fail; the guess stays\n",
            .nowhere => "  failed: at no point tried had every result a value; the guess stays\n",
        });
        if (fit.stop == .limit) for (card.parameters, card.ranges, fit.at) |parameter, range, x| {
            if (x == range.least or x == range.most) try writer.print("  {s} is held at its {s} limit\n", .{ parameter.spelled, if (x == range.least) "lower" else "upper" });
        };
        try writer.writeByte('\n');
        for (card.parameters, card.ranges, fit.at) |parameter, range, x| try writer.print("{s:<20}=  {e:.6} from=  {e:.6} to=  {e:.6}\n", .{ parameter.spelled, x, range.least, range.most });
        if (fit.stop == .no_change or fit.stop == .nowhere) return;
        for (card.results, card.goals, fit.values) |result, goal, value| {
            const sign: u8 = switch (goal.side) {
                .at => '=',
                .below => '<',
                .above => '>',
            };
            try writer.print("{s:<20}=  {e:.6} goal{c}  {e:.6}\n", .{ result.name, value, sign, goal.value });
        }
        try writer.print("{s:<20}=  {e:.6}\n", .{ "score", fit.score });
    }
};

/// What a search card asks: `parameters` go by `ranges`, `results` by `goals`.
const Card = struct {
    name: []const u8,
    parameters: []const Parameter,
    ranges: []const Range,
    results: []const Result,
    goals: []const Goal,
    /// How many `.meas` cards the deck has, and the kinds of analysis the results are of.
    measures: usize,
    kinds: std.EnumSet(outlines.Control.Kind),
    how: How,
};

const Parameter = struct { name: names.Key, spelled: []const u8 };

/// The `.meas` card a goal is of, by its row among them all.
const Result = struct { row: usize, name: []const u8 };

/// What the `.model name opt` of a search says.
const How = struct {
    /// The most generations.
    itropt: f64 = 400,
    relin: f64 = 1e-4,
    relout: f64 = 1e-4,
    kind: enum { squares, bisection, passfail } = .squares,
};

/// How many points least squares go down from, the deck's own values first.
const starts = 4;

/// How many values a generation of a section tries inside its window: it is then one more times narrower.
const section_points = 7;

/// What the ways that go measured in a generation, a place of `each` values a way; each works out its next point from its own.
const Telling = struct {
    ways: *[starts]Climb,
    place: [starts]?u32 = @splat(null),
    values: []const f64,
    each: usize,

    fn one(telling: *Telling, k: u32, _: u32) void {
        const place = telling.place[k] orelse return;
        telling.ways[k].told(telling.values[place * telling.each ..][0..telling.each]);
    }
};

/// The range that `given`, the arguments of the call at `place`, say: `name(guess, least, most [, step [, grid]])`. Refused
/// where they are none, and where the call is not the whole value of a parameter of the deck itself: no search moves that.
pub fn rangeOf(evaluator: *Evaluator, given: []const f64, place: Place) Error!Range {
    const files = &evaluator.outline.files;
    for (evaluator.outline.scopes.items[0].parameters.values()) |value| {
        var cursor = files.at(value);
        skipQuote(&cursor);
        if (cursor.nextPlace() != place) continue;
        _ = cursor.word();
        cursor.skipEnclosed('(', ')');
        const behind = cursor.peek();
        if (behind == 0 or std.mem.findScalar(u8, "+-*/^%\\<>=!&|?", behind) == null) break;
    } else return evaluator.refuse(.unsupported, place, "what a search moves is a .param of the deck itself, and this call all of its value: compute with that parameter in another one", .{});
    if (given.len < 3 or given.len > 5) return evaluator.refuse(.form, place, "it is 'name(guess, least, most [, step [, grid]])'", .{});
    var range: Range = .{ .guess = given[0], .least = given[1], .most = given[2], .step = if (given.len > 3) @abs(given[3]) else 0, .grid = if (given.len > 4) @abs(given[4]) else 0 };
    if (!(range.least <= range.guess and range.guess <= range.most and range.least < range.most)) return evaluator.refuse(.value, place, "a guess of {e} between {e} and {e}", .{ range.guess, range.least, range.most });
    if (range.grid > 0) {
        // Both ends come in to the grid; one that a rounding puts beside it is on it.
        range.least = range.grid * @ceil(range.least / range.grid - 1e-9);
        range.most = range.grid * @floor(range.most / range.grid + 1e-9);
        if (range.least >= range.most) return evaluator.refuse(.value, place, "this range has no two values on its grid of {e}", .{range.grid});
    }
    range.guess = range.within(range.guess);
    return range;
}

/// The search card in row `row` of the deck's controls, with all that it names, in `arena`.
pub fn read(evaluator: *Evaluator, arena: Allocator, row: usize) Error!Card {
    const outline = evaluator.outline;
    const controls = outline.controls.items;
    const at = controls[row].card;
    for (controls[0..row]) |other| if (other.kind == .optimize) return evaluator.refuse(.unsupported, at, "a second search: one card of a deck has 'sweep optimize='", .{});
    const measures, const wanted = try measure.withGoals(evaluator, arena);
    var name: []const u8 = "";
    var how: How = .{};
    var results: std.ArrayList(Result) = .empty;
    var goals: std.ArrayList(Goal) = .empty;
    var kinds: std.EnumSet(outlines.Control.Kind) = .empty;
    var cursor = outline.files.at(controls[row].rest);
    while (cursor.item()) |item| {
        const Word = enum { optimize, results, result, model };
        const word = std.meta.stringToEnum(Word, names.spelled(&item.key)) orelse return evaluator.refuse(.form, item.place, "it is 'sweep optimize=name results=measurement,... model=name'", .{});
        switch (word) {
            .optimize => name = try arena.dupe(u8, cursor.word()),
            .model => how = try howOf(evaluator, cursor.called()),
            .results, .result => while (true) {
                const called = cursor.called();
                const which = for (measures, wanted, 0..) |one, goal, which| {
                    if (std.ascii.eqlIgnoreCase(one.name, called.word) and !std.math.isNan(goal.value)) break which;
                } else return evaluator.refuse(.unknown, called.at, "no .meas with a 'goal=' is called '{s}'", .{called.word});
                try results.append(arena, .{ .row = which, .name = measures[which].name });
                try goals.append(arena, wanted[which]);
                kinds.insert(switch (measures[which].analysis) {
                    inline else => |analysis| @field(outlines.Control.Kind, @tagName(analysis)),
                });
                if (!cursor.take(',')) break;
            },
        }
    }
    if (results.items.len == 0) return evaluator.refuse(.form, at, "a search without 'results=': which .meas cards say how good a point is", .{});
    var parameters: std.ArrayList(Parameter) = .empty;
    var ranges: std.ArrayList(Range) = .empty;
    const known = &outline.scopes.items[0].parameters;
    for (known.keys(), known.values()) |key, value| {
        cursor = outline.files.at(value);
        skipQuote(&cursor);
        const call = cursor.called();
        if (!std.ascii.eqlIgnoreCase(call.word, name) and !std.ascii.eqlIgnoreCase(call.word, "optrange") or !cursor.take('(')) continue;
        var given: std.ArrayList(f64) = .empty;
        while (cursor.peek() != 0 and !cursor.take(')')) {
            try given.append(arena, try evaluator.value(&cursor));
            _ = cursor.take(',');
        }
        const before = std.mem.trimEnd(u8, cursor.text[0..value.at], " \t\r\n+=");
        try parameters.append(arena, .{ .name = key, .spelled = try arena.dupe(u8, before[1 + (std.mem.findLastAny(u8, before, " \t\n,") orelse 0) ..]) });
        try ranges.append(arena, try rangeOf(evaluator, given.items, call.at));
    }
    if (ranges.items.len == 0) return evaluator.refuse(.unknown, at, "no parameter is searched: '.param w={s}(guess, least, most)'", .{name});
    if (how.kind != .squares and (ranges.items.len > 1 or results.items.len > 1)) return evaluator.refuse(.unsupported, at, "a bisection is of one parameter by one result", .{});
    return .{ .name = name, .parameters = parameters.items, .ranges = ranges.items, .results = results.items, .goals = goals.items, .measures = measures.len, .kinds = kinds, .how = how };
}

/// Gives each of `steps` the values its search finds and tells what the searches came to, in `setting.arena`; a deck without
/// one stays as it is. `answers` holds none yet.
pub fn fitted(deck: *Deck, setting: runs.Setting, notes: *Notes, setup: anytype, steps: []Pass, answers: *const Answers) (Error || run.Error)![]const Fit {
    const row = for (deck.outline.controls.items, 0..) |control, row| {
        if (control.kind == .optimize) break row;
    } else return &.{};
    const arena = setting.arena;
    const fits = try arena.alloc(Fit, steps.len);
    var way: std.heap.ArenaAllocator = .init(setting.memory.system);
    defer way.deinit();
    var seen: ?runs.Told = null;
    // Every point of every step stands on the first one tried.
    var nominal: Nominal = .{ .pass = steps[0], .kept = .{ .gpa = setting.memory.system } };
    defer nominal.deinit();
    var crew: Crew = .{ .system = setting.memory.system };
    defer crew.deinit();
    var standing = setting;
    standing.nominal, standing.crew = .{ &nominal, &crew };
    // One step's search after the other: each has its own cores busy, four searches of an op-amp take 0.31 of one core's time on four, so that all
    // their generations in one could gain 1.22 at the most there (29 December 2026).
    for (steps, fits) |*step, *fit| {
        var within = try deck.under(arena, notes, step.*);
        const card = try read(&within.evaluator, arena, row);
        for (card.parameters) |parameter| for (step.overrides) |override| if (override.target == .parameter and override.name == parameter.name) {
            return within.evaluator.refuse(.form, deck.outline.controls.items[row].card, "a .step moves '{s}', which this card searches", .{parameter.spelled});
        };
        var search: Search(@TypeOf(setup)) = .{ .deck = deck, .setting = standing, .setup = setup, .evaluator = &within.evaluator, .answers = answers, .card = &card, .base = step.*, .way = &way, .seen = seen };
        fit.* = try if (card.how.kind == .squares) search.descend() else search.section();
        seen = search.seen;
        fit.label = try arena.print("optimize={s}{s}{s}", .{ card.name, if (step.label.len > 0) ", " else "", step.label });
        step.label = fit.label;
        step.overrides = try overridesAt(arena, step.*, card.parameters, fit.at);
    }
    return fits;
}

// ---- private ----

/// The search of one step of the deck.
fn Search(comptime Setup: type) type {
    return struct {
        deck: *Deck,
        setting: runs.Setting,
        setup: Setup,
        evaluator: *const Evaluator,
        answers: *const Answers,
        card: *const Card,
        base: Pass,
        /// Of one generation.
        way: *std.heap.ArenaAllocator,
        seen: ?runs.Told,
        runs: u32 = 0,
        generations: u32 = 0,

        const Self = @This();

        /// Runs the deck at each of `points`, a value a parameter; what the results measure, point by point, until the next
        /// call. Behind each stand `beside` points a little beside it, which are run once it is and at the frequencies that its measures were
        /// read at: 73% of a search of an op-amp was the others. Where a crossing leaves them a point is run whole (docs/DECISIONS.md KR18).
        fn tried(search: *Self, points: []const f64, beside: usize) (Error || run.Error)![]const f64 {
            _ = search.way.reset(.retain_capacity);
            const arena = search.way.allocator();
            const card = search.card;
            const n, const m = .{ card.ranges.len, card.results.len };
            const count = points.len / n;
            assert(count > 0 and count % (beside + 1) == 0);
            const measured = try arena.alloc(f64, count * card.measures);
            const steps = try arena.alloc(Pass, count);
            const stands = try arena.alloc(bool, count);
            @memset(stands, true);
            const reads = try arena.alloc([][]const u32, count / (beside + 1));
            for (reads) |*rows| {
                rows.* = try arena.alloc([]const u32, search.deck.outline.controls.items.len);
                @memset(rows.*, &.{});
            }
            for (steps, 0..) |*step, k| {
                step.* = search.base;
                step.overrides = try overridesAt(arena, search.base, card.parameters, points[k * n ..][0..n]);
                step.trial = .{ .kinds = card.kinds, .into = measured[k * card.measures ..][0..card.measures] };
                if (beside == 0) continue;
                const trial = &step.trial.?;
                if (k % (beside + 1) == 0) trial.reads = reads[k / (beside + 1)] else trial.rows, trial.stands = .{ reads[k / (beside + 1)], &stands[k] };
            }
            search.setting.at_a_time = @intCast(count);
            var group: std.ArrayList(Pass) = .empty;
            for (steps, 0..) |step, k| if (k % (beside + 1) == 0) try group.append(arena, step);
            try search.runAll(group.items);
            group.clearRetainingCapacity();
            for (steps, 0..) |step, k| if (k % (beside + 1) != 0) try group.append(arena, step);
            try search.runAll(group.items);
            group.clearRetainingCapacity();
            for (steps, stands) |*step, is| if (!is) {
                step.trial.?.rows = &.{};
                try group.append(arena, step.*);
            };
            try search.runAll(group.items);
            search.runs += @intCast(count);
            search.generations += 1;
            const values = try arena.alloc(f64, count * m);
            for (values, 0..) |*value, k| value.* = measured[k / m * card.measures + card.results[k % m].row];
            return values;
        }

        /// Runs the deck at each of `steps`, side by side. What a point has to say goes unheard: the deck runs once more where the search ends,
        /// and says it there.
        fn runAll(search: *Self, steps: []const Pass) (Error || run.Error)!void {
            if (steps.len == 0) return;
            const arena = search.way.allocator();
            var evaluator = search.evaluator.*;
            evaluator.arena = arena;
            var unheard: Notes = .init(search.setting.memory.system);
            defer unheard.deinit();
            var setting = search.setting;
            setting.arena, setting.seen = .{ arena, search.seen };
            var answers = try search.answers.fresh(arena);
            search.seen = try runs.all(search.deck, setting, &unheard, search.setup, try passes.whole(&evaluator, search.deck, steps), &answers);
        }

        fn hasEnded(search: *const Self) bool {
            return @as(f64, @floatFromInt(search.generations)) >= search.card.how.itropt;
        }

        /// The least score that is found from the deck's own values and from the best of a spread over the ranges.
        fn descend(search: *Self) (Error || run.Error)!Fit {
            const arena = search.setting.arena;
            const card = search.card;
            const n, const m = .{ card.ranges.len, card.results.len };
            const aim: climbs.Aim = .{ .ranges = card.ranges, .goals = card.goals, .relin = card.how.relin, .relout = card.how.relout };
            const spread = try climbs.spreadOver(arena, card.ranges);
            const first = try search.tried(spread, 0);
            const all = try arena.alloc(Climb, spread.len / n);
            for (all, 0..) |*climb, k| climb.* = try .init(arena, &aim, spread[k * n ..][0..n], first[k * m ..][0..m]);
            // The deck's own values go first, whatever they are worth.
            std.mem.sort(Climb, all[1..], {}, Climb.before);
            const going = all[0..starts];
            var points: std.ArrayList(f64) = .empty;
            var is_met = false;
            // The least score of a way at its end, and until when a worse one goes on: twice as long as the first took.
            var ended = std.math.inf(f64);
            var patience: u32 = std.math.maxInt(u32);
            // Where one way has met every goal no other ends lower.
            while (!is_met) {
                points.clearRetainingCapacity();
                for (going) |*climb| if (climb.stop == null) try climb.ask(arena, &points);
                if (points.items.len == 0 or search.hasEnded()) break;
                var telling: Telling = .{ .ways = going[0..starts], .values = try search.tried(points.items, n), .each = (n + 1) * m };
                var asked: u32 = 0;
                for (going, &telling.place) |*climb, *place| {
                    place.* = if (climb.stop == null) asked else null;
                    asked += @intFromBool(climb.stop == null);
                }
                // A way with 22 sizes thinks for a millisecond, and a meeting takes one of its thousand microseconds (KR20).
                search.setting.pool.run(starts, &telling, Telling.one);
                for (going, telling.place) |*climb, place| if (place != null) {
                    is_met = is_met or climb.stop == .met;
                    if (climb.stop == null) continue;
                    ended = @min(ended, climb.score);
                    patience = @min(patience, 2 * search.generations);
                };
                if (search.generations >= patience) for (going) |*climb| if (climb.stop == null and climb.score >= ended) {
                    climb.stop = .itropt;
                };
            }
            var best = &going[0];
            for (going[1..]) |*climb| if (climb.score < best.score) {
                best = climb;
            };
            return search.fit(best.at, best.values, best.stop orelse .itropt);
        }

        /// The last value that passes, `relin` of the range from one that fails: `bisection` passes on the goal's upper side,
        /// or the one asked for, and `passfail` where the result has a value.
        fn section(search: *Self) (Error || run.Error)!Fit {
            const range, const goal, const how = .{ search.card.ranges[0], search.card.goals[0], search.card.how };
            const at = try search.setting.arena.dupe(f64, &.{range.guess});
            const measured = try search.setting.arena.dupe(f64, &.{std.math.nan(f64)});
            // One that fails and one that passes; which is which the first generation says.
            var ends = [2]f64{ range.least, range.most };
            while (!search.hasEnded()) {
                var points: [section_points + 2]f64 = undefined;
                for (&points, 0..) |*point, k| point.* = range.within(ends[0] + (ends[1] - ends[0]) * @as(f64, @floatFromInt(k)) / (section_points + 1));
                // Both ends are known from the second on.
                const known: usize = @intFromBool(search.generations > 0);
                const values = try search.tried(points[known .. points.len - known], 0);
                var pass: [points.len]bool = undefined;
                pass[0], pass[points.len - 1] = .{ false, true };
                for (values, pass[known..][0..values.len]) |value, *passed| passed.* = switch (how.kind) {
                    .passfail => !std.math.isNan(value),
                    .bisection => if (goal.side == .below) value < goal.value else value > goal.value,
                    .squares => unreachable,
                };
                if (pass[0] == pass[points.len - 1]) return search.fit(at, measured, .no_change);
                if (pass[0]) {
                    std.mem.reverse(bool, &pass);
                    std.mem.reverse(f64, &points);
                }
                var last = points.len - 1;
                while (pass[last - 1]) last -= 1;
                // Known ones are not among the values, and only the first generation, which has all, may be turned around.
                if (last < points.len - known) measured[0] = values[if (points[0] > points[1] and known == 0) points.len - 1 - last else last - known];
                ends = .{ points[last - 1], points[last] };
                at[0] = ends[1];
                if (@abs(ends[1] - ends[0]) <= @max(how.relin * (range.most - range.least), range.grid * (1 + 1e-9))) return search.fit(at, measured, .settled);
            }
            return search.fit(at, measured, .itropt);
        }

        fn fit(search: *const Self, at: []const f64, values: []const f64, stop: climbs.Stop) Fit {
            const aim: climbs.Aim = .{ .ranges = search.card.ranges, .goals = search.card.goals, .relin = 0, .relout = 0 };
            return .{ .card = search.card.*, .label = "", .at = at, .values = values, .score = aim.scoreOf(values), .runs = search.runs, .generations = search.generations, .stop = stop };
        }
    };
}

fn skipQuote(cursor: *@import("../reader/cursor.zig").Cursor) void {
    _ = cursor.take('{') or cursor.take('\'') or cursor.take('"');
}

/// The overrides of `base` and behind them `values`, one a parameter.
fn overridesAt(arena: Allocator, base: Pass, parameters: []const Parameter, values: []const f64) Allocator.Error![]const passes.Override {
    const all = try arena.alloc(passes.Override, base.overrides.len + values.len);
    @memcpy(all[0..base.overrides.len], base.overrides);
    for (all[base.overrides.len..], parameters, values) |*override, parameter, value| override.* = .{ .target = .parameter, .name = parameter.name, .value = value };
    return all;
}

/// The `.model` a search names.
fn howOf(evaluator: *Evaluator, called: Called) Error!How {
    const outline = evaluator.outline;
    var how: How = .{};
    const bins: outlines.Bins = outline.scopes.items[0].models.get(names.of(called.word)) orelse .{};
    if (bins.exact == outlines.none) return evaluator.refuse(.unknown, called.at, "no .model of the deck is called '{s}'", .{called.word});
    var cursor = outline.files.at(outline.models.items[bins.exact].place);
    if (cursor.name() != comptime names.of("opt")) return evaluator.refuse(.value, called.at, "'.model {s}' is not of the type 'opt'", .{called.word});
    while (cursor.item()) |item| {
        const Word = enum { itropt, relin, relout, level, method };
        const word = std.meta.stringToEnum(Word, names.spelled(&item.key)) orelse {
            if (item.key == 0) return evaluator.refuse(.form, item.place, "'{s}' is no 'name=value'", .{cursor.word()});
            try evaluator.notes.warn(&outline.files, .ignored, item.place, "'{s}' of a search is not read: 'itropt', 'relin', 'relout', 'method' and 'level' are", .{outline.files.wordAt(item.place)});
            cursor.skipUnbroken();
            continue;
        };
        if (word == .method) {
            how.kind = switch (cursor.name()) {
                names.of("bisection") => .bisection,
                names.of("passfail") => .passfail,
                else => return evaluator.refuse(.unsupported, item.place, "a search's method is 'bisection' or 'passfail'; without the word it is least squares", .{}),
            };
            continue;
        }
        const value = try evaluator.value(&cursor);
        switch (word) {
            .level => how.kind = if (value == 1) .squares else if (value == 2) .bisection else if (value == 3) .passfail else return evaluator.refuse(.unsupported, item.place, "a search's level is 1, 2 or 3", .{}),
            .method => unreachable, // read above
            inline else => |known| {
                if (!(value > 0)) return evaluator.refuse(.value, item.place, "'{t}' is above zero", .{known});
                @field(how, @tagName(known)) = value;
            },
        }
    }
    return how;
}
