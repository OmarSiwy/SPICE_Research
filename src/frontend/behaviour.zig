//! The elements whose value follows the circuit: a card of one and the
//! formula the evaluator wrote down in; the card of `models/bsource.va` that
//! computes it, and the nodes it follows, out. A B, an E and a G by value are
//! such a source themselves; a resistor by formula becomes the current its
//! ohms leave, a capacitor the charge that its farads are the slope of.
//! Cites: ngspice 47 `frontend/inpcom.c` (`inp_compat`: what R, C, E and G by
//! formula stand for), `spicelib/devices/asrc/` (a B's temperature
//! coefficients, its `m`); docs/DECISIONS.md NL19.
//!
//! Contents:
//! - `pub fn sourceAt(elaborator: *Elaborator, template: *const Template, place: Place, parallel: f64) Error!Placed`: a B.
//! - `pub fn controlledAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, together: f64) Error!Placed`: an E, F, G or H.
//! - `pub fn passiveAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, read: passive.Value, formula: *Formula, parallel: f64) Error!Placed`: an R or a C.
//! - `pub fn quieted(elaborator: *Elaborator, rows: *const templates.Rows, ohms: []const f64, quiet: []const u32, carried: *[]Placed) Error!void`
//! - `pub fn places(arena: Allocator, count: usize) Allocator.Error![]Placed`
//! - `pub const Warm = struct`: a resistor of its own temperature.
//! - `pub fn warmed(elaborator: *Elaborator, made: *Variant, warm: []const Warm) Error!void`
//! - `pub const Flickering = struct`: a resistor with 1/f noise.
//! - `pub fn flickered(elaborator: *Elaborator, made: *Variant, flickering: []const Flickering) Error!void`
//! - `pub fn portsOf(elaborator: *Elaborator, rows: *const templates.Rows, sources: []const Source, carried: *[]Placed) Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const device = @import("device");
const cursors = @import("cursor.zig");
const elaborate = @import("elaborate.zig");
const formulas = @import("formula.zig");
const models = @import("models.zig");
const names = @import("names.zig");
const outlines = @import("outline.zig");
const passive = @import("passive.zig");
const templates = @import("template.zig");
const Notes = @import("notes.zig").Notes;
const Cursor = cursors.Cursor;
const Elaborator = elaborate.Elaborator;
const Formula = formulas.Formula;
const Key = names.Key;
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

/// What a card's formula gives, and by it the variant of `bsource.va`.
const Quantity = enum { volts, amperes, coulombs };

const Extra = enum { m, tc1, tc2, temp, dtemp, reciproctc };

/// `v=formula` or `i=formula`, then `key=value ...`, after the two nodes of the B at `place`.
pub fn sourceAt(elaborator: *Elaborator, template: *const Template, place: Place, parallel: f64) Error!Placed {
    var cursor = elaborator.outline.files.at(place);
    for (0..3) |_| _ = cursor.nodeName();
    const item = cursor.item() orelse return elaborator.refuse(.form, place, "a B source without its v= or i=", .{});
    const gives: Quantity = if (item.key == comptime names.of("v")) .volts else if (item.key == comptime names.of("i")) .amperes else return elaborator.refuse(.form, item.place, "a B source gives v= or i= first", .{});
    return sourced(elaborator, template, gives, &cursor, place, parallel);
}

/// `gain [m=value]` or `gain=value ...` after the four nodes of a linear E or G (`letter`), or after the two of an F or H
/// and the name of the source whose current it follows; for an E or a G also `value|vol|cur = formula` after two.
pub fn controlledAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, together: f64) Error!Placed {
    const evaluator = &elaborator.evaluator;
    var cursor = elaborator.outline.files.at(place);
    for (0..3) |_| _ = cursor.nodeName();
    while (cursor.take(')')) {}
    var third = cursor.nodeName();
    for ([_]Key{ comptime names.of("value"), comptime names.of("vol"), comptime names.of("cur") }) |known| {
        if (third != known) continue;
        _ = cursor.take('=');
        return sourced(elaborator, template, if (letter == 'e') .volts else .amperes, &cursor, place, together);
    }
    if (templates.isLinear(letter, third)) third = cursor.nodeName() else if (templates.isForm(third))
        return elaborator.refuse(.unsupported, place, "a controlled source by '{s}' is not built, only a linear one and one by value", .{names.spelled(&third)});
    var placed: Placed = .{ .card = 0, .parallel = 1 };
    if (letter == 'e' or letter == 'g') {
        _ = cursor.nodeName();
        while (cursor.take(')')) {}
    } else {
        placed.sensed = try elaborator.followed(template, third, place);
    }
    _ = cursor.peek();
    const at = cursor.place();
    var ahead = cursor;
    if (ahead.item()) |item| cursor = if (item.key == comptime names.of("gain")) ahead else cursor;
    const gain = try evaluator.value(&cursor);
    var parallel = together;
    while (cursor.item()) |item| {
        if (item.key != comptime names.of("m")) return elaborator.refuse(.unsupported, item.place, "a linear controlled source is its gain and 'm'", .{});
        // Named twice, the last counts.
        parallel = together * try evaluator.value(&cursor);
    }
    // Side by side, voltages are one and currents add.
    const drives_current = letter == 'g' or letter == 'f';
    placed.card = try elaborator.linear(letter, gain, if (drives_current) parallel else 1, at, place);
    return placed;
}

/// The source that stands for a resistor (`letter` r) of ohms, or a capacitor (c) of farads or of coulombs, that follow
/// the circuit: `read.amount` is a row of `formula`.
pub fn passiveAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, read: passive.Value, formula: *Formula, parallel: f64) Error!Placed {
    const arena = elaborator.arena;
    var cursor = elaborator.outline.files.at(place);
    _ = cursor.nodeName();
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

/// The card of `bsource.va` that gives `value`, and the nodes it follows.
fn cardOf(elaborator: *Elaborator, template: *const Template, gives: Quantity, formula: *const Formula, value: f64, place: Place) Error!Placed {
    const arena = elaborator.arena;
    const name = switch (gives) {
        .volts => "bsource",
        .amperes => "bsource_i",
        .coulombs => "bsource_q",
    };
    const kind = models.kindOf(name) orelse return elaborator.refuse(.unsupported, place, "this build has no model '{s}', which computes a formula (zig build -Dmodels=... names those it has)", .{name});
    if (formula.nodes.items.len > formulas.controls_max) return elaborator.refuse(.unsupported, place, "a formula of the voltages of more than {d} nodes is not built", .{formulas.controls_max});
    const parameters = formula.tape(arena, value) catch |err| return switch (err) {
        error.TooLong => elaborator.refuse(.unsupported, place, "a formula of more than 64 operations, 32 numbers or 16 brackets in each other is not built", .{}),
        error.OutOfMemory => error.OutOfMemory,
    };
    const controls = try arena.alloc(u32, formula.nodes.items.len);
    for (controls, formula.nodes.items) |*control, node| {
        control.* = template.numberOf(elaborator.outline, node) orelse return elaborator.refuse(.unknown, place, "its formula follows node '{s}', which no element of this body is at", .{names.spelled(&node)});
    }
    const model = try elaborator.cards.own(kind, 'b', parameters, place);
    return .{ .card = try elaborator.cards.add(model, &.{}, place), .parallel = 1, .controls = controls, .is_formula = true };
}
