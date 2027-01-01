//! A resistor, a capacitor or a coil that is more than its nodes and a
//! number: the card in; its value at the circuit's temperature, all the
//! elements side by side taken together, out.
//! Cites: ngspice 47 `spicelib/devices/res/restemp.c`, `res.c`,
//! `cap/captemp.c`, `cap.c`, `ind/indtemp.c` (what makes a value, and the
//! two spellings some parameters have).
//!
//! Contents:
//! - `pub const ohms_min`: the least resistance.
//! - `pub const Surroundings = struct`: what a value rests on beside its card.
//! - `pub const Value = struct`
//! - `pub const Flicker = struct`: the 1/f noise of a resistor's model.
//! - `pub fn read(evaluator: *Evaluator, cards: *Cards, letter: u8, place: Place, around: Surroundings) Error!Value`
//! - `pub fn heard(evaluator: *Evaluator, letter: u8, parameters: []Parameter, place: Place) Error![]Parameter`: what of a `.model` is read.
//! - `pub fn isIn(list: []const []const u8, name: []const u8) bool`

const std = @import("std");
const Parameter = @import("device").Parameter;
const elsewhere = @import("reader").builtin.elsewhere;
const cards_module = @import("cards.zig");
const names = @import("reader").names;
const Cards = cards_module.Cards;
const Code = @import("reader").notes.Code;
const Evaluator = @import("reader").expression.Evaluator;
const Formula = @import("reader").formula.Formula;
const isFollowing = @import("reader").formula.isFollowing;
const Model = cards_module.Model;
const Notes = @import("reader").notes.Notes;
const Place = @import("reader").cursor.Place;
const Settings = @import("elaborate.zig").Settings;
const idle_note = @import("starts.zig").idle_note;
const Error = Notes.Error;

/// The least resistance, as ngspice reads one.
pub const ohms_min = 1e-12;

/// What the deck's options say, and what a sweep or a step has in place of the card's value.
pub const Surroundings = struct { settings: *const Settings, moved_to: ?f64 = null };

/// In ohms, farads or henries, all counted. Where `amount` follows the circuit it is a row of the formula, and `factor`
/// what is still to be multiplied with it. `quiet`: a resistor that makes no noise, `is_noisy`:
/// one that is said to make some; `is_charge`: coulombs, not farads; `is_elsewhere`: it asks for a temperature that is not
/// the circuit's; `is_tempered`: its coefficients count in `factor`;
/// `loses_model`: those of its `.model` do not. `share`: a plain resistor's ohms over those its card or model gives; `celsius`: how warm it is;
/// `alternating`: the ohms it has for small signals, where the card says others.
pub const Value = struct { amount: f64, factor: f64 = 1, quiet: bool = false, is_noisy: bool = false, is_charge: bool = false, is_elsewhere: bool = false, is_tempered: bool = false, loses_model: bool = false, share: f64 = 1, start: ?f64 = null, celsius: f64 = 0, flicker: ?Flicker = null, alternating: ?f64 = null };

/// What a resistor's model says of its 1/f noise, for `resistor.va`: `coefficient |I|^current / (area f^frequency)` for each of
/// `parallel` side by side (`resnoise.c`).
pub const Flicker = struct { coefficient: f64, current: f64, frequency: f64, area: f64, parallel: f64 };

/// What a `.model` of a letter may say: what is read here, and what ngspice
/// reads and this does not.
const models = [_]struct { u8, []const []const u8, []const []const u8 }{
    .{ 'r', &.{ "type", "level", "r", "res", "rsh", "narrow", "dw", "short", "dlr", "tc1", "tc1r", "tc2", "tc2r", "tnom", "defw", "w", "l", "bv_max", "kf", "af", "lf", "wf", "ef", "temp", "dtemp", "tce" }, &.{"t_abs"} },
    .{ 'c', &.{ "type", "level", "cap", "cj", "cox", "cjsw", "capsw", "defw", "w", "defl", "l", "narrow", "short", "tc1", "tc2", "tnom", "bv_max", "temp", "dtemp" }, &.{ "del", "di", "thick", "t_abs" } },
    .{ 'l', &.{ "type", "level", "ind", "inductance", "tc1", "tc2", "tnom", "temp", "dtemp" }, &.{ "csect", "dia", "length", "nt", "mu", "t_abs" } },
    .{ 'u', &.{ "type", "level", "k", "fmax", "rperl", "cperl", "isperl", "rsperl" }, &.{} },
    .{ 'o', &.{ "type", "level", "r", "l", "g", "c", "len", "rel", "abs", "compactrel", "compactabs" }, &.{} },
    .{ 'y', &.{ "type", "level", "r", "l", "g", "c", "length" }, &.{} },
};

/// The resistance of one whose model says none (`restemp.c`), in ESpice too.
const ohms_untold = 1e-3;

const Key = enum { r, resistance, q, c, cap, capacitance, inductance, l, w, tc, tc1, tc2, tce, m, scale, temp, dtemp, ic, noisy, noise, bv_max, nt, ac };

/// What the card says beside a value.
const Given = struct {
    length: ?f64 = null,
    width: ?f64 = null,
    first: ?f64 = null,
    second: ?f64 = null,
    /// Percent a degree, in the place of the two.
    exponential: ?f64 = null,
    parallel: f64 = 1,
    scale: f64 = 1,
    /// How much warmer than the circuit it is, or, before that, its own temperature.
    warmer: ?f64 = null,
    own: ?f64 = null,
    quiet: bool = false,
    is_noisy: bool = false,
    start: ?f64 = null,
    alternating: ?f64 = null,

    /// The value `model` gives an element of this size; null where it gives none.
    fn ofModel(given: Given, letter: u8, model: ?*const Model) ?f64 {
        if (letter == 'l') return worthOf(model, &.{ "ind", "inductance" });
        const width = (given.width orelse worthOf(model, &.{ "defw", "w" }) orelse 10e-6);
        const narrowed = worthOf(model, &.{ "narrow", "dw" }) orelse 0;
        const shortened = worthOf(model, &.{ "short", "dlr" }) orelse 0;
        if (letter == 'r') {
            const length = given.length orelse worthOf(model, &.{"l"}) orelse 10e-6;
            const sheet = worthOf(model, &.{"rsh"}) orelse 0;
            if (length * width * sheet > 0) return (length - 2 * shortened) / (width - 2 * narrowed) * sheet;
            return worthOf(model, &.{ "r", "res" });
        }
        if (worthOf(model, &.{"cap"})) |whole| return whole;
        const length = (given.length orelse worthOf(model, &.{ "defl", "l" }) orelse 0) - shortened;
        const by_area = worthOf(model, &.{ "cj", "cox" }) orelse return null;
        const by_edge = worthOf(model, &.{ "cjsw", "capsw" }) orelse 0;
        return by_area * (width - narrowed) * length + by_edge * 2 * (length + width - narrowed);
    }

    /// The 1/f noise `model` gives a resistor, null for none. Its area is that of the size on the element's own line, and one
    /// where that names neither (`ressetup.c`).
    fn flickerOf(given: Given, model: ?*const Model) ?Flicker {
        const coefficient = worthOf(model, &.{"kf"}) orelse 0;
        if (coefficient == 0) return null;
        const length = given.length orelse worthOf(model, &.{"l"}) orelse 10e-6;
        const width = given.width orelse worthOf(model, &.{ "defw", "w" }) orelse 10e-6;
        const by_length = std.math.pow(f64, length - 2 * (worthOf(model, &.{ "short", "dlr" }) orelse 0), worthOf(model, &.{"lf"}) orelse 1);
        const by_width = std.math.pow(f64, width - 2 * (worthOf(model, &.{ "narrow", "dw" }) orelse 0), worthOf(model, &.{"wf"}) orelse 1);
        return .{
            .coefficient = coefficient,
            .current = worthOf(model, &.{"af"}) orelse 1,
            .frequency = worthOf(model, &.{"ef"}) orelse 1,
            .area = if (given.length == null and given.width == null) 1 else by_length * by_width,
            .parallel = given.parallel,
        };
    }
};

/// The value of the R, C or L (`letter`) at `place`: `value|model [key=value ...]` after its two nodes.
pub fn read(evaluator: *Evaluator, cards: *Cards, letter: u8, place: Place, around: Surroundings, formula: *Formula) Error!Value {
    var cursor = evaluator.outline.files.behind(place, 3);
    var value: ?f64 = null;
    var model: ?*const Model = null;
    var given: Given = .{};
    var is_charge = false;
    while (cursor.item()) |item| {
        if (item.key == 0) {
            const start = cursor.at;
            const name = if (std.ascii.isAlphabetic(cursor.peek())) cursor.name() else 0;
            if (name != 0 and evaluator.knowsModel(name)) {
                model = try cards.evaluate(evaluator, try cards.find(evaluator, name, item.place, null));
                if (model.?.letter != letter) return evaluator.refuse(.value, item.place, "this model is another element's", .{});
                continue;
            }
            cursor.at = start;
            // What names the kind of element again: `r1 a b r 1k`.
            if (name == names.of(&.{letter})) {
                _ = cursor.name();
                continue;
            }
            if (value != null) return evaluator.refuse(.form, item.place, "a second value{s}", .{if (start > 0 and std.ascii.isAlphabetic(cursor.text[start - 1])) ": '4k7' is 4k and a 7 to ngspice and 4.7k to others, so write which" else ""});
            value = try evaluator.formulaOf(&cursor, formula, false);
            evaluator.becomes(.value, 0);
            continue;
        }
        const spelled = names.spelled(&item.key);
        const key = std.meta.stringToEnum(Key, spelled) orelse return evaluator.refuse(.unsupported, item.place, "'{s}' of an {c} is not read", .{ spelled, std.ascii.toUpper(letter) });
        const worth = switch (key) {
            .r, .resistance, .q, .c, .cap, .capacitance, .inductance => try evaluator.formulaOf(&cursor, formula, false),
            .l => if (letter == 'l') try evaluator.formulaOf(&cursor, formula, false) else try evaluator.value(&cursor),
            else => try evaluator.value(&cursor), // else: a number beside the value
        };
        switch (key) {
            .r, .resistance, .c, .cap, .capacitance, .inductance => {
                value = worth;
                evaluator.becomes(.value, 0);
            },
            .q => {
                if (letter != 'c') return evaluator.refuse(.unsupported, item.place, "a charge is a capacitor's", .{});
                value = worth;
                is_charge = true;
            },
            // A coil has no length: its `l` is its value.
            .l => if (letter == 'l') {
                value = worth;
                evaluator.becomes(.value, 0);
            } else {
                given.length = worth * around.settings.scale;
            },
            .w => given.width = worth * around.settings.scale,
            .tc => {
                given.first = worth;
                // `tc=1m 2u` gives both.
                if (cursor.another()) given.second = try evaluator.value(&cursor);
            },
            .tc1 => given.first = worth,
            .tc2 => given.second = worth,
            .m => given.parallel = worth,
            .scale => given.scale = worth,
            .dtemp => given.warmer = worth,
            .ic => {
                if (letter == 'r') return evaluator.refuse(.unsupported, item.place, "a resistor has no 'ic'", .{});
                if (around.settings.starts) given.start = worth else if (around.settings.moves) try evaluator.notes.once(&evaluator.outline.files, .ignored, item.place, idle_note);
            },
            .noisy, .noise => {
                given.quiet = worth == 0;
                given.is_noisy = worth != 0;
            },
            .bv_max, .nt => {},
            .temp => given.own = worth,
            .ac => {
                if (letter != 'r') return evaluator.refuse(.unsupported, item.place, "a value of its own for small signals is a resistor's", .{});
                if (!(worth >= 0) or !std.math.isFinite(worth)) return evaluator.refuse(.value, item.place, "{e} ohms for small signals: the engine takes a positive resistance", .{worth});
                given.alternating = worth;
            },
            .tce => {
                if (letter != 'r') return evaluator.refuse(.unsupported, item.place, "an exponential temperature coefficient is a resistor's", .{});
                given.exponential = worth;
            },
        }
    }
    if (around.moved_to != null) {
        if (is_charge or isFollowing(value orelse 0)) return evaluator.refuse(.unsupported, place, "a sweep of an element whose value follows the circuit is not built", .{});
        value = around.moved_to;
    }
    const at_nominal = value orelse given.ofModel(letter, model) orelse given: {
        if (letter != 'r' or model == null) return evaluator.refuse(.value, place, "neither this element nor a model gives it a value", .{});
        try evaluator.notes.warn(&evaluator.outline.files, .ignored, place, "this resistor has neither a value nor a sheet resistance: 1 milliohm, as in ngspice", .{});
        break :given ohms_untold;
    };
    const nominal = worthOf(model, &.{"tnom"}) orelse around.settings.nominal;
    // A temperature of its own leaves no room for a difference.
    const own = given.own orelse worthOf(model, &.{"temp"});
    const celsius = own orelse around.settings.temperature + (given.warmer orelse worthOf(model, &.{"dtemp"}) orelse 0);
    const above = celsius - nominal;
    const first = given.first orelse worthOf(model, &.{ "tc1", "tc1r" }) orelse 0;
    const second = given.second orelse worthOf(model, &.{ "tc2", "tc2r" }) orelse 0;
    const exponential = given.exponential orelse if (letter == 'r') worthOf(model, &.{"tce"}) else null;
    if (is_charge or isFollowing(at_nominal)) {
        if (given.alternating != null) return evaluator.refuse(.unsupported, place, "a resistor whose value follows the circuit has no other for small signals", .{});
        if (given.exponential != null) return evaluator.refuse(.unsupported, place, "an exponential temperature coefficient beside a formula of the circuit is not built", .{});
        if (given.start != null) try evaluator.notes.warn(&evaluator.outline.files, .ignored, place, "the 'ic' of an element whose value is a formula of the circuit is left out, as ngspice does: give its node with .ic", .{});
        // ngspice's B source in its place stands at the circuit's temperature, whatever the element says, and has the
        // coefficients of the element's own line (`inpcom.c`, `eval_tc`).
        const warmth = around.settings.temperature - around.settings.nominal;
        const change = ((given.second orelse 0) * warmth + (given.first orelse 0)) * warmth;
        const factor = (change + 1) * given.scale;
        return .{ .amount = at_nominal, .factor = if (letter == 'c') factor * given.parallel else factor / given.parallel, .is_noisy = given.is_noisy, .is_charge = is_charge, .is_elsewhere = own != null or (given.warmer orelse 0) != 0, .is_tempered = change != 0, .loses_model = (second * above + first) * above != 0 and given.first == null and given.second == null };
    }
    const tempered = if (exponential) |percent| std.math.pow(f64, 1.01, percent * above) else (second * above + first) * above + 1;
    const whole = at_nominal * tempered * given.scale;
    return .{ .amount = if (letter == 'c') whole * given.parallel else whole / given.parallel, .quiet = given.quiet, .share = tempered * given.scale / given.parallel, .celsius = celsius, .start = given.start, .flicker = if (letter == 'r') given.flickerOf(model) else null, .alternating = if (given.alternating) |ohms| @max(ohms, ohms_min) * tempered * given.scale / given.parallel else null };
}

/// The parameters of a `.model` of `letter` this file reads, in the order
/// given; one ngspice reads and this does not is refused where it is not
/// zero, and one neither knows is left out with a word.
pub fn heard(evaluator: *Evaluator, letter: u8, parameters: []Parameter, place: Place) Error![]Parameter {
    const row = for (models) |row| {
        if (row[0] == letter) break row;
    } else unreachable;
    var kept: usize = 0;
    for (parameters) |parameter| {
        if (isIn(row[1], parameter.name)) {
            parameters[kept] = parameter;
            kept += 1;
        } else if (!isIn(row[2], parameter.name)) {
            try evaluator.notes.warn(&evaluator.outline.files, .ignored, place, "a model of type {c} has no parameter '{s}': left out", .{ letter, parameter.name });
        } else if (parameter.value != 0) {
            return evaluator.refuse(.unsupported, place, "'{s}' of a model of type {c} is not built{s}", .{ parameter.name, letter, elsewhere(parameter.name) });
        }
    }
    return parameters[0..kept];
}

/// Whether `name`, in letters of any size, is one of `list`.
pub fn isIn(list: []const []const u8, name: []const u8) bool {
    for (list) |one| if (std.ascii.eqlIgnoreCase(one, name)) return true;
    return false;
}

// ---- private ----

/// What `model` gives the parameter of any of these names; null for none, or no model.
fn worthOf(model: ?*const Model, spellings: []const []const u8) ?f64 {
    const card = model orelse return null;
    for (spellings) |name| if (card.worth(name)) |value| return value;
    return null;
}
