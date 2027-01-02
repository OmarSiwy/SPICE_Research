//! The elements whose value follows the circuit: a card of one and the
//! formula the evaluator wrote down in; the card of `models/bsource.va` that
//! computes it, and the nodes it follows, out. A B, an E and a G by value are
//! such a source themselves, as is an E, F, G or H by POLY or TABLE; a resistor by formula becomes the current its
//! ohms leave, a capacitor the charge that its farads are the slope of.
//! Cites: ngspice 47 `frontend/inpcom.c` (`inp_compat`: what R, C, E and G by
//! formula stand for), `spicelib/devices/asrc/` (a B's temperature
//! coefficients, its `m`); docs/DECISIONS.md NL19.
//!
//! Contents:
//! - `pub fn elementAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, parallel: f64) Error!Placed`: a B, E, F, G or H, and an R or a C.
//! - `pub fn followed(elaborator: *Elaborator, template: *const Template, called: Key, place: Place) Error!u32`
//! - `pub fn followersOf(arena: Allocator, variant: *const Variant) Allocator.Error![]const Follower`
//! - `pub fn passiveAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, read: passive.Value, formula: *Formula, parallel: f64, from: usize) Error!Placed`: an R or a C that is read.
//! - `pub fn quieted(elaborator: *Elaborator, rows: *const templates.Rows, ohms: []const f64, quiet: []const u32, carried: *[]Placed) Error!void`
//! - `pub fn places(arena: Allocator, count: usize) Allocator.Error![]Placed`
//! - `pub const Warm = struct`: a resistor of its own temperature.
//! - `pub fn warmed(elaborator: *Elaborator, made: *Variant, warm: []const Warm) Error!void`
//! - `pub const Follower = struct`: an element that follows the current of a source.
//! - `pub const Flickering = struct`: a resistor with 1/f noise.
//! - `pub fn flickered(elaborator: *Elaborator, made: *Variant, flickering: []const Flickering) Error!void`
//! - `pub fn portsOf(elaborator: *Elaborator, rows: *const templates.Rows, sources: []const Source, carried: *[]Placed) Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const device = @import("device");
const cursors = @import("reader").cursor;
const elaborate = @import("elaborate.zig");
const formulas = @import("reader").formula;
const models = @import("models.zig");
const names = @import("reader").names;
const number = @import("reader").number;
const outlines = @import("reader").outline;
const passive = @import("passive.zig");
const polynomials = @import("reader").polynomial;
const reached = @import("reached.zig");
const templates = @import("reader").template;
const Notes = @import("reader").notes.Notes;
const Cursor = cursors.Cursor;
const Elaborator = elaborate.Elaborator;
const Formula = formulas.Formula;
const Key = names.Key;
const Model = @import("cards.zig").Model;
const Placed = elaborate.Placed;
const Place = cursors.Place;
const Source = @import("source.zig").Source;
const Template = templates.Template;
const Variant = elaborate.Variant;
const Error = Notes.Error;

/// A resistor by its row and how warm it is, over the circuit's kelvin.
pub const Warm = struct { row: u32, heat: f64 };

/// A resistor by its row, its temperature, how many of it there are, and its 1/f noise.
pub const Flickering = struct { row: u32, celsius: f64, parallel: f64, of: passive.Flicker };

/// An element that follows the current of the body's voltage source `placed.sensed`: row `row` of its letter, and where its nodes begin.
pub const Follower = struct {
    letter: u8,
    row: u32,
    node: u32,
    place: Place,
    placed: Placed,

    fn before(_: void, a: Follower, b: Follower) bool {
        if (a.placed.sensed != b.placed.sensed) return a.placed.sensed < b.placed.sensed;
        return if (a.letter != b.letter) a.letter < b.letter else a.row < b.row;
    }
};

/// What a card's formula gives, and by it the variant of `bsource.va`.
const Quantity = enum { volts, amperes, coulombs };

const Extra = enum { m, tc1, tc2, temp, dtemp, reciproctc };

/// What a POLY follows: two nodes, or a voltage source and zero.
const Input = [2]Key;

/// The letters whose elements have a current that a formula may follow, as in ngspice.
const measured = "vehlb";

/// Of an element inside a call: of whichever letter, the path says.
const any_letter = '*';

/// The most a POLY follows.
const inputs_max = 64;

/// How much of the shorter line beside it a corner of a table takes to turn: ngspice's own, for `table {formula}` and for
/// `table=` behind four nodes (`inpcom.c`, `inp_compat`).
const corner_wide = 0.1;
const corner_narrow = 0.001;

/// The card of the element of `letter` at `place`: a source that follows the circuit, or an R or a C whose value does.
pub fn elementAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, parallel: f64) Error!Placed {
    const from = elaborator.evaluator.notedCount();
    if (letter == 'r' or letter == 'c') {
        var formula: Formula = .{};
        const read = try passive.read(&elaborator.evaluator, &elaborator.cards, letter, place, .{ .settings = &elaborator.settings }, &formula);
        if (!read.is_charge and !formulas.isFollowing(read.amount)) return elaborator.refuse(.value, place, "its value follows the circuit no more", .{});
        return passiveAt(elaborator, template, letter, place, read, &formula, parallel, from);
    }
    const placed = try if (letter == 'b') sourceAt(elaborator, template, place, parallel) else controlledAt(elaborator, template, letter, place, parallel);
    try reached.toFormula(elaborator, from, .{ .letter = letter, .place = place, .template = template, .parallel = parallel, .placed = placed });
    return placed;
}

/// The row of the body's voltage source `called`, whose current the element at `place` follows.
pub fn followed(elaborator: *Elaborator, template: *const Template, called: Key, place: Place) Error!u32 {
    return try elaborator.rowOf(template, 'v', called) orelse elaborator.refuse(.unknown, place, "no voltage source of this body is called '{s}'", .{names.spelled(&called)});
}

/// The F, H and W of the body, those of one source side by side, in the order of the sources and of their letters.
pub fn followersOf(arena: Allocator, variant: *const Variant) Allocator.Error![]const Follower {
    var followers: std.ArrayList(Follower) = .empty;
    for ("fhw") |letter| {
        const rows = variant.template.of(letter);
        for (rows.tail, rows.node, rows.place, 0..) |tail, node, place, row| {
            const placed = variant.devices[letter - 'a'][tail];
            if (placed.sensed != outlines.none) try followers.append(arena, .{ .letter = letter, .row = @intCast(row), .node = node, .place = place, .placed = placed });
        }
    }
    std.mem.sort(Follower, followers.items, {}, Follower.before);
    return followers.items;
}

/// The source that stands for a resistor (`letter` r) of ohms, or a capacitor (c) of farads or of coulombs, that follow
/// the circuit: `read.amount` is a row of `formula`, `from` how many values were noted before its own.
pub fn passiveAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, read: passive.Value, formula: *Formula, parallel: f64, from: usize) Error!Placed {
    const placed = try passiveBy(elaborator, template, letter, place, read, formula, parallel);
    try reached.toFormula(elaborator, from, .{ .letter = letter, .place = place, .template = template, .parallel = parallel, .placed = placed });
    return placed;
}

/// Puts a source that follows its own two nodes in the place of each resistor of `quiet`: a conductance of the engine's
/// has its thermal noise, the source the same current and none.
pub fn quieted(elaborator: *Elaborator, rows: *const templates.Rows, ohms: []const f64, quiet: []const u32, carried: *[]Placed) Error!void {
    for (quiet) |row| {
        // Placing a resistor of another value says what is wrong with it.
        if (!(ohms[row] > 0) or !std.math.isFinite(ohms[row])) continue;
        if (carried.len == 0) carried.* = try places(elaborator.arena, ohms.len);
        carried.*[row].card = try elaborator.linear('g', 1 / ohms[row], 1, rows.place[row], rows.place[row]);
        try withoutRow(elaborator, rows.place[row]);
    }
}

/// Gives each resistor of `warm` the noise of its own temperature. The engine's are all at the circuit's: one `heat` times
/// as warm is `heat` times its siemens there, and beside it a source that makes no noise and takes the rest of the current.
pub fn warmed(elaborator: *Elaborator, made: *Variant, warm: []const Warm) Error!void {
    if (warm.len == 0) return;
    const ohms = try elaborator.arena.dupe(f64, made.values[0]);
    const shares = try elaborator.arena.dupe(f64, made.shares);
    if (made.carried[0].len == 0) made.carried[0] = try places(elaborator.arena, ohms.len);
    for (warm) |one| {
        // Placing a resistor of another value says what is wrong with it.
        if (!(ohms[one.row] > 0) or !std.math.isFinite(ohms[one.row])) continue;
        const place = made.template.of('r').place[one.row];
        made.carried[0][one.row] = .{ .card = try elaborator.linear('g', (1 - one.heat) / ohms[one.row], 1, place, place), .parallel = 1, .is_beside = true };
        ohms[one.row] /= one.heat;
        shares[one.row] /= one.heat * one.heat;
    }
    made.values[0] = ohms;
    made.shares = shares;
}

/// Puts `resistor.va` in the place of each resistor of `flickering`: the engine's own has its thermal noise alone. The
/// ohms are those at its temperature already.
pub fn flickered(elaborator: *Elaborator, made: *Variant, flickering: []const Flickering) Error!void {
    for (flickering) |one| {
        const ohms = made.values[0][one.row];
        // Placing a resistor of another value says what is wrong with it.
        if (!(ohms > 0) or !std.math.isFinite(ohms)) continue;
        const place = made.template.of('r').place[one.row];
        if (!(one.of.coefficient > 0) or !(one.of.area > 0)) return elaborator.refuse(.value, place, "the model of this resistor gives its 1/f noise kf={e} over an area of {e}", .{ one.of.coefficient, one.of.area });
        const kind = models.kindOf("resistor") orelse return elaborator.refuse(.unsupported, place, "this build has no model 'resistor', which has a resistor's 1/f noise (zig build -Dmodels=... names those it has)", .{});
        if (made.carried[0].len == 0) made.carried[0] = try places(elaborator.arena, made.values[0].len);
        const parameters = try elaborator.arena.dupe(device.Parameter, &.{
            .{ .name = "r", .value = ohms * one.parallel }, .{ .name = "temp", .value = one.celsius },
            .{ .name = "kf", .value = one.of.coefficient }, .{ .name = "af", .value = one.of.current },
            .{ .name = "ef", .value = one.of.frequency },   .{ .name = "area", .value = one.of.area },
        });
        try withoutRow(elaborator, place);
        made.carried[0][one.row] = .{ .card = try elaborator.cards.add(try elaborator.cards.own(kind, 'r', parameters, place), &.{}, place), .parallel = one.parallel };
    }
}

/// A place each for the cards that may stand for `count` elements, none of them yet.
pub fn places(arena: Allocator, count: usize) Allocator.Error![]Placed {
    const made = try arena.alloc(Placed, count);
    @memset(made, .{ .card = outlines.none, .parallel = 1 });
    return made;
}

/// Puts the impedance of each port among `sources` in `carried`: it makes no noise in ngspice, so it is a resistor of the
/// quiet kind.
pub fn portsOf(elaborator: *Elaborator, rows: *const templates.Rows, sources: []const Source, carried: *[]Placed) Error!void {
    var ports: std.ArrayList(u32) = .empty;
    for (sources, 0..) |one, row| if (one.port != 0) try ports.append(elaborator.arena, @intCast(row));
    if (ports.items.len == 0) return;
    const ohms = try elaborator.arena.alloc(f64, sources.len);
    for (ohms, sources) |*into, one| into.* = one.ohms;
    return quieted(elaborator, rows, ohms, ports.items, carried);
}

// ---- private ----

/// `v=formula` or `i=formula`, then `key=value ...`, after the two nodes of the B at `place`.
fn sourceAt(elaborator: *Elaborator, template: *const Template, place: Place, parallel: f64) Error!Placed {
    var cursor = elaborator.outline.files.behind(place, 3);
    const item = cursor.item() orelse return elaborator.refuse(.form, place, "a B source without its v= or i=", .{});
    const gives: Quantity = if (item.key == comptime names.of("v")) .volts else if (item.key == comptime names.of("i")) .amperes else return elaborator.refuse(.form, item.place, "a B source gives v= or i= first", .{});
    return sourced(elaborator, template, gives, &cursor, place, parallel);
}

/// `gain [m=value]` after the four nodes of a linear controlled source, or after two nodes and the name of the source
/// whose current it follows; or one of its other forms: by value, a POLY, a TABLE.
fn controlledAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, together: f64) Error!Placed {
    const evaluator = &elaborator.evaluator;
    var cursor = elaborator.outline.files.behind(place, 3);
    while (cursor.take(')')) {}
    var third = cursor.nodeName();
    if (templates.isLinear(letter, third)) third = cursor.nodeName();
    var placed: Placed = .{ .card = 0, .parallel = 1 };
    if (templates.isForm(third)) return formed(elaborator, template, letter, third, &cursor, place, together);
    if (letter == 'e' or letter == 'g') {
        const fourth = cursor.nodeName();
        while (cursor.take(')')) {}
        var beyond = cursor;
        if (beyond.name() == comptime names.of("table")) {
            var formula: Formula = .{};
            return tabled(elaborator, template, letter, &formula, try formula.voltage(elaborator.arena, third, fourth), corner_narrow, &beyond, place, together);
        }
    } else if (try elaborator.rowOf(template, 'v', third)) |row| {
        placed.sensed = row;
    } else if (template.of('x').place.len == 0) return elaborator.refuse(.unknown, place, "no voltage source of this body is called '{s}'", .{names.spelled(&third)});
    const at = cursor.nextPlace();
    var ahead = cursor;
    if (ahead.item()) |item| cursor = if (item.key == comptime names.of("gain")) ahead else cursor;
    const gain = try evaluator.value(&cursor);
    var parallel = together;
    while (cursor.item()) |item| {
        if (item.key != comptime names.of("m")) return elaborator.refuse(.unsupported, item.place, "a linear controlled source is its gain and 'm'", .{});
        parallel = together * try evaluator.value(&cursor);
    }
    // Side by side, voltages are one and currents add.
    const several = if (givenBy(letter) == .amperes) parallel else 1;
    if ((letter == 'f' or letter == 'h') and placed.sensed == outlines.none) {
        // Of a source inside a call, whose line another body has: by formula.
        var formula: Formula = .{};
        return cardOf(elaborator, template, givenBy(letter), &formula, try formula.record(elaborator.arena, .times, &.{ gain * several, try formula.current(elaborator.arena, third) }), place);
    }
    placed.card = try elaborator.linear(letter, gain, several, at, place);
    return placed;
}

/// `passiveAt`, noted nowhere.
fn passiveBy(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, read: passive.Value, formula: *Formula, parallel: f64) Error!Placed {
    const arena = elaborator.arena;
    var cursor = elaborator.outline.files.behind(place, 1);
    const plus, const minus = .{ cursor.nodeName(), cursor.nodeName() };
    if (read.is_tempered) try nominalTold(elaborator, place);
    if (read.loses_model) try told(elaborator, place, "the temperature coefficients of its .model do not reach an element by formula, as in ngspice: write them on its own line", .{});
    if (read.is_elsewhere) try told(elaborator, place, "'temp' and 'dtemp' of an element by formula are left out, as ngspice does", .{});
    if (letter == 'r') {
        if (elaborator.settings.noise) {
            if (read.is_noisy) return elaborator.refuse(.unsupported, place, "the noise of a resistor that follows the circuit is not built", .{});
            try told(elaborator, place, "a resistor that follows the circuit makes no noise, as in ngspice", .{});
        }
        const ohms = try scaled(elaborator, formula, read.amount, read.factor / parallel);
        const current = try formula.record(arena, .over, &.{ try formula.voltage(arena, plus, minus), ohms });
        return cardOf(elaborator, template, .amperes, formula, current, place);
    }
    if (letter != 'c') return elaborator.refuse(.unsupported, place, "an inductance that follows the circuit is not built", .{});
    if (read.is_tempered) try told(elaborator, place, "the temperature coefficients of a capacitor by formula multiply it, as those of a plain one do and as ngspice's manual has it; ngspice 47 divides by them", .{});
    // ngspice makes `c dv/dt` of farads by formula, which loses charge on every swing.
    const charge = if (read.is_charge) read.amount else try formula.charge(arena, read.amount, plus, minus) orelse return elaborator.refuse(.unsupported, place, "the charge of this capacitance is not known here: it is of whole powers of the capacitor's own voltage and tanh of lines in it; write the charge itself, as q=", .{});
    return cardOf(elaborator, template, .coulombs, formula, try scaled(elaborator, formula, charge, read.factor * parallel), place);
}

/// Says once that a sensitivity, which has a row for each resistor of the engine's own, has none for one that a model stands for.
fn withoutRow(elaborator: *Elaborator, place: Place) Allocator.Error!void {
    if (!elaborator.settings.sensitivity) return;
    try elaborator.evaluator.notes.once(&elaborator.outline.files, .unsupported, place, "beside a noise '.sens' has no row for a resistor that makes none or has 1/f noise, as this one: ask for it in a deck without the noise");
}

/// The formula at the cursor and what follows it on the card of a source.
fn sourced(elaborator: *Elaborator, template: *const Template, gives: Quantity, cursor: *Cursor, place: Place, parallel: f64) Error!Placed {
    const evaluator = &elaborator.evaluator;
    var formula: Formula = .{};
    const value = try evaluator.formulaOf(cursor, &formula, true);
    var several = parallel;
    var first: f64 = 0;
    var second: f64 = 0;
    var warmer: f64 = 0;
    var own: ?f64 = null;
    var is_inverse = false;
    while (cursor.item()) |item| {
        const key = std.meta.stringToEnum(Extra, names.spelled(&item.key)) orelse return elaborator.refuse(.unsupported, item.place, "a source by formula takes m, tc1, tc2, temp, dtemp and reciproctc after it", .{});
        const worth = try evaluator.value(cursor);
        switch (key) {
            // Named twice, the last counts, but on a G ngspice multiplies them.
            .m => several = (if (std.ascii.toLower(elaborator.outline.files.wordAt(place)[0]) == 'b') parallel else several) * worth,
            .tc1 => first = worth,
            .tc2 => second = worth,
            .temp => own = worth,
            .dtemp => warmer = worth,
            .reciproctc => is_inverse = worth != 0,
        }
    }
    const above = (own orelse elaborator.settings.temperature) + warmer - elaborator.settings.nominal;
    const factor = 1 + first * above + second * above * above;
    if (factor != 1) try nominalTold(elaborator, place);
    // Side by side, voltages are one and currents add.
    const sides = if (gives == .volts) 1 else several;
    return cardOf(elaborator, template, gives, &formula, try scaled(elaborator, &formula, value, sides * if (is_inverse) 1 / factor else factor), place);
}

/// What an E, F, G or H gives.
fn givenBy(letter: u8) Quantity {
    return if (letter == 'e' or letter == 'h') .volts else .amperes;
}

/// The cursor stands behind `form`, the word that is none of a linear one's nodes.
fn formed(elaborator: *Elaborator, template: *const Template, letter: u8, form: Key, cursor: *Cursor, place: Place, parallel: f64) Error!Placed {
    const evaluator = &elaborator.evaluator;
    if (form == comptime names.of("poly")) return polynomialAt(elaborator, template, letter, cursor, place, parallel);
    _ = cursor.take('=');
    if (form == comptime names.of("table")) {
        var formula: Formula = .{};
        const x = try evaluator.formulaOf(cursor, &formula, false);
        return tabled(elaborator, template, letter, &formula, x, corner_wide, cursor, place, parallel);
    }
    for ([_]Key{ comptime names.of("value"), comptime names.of("vol"), comptime names.of("cur") }) |known| {
        if (form == known) return sourced(elaborator, template, givenBy(letter), cursor, place, parallel);
    }
    return elaborator.refuse(.unsupported, place, "a controlled source by '{s}' is not built, only a linear one, one by value, by poly and by table", .{names.spelled(&form)});
}

/// The numbers up to the card's end, brackets, commas and `=` between them saying nothing; `several` times its `m`.
fn numbersOf(elaborator: *Elaborator, cursor: *Cursor, several: *f64) Error![]const f64 {
    var list: std.ArrayList(f64) = .empty;
    while (cursor.item()) |item| {
        var end = cursor.at;
        if (item.key == 0 and number.read(cursor.text, &end) != null and std.mem.findScalar(u8, "+-*/^%", cursor.text[end]) != null) try told(elaborator, item.place, "a sum without braces is worked out here, and ngspice takes its first number alone: write it in braces, and both work it out", .{});
        const worth = try elaborator.evaluator.value(cursor);
        if (item.key == 0) try list.append(elaborator.arena, worth) else if (item.key == comptime names.of("m")) several.* *= worth else return elaborator.refuse(.unsupported, item.place, "behind a poly, a table or the model of a switch stand its numbers and 'm'", .{});
    }
    return list.items;
}

/// `(count)`, the pairs of nodes or the sources it follows, and its coefficients, behind the word `poly`.
fn polynomialAt(elaborator: *Elaborator, template: *const Template, letter: u8, cursor: *Cursor, place: Place, parallel: f64) Error!Placed {
    const evaluator = &elaborator.evaluator;
    const is_closed = cursor.take('(');
    const worth = try evaluator.value(cursor);
    if ((is_closed and !cursor.take(')')) or !(worth >= 1 and worth <= inputs_max) or worth != @round(worth)) return elaborator.refuse(.form, place, "poly(n) follows n voltages or currents, 1 to {d}", .{inputs_max});
    const inputs = try elaborator.arena.alloc(Input, @intFromFloat(worth));
    const is_voltage = letter == 'e' or letter == 'g';
    for (inputs) |*input| {
        input.* = .{ cursor.nodeName(), if (is_voltage) cursor.nodeName() else 0 };
        if (input[0] == 0 or (is_voltage and input[1] == 0)) return elaborator.refuse(.form, place, "poly({d}) wants {d} {s} before its coefficients", .{ inputs.len, inputs.len, if (is_voltage) "pairs of nodes" else "voltage sources" });
    }
    var several = parallel;
    const coefficients = try numbersOf(elaborator, cursor, &several);
    if (coefficients.len == 0) return elaborator.refuse(.form, place, "a poly({d}) without coefficients: fewer nodes or sources than it follows, or none behind them", .{inputs.len});
    if (coefficients.len == 1) try told(elaborator, place, "the one coefficient of this poly is a constant here, as in ngspice up to 44; later ones refuse it, and SPICE 2 and HSPICE take it for the slope: write a 0 before it if that is meant", .{});
    var formula: Formula = .{};
    const values = try elaborator.arena.alloc(f64, inputs.len);
    for (values, inputs) |*value, input| value.* = if (is_voltage) try formula.voltage(elaborator.arena, input[0], input[1]) else try formula.current(elaborator.arena, input[0]);
    const value = try polynomials.sum(&formula, elaborator.arena, values, try polynomials.termsOf(elaborator.arena, inputs.len, coefficients));
    return cardOf(elaborator, template, givenBy(letter), &formula, try scaled(elaborator, &formula, value, if (givenBy(letter) == .volts) 1 else several), place);
}

/// The pairs at the cursor, and the line through them at `x`, a value of `formula`.
fn tabled(elaborator: *Elaborator, template: *const Template, letter: u8, formula: *Formula, x: f64, corner: f64, cursor: *Cursor, place: Place, parallel: f64) Error!Placed {
    var several = parallel;
    const pairs = try numbersOf(elaborator, cursor, &several);
    if (pairs.len == 0 or pairs.len % 2 != 0) return elaborator.refuse(.form, place, "a table is pairs of numbers, (x, y); this one has {d} numbers", .{pairs.len});
    var at: usize = 2;
    while (at < pairs.len) : (at += 2) if (!(pairs[at] > pairs[at - 2])) return elaborator.refuse(.value, place, "a table goes from left to right; {e} comes after {e}", .{ pairs[at], pairs[at - 2] });
    const value = try formula.table(elaborator.arena, x, corner, pairs);
    return cardOf(elaborator, template, givenBy(letter), formula, try scaled(elaborator, formula, value, if (givenBy(letter) == .volts) 1 else several), place);
}

/// Says what a user who compares would else find out.
fn told(elaborator: *Elaborator, place: Place, comptime format: []const u8, arguments: anytype) Error!void {
    return elaborator.evaluator.notes.warn(&elaborator.outline.files, .unsupported, place, format, arguments);
}

/// `asrcload.c` counts from 27 degrees whatever `tnom` says, and its manual from `tnom`.
fn nominalTold(elaborator: *Elaborator, place: Place) Error!void {
    if (elaborator.settings.nominal != 27) try told(elaborator, place, "temperature coefficients count from tnom, as ngspice's manual has it; ngspice 47 counts those of a formula from 27 degrees", .{});
}

/// `factor` times `value`, which may be a number.
fn scaled(elaborator: *Elaborator, formula: *Formula, value: f64, factor: f64) Error!f64 {
    if (!formulas.isFollowing(value)) return value * factor;
    return if (factor == 1) value else formula.record(elaborator.arena, .times, &.{ value, factor });
}

/// The card of `bsource.va` that gives `value`, and the nodes it follows. What it has no room for is worked out at nodes of its own.
fn cardOf(elaborator: *Elaborator, template: *const Template, gives: Quantity, formula: *Formula, value: f64, place: Place) Error!Placed {
    const arena = elaborator.arena;
    const name = switch (gives) {
        .volts => "bsource",
        .amperes => "bsource_i",
        .coulombs => "bsource_q",
    };
    const kind = models.kindOf(name) orelse return elaborator.refuse(.unsupported, place, "this build has no model '{s}', which computes a formula (zig build -Dmodels=... names those it has)", .{name});
    // Every round takes one operation out at least, and there are no more than it has steps.
    const fitting: ?formulas.Tape = for (0..formula.steps.items.len + 1) |_| {
        break formula.tape(arena, value) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.TooLong => {
                const part = try formula.largest(arena, value) orelse break null;
                // The node starts at zero as every other: that is to be what the part starts at, or a root of it has no slope there.
                const start = try formula.atZero(arena, part);
                const moved = if (start == 0) part else try formula.record(arena, .less, &.{ part, start });
                const placed = try cardOf(elaborator, template, .volts, formula, moved, place);
                try elaborator.inner.append(arena, .{ .placed = placed, .place = place });
                try formula.replace(arena, part, elaborator.inner.items.len - 1, start);
                continue;
            },
        };
    } else null;
    const tape = fitting orelse return elaborator.refuse(.unsupported, place, "this formula has no room in one source and no part of it that has", .{});
    const controls = try arena.alloc(u32, tape.controls.len);
    for (controls, tape.controls) |*control, one| control.* = switch (one.what) {
        .volts => try elaborator.nodeOf(template, one.name) orelse try insideOf(elaborator, template, 0, one.name, place) orelse return elaborator.refuse(.unknown, place, "its formula follows node '{s}', which no element of this body is at", .{names.spelled(&one.name)}),
        .amperes => try feltAt(elaborator, template, one.name, place),
        .part => templates.inner_bit | @as(u32, @intCast(one.name)),
    };
    const model = try elaborator.cards.own(kind, 'b', tape.parameters, place);
    return .{ .card = try elaborator.cards.add(model, &.{}, place), .parallel = 1, .controls = controls, .is_formula = true };
}

/// The number of the node whose volts are the amperes through the element `called`.
fn feltAt(elaborator: *Elaborator, template: *const Template, called: Key, place: Place) Error!u32 {
    const letter: u8, const row: u32 = for (measured) |letter| {
        if (try elaborator.rowOf(template, letter, called)) |row| break .{ letter, row };
    } else return try insideOf(elaborator, template, any_letter, called, place) orelse elaborator.refuse(.unknown, place, "no V, E, H, L or B of this body is called '{s}', whose current its formula follows", .{names.spelled(&called)});
    // ponytail: one followed current after the other, here and in `Placer.metered`; a table if a body ever has thousands.
    for (elaborator.inner.items, 0..) |known, at| if (known.letter == letter and known.row == row) return templates.inner_bit | @as(u32, @intCast(at));
    const there = template.of(letter).place[row];
    try elaborator.inner.append(elaborator.arena, .{ .letter = letter, .row = row, .placed = .{ .card = try elaborator.linear('h', 1, 1, there, there), .parallel = 1 }, .place = there });
    return templates.inner_bit | @as(u32, @intCast(elaborator.inner.items.len - 1));
}

/// The number of the node `called` inside a call of this body, or with a `letter` of the one whose volts are the amperes of that element, as
/// `x1.n` or `v.x1.v2`; null in a body that calls nothing. Where the calls are placed it is looked for (`inside.zig`).
fn insideOf(elaborator: *Elaborator, template: *const Template, letter: u8, called: Key, place: Place) Error!?u32 {
    if (template.of('x').place.len == 0) return null;
    for (elaborator.inner.items, 0..) |known, at| if (known.inside == called and known.letter == letter) return templates.inner_bit | @as(u32, @intCast(at));
    var one: elaborate.Inner = .{ .letter = letter, .inside = called, .place = place };
    if (letter != 0) one.placed.card = try elaborator.linear('h', 1, 1, place, place);
    try elaborator.inner.append(elaborator.arena, one);
    return templates.inner_bit | @as(u32, @intCast(elaborator.inner.items.len - 1));
}
