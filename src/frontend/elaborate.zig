//! Bodies with their values: the outline and one row of parameter values in;
//! per different call of a subcircuit one variant, every value of its
//! elements a number, out. Two calls that hand over the same values share a
//! variant, so a cell used ten thousand times is evaluated once. What a body
//! asks of its callers is part of what makes it: a variant remembers the
//! names it did not define and what they were worth, and serves a caller for
//! whom they are worth the same.
//! Cites: ngspice 47 `spicelib/devices/res/restemp.c`, `cap/captemp.c`,
//! `ind/indtemp.c` (value, temperature, multiplier) and
//! `frontend/inpcom.c` `inp_fix_subckt_multiplier` (`m` on a call reaches the
//! elements inside). There a call's `m` replaces an element's own; here, as in
//! HSPICE, it multiplies it.
//!
//! Contents:
//! - `pub const Settings = struct`: what options say of values.
//! - `pub const Placed = struct`: a card and its devices side by side.
//! - `pub const Variant = struct`: a body called with one set of values.
//! - `pub const device_letters`: the elements that are cards of the engine's models.
//! - `pub const Elaborator = struct`
//!     - `pub fn run(elaborator: *Elaborator) Notes.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const device = @import("device");
const exec = @import("exec");
const cards_module = @import("cards.zig");
const cursors = @import("cursor.zig");
const expression = @import("expression.zig");
const models = @import("models.zig");
const names = @import("names.zig");
const outlines = @import("outline.zig");
const source = @import("source.zig");
const templates = @import("template.zig");
const Cards = cards_module.Cards;
const Cursor = cursors.Cursor;
const Evaluator = expression.Evaluator;
const Frame = expression.Frame;
const Key = names.Key;
const Notes = @import("notes.zig").Notes;
const Code = @import("notes.zig").Code;
const Outline = outlines.Outline;
const Place = cursors.Place;
const Template = templates.Template;
const Error = Notes.Error;

/// What options say of values: the scale of a transistor's sizes, whether a
/// bin is chosen by the width of one finger, the two temperatures in degrees
/// Celsius, and what a source's defaults rest on.
pub const Settings = struct {
    scale: f64 = 1,
    by_finger: bool = false,
    temperature: f64 = 27,
    nominal: f64 = 27,
    clock: ?source.Clock = null,
    /// Whether an analysis asks for the circuit at rest beside its transient.
    rests: bool = true,
    /// Whether the transient starts from initial conditions (`uic`), which an element's `ic` is one of.
    starts: bool = false,
};

/// A card and how many devices stand side by side in each of its elements.
pub const Placed = struct { card: u32, parallel: f64 };

/// A body called with one set of values. Rows are its template's.
pub const Variant = struct {
    template: *const Template,
    frame: *Frame,
    /// The frame that called it first, and what it asked of that one.
    caller: ?*Frame,
    asked: []const expression.Argument = &.{},
    /// Whether it uses a card written in a body around it, which another caller may not share.
    bound: bool = false,
    /// The next variant whose own values hash the same; `none` ends them.
    next: u32 = outlines.none,
    /// Ohms, farads and henries of R, C and L.
    values: [3][]const f64 = @splat(&.{}),
    sources: []const source.Source = &.{},
    /// Per rank of a transistor's text (`Rows.tail`), by letter.
    devices: [26][]const Placed = @splat(&.{}),
    /// Per rank of a call's text the variant called.
    calls: []const u32 = &.{},
};

/// The letters whose elements are cards of the engine's models.
pub const device_letters = "mqdjz";

/// Evaluates bodies, the deck's own first.
pub const Elaborator = struct {
    /// Until the circuit is built; as long as the job; as long as the deck;
    /// and one that several workers may ask.
    arena: Allocator,
    kept: Allocator,
    deck: Allocator,
    gpa: Allocator,
    pool: *exec.Pool,
    outline: *const Outline,
    /// Per scope its template, read when it is first called; kept between rows.
    templates: []?*const Template,
    evaluator: Evaluator,
    settings: Settings,
    cards: Cards,
    variants: std.ArrayList(Variant) = .empty,
    /// The variants, every one after those it calls.
    order: std.ArrayList(u32) = .empty,
    /// By scope and the values handed over, the first variant that has them.
    known: std.AutoHashMapUnmanaged(Call, u32) = .empty,
    depth: u32 = 0,

    /// Evaluates the deck's body and all it calls. The deck's own is the last of `order`.
    pub fn run(elaborator: *Elaborator) Error!void {
        assert(elaborator.variants.items.len == 0);
        _ = try elaborator.vary(elaborator.evaluator.frame, null, 1, .{ .scope = 0, .hash = 0 });
        try elaborator.evaluator.notes.settled();
    }

    // ---- private ----

    /// The variant of the body `scope` for a call with `given`, evaluated in the caller's frame.
    fn call(elaborator: *Elaborator, scope: u32, given: []const expression.Argument, parallel: f64, place: Place) Error!u32 {
        const evaluator = &elaborator.evaluator;
        const caller = evaluator.frame;
        const frame = try elaborator.arena.create(Frame);
        frame.* = try .init(elaborator.arena, elaborator.outline, scope, caller, .unread);
        const parameters = &elaborator.outline.scopes.items[scope].parameters;
        for (given) |argument| {
            // `call` below named those the body does not offer.
            const row = parameters.getIndex(argument.name).?;
            frame.values[row] = argument.value;
            frame.states[row] = .known;
        }
        var hash = [2]std.hash.Wyhash{ .init(@bitCast(parallel)), .init(~@as(u64, @bitCast(parallel))) };
        for (frame.states, frame.values) |state, value| if (state == .known) {
            for (&hash) |*half| half.update(std.mem.asBytes(&value));
        } else for (&hash) |*half| half.update("?");
        const key: Call = .{ .scope = scope, .hash = @as(u128, hash[0].final()) << 64 | hash[1].final() };
        const first = elaborator.known.get(key) orelse outlines.none;
        var candidate = first;
        while (candidate != outlines.none) : (candidate = elaborator.variants.items[candidate].next) {
            if (try elaborator.serves(&elaborator.variants.items[candidate], caller, place)) return candidate;
        }
        if (elaborator.depth == depth_max) return evaluator.notes.refuse(&elaborator.outline.files, .structure, place, "calls are inside each other more than {d} deep", .{depth_max});
        elaborator.depth += 1;
        defer elaborator.depth -= 1;
        const made = try elaborator.vary(frame, caller, parallel, key);
        elaborator.variants.items[made].next = first;
        try elaborator.known.put(elaborator.arena, key, made);
        // What it asked of its caller, that one asks of its own where it does not define it.
        for (elaborator.variants.items[made].asked) |argument| _ = try evaluator.parameter(argument.name, place);
        return made;
    }

    /// Whether `variant` is what a call from `caller` would make, its own values being equal.
    fn serves(elaborator: *Elaborator, variant: *const Variant, caller: *Frame, place: Place) Error!bool {
        if (variant.caller == caller) return true;
        if (variant.bound) return false;
        for (variant.asked) |argument| {
            if (@as(u64, @bitCast(try elaborator.evaluator.parameter(argument.name, place))) != @as(u64, @bitCast(argument.value))) return false;
        }
        return true;
    }

    /// Evaluates every element of the body of `frame`.
    fn vary(elaborator: *Elaborator, frame: *Frame, caller: ?*Frame, parallel: f64, key: Call) Error!u32 {
        const evaluator = &elaborator.evaluator;
        const template = try elaborator.templateOf(key.scope);
        const outer = evaluator.*;
        defer {
            evaluator.frame = outer.frame;
            evaluator.watched = outer.watched;
            evaluator.outside = outer.outside;
        }
        evaluator.frame = frame;
        evaluator.watched = frame;
        evaluator.outside = .empty;

        var made: Variant = .{ .template = template, .frame = frame, .caller = caller };
        for ("rcl", &made.values) |letter, *values| values.* = try elaborator.passives(template.of(letter), letter, parallel);
        made.sources = try elaborator.sourcesOf(template.of('v'));
        for (device_letters) |letter| made.devices[letter - 'a'] = try elaborator.devicesOf(template, letter, parallel, &made.bound);
        made.calls = try elaborator.callsOf(template, parallel);
        for (template.letters, 'a'..) |rows, letter| {
            if (std.mem.findScalar(u8, "rclvx" ++ device_letters, @intCast(letter)) != null) continue;
            for (rows.place[0..@min(rows.place.len, faults_max)]) |place| try elaborator.fault(.unsupported, place, "the engine has no '{c}' element", .{std.ascii.toUpper(@intCast(letter))});
        }
        made.asked = evaluator.outside.items;
        const row: u32 = @intCast(elaborator.variants.items.len);
        try elaborator.variants.append(elaborator.arena, made);
        try elaborator.order.append(elaborator.arena, row);
        return row;
    }

    fn templateOf(elaborator: *Elaborator, scope: u32) Error!*const Template {
        if (elaborator.templates[scope]) |known| return known;
        const made = try elaborator.deck.create(Template);
        made.* = try templates.read(elaborator.deck, elaborator.gpa, elaborator.outline, elaborator.pool, elaborator.evaluator.notes, scope);
        elaborator.templates[scope] = made;
        return made;
    }

    /// The values of R, C or L: the template's own column where every one is a plain number.
    fn passives(elaborator: *Elaborator, rows: *const templates.Rows, letter: u8, parallel: f64) Error![]const f64 {
        if (!rows.has_text and parallel == 1) return rows.value;
        const values = try elaborator.arena.dupe(f64, rows.value);
        for (values, rows.place) |*value, place| {
            if (std.math.isNan(value.*)) value.* = elaborator.passive(letter, place) catch |err| switch (err) {
                error.Refused => 1, // it is in the notes, and the next card may have more to say
                error.OutOfMemory => return err,
            };
            value.* = if (letter == 'c') value.* * parallel else value.* / parallel;
        }
        return values;
    }

    /// `value|model [key=value ...]`: one R, C or L that is more than a number.
    fn passive(elaborator: *Elaborator, letter: u8, place: Place) Error!f64 {
        const evaluator = &elaborator.evaluator;
        var cursor = elaborator.outline.files.at(place);
        for (0..3) |_| _ = nextName(&cursor);
        var value: ?f64 = null;
        var model: ?*const cards_module.Model = null;
        var given: Passive = .{};
        while (cursor.item()) |item| {
            if (item.key == 0) {
                const start = cursor.at;
                const name = if (std.ascii.isAlphabetic(cursor.peek())) cursor.name() else 0;
                if (name != 0 and elaborator.isModel(name)) {
                    model = try elaborator.cards.evaluate(evaluator, try elaborator.cards.find(evaluator, name, item.place, null));
                    if (model.?.letter != letter) return elaborator.refuse(.value, item.place, "this model is another element's", .{});
                    continue;
                }
                cursor.at = start;
                if (value != null) return elaborator.refuse(.form, item.place, "a second value", .{});
                value = try evaluator.value(&cursor);
                continue;
            }
            const spelled = names.spelled(&item.key);
            if (std.mem.eql(u8, spelled, "tc")) {
                given.tc1 = try evaluator.value(&cursor);
                if (std.ascii.isDigit(cursor.peek()) or cursor.peek() == '-' or cursor.peek() == '.') given.tc2 = try evaluator.value(&cursor);
                continue;
            }
            const worth = try evaluator.value(&cursor);
            if (elaborator.settings.starts and std.mem.eql(u8, spelled, "ic")) return elaborator.refuse(.unsupported, item.place, "an element's 'ic' under 'uic' is not built: give its nodes with .ic", .{});
            if (std.mem.eql(u8, spelled, &.{letter}) or std.mem.eql(u8, spelled, "value")) {
                value = worth;
                continue;
            }
            inline for (@typeInfo(Passive).@"struct".field_names) |field| {
                if (std.mem.eql(u8, spelled, field)) @field(given, field) = worth;
            }
            // Without `uic` ngspice reads an `ic` and does nothing with it.
            for ([_][]const u8{ "tc1", "tc2", "m", "scale", "w", "l", "dtemp", "noisy", "ic", "nt" }) |known| {
                if (std.mem.eql(u8, spelled, known)) break;
            } else return elaborator.refuse(.unsupported, item.place, "'{s}' of an {c} is not read", .{ spelled, std.ascii.toUpper(letter) });
        }
        const at_nominal = value orelse if (model) |card| given.ofModel(letter, card) orelse return elaborator.refuse(.value, place, "neither this element nor its model gives a value", .{}) else return elaborator.refuse(.form, place, "this element has no value", .{});
        const nominal = if (model) |card| card.worth("tnom") orelse elaborator.settings.nominal else elaborator.settings.nominal;
        const above = elaborator.settings.temperature + given.dtemp - nominal;
        const tc1 = given.tc1 orelse if (model) |card| card.worth("tc1") orelse 0 else 0;
        const tc2 = given.tc2 orelse if (model) |card| card.worth("tc2") orelse 0 else 0;
        const whole = at_nominal * ((tc2 * above + tc1) * above + 1) * given.scale;
        if (!std.math.isFinite(whole) or !(given.m > 0)) return elaborator.refuse(.value, place, "this element's value is no finite number", .{});
        return if (letter == 'c') whole * given.m else whole / given.m;
    }

    fn sourcesOf(elaborator: *Elaborator, rows: *const templates.Rows) Error![]const source.Source {
        const made = try elaborator.arena.alloc(source.Source, rows.place.len);
        for (made, rows.value, rows.place) |*into, value, place| {
            into.* = .{ .constant = value };
            if (!std.math.isNan(value)) continue;
            var cursor = elaborator.outline.files.at(place);
            for (0..3) |_| _ = nextName(&cursor);
            into.* = source.read(&elaborator.evaluator, &cursor, elaborator.settings.clock) catch |err| switch (err) {
                error.Refused => .{ .constant = 0 },
                error.OutOfMemory => return err,
            };
        }
        return made;
    }

    /// The card of each different text after the nodes of the elements of `letter`.
    fn devicesOf(elaborator: *Elaborator, template: *const Template, letter: u8, parallel: f64, bound: *bool) Error![]const Placed {
        const rows = template.of(letter);
        const made = try elaborator.arena.alloc(Placed, rows.first.len);
        for (made, rows.first) |*into, row| {
            into.* = elaborator.deviceAt(letter, rows.place[row], bound) catch |err| switch (err) {
                error.Refused => .{ .card = 0, .parallel = 1 },
                error.OutOfMemory => return err,
            };
            into.parallel *= parallel;
        }
        return made;
    }

    /// `model [area] [off] [key=value ...]` after the nodes of the element at `place`.
    fn deviceAt(elaborator: *Elaborator, letter: u8, place: Place, bound: *bool) Error!Placed {
        const evaluator = &elaborator.evaluator;
        var cursor = elaborator.outline.files.at(place);
        _ = cursor.name();
        for (0..templates.references(letter)) |node| {
            const before = cursor.at;
            const name = nextName(&cursor);
            // A bipolar transistor may leave its substrate out.
            if (letter == 'q' and node == 3 and elaborator.isModel(name)) cursor.at = before;
        }
        while (cursor.take(')')) {}
        _ = cursor.peek();
        const named = cursor.place();
        const name = cursor.name();
        var geometry: std.ArrayList(device.Parameter) = .empty;
        var size: [2]?f64 = @splat(null);
        var fingers: f64 = 1;
        var by_finger = elaborator.settings.by_finger;
        var placed: Placed = .{ .card = 0, .parallel = 1 };
        while (cursor.item()) |item| {
            if (item.key == 0) {
                if (std.ascii.isAlphabetic(cursor.peek())) {
                    const word = cursor.word();
                    // It starts Newton's iteration elsewhere and is no part of the answer.
                    if (std.ascii.eqlIgnoreCase(word, "off")) continue;
                    return elaborator.refuse(.form, item.place, "'{s}' after a model's name: more nodes than this element has here, or a value without its name", .{word});
                }
                if (letter == 'm') return elaborator.refuse(.form, item.place, "a value without its name", .{});
                try geometry.append(elaborator.arena, .{ .name = "area", .value = try evaluator.value(&cursor) });
                continue;
            }
            const at = elaborator.outline.files.at(item.place);
            const written = at.text[at.at..][0..std.mem.findAny(u8, at.text[at.at..at.end], " \t\r\n=").?];
            const key = std.meta.stringToEnum(Size, names.spelled(&item.key)) orelse .other;
            if (key == .ic) {
                if (elaborator.settings.starts) return elaborator.refuse(.unsupported, item.place, "an element's 'ic' under 'uic' is not built: give its nodes with .ic", .{});
                cursor.skipValue();
                continue;
            }
            const value = try evaluator.value(&cursor);
            const scale = elaborator.settings.scale;
            switch (key) {
                .m => {
                    if (!(value > 0)) return elaborator.refuse(.value, item.place, "m={e} devices side by side", .{value});
                    placed.parallel = value;
                    continue;
                },
                .l => size[0] = value * scale,
                .w => size[1] = value * scale,
                .nf => fingers = value,
                .wnflag => {
                    by_finger = value != 0;
                    continue;
                },
                .temp, .dtemp => {
                    if (value == if (key == .temp) elaborator.settings.temperature else 0) continue;
                    return elaborator.refuse(.unsupported, item.place, "a device at a temperature of its own is not built", .{});
                },
                else => {},
            }
            const sized = switch (key) {
                .l, .w, .pd, .ps, .sa, .sb, .sd => value * scale,
                .ad, .as => value * scale * scale,
                else => value,
            };
            try geometry.append(elaborator.arena, .{ .name = written, .value = sized });
        }
        const wanted: ?[2]f64 = if (size[0] != null and size[1] != null) .{ size[0].?, size[1].? / if (by_finger) fingers else 1 } else null;
        const found = try elaborator.cards.find(evaluator, name, named, wanted);
        // A card of a body around this one changes with that body's values, which no name says.
        bound.* = bound.* or (found.frame != evaluator.watched and found.frame.scope != 0);
        const model = try elaborator.cards.evaluate(evaluator, found);
        if (model.letter != letter) return elaborator.refuse(.value, named, "this model is another element's", .{});
        const kind = model.kind.?;
        if (device.layoutOf(kind).terminal_count != templates.references(letter)) return elaborator.refuse(.unsupported, named, "{t} has {d} nodes and this element names {d}", .{ kind, device.layoutOf(kind).terminal_count, templates.references(letter) });
        if (placed.parallel != 1 and models.multiplierOf(kind) == null) {
            try geometry.append(elaborator.arena, .{ .name = "m", .value = placed.parallel });
            placed.parallel = 1;
        }
        placed.card = try elaborator.cards.add(model, geometry.items, place);
        return placed;
    }

    fn callsOf(elaborator: *Elaborator, template: *const Template, parallel: f64) Error![]const u32 {
        const rows = template.of('x');
        const made = try elaborator.arena.alloc(u32, rows.first.len);
        for (made, rows.first) |*into, row| {
            into.* = elaborator.callAt(template.scope, rows.place[row], @intFromFloat(rows.value[row]), parallel) catch |err| switch (err) {
                error.Refused => outlines.none,
                error.OutOfMemory => return err,
            };
        }
        return made;
    }

    /// `name nodes... subcircuit [params:] [key=value ...]` at `place`, `nodes` of them.
    fn callAt(elaborator: *Elaborator, from: u32, place: Place, nodes: u32, parallel: f64) Error!u32 {
        const evaluator = &elaborator.evaluator;
        const files = &elaborator.outline.files;
        var cursor = files.at(place);
        _ = cursor.word();
        for (0..nodes) |_| _ = nextName(&cursor);
        while (cursor.take(')')) {}
        _ = cursor.peek();
        const named = cursor.place();
        const scope = elaborator.outline.subcircuit(from, nextName(&cursor)) orelse return elaborator.refuse(.unknown, named, "no .subckt is called this", .{});
        const body = &elaborator.outline.scopes.items[scope];
        if (body.ports.len != nodes) return elaborator.refuse(.form, place, "this call names {d} nodes and its subcircuit {d}", .{ nodes, body.ports.len });
        var given: std.ArrayList(expression.Argument) = .empty;
        var together = parallel;
        while (cursor.item()) |item| {
            if (item.key == 0) {
                if (cursor.name() == comptime names.of("params:")) continue;
                return elaborator.refuse(.form, item.place, "a value without its name", .{});
            }
            const offered = body.parameters.get(item.key);
            if (offered == null or !offered.?.offered) {
                if (offered == null and item.key == comptime names.of("m")) {
                    const value = try evaluator.value(&cursor);
                    if (!(value > 0)) return elaborator.refuse(.value, item.place, "m={e} calls side by side", .{value});
                    together *= value;
                    continue;
                }
                try evaluator.notes.warn(files, .ignored, item.place, "the subcircuit offers no '{s}': left out, as ngspice does", .{names.spelled(&item.key)});
                cursor.skipValue();
                continue;
            }
            try given.append(elaborator.arena, .{ .name = item.key, .value = try evaluator.value(&cursor) });
        }
        return elaborator.call(scope, given.items, together, place);
    }

    /// Whether `name` is a model to the evaluator's frame.
    fn isModel(elaborator: *Elaborator, name: Key) bool {
        var at: ?*Frame = elaborator.evaluator.frame;
        while (at) |frame| : (at = frame.up) {
            if (frame.scope != outlines.none and elaborator.outline.scopes.items[frame.scope].models.contains(name)) return true;
        }
        return false;
    }

    fn refuse(elaborator: *Elaborator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error {
        return elaborator.evaluator.notes.refuse(&elaborator.outline.files, code, place, format, arguments);
    }

    fn fault(elaborator: *Elaborator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error!void {
        return elaborator.evaluator.notes.fault(&elaborator.outline.files, code, place, format, arguments);
    }
};

// ---- private ----

/// The most calls inside each other.
const depth_max = 64;
/// The most elements of one unknown letter named.
const faults_max = 3;

/// A body and a hash of the values it was called with.
const Call = struct { scope: u32, hash: u128 };

/// The keys of a transistor's card this reader looks at itself.
const Size = enum { m, l, w, nf, wnflag, temp, dtemp, ic, ad, as, pd, ps, sa, sb, sd, other };

/// What an R, C or L may say beside its value.
const Passive = struct {
    tc1: ?f64 = null,
    tc2: ?f64 = null,
    m: f64 = 1,
    scale: f64 = 1,
    w: ?f64 = null,
    l: ?f64 = null,
    dtemp: f64 = 0,

    /// The value a `.model` gives an element of this size; null where it gives none.
    fn ofModel(given: Passive, letter: u8, model: *const cards_module.Model) ?f64 {
        const width = (given.w orelse model.worth("defw") orelse 10e-6) - (model.worth("narrow") orelse 0);
        if (letter == 'r') {
            const length = (given.l orelse model.worth("defl") orelse 10e-6) - (model.worth("short") orelse 0);
            const sheet = model.worth("rsh") orelse 0;
            return if (sheet > 0) length / width * sheet else model.worth("r") orelse model.worth("res");
        }
        if (letter == 'l') return model.worth("ind");
        const length = (given.l orelse model.worth("defl") orelse 0) - (model.worth("short") orelse 0);
        if (model.worth("cap")) |whole| return whole;
        const area = model.worth("cj") orelse return null;
        return area * width * length + (model.worth("cjsw") orelse 0) * 2 * (length + width);
    }
};

/// The next word, over the parentheses and commas a card may write around its nodes.
fn nextName(cursor: *Cursor) Key {
    while (cursor.peek() == '(' or cursor.peek() == ')' or cursor.peek() == ',') cursor.at += 1;
    return cursor.name();
}
