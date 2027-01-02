//! The `.meas` cards of a deck: their text in; the cards the core's output
//! layer evaluates and prints out. A result named by an earlier card may be
//! computed with in a later one's `param`. Formulas are the evaluator's.
//! Cites: ngspice 47 `frontend/com_measure2.c` (`measure_parse_trigtarg`,
//! `_find`, `_when`, `_stdParams`; a window left out is the whole run, and a
//! level left out is never crossed); `core.measure_card`, what each field is. HSPICE's `goal`, `weight` and `minval`.
//!
//! Contents:
//! - `pub const Analysis`: what a measurement is over.
//! - `pub fn analysisOf(result: core.Result) ?Analysis`
//! - `pub const Goal = struct`: what a search wants of a measurement.
//!     - `pub fn miss(goal: Goal, measured: f64) f64`, `pub fn counts(goal: Goal, off: f64) bool`
//! - `pub fn list(evaluator: *Evaluator, arena: Allocator) Error![]const core.Measure`
//! - `pub fn withGoals(evaluator: *Evaluator, arena: Allocator) Error!struct { []const core.Measure, []const Goal }`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const plots = @import("plots.zig");
const names = @import("reader").names;
const Control = @import("reader").outline.Control;
const Cursor = @import("reader").cursor.Cursor;
const Evaluator = @import("reader").expression.Evaluator;
const Measured = @import("reader").measured.Measured;
const Notes = @import("reader").notes.Notes;
const Place = @import("reader").cursor.Place;
const Clause = core.MeasureClause;
const Measure = core.Measure;
const Op = core.MeasureOp;
const Error = Notes.Error;

/// What a measurement is over, as the output layer numbers analyses.
pub const Analysis = @FieldType(Measure, "analysis");

/// What a search wants of a measurement: `goal=v`, `goal<v` or `goal>v`. A card without one has a `value` that is no number.
pub const Goal = struct {
    value: f64 = std.math.nan(f64),
    side: enum { at, below, above } = .at,
    weight: f64 = 1,
    /// The least size a miss is a share of: a goal of zero has none of its own.
    minval: f64 = 1e-12,

    /// How far `measured` is from it, a share of the goal's size times the weight. Where a side is asked for, more than
    /// zero is wrong and less is room.
    pub fn miss(goal: Goal, measured: f64) f64 {
        const off = goal.weight * (measured - goal.value) / @max(@abs(goal.value), goal.minval);
        return if (goal.side == .above) -off else off;
    }

    /// Whether a miss of `off` counts.
    pub fn counts(goal: Goal, off: f64) bool {
        return goal.side == .at or off > 0;
    }
};

const analyses: std.StaticStringMap(Analysis) = .initComptime(.{ .{ "tran", .tran }, .{ "ac", .ac }, .{ "dc", .dc }, .{ "noise", .noise }, .{ "dcmatch", .dcmatch }, .{ "acmatch", .acmatch } });

const functions: std.StaticStringMap(core.MeasureFunc) = .initComptime(.{
    .{ "trig", .trig_targ }, .{ "delay", .trig_targ }, .{ "find", .find },        .{ "when", .when },
    .{ "avg", .avg },        .{ "min", .min },         .{ "max", .max },          .{ "min_at", .min_at },
    .{ "max_at", .max_at },  .{ "pp", .pp },           .{ "rms", .rms },          .{ "integ", .integ },
    .{ "integral", .integ }, .{ "deriv", .deriv },     .{ "derivative", .deriv }, .{ "param", .param },
});

const Reader = struct {
    evaluator: *Evaluator,
    arena: Allocator,
    measures: std.ArrayList(Measure) = .empty,
    /// The analysis that the card at hand is over: the quantities of a small signal have parts, a noise has columns of its own.
    over: Analysis = .tran,
    /// Of the card at hand.
    goal: Goal = .{},

    /// `tran|ac|dc|noise|dcmatch|acmatch name function ...`.
    fn card(reader: *Reader, control: Control, cursor: *Cursor) Error!Measure {
        const over = cursor.name();
        const analysis = analyses.get(names.spelled(&over)) orelse return reader.refuse(control.card, "a measurement is over 'tran', 'ac', 'dc', 'noise', 'dcmatch' or 'acmatch'", .{});
        reader.over = analysis;
        const name = try reader.arena.dupe(u8, cursor.word());
        _ = std.ascii.lowerString(name, name);
        const before = cursor.*;
        const item = cursor.item() orelse return reader.refuse(control.card, "a measurement without what it measures", .{});
        const word = if (item.key != 0) item.key else cursor.name();
        const function = functions.get(names.spelled(&word)) orelse return reader.refuse(item.place, "no measurement is called '{s}'", .{reader.evaluator.outline.files.wordAt(item.place)});
        if (name.len == 0) return reader.refuse(before.place(), "a measurement without a name", .{});
        // A window left out is the whole run, which for a sweep may be below zero.
        const open: Clause = if (analysis == .dc) .{ .from = -1e99, .to = 1e99 } else .{};
        var made: Measure = .{ .analysis = analysis, .name = name, .func = function, .first = open, .second = open };
        switch (function) {
            .param => {
                if (item.key == 0) return reader.refuse(item.place, "it is 'param=expression'", .{});
                made.expr = try reader.expression(cursor, .param);
            },
            .trig_targ => {
                try reader.clause(cursor, &made.first, .value);
                if (cursor.name() != comptime names.of("targ")) return reader.refuse(control.card, "a 'trig' without its 'targ'", .{});
                try reader.clause(cursor, &made.second, .value);
                for ([_]Clause{ made.first, made.second }) |one| {
                    if (one.rise == core.measure_unset and one.fall == core.measure_unset and one.cross == core.measure_unset and !isPlaced(one)) return reader.refuse(control.card, "which edge: 'rise=', 'fall=', 'cross=' or 'at='", .{});
                }
                if (made.second.from == open.from) made.second.from = made.first.from;
            },
            .find, .deriv => {
                try reader.clause(cursor, &made.first, .value);
                if (cursor.peek() != 0) {
                    if (cursor.name() != comptime names.of("when")) return reader.refuse(control.card, "what follows is 'at=' or 'when'", .{});
                    try reader.clause(cursor, &made.second, .level);
                } else if (!isPlaced(made.first)) {
                    if (function != .find or analysis != .dcmatch and !isTotal(made.first)) return reader.refuse(control.card, "where: 'at=' or 'when'", .{});
                    // Of the whole band at its end, of a spread at rest its only point.
                    made.first.at = std.math.inf(f64);
                }
            },
            .when => try reader.clause(cursor, &made.first, .level),
            else => try reader.clause(cursor, &made.first, .value),
        }
        while (try reader.aim(cursor)) {}
        if (cursor.peek() != 0) return reader.refuse(cursor.place(), "'{s}' is not read here", .{cursor.word()});
        return made;
    }

    /// Says where a measurement has nothing to measure: no such analysis, or a window that opens behind the transient's end.
    fn weigh(reader: *Reader, card_at: Place, made: *const Measure) Error!void {
        const outline = reader.evaluator.outline;
        var end: ?f64 = null;
        for (outline.controls.items) |control| switch (control.kind) {
            inline .ac, .dc, .noise, .dcmatch, .acmatch => |kind| if (made.analysis == @field(Analysis, @tagName(kind))) return,
            .tran => if (made.analysis == .tran) {
                var cursor = outline.files.at(control.rest);
                _ = try reader.evaluator.value(&cursor);
                end = @max(end orelse 0, try reader.evaluator.value(&cursor));
            },
            else => {},
        };
        const last = end orelse return reader.evaluator.notes.warn(&outline.files, .ignored, card_at, "nothing to measure: the deck has no .{t}", .{made.analysis});
        if (made.first.from > last) try reader.evaluator.notes.warn(&outline.files, .value, card_at, "the window opens at {e} s, and the transient ends at {e}: the 0 it gives, as ngspice does, is of no wave", .{ made.first.from, last });
    }

    /// `[quantity[=level|=quantity]] [key=value ...]`, up to a word that is
    /// neither. `level`: the quantity is held against something.
    fn clause(reader: *Reader, cursor: *Cursor, into: *Clause, what: enum { value, level }) Error!void {
        const evaluator = reader.evaluator;
        const before_it = cursor.*;
        if (try reader.quantity(cursor)) |read| {
            into.vec, into.ops, into.vectype = read;
            if (what == .level) {
                if (!cursor.take('=')) return reader.refuse(cursor.place(), "it is 'quantity=level'", .{});
                if (try reader.quantity(cursor)) |other| {
                    into.vec2, into.ops2, const part = other;
                    // Each side in its own part: the clause has one letter, the first side's.
                    if (reader.over == .ac and part != into.vectype and into.ops2.len == 0) into.ops2 = try reader.arena.dupe(Op, &.{.{ .vector = .{ .name = into.vec2, .part = if (part == 0) 'r' else part } }});
                } else try reader.set(cursor, into, .val);
            }
        } else {
            const at = cursor.nextPlace();
            const word = cursor.word();
            if (word.len > 0 and cursor.peek() == '(') return reader.refuse(at, "'{s}(' is no quantity: 'v(', 'i(', 'par(', or of a small signal 'vm(', 'vdb(', 'vp(', 'vr(', 'vi('", .{word});
            cursor.* = before_it;
            if (what == .level) return reader.refuse(at, "it is 'quantity=level'", .{});
        }
        while (true) {
            if (try reader.aim(cursor)) continue;
            const before = cursor.*;
            const item = cursor.item() orelse return;
            if (item.key == 0) {
                cursor.* = before;
                return;
            }
            const Key = enum { val, td, from, to, at, rise, fall, cross };
            const key = std.meta.stringToEnum(Key, names.spelled(&item.key)) orelse return reader.refuse(item.place, "'{s}' is not read here", .{names.spelled(&item.key)});
            const start = cursor.*;
            const last = cursor.name() == comptime names.of("last");
            if (!last) cursor.* = start;
            if (std.meta.stringToEnum(core.MeasureRef.Field, @tagName(key))) |field| {
                try reader.set(cursor, into, field);
                continue;
            }
            const value: f64 = if (last) core.measure_last else try evaluator.value(cursor);
            switch (key) {
                .val, .td, .from, .to, .at => unreachable, // set above
                .rise, .fall, .cross => {
                    if (!last and !(value >= 1 and value < 1e9)) return reader.refuse(item.place, "edges are counted from one", .{});
                    const count: i32 = @intFromFloat(@round(value));
                    into.rise = if (key == .rise) count else core.measure_unset;
                    into.fall = if (key == .fall) count else core.measure_unset;
                    into.cross = if (key == .cross) count else core.measure_unset;
                },
            }
        }
    }

    /// Reads the `goal=v`, `goal<v`, `goal>v`, `weight=v` or `minval=v` at the cursor; false, the cursor where it was, for all else.
    fn aim(reader: *Reader, cursor: *Cursor) Error!bool {
        const start = cursor.nextPlace();
        const Word = enum { goal, weight, minval };
        const word = for (std.enums.values(Word)) |word| {
            if (std.ascii.startsWithIgnoreCase(cursor.text[cursor.at..cursor.end], @tagName(word))) break word;
        } else return false;
        cursor.at += @intCast(@tagName(word).len);
        const sign = cursor.peek();
        if (sign != '=' and (word != .goal or (sign != '<' and sign != '>'))) {
            cursor.at = start.at;
            return false;
        }
        cursor.at += 1;
        const value = try reader.evaluator.value(cursor);
        switch (word) {
            .goal => {
                reader.goal.value = value;
                reader.goal.side = if (sign == '<') .below else if (sign == '>') .above else .at;
            },
            inline else => |known| {
                if (!(value > 0)) return reader.refuse(start, "'{t}' is above zero", .{known});
                @field(reader.goal, @tagName(known)) = value;
            },
        }
        return true;
    }

    /// Sets `field` of a clause to the value at the cursor: a number now, or, of
    /// an expression that names earlier measurements, when they are known.
    fn set(reader: *Reader, cursor: *Cursor, into: *Clause, field: core.MeasureRef.Field) Error!void {
        const told = [1]core.MeasureRef{.{ .field = field, .expr = try reader.expression(cursor, .value) }};
        if (told[0].expr.len == 1 and told[0].expr[0] == .num) switch (field) {
            inline else => |known| @field(into, @tagName(known)) = told[0].expr[0].num,
        } else into.refs = try std.mem.concat(reader.arena, core.MeasureRef, &.{ into.refs, &told });
    }

    const Quantity = struct { []const u8, []const Op, u8 };

    /// `v(a)`, `v(a,b)`, `i(source)`, `vdb(a)` of a small signal, `@device[value]`, `par('expression')`, or a name with a `#`
    /// alone; or a noise's column, `inoise_spectrum`; null, the cursor where it was, when none is next.
    fn quantity(reader: *Reader, cursor: *Cursor) Error!?Quantity {
        const before = cursor.*;
        const word = cursor.word();
        if (reader.over == .noise) for (plots.total_columns) |pair| if (std.ascii.eqlIgnoreCase(word, pair[1])) {
            // The curves have the sum of the squares from the band's start to each frequency, and a total is its root.
            return .{ "par", try reader.arena.dupe(Op, &.{ .{ .vector = .{ .name = pair[0] } }, .{ .call = .{ .of = root, .takes = 1 } } }), 0 };
        };
        if (std.ascii.eqlIgnoreCase(word, "par") and cursor.take('(')) {
            const ops = try reader.expression(cursor, .wave);
            if (!cursor.take(')')) return reader.refuse(cursor.place(), "a 'par(' without its ')'", .{});
            return .{ "par", ops, 0 };
        }
        // `@m1[gm]` is a word to the cursor, and a formula's reader stands before it.
        const is_inside = word.len > 0 and word[0] == '@';
        if (is_inside) cursor.* = before;
        const op = try outputAt(reader, cursor, if (is_inside) "" else word) orelse {
            cursor.* = before;
            return null;
        };
        // One vector is read as it is; a difference is computed point by point.
        if (op == .vector and op.vector.name.len > 0 and op.vector.minus.len == 0) return .{ op.vector.name, &.{}, op.vector.part };
        return .{ "par", try reader.arena.dupe(Op, &.{op}), 0 };
    }

    /// The quantity that begins with `word`, which the cursor stands behind: one of `quantity`'s, or the time of a transient; null for
    /// all else.
    fn outputAt(asker: *anyopaque, cursor: *Cursor, word: []const u8) Error!?Op {
        const reader: *Reader = @ptrCast(@alignCast(asker));
        const arena = reader.arena;
        var at = cursor.place();
        at.at -= @intCast(word.len);
        if (word.len == 0) return if (cursor.insideName()) |name| .{ .vector = .{ .name = try std.ascii.allocLowerString(arena, name) } } else null;
        if (cursor.peek() == '(') {
            const part = reader.partOf(word) orelse return null;
            const letter = std.ascii.toLower(word[0]);
            const one, const other = try plots.outputNames(reader.evaluator, cursor, at, letter);
            const vector: core.MeasureVector = .{ .name = try reader.side(letter, one.word), .minus = try reader.side(letter, other.word), .part = part };
            return if (vector.name.len + vector.minus.len == 0) .{ .num = 0 } else .{ .vector = vector };
        }
        // `v1#branch` is a source's current, `y1#branch1` a column so called, all else a voltage: `t1#i1`, a node `a_12#`.
        if (std.mem.findScalar(u8, word, '#')) |mark| {
            const end = try std.ascii.allocLowerString(arena, word[mark..]);
            if (std.mem.eql(u8, end, "#branch")) return .{ .vector = .{ .name = try plots.columnOf(reader.evaluator, arena, 'i', word[0..mark]) } };
            if (!std.mem.startsWith(u8, end, "#branch")) return .{ .vector = .{ .name = try plots.columnOf(reader.evaluator, arena, 'v', word) } };
        } else if (reader.over == .tran) {
            if (!std.ascii.eqlIgnoreCase(word, "time")) return null;
        } else if (reader.over == .dcmatch or reader.over == .acmatch) {
            // A cause, `m1@vto`, or a sigma.
        } else if (reader.over != .noise or !std.ascii.startsWithIgnoreCase(word, "onoise") and !std.ascii.startsWithIgnoreCase(word, "inoise")) return null;
        return .{ .vector = .{ .name = try std.ascii.allocLowerString(arena, word) } };
    }

    /// The earlier measurement `word`; null for all else.
    fn resultAt(asker: *anyopaque, cursor: *Cursor, word: []const u8) Error!?Op {
        const reader: *Reader = @ptrCast(@alignCast(asker));
        for (reader.measures.items, 0..) |measure, row| if (std.ascii.eqlIgnoreCase(measure.name, word)) return .{ .measure = @intCast(row) };
        // `v(` and `i(` the evaluator knows itself.
        if (word.len > 1 and cursor.peek() == '(' and reader.partOf(word) != null) return reader.refuse(cursor.place(), "'{s}(' is a curve, and this is worked out once: give what you want of it a .meas of its own and name that", .{word});
        return null;
    }

    /// Which part of a quantity `word` before a bracket asks for, as a clause has it: `v`, `i`, of a small signal `vm`, `vdb`, `vp`, `vr`,
    /// `vi` too. Null where it is no quantity.
    fn partOf(reader: *const Reader, word: []const u8) ?u8 {
        if (std.mem.findScalar(u8, "vViI", word[0]) == null) return null;
        if (word.len == 1) return if (reader.over == .ac) 'r' else 0;
        if (reader.over == .ac) for ([_][]const u8{ "m", "db", "p", "ph", "r", "i" }) |known| if (std.ascii.eqlIgnoreCase(word[1..], known)) return known[0];
        return null;
    }

    /// The column of one side of a pair, a node or a source; nothing for ground and for what is not there.
    fn side(reader: *Reader, letter: u8, name: []const u8) Allocator.Error![]const u8 {
        return if (name.len == 0 or letter == 'v' and names.isGround(names.of(name))) "" else plots.columnOf(reader.evaluator, reader.arena, letter, name);
    }

    /// An expression as operations in postfix order, in quotes, braces or bare: of a `par()`, which computes with quantities at every
    /// sample, or of earlier measurements, as a card's `param=` or as the value of a key.
    fn expression(reader: *Reader, cursor: *Cursor, what: enum { wave, param, value }) Error![]const Op {
        const place = cursor.nextPlace();
        var written: Measured = .{ .asker = reader, .leafAt = if (what == .wave) outputAt else resultAt, .by_source = what == .wave };
        const value = try reader.evaluator.measuredOf(cursor, &written, what != .value);
        return written.postfix(reader.arena, value) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.TooLong => reader.refuse(place, "this formula is too long, its functions written out: give a part of it a .meas of its own", .{}),
        };
    }

    fn refuse(reader: *Reader, place: Place, comptime format: []const u8, arguments: anytype) Error {
        return reader.evaluator.refuse(.form, place, format, arguments);
    }
};

/// The analysis whose measurements `result` answers, by the name of its plot; null for none.
pub fn analysisOf(result: core.Result) ?Analysis {
    for ([_]struct { []const u8, Analysis }{ .{ "Transient Analysis", .tran }, .{ plots.exponential_plot, .tran }, .{ "AC Analysis", .ac }, .{ "DC transfer characteristic", .dc }, .{ "Noise Spectral Density Curves", .noise }, .{ "DC Mismatch", .dcmatch }, .{ "AC Mismatch", .acmatch } }) |known| {
        if (std.mem.startsWith(u8, result.plotname, known[0])) return known[1];
    }
    return null;
}

/// Every `.meas` card, in the deck's order, in `arena`.
pub fn list(evaluator: *Evaluator, arena: Allocator) Error![]const Measure {
    return (try withGoals(evaluator, arena))[0];
}

/// `list`, and per card what a search wants of it.
pub fn withGoals(evaluator: *Evaluator, arena: Allocator) Error!struct { []const Measure, []const Goal } {
    var goals: std.ArrayList(Goal) = .empty;
    var reader: Reader = .{ .evaluator = evaluator, .arena = arena };
    for (evaluator.outline.controls.items) |control| if (control.kind == .measure) {
        var cursor = evaluator.outline.files.at(control.rest);
        reader.goal = .{};
        const read = reader.card(control, &cursor) catch |err| switch (err) {
            error.Refused => continue, // it is in the notes, and the next card may have more to say
            error.OutOfMemory => return err,
        };
        try reader.weigh(control.card, &read);
        try reader.measures.append(arena, read);
        try goals.append(arena, reader.goal);
    };
    return .{ reader.measures.items, goals.items };
}

// ---- private ----

fn root(given: []const f64) f64 {
    return @sqrt(given[0]);
}

/// Whether a clause is of a noise's total.
fn isTotal(clause: Clause) bool {
    return clause.ops.len > 0 and clause.ops[0] == .vector and std.mem.endsWith(u8, clause.ops[0].vector.name, "_integral");
}

/// Whether a clause says where: by a number, or by an earlier measurement.
fn isPlaced(clause: Clause) bool {
    for (clause.refs) |ref| if (ref.field == .at) return true;
    return clause.at != core.measure_no_at;
}
