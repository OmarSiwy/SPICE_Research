//! How often a deck runs, and with what changed: its `.step` cards, a `.temp`
//! of several temperatures, and the sweeps that move more than one voltage
//! source in; one pass each out. A pass is the deck built again with a value
//! put in another's place. That is dear for a sweep and simple for
//! everything, and a large circuit asks for its factor again at every point
//! anyway.
//! Cites: ESpice `docs/using/reference.md` (`.step`: the first card moves
//! slowest; `.temp`; `.option seed`, which draws a deck's numbers once without a Monte Carlo); ngspice 47 `spicelib/analysis/dctrcurv.c` (`.dc` of a
//! source, of a resistor, of `temp`, and one sweep inside another).
//!
//! Contents:
//! - `pub const Override = struct`: a value in another's place.
//! - `pub const Target = enum`: what a value stands for.
//! - `pub const Part = enum`: which cards of a pass are asked.
//! - `pub const Trial = struct`: what a point of a search is run for.
//! - `pub const Output = struct`: an output that a spread is of.
//! - `pub const Taken = struct`: what one of its circuits answered.
//!     - `pub fn isWhole(taken: *const Taken) bool`
//! - `pub const Pass = struct`: one run of the deck.
//!     - `pub fn asks(pass: Pass, kind: Control.Kind) bool`
//! - `pub const Axis = struct`: what moves, and how.
//! - `pub const Sweep = struct`: a sweep card and what moves in it.
//!     - `pub fn isPlain(sweep: Sweep) bool`, `pub fn scale(sweep: Sweep) []const u8`
//! - `pub fn sweepOf(evaluator: *Evaluator, control: Control) Error!Sweep`
//! - `pub fn give(frame: *Frame, outline: *const outlines.Outline, overrides: []const Override) void`
//! - `pub fn seedOf(evaluator: *Evaluator) Error!?u64`
//! - `pub fn stepsOf(evaluator: *Evaluator, deck: anytype) Error![]Pass`
//! - `pub fn whole(evaluator: *Evaluator, deck: anytype, steps: []const Pass) Error![]const Pass`
//! - `pub fn isElement(evaluator: *const Evaluator, name: Key) bool`

const std = @import("std");
const Allocator = std.mem.Allocator;
const names = @import("names.zig");
const outlines = @import("outline.zig");
const Control = outlines.Control;
const Cursor = @import("cursor.zig").Cursor;
const Draw = @import("dice.zig").Draw;
const Evaluator = @import("expression.zig").Evaluator;
const Frame = @import("expression.zig").Frame;
const Key = names.Key;
const Notes = @import("notes.zig").Notes;
const Place = @import("cursor.zig").Place;
const Error = Notes.Error;

/// A value in another's place: a parameter's, the temperature, or that of a
/// source, a resistor, a capacitor or a coil of the deck's own body.
pub const Override = struct { target: Target, name: Key, value: f64 };

pub const Target = enum { parameter, temperature, element };

/// Which cards of a pass are asked: all, or those at rest and the transients
/// apart, where a source stands elsewhere at rest than at time zero.
pub const Part = enum { all, resting, moving };

/// What a point of a search is run for: the cards of these kinds alone, and what every `.meas` of the deck comes to.
/// `rows`: per card of the deck the frequencies of its sweep that are solved, none for all; then `stands` is told whether what was
/// measured at them is what the whole sweep would give. `reads` is told the rows that a point a little beside this one needs.
pub const Trial = struct { kinds: std.EnumSet(Control.Kind), into: []f64, rows: []const []const u32 = &.{}, stands: ?*bool = null, reads: ?[][]const u32 = null, taken: ?*Taken = null };

/// An output of a circuit at rest, or of the small signal that the card in row `control` asks for: its column, less another where one is named.
pub const Output = struct { control: ?u32, columns: [2][]const u8 };

/// What a circuit answered of `outputs` (`control/spread.zig`): of one at rest its value, of a small signal the frequency, the real and the imaginary part, point by point;
/// and where `has_nodes` the volts of every node at rest, and what the nodes are called. All in `arena`, which several workers ask; nothing where the circuit has no answer.
pub const Taken = struct {
    arena: Allocator = undefined,
    outputs: []const Output = &.{},
    has_nodes: bool = false,
    values: []const []const f64 = &.{},
    nodes: []const f64 = &.{},
    names: []const []const u8 = &.{},

    /// Whether it answered.
    pub fn isWhole(taken: *const Taken) bool {
        return taken.values.len > 0;
    }
};

/// One run of the deck.
pub const Pass = struct {
    overrides: []const Override = &.{},
    /// Which combination of the `.step` cards' values it is.
    step: u32 = 0,
    part: Part = .all,
    /// Whether its transients start from given volts whatever their cards say, as with `uic`: they have no operating point (`restless.zig`).
    starts_given: bool = false,
    /// The one sweep card this pass is a point or a stretch of, by row of
    /// `Outline.controls`; `none` for a pass of every other card.
    control: u32 = outlines.none,
    /// Whether that card's pass is one point, an operating point, at `at`.
    point: bool = false,
    at: f64 = 0,
    /// What the `.step` cards put into the names of its plots: `rl=1000, temp=85`.
    label: []const u8 = "",
    /// Its numbers, where it is a run of a Monte Carlo, or where the deck's options have a seed; and the row of the card that asks for one.
    draw: ?Draw = null,
    scatter: u32 = outlines.none,
    /// Of a point of a search, which is no run of the deck's own.
    trial: ?Trial = null,

    /// Whether the deck's cards of `kind` are asked in it.
    pub fn asks(pass: Pass, kind: Control.Kind) bool {
        return if (pass.trial) |trial| trial.kinds.contains(kind) else true;
    }
};

/// Something that moves from `start` to `stop` by `step`, and what it is.
pub const Axis = struct { target: Target, name: Key, spelled: []const u8, is_source: bool, start: f64, stop: f64, step: f64 };

/// A `.dc` card: what moves at every point, and what moves after each of its sweeps.
pub const Sweep = struct {
    inner: Axis,
    outer: ?Axis,

    /// Whether the core runs it as it is: a voltage source alone.
    pub fn isPlain(sweep: Sweep) bool {
        return sweep.outer == null and sweep.inner.is_source;
    }

    /// What ngspice calls the axis of the plot.
    pub fn scale(sweep: Sweep) []const u8 {
        if (sweep.inner.is_source) return if (std.ascii.toLower(sweep.inner.spelled[0]) == 'i') "i(i-sweep)" else "v(v-sweep)";
        return switch (sweep.inner.target) {
            .temperature => "temp-sweep",
            .parameter => sweep.inner.spelled,
            .element => "res-sweep",
        };
    }
};

/// The most runs one deck asks for.
const passes_max = 100_000;

/// What a `.step` card moves, and through which values.
const Told = struct { target: Target, name: Key, spelled: []const u8, values: []const f64 };

/// Puts the parameters among `overrides` into `frame`, that of the deck's own body in `outline`.
pub fn give(frame: *Frame, outline: *const outlines.Outline, overrides: []const Override) void {
    for (overrides) |override| if (override.target == .parameter) {
        // A branch of an `.if` may leave the parameter out.
        const row = outline.scopes.items[0].parameters.getIndex(override.name) orelse continue;
        frame.values[row] = override.value;
        frame.states[row] = .known;
        if (frame.moved.len > 0) frame.moved[row] = true;
    };
}

/// Reads the `.dc` card `control`: `name start stop step [name start stop step]`.
pub fn sweepOf(evaluator: *Evaluator, control: Control) Error!Sweep {
    var cursor = evaluator.outline.files.at(control.rest);
    const inner = try axisOf(evaluator, &cursor);
    const outer = if (cursor.peek() != 0) try axisOf(evaluator, &cursor) else null;
    if (cursor.peek() != 0) return evaluator.refuse(.form, cursor.place(), "a sweep is 'name start stop step', once or twice", .{});
    return .{ .inner = inner, .outer = outer };
}

/// What `.option seed=n` says, the last of them; null for none. ngspice's `seed=random` is another number at each run, and 1 here, as in ESpice.
pub fn seedOf(evaluator: *Evaluator) Error!?u64 {
    var seed: ?u64 = null;
    for (evaluator.outline.controls.items) |control| if (control.kind == .option) {
        var cursor = evaluator.outline.files.at(control.rest);
        while (cursor.item()) |item| : (cursor.skipUnbroken()) {
            if (item.key != comptime names.of("seed")) continue;
            var ahead = cursor;
            const value = if (ahead.name() == comptime names.of("random")) 1 else try evaluator.value(&cursor);
            if (!(value >= 0 and value <= std.math.maxInt(u32)) or value != @trunc(value)) return evaluator.refuse(.value, item.place, "a seed is a whole number from 0 on, or 'random'", .{});
            seed = @intFromFloat(value);
        }
    };
    return seed;
}

/// Every combination of the deck's `.step` cards, a pass each, in the
/// evaluator's arena. A card's numbers are worked out with the values of the
/// steps before it (`deck.under`): an inner `.step` may go where the outer sends it.
pub fn stepsOf(evaluator: *Evaluator, deck: anytype) Error![]Pass {
    const arena = evaluator.arena;
    const controls = evaluator.outline.controls.items;
    var steps: std.ArrayList(Pass) = .empty;
    try steps.append(arena, .{});
    // What each `.step` goes through behind the first combination of those before it, and behind the last.
    var moved: std.ArrayList(struct { control: Control, ends: [2][]const f64 }) = .empty;
    for (controls) |control| if (control.kind == .step or control.kind == .temperature) {
        var cursor = evaluator.outline.files.at(control.rest);
        const before = steps.items;
        // One temperature is the circuit's, and no step of anything.
        if (control.kind == .temperature and (try temperaturesOf(evaluator, &cursor)).values.len < 2) continue;
        steps = .empty;
        var ends: [2][]const f64 = .{ &.{}, &.{} };
        for (before) |outer| {
            var within = try deck.under(arena, evaluator.notes, outer);
            cursor = evaluator.outline.files.at(control.rest);
            const told = if (control.kind == .step) try valuesOf(&within.evaluator, control, &cursor) else try temperaturesOf(&within.evaluator, &cursor);
            if (steps.items.len + told.values.len > passes_max) return evaluator.refuse(.form, control.card, "more than {d} runs of the deck", .{passes_max});
            if (ends[0].len == 0) ends[0] = told.values;
            ends[1] = told.values;
            for (told.values) |value| {
                const put = [1]Override{.{ .target = told.target, .name = told.name, .value = value }};
                try steps.append(arena, .{
                    .overrides = try std.mem.concat(arena, Override, &.{ outer.overrides, &put }),
                    .label = try arena.print("{s}{s}{s}={d}", .{ outer.label, if (outer.label.len > 0) ", " else "", told.spelled, value }),
                });
            }
        }
        if (control.kind == .step) try moved.append(arena, .{ .control = control, .ends = ends });
    };
    // The first card moves slowest, so its values cannot go by those of one behind it: seen in the first run and in the last.
    if (moved.items.len > 1) for ([_]Pass{ steps.items[0], steps.items[steps.items.len - 1] }, 0..) |step, which| for (moved.items) |one| {
        var within = try deck.under(arena, evaluator.notes, step);
        var cursor = evaluator.outline.files.at(one.control.rest);
        const there = try valuesOf(&within.evaluator, one.control, &cursor);
        if (!std.mem.eql(f64, there.values, one.ends[which])) return evaluator.refuse(.form, one.control.card, "the values of this .step go by what a .step behind it moves: put that one first", .{});
    };
    return steps.items;
}

/// The passes of the deck: each of `combinations` times the runs of its `.mc`, and of each what its sweeps take beside the
/// one pass of all else. They live in the evaluator's arena.
pub fn whole(evaluator: *Evaluator, deck: anytype, combinations: []const Pass) Error![]const Pass {
    const arena = evaluator.arena;
    const controls = evaluator.outline.controls.items;
    var steps: std.ArrayList(Pass) = .empty;
    try steps.appendSlice(arena, combinations);
    const seed = try seedOf(evaluator);
    // A circuit of a spread brings its own numbers.
    if (seed) |given| for (steps.items) |*step| if (step.draw == null) {
        step.draw = .{ .seed = given, .run = 0 };
    };
    for (controls, 0..) |control, row| if (control.kind == .scatter and combinations[0].asks(.scatter)) {
        const before = steps.items;
        if (before.len > 0 and before[0].scatter != outlines.none) return evaluator.refuse(.form, control.card, "a second .mc", .{});
        steps = .empty;
        for (before) |outer| {
            var within = try deck.under(arena, evaluator.notes, outer);
            const told = try scatterOf(&within.evaluator, control, seed orelse 1);
            if (steps.items.len + @as(u64, told.runs) > passes_max) return evaluator.refuse(.form, control.card, "more than {d} runs of the deck", .{passes_max});
            for (0..told.runs) |k| {
                var pass = outer;
                pass.draw = told.first;
                pass.draw.?.run += @intCast(k);
                pass.scatter = @intCast(row);
                try steps.append(arena, pass);
            }
        }
    };
    var passes: std.ArrayList(Pass) = .empty;
    for (steps.items, 0..) |stepped, index| {
        var step = stepped;
        step.step = @intCast(index);
        try passes.append(arena, step);
        for (controls, 0..) |control, row| if (control.kind == .dc and step.asks(.dc)) {
            var sweep = try sweepOf(evaluator, control);
            if (sweep.isPlain()) continue;
            if (step.overrides.len > 0 or step.draw != null) {
                var within = try deck.under(arena, evaluator.notes, step);
                sweep = try sweepOf(&within.evaluator, control);
            }
            const outers = if (sweep.outer) |outer| try countOf(evaluator, control, outer) else 1;
            const inners = if (sweep.inner.is_source) 1 else try countOf(evaluator, control, sweep.inner);
            if (passes.items.len + @as(u64, outers) * inners > passes_max) return evaluator.refuse(.form, control.card, "more than {d} runs of the deck", .{passes_max});
            for (0..outers) |j| for (0..inners) |k| {
                var overrides: std.ArrayList(Override) = .empty;
                try overrides.appendSlice(arena, step.overrides);
                if (sweep.outer) |outer| try overrides.append(arena, .{ .target = outer.target, .name = outer.name, .value = valueAt(outer, j) });
                const at = valueAt(sweep.inner, k);
                if (!sweep.inner.is_source) try overrides.append(arena, .{ .target = sweep.inner.target, .name = sweep.inner.name, .value = at });
                try passes.append(arena, .{ .overrides = overrides.items, .step = step.step, .control = @intCast(row), .point = !sweep.inner.is_source, .at = at, .label = step.label, .draw = step.draw, .scatter = step.scatter, .trial = step.trial });
            };
        };
    }
    return passes.items;
}

/// Whether the deck's own body has an element called `name`.
pub fn isElement(evaluator: *const Evaluator, name: Key) bool {
    const files = &evaluator.outline.files;
    for (evaluator.outline.scopes.items[0].stretches.items) |stretch| {
        const piece = files.pieces.items[stretch.piece];
        for (stretch.first..stretch.last) |card| {
            const at = piece.words.starts[piece.words.cards[card]];
            if (names.of(files.wordAt(.{ .at = at, .file = piece.file })) == name) return true;
        }
    }
    return false;
}

// ---- private ----

/// `.mc runs [sigma] [seed=n] [first=n] [levels=3]`, by `seed` where it says none: how many runs, and the first of them.
fn scatterOf(evaluator: *Evaluator, control: Control, seed: u64) Error!struct { runs: u32, first: Draw } {
    var cursor = evaluator.outline.files.at(control.rest);
    var draw: Draw = .{ .seed = seed, .run = 0 };
    var runs: u32 = 0;
    var numbers: usize = 0;
    while (cursor.item()) |item| {
        const Key_ = enum { seed, first, levels, none };
        const key: Key_ = if (item.key == 0) .none else std.meta.stringToEnum(Key_, names.spelled(&item.key)) orelse
            return evaluator.refuse(.form, item.place, "'{s}' of a .mc is not read", .{names.spelled(&item.key)});
        const value = try evaluator.value(&cursor);
        if (key == .none and numbers == 1) {
            if (!(value >= 0) or !std.math.isFinite(value)) return evaluator.refuse(.form, item.place, "elements stray by a share of themselves, not by {d}", .{value});
            draw.sigma = value;
        } else if (key == .levels) {
            if (value != 3) return evaluator.refuse(.value, item.place, "'levels=3' gives every normal number one of three values; no other count is built", .{});
            draw.is_leveled = true;
        } else {
            if (!(value >= 0 and value <= std.math.maxInt(u32)) or value != @trunc(value) or (key == .none and numbers > 1)) return evaluator.refuse(.form, item.place, "it is '.mc runs [sigma] [seed=n] [first=n] [levels=3]', the runs counted from 0", .{});
            switch (key) {
                .seed => draw.seed = @intFromFloat(value),
                .first => draw.run = @intFromFloat(value),
                .none => runs = @intFromFloat(value),
                .levels => unreachable, // read above
            }
        }
        numbers += @intFromBool(key == .none);
    }
    if (runs == 0) return evaluator.refuse(.form, control.card, "how many runs: '.mc 200'", .{});
    return .{ .runs = runs, .first = draw };
}

/// What a name of a sweep or a step is. `is_parameter`: the card says so, which decides where a source has the name too.
fn targetOf(evaluator: *Evaluator, word: []const u8, place: Place, is_parameter: bool) Error!Target {
    if (word.len == 0) return evaluator.refuse(.form, place, "the name of what moves is missing", .{});
    const name = names.of(word);
    if (name == comptime names.of("temp")) return .temperature;
    const known = evaluator.outline.scopes.items[0].parameters.contains(name);
    if (is_parameter and known) return .parameter;
    // A source and a parameter of one name: ngspice moves the source.
    if (std.mem.findScalar(u8, "vi", std.ascii.toLower(word[0])) != null and isElement(evaluator, name)) return .element;
    if (known) return .parameter;
    if (std.mem.findScalar(u8, "virlc", std.ascii.toLower(word[0])) != null) return .element;
    return evaluator.refuse(.unknown, place, "'{s}' is no source, no parameter and no 'temp'", .{word});
}

fn axisOf(evaluator: *Evaluator, cursor: *Cursor) Error!Axis {
    const place = cursor.nextPlace();
    const word = cursor.word();
    const target = try targetOf(evaluator, word, place, false);
    const start = try evaluator.value(cursor);
    const stop = try evaluator.value(cursor);
    var step = try evaluator.value(cursor);
    // ngspice turns a step that leads away around.
    if ((stop - start) * step < 0) step = -step;
    // A sweep of one point needs no step.
    if (start == stop and step == 0) step = 1;
    if (step == 0 or !std.math.isFinite((stop - start) / step) or (stop - start) / step > 1e8) return evaluator.refuse(.value, place, "a sweep of {e} to {e} by {e}", .{ start, stop, step });
    return .{ .target = target, .name = names.of(word), .spelled = word, .is_source = target == .element and (std.ascii.toLower(word[0]) == 'v' or std.ascii.toLower(word[0]) == 'i'), .start = start, .stop = stop, .step = step };
}

fn countOf(evaluator: *Evaluator, control: Control, axis: Axis) Error!u32 {
    const count = @floor((axis.stop - axis.start) / axis.step + 1e-6) + 1;
    if (count > passes_max) return evaluator.refuse(.form, control.card, "more than {d} runs of the deck", .{passes_max});
    return @intFromFloat(count);
}

fn valueAt(axis: Axis, index: usize) f64 {
    return axis.start + @as(f64, @floatFromInt(index)) * axis.step;
}

/// `.temp degrees ...`, each a run of the deck, as HSPICE reads it.
fn temperaturesOf(evaluator: *Evaluator, cursor: *Cursor) Error!Told {
    var values: std.ArrayList(f64) = .empty;
    while (cursor.peek() != 0) {
        if (cursor.take(',')) continue;
        try values.append(evaluator.arena, try evaluator.value(cursor));
    }
    return .{ .target = .temperature, .name = comptime names.of("temp"), .spelled = "temp", .values = values.items };
}

/// `.step [lin|dec|oct] [param] name start stop step|points`, `.step [param] name list value ...`.
fn valuesOf(evaluator: *Evaluator, control: Control, cursor: *Cursor) Error!Told {
    const arena = evaluator.arena;
    var spread: enum { lin, dec, oct } = .lin;
    var place = cursor.nextPlace();
    var word = cursor.word();
    inline for (.{ "lin", "dec", "oct" }) |known| if (std.ascii.eqlIgnoreCase(word, known)) {
        spread = @field(@TypeOf(spread), known);
        place = cursor.nextPlace();
        word = cursor.word();
        break;
    };
    const is_parameter = std.ascii.eqlIgnoreCase(word, "param");
    if (is_parameter) {
        place = cursor.nextPlace();
        word = cursor.word();
    }
    const target = try targetOf(evaluator, word, place, is_parameter);
    var values: std.ArrayList(f64) = .empty;
    const before = cursor.*;
    if (cursor.name() == comptime names.of("list")) {
        while (cursor.peek() != 0) {
            if (cursor.take(',')) continue;
            try values.append(arena, try evaluator.value(cursor));
        }
    } else {
        cursor.* = before;
        const start = try evaluator.value(cursor);
        const stop = try evaluator.value(cursor);
        const step = try evaluator.value(cursor);
        if (cursor.peek() != 0) return evaluator.refuse(.form, cursor.place(), "a step is 'name start stop step' or 'name list value ...'", .{});
        const count: f64 = switch (spread) {
            .lin => (stop - start) / step,
            .dec => @log10(stop / start) * step,
            .oct => @log2(stop / start) * step,
        };
        if (!(count >= 0) or count > passes_max) return evaluator.refuse(.form, control.card, "a step of {e} to {e} by {e}", .{ start, stop, step });
        for (0..@as(usize, @intFromFloat(@floor(count + 1e-6))) + 1) |k| {
            const along: f64 = @floatFromInt(k);
            try values.append(arena, switch (spread) {
                .lin => start + along * step,
                .dec => start * std.math.pow(f64, 10, along / step),
                .oct => start * std.math.pow(f64, 2, along / step),
            });
        }
    }
    if (values.items.len == 0) return evaluator.refuse(.form, control.card, "a step through no value", .{});
    const spelled = try arena.dupe(u8, word);
    return .{ .target = target, .name = names.of(word), .spelled = std.ascii.lowerString(spelled, spelled), .values = values.items };
}
