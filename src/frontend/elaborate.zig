//! Bodies with their values: the outline and one row of parameter values in;
//! per different call of a subcircuit one variant, every value of its
//! elements a number, out. Two calls that hand over the same values share a
//! variant, so a cell used ten thousand times is evaluated once. What a body
//! asks of its callers is part of what makes it: a variant remembers the
//! names it did not define and what they were worth, and serves a caller for
//! whom they are worth the same.
//! Cites: ngspice 47 `frontend/inpcom.c` `inp_fix_subckt_multiplier` (`m` on a call reaches the
//! elements inside). There a call's `m` replaces an element's own; here, as in
//! HSPICE, it multiplies it.
//!
//! Contents:
//! - `pub const absolute_zero`: in degrees Celsius.
//! - `pub const Settings = struct`: what options say of values.
//! - `pub const Placed = struct`: a card and its devices side by side.
//! - `pub const Variant = struct`: a body called with one set of values.
//! - `pub const device_letters`: the elements that are cards of the engine's models.
//! - `pub const Elaborator = struct`
//!     - `pub fn run(elaborator: *Elaborator) Notes.Error!void`
//!     - `pub fn places(elaborator: *Elaborator, count: usize) Error![]Placed`
//!     - `pub fn linear(elaborator: *Elaborator, letter: u8, gain: f64, at: Place, place: Place) Error!u32`
//!     - `pub fn refuse(elaborator: *Elaborator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const device = @import("device");
const exec = @import("exec");
const cards_module = @import("cards.zig");
const cursors = @import("cursor.zig");
const behaviour = @import("behaviour.zig");
const expression = @import("expression.zig");
const Formula = @import("formula.zig").Formula;
const isFollowing = @import("formula.zig").isFollowing;
const models = @import("models.zig");
const names = @import("names.zig");
const outlines = @import("outline.zig");
const passes = @import("passes.zig");
const passive = @import("passive.zig");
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

/// The temperature nothing is below, in degrees Celsius: what kelvins count from.
pub const absolute_zero = -273.15;

/// What options say of values: the scale of a transistor's sizes, whether a
/// bin is chosen by the width of one finger, the two temperatures in degrees
/// Celsius, and what a source's defaults rest on.
pub const Settings = struct {
    scale: f64 = 1,
    /// Whether the width of a finger chooses a transistor's bin, or, where nobody says, the whole width.
    by_finger: ?bool = null,
    temperature: f64 = 27,
    nominal: f64 = 27,
    /// The least conductance of a junction, in siemens.
    gmin: f64 = 1e-12,
    /// The relative tolerance, which a diode's breakdown voltage is solved to.
    reltol: f64 = 1e-3,
    /// Siemens and farads from every node of the deck to ground.
    shunt: f64 = 0,
    shunt_farads: f64 = 0,
    clock: ?source.Clock = null,
    /// Whether an analysis asks for the circuit at rest beside its transient.
    rests: bool = true,
    /// Whether an analysis moves charges: a transient, a small signal, a noise, poles.
    moves: bool = false,
    /// Whether an analysis is a noise.
    noise: bool = false,
    /// Whether the elements need their names: for a sensitivity, a noise, or a `.save` of what is inside one.
    names: bool = false,
    /// What this pass puts in another value's place.
    overrides: []const passes.Override = &.{},
    /// Whether the transient starts from initial conditions (`uic`), which an element's `ic` is one of.
    starts: bool = false,
};

/// A card and how many devices stand side by side in each of its elements;
/// for F, H and W the row, in the same body, of the voltage source whose current they follow;
/// for S and W the card of the source of gain 1 whose node is their control;
/// for a source that computes a formula the nodes of the body that it follows.
pub const Placed = struct {
    card: u32,
    parallel: f64,
    sensed: u32 = outlines.none,
    lead: u32 = outlines.none,
    is_formula: bool = false,
    controls: []const u32 = &.{},
};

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
    /// Per resistor, capacitor and coil the card that stands for it, `none` for
    /// the others; empty where none is such: one whose value follows the
    /// circuit, or a resistor without noise in a deck that asks for one.
    /// The fourth is of voltage sources: the impedance in series with one that is a port.
    carried: [4][]Placed = @splat(&.{}),
    sources: []const source.Source = &.{},
    /// The current sources, and per row the card that drives its current.
    currents: []const source.Source = &.{},
    drivers: []const Placed = &.{},
    /// Per rank of a transistor's text (`Rows.tail`), by letter.
    devices: [26][]const Placed = @splat(&.{}),
    /// Per rank of a call's text the variant called.
    calls: []const u32 = &.{},
};

/// The letters whose elements are cards of the engine's models. A current
/// source is one too, driven by a voltage source of its own (`place.zig`).
pub const device_letters = "mqdjzegfhswb";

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

    /// The variant of the body of `frame`, whose known parameters are what its caller gives.
    fn call(elaborator: *Elaborator, frame: *Frame, parallel: f64, place: Place) Error!u32 {
        const evaluator = &elaborator.evaluator;
        const caller = evaluator.frame;
        const scope = frame.scope;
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
        var quiet: std.ArrayList(u32) = .empty;
        for ("rcl", &made.values, made.carried[0..3]) |letter, *values, *carried| values.* = try elaborator.passives(template, letter, parallel, &quiet, carried);
        made.sources = try elaborator.sourcesOf(template.of('v'));
        made.currents = try elaborator.sourcesOf(template.of('i'));
        try behaviour.portsOf(elaborator, template.of('v'), made.sources, &made.carried[3]);
        for (made.currents, template.of('i').place) |current, place| if (current.port != 0) try elaborator.fault(.form, place, "a current source is no port: 'portnum' is a voltage source's", .{});
        made.drivers = try elaborator.driversOf(template.of('i'), made.currents, parallel);
        if (caller == null) for (elaborator.settings.overrides) |override| if (override.target == .element) try elaborator.put(&made, override);
        if (elaborator.settings.noise) try behaviour.quieted(elaborator, template.of('r'), made.values[0], quiet.items, &made.carried[0]);
        for (device_letters) |letter| made.devices[letter - 'a'] = try elaborator.devicesOf(template, letter, parallel, &made.bound);
        made.calls = try elaborator.callsOf(template, parallel);
        for (template.letters, 'a'..) |rows, letter| {
            if (std.mem.findScalar(u8, "rclvix" ++ device_letters, @intCast(letter)) != null) continue;
            for (rows.place[0..@min(rows.place.len, faults_max)]) |place| try elaborator.fault(.unsupported, place, "the engine has no '{c}' element", .{std.ascii.toUpper(@intCast(letter))});
        }
        made.asked = evaluator.outside.items;
        const row: u32 = @intCast(elaborator.variants.items.len);
        try elaborator.variants.append(elaborator.arena, made);
        try elaborator.order.append(elaborator.arena, row);
        return row;
    }

    /// Puts the value of `override` in the place of an element's of the deck's own body.
    fn put(elaborator: *Elaborator, made: *Variant, override: passes.Override) Error!void {
        for ("rclvi", 0..) |letter, table| {
            for (made.template.of(letter).place, 0..) |place, row| {
                if (names.of(elaborator.outline.files.wordAt(place)) != override.name) continue;
                if (letter == 'v' or letter == 'i') {
                    const into = if (letter == 'v') &made.sources else &made.currents;
                    const sources = try elaborator.arena.dupe(source.Source, into.*);
                    sources[row].constant = override.value;
                    sources[row].shape = null;
                    into.* = sources;
                } else {
                    if (made.carried[table].len > 0 and made.carried[table][row].card != outlines.none) return elaborator.refuse(.unsupported, place, "a sweep of an element whose value follows the circuit is not built", .{});
                    const values = try elaborator.arena.dupe(f64, made.values[table]);
                    values[row] = override.value;
                    made.values[table] = values;
                }
                return;
            }
        }
        const place = elaborator.outline.scopes.items[0].place;
        return elaborator.refuse(.unknown, place, "a sweep or a step moves '{s}', which the deck's own body does not have", .{names.spelled(&override.name)});
    }

    fn templateOf(elaborator: *Elaborator, scope: u32) Error!*const Template {
        if (elaborator.templates[scope]) |known| return known;
        const made = try elaborator.deck.create(Template);
        made.* = try templates.read(elaborator.deck, elaborator.gpa, elaborator.outline, elaborator.pool, elaborator.evaluator.notes, scope);
        elaborator.templates[scope] = made;
        return made;
    }

    /// The values of R, C or L: the template's own column where every one is a plain number.
    /// `quiet` gets the rows of those that make no noise, `carried` the cards of those that follow the circuit.
    fn passives(elaborator: *Elaborator, template: *const Template, letter: u8, parallel: f64, quiet: *std.ArrayList(u32), carried: *[]Placed) Error![]const f64 {
        const rows = template.of(letter);
        if (!rows.has_text and parallel == 1) return rows.value;
        const values = try elaborator.arena.dupe(f64, rows.value);
        for (values, rows.place, 0..) |*value, place, row| {
            var formula: Formula = .{};
            if (std.math.isNan(value.*)) if (passive.read(&elaborator.evaluator, &elaborator.cards, letter, place, .{
                .temperature = elaborator.settings.temperature,
                .nominal = elaborator.settings.nominal,
                .scale = elaborator.settings.scale,
                .starts = elaborator.settings.starts,
            }, &formula)) |read| {
                if (read.is_charge or isFollowing(read.amount)) {
                    if (carried.len == 0) carried.* = try behaviour.places(elaborator.arena, values.len);
                    carried.*[row] = behaviour.passiveAt(elaborator, template, letter, place, read, &formula, parallel) catch |err| switch (err) {
                        error.Refused => carried.*[row],
                        error.OutOfMemory => return err,
                    };
                    value.* = 1;
                    continue;
                }
                value.* = read.amount;
                if (read.quiet) try quiet.append(elaborator.arena, @intCast(row));
            } else |err| switch (err) {
                error.Refused => value.* = 1, // it is in the notes, and the next card may have more to say
                error.OutOfMemory => return err,
            };
            value.* = if (letter == 'c') value.* * parallel else value.* / parallel;
        }
        return values;
    }

    fn sourcesOf(elaborator: *Elaborator, rows: *const templates.Rows) Error![]const source.Source {
        const made = try elaborator.arena.alloc(source.Source, rows.place.len);
        for (made, rows.value, rows.place) |*into, value, place| {
            into.* = .{ .constant = value };
            if (!std.math.isNan(value)) continue;
            var cursor = elaborator.outline.files.at(place);
            for (0..3) |_| _ = cursor.nodeName();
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
            const place = rows.place[row];
            const read = if (letter == 'b') behaviour.sourceAt(elaborator, template, place, parallel) else if (std.mem.findScalar(u8, "egfh", letter) != null) elaborator.controlledAt(template, letter, place, parallel) else elaborator.deviceAt(template, letter, place, parallel, bound);
            into.* = read catch |err| switch (err) {
                error.Refused => .{ .card = 0, .parallel = 1 },
                error.OutOfMemory => return err,
            };
        }
        return made;
    }

    /// `model [area] [on|off] [key=value ...]` after the nodes of the element at `place`.
    fn deviceAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, parallel: f64, bound: *bool) Error!Placed {
        const evaluator = &elaborator.evaluator;
        var cursor = elaborator.outline.files.at(place);
        _ = cursor.name();
        for (0..2) |_| _ = cursor.nodeName();
        const third = cursor.nodeName();
        // A bipolar transistor may leave its substrate out, and a power transistor has none.
        const before = cursor;
        const fourth = cursor.nodeName();
        var nodes = templates.references(letter);
        const short = switch (letter) {
            'q' => evaluator.knowsModel(fourth),
            'm' => short: {
                const next = cursor.item();
                break :short next == null or next.?.key != 0;
            },
            else => nodes < 4,
        };
        if (short) nodes = 3;
        cursor = before;
        if (letter == 'd') {
            cursor = elaborator.outline.files.at(place);
            for (0..3) |_| _ = cursor.nodeName();
            nodes = 2;
        }
        if (nodes == 4) _ = cursor.nodeName();
        while (cursor.take(')')) {}
        _ = cursor.peek();
        const named = cursor.place();
        const name = cursor.name();
        var geometry: std.ArrayList(device.Parameter) = .empty;
        var size: [2]?f64 = @splat(null);
        var fingers: f64 = 1;
        var own: ?f64 = null;
        var warmer: f64 = 0;
        var by_finger = elaborator.settings.by_finger;
        const switched = letter == 's' or letter == 'w';
        var placed: Placed = .{ .card = 0, .parallel = 1 };
        if (letter == 'w') placed.sensed = try elaborator.followed(template, third, place);
        if (switched) placed.lead = try elaborator.linear(if (letter == 's') 'e' else 'h', 1, place, place);
        while (cursor.item()) |item| {
            if (item.key == 0) {
                if (std.ascii.isAlphabetic(cursor.peek())) {
                    const word = cursor.word();
                    // A switch starts on inside its band: an S from an operating point, a W without one (`swload.c`, `cswload.c`).
                    if (switched and std.ascii.eqlIgnoreCase(word, "on")) {
                        if ((letter == 'w') == elaborator.settings.starts) try geometry.append(elaborator.arena, .{ .name = "ic", .value = 1 });
                        continue;
                    }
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
                    // Its own temperature leaves no room for a difference.
                    if (key == .temp) own = value else warmer = value;
                    continue;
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
        const wanted: ?[2]f64 = if (size[0] != null and size[1] != null) .{ size[0].?, size[1].? / if (by_finger orelse false) fingers else 1 } else null;
        // Kits set ngspice's other rule in a start-up file this reader never sees.
        if (by_finger == null and fingers != 1 and wanted != null) {
            const cards = &elaborator.cards;
            if (!std.meta.eql(try cards.choose(evaluator, name, wanted), try cards.choose(evaluator, name, .{ wanted.?[0], wanted.?[1] / fingers }))) {
                try evaluator.notes.warn(&elaborator.outline.files, .ignored, named, "the whole width chooses this transistor's bin and the width of one of its {d} fingers another: '.option wnflag=1' takes the finger's, as ngspice does under 'ngbehavior=hsa', and wnflag=0 keeps this one", .{fingers});
            }
        }
        const found = try elaborator.cards.find(evaluator, name, named, wanted);
        // A card of a body around this one changes with that body's values, which no name says.
        bound.* = bound.* or (found.frame != evaluator.watched and found.frame.scope != 0);
        const model = try elaborator.cards.evaluate(evaluator, found);
        if (model.letter != letter) return elaborator.refuse(.value, named, "this model is another element's", .{});
        const kind = model.kind.?;
        const settings = &elaborator.settings;
        // The engine's defaults are left unsaid, so that most cards have a value less to compare.
        const degrees = own orelse settings.temperature + warmer;
        if (!(degrees > absolute_zero)) return elaborator.refuse(.value, place, "a temperature of {d} degrees Celsius", .{degrees});
        const surroundings = [_]struct { []const u8, f64, f64 }{
            .{ "$temperature", degrees - absolute_zero, 27 - absolute_zero },
            .{ "$tnom", settings.nominal, 27 },
            .{ "$gmin", settings.gmin, 1e-12 },
            .{ "$reltol", settings.reltol, 1e-3 },
        };
        for (surroundings) |value| {
            if (value[1] != value[2]) try geometry.append(elaborator.arena, .{ .name = value[0], .value = value[1] });
        }
        const layout = device.layoutOf(kind);
        if (settings.moves and layout.site_count == 0 and !switched) return elaborator.refuse(.unsupported, named, "{t} has no charges here, so it runs in .op, .dc, .tf and .sens only", .{kind});
        const terminals = layout.terminal_count;
        if (terminals != nodes and !(letter == 'q' and terminals == 4) and !switched and !(models.isWarm(@tagName(kind)) and (nodes + 1 == terminals or letter == 'q'))) return elaborator.refuse(.unsupported, named, "{t} has {d} nodes and this element names {d}", .{ kind, terminals, nodes });
        const together = placed.parallel * parallel;
        if (model.unlikeRelease(geometry.items, together)) |what| try evaluator.notes.warn(&elaborator.outline.files, .ignored, model.place, "{s}", .{what});
        if (settings.moves) try elaborator.cards.tellEdge(evaluator, model, geometry.items, place);
        const counts = together != 1 and try elaborator.cards.countsItself(elaborator.gpa, model);
        if (counts) try geometry.append(elaborator.arena, .{ .name = "m", .value = together });
        placed.parallel = if (counts) 1 else together;
        placed.card = try elaborator.cards.add(model, geometry.items, place);
        return placed;
    }

    /// `gain [m=value]` after the four nodes of a linear controlled source, or
    /// after two nodes and the name of the source whose current it follows.
    fn controlledAt(elaborator: *Elaborator, template: *const Template, letter: u8, place: Place, together: f64) Error!Placed {
        const evaluator = &elaborator.evaluator;
        var cursor = elaborator.outline.files.at(place);
        for (0..3) |_| _ = cursor.nodeName();
        while (cursor.take(')')) {}
        const third = cursor.nodeName();
        var placed: Placed = .{ .card = 0, .parallel = 1 };
        if (templates.isForm(third)) return behaviour.controlledAt(elaborator, template, letter, third, &cursor, place, together);
        if (letter == 'e' or letter == 'g') {
            _ = cursor.nodeName();
            while (cursor.take(')')) {}
        } else {
            placed.sensed = try elaborator.followed(template, third, place);
        }
        _ = cursor.peek();
        const at = cursor.place();
        const gain = try evaluator.value(&cursor);
        var parallel = together;
        while (cursor.item()) |item| {
            if (item.key != comptime names.of("m")) return elaborator.refuse(.unsupported, item.place, "a linear controlled source is its gain and 'm'", .{});
            parallel *= try evaluator.value(&cursor);
        }
        // Side by side, voltages are one and currents add.
        const drives_current = letter == 'g' or letter == 'f';
        placed.card = try elaborator.linear(letter, gain * if (drives_current) parallel else 1, at, place);
        return placed;
    }

    /// The row of the body's voltage source `called`, whose current the element at `place` follows.
    fn followed(elaborator: *Elaborator, template: *const Template, called: names.Key, place: Place) Error!u32 {
        // ponytail: one source after the other; a table by name if a body ever has thousands of both.
        for (template.of('v').place, 0..) |source_place, row| {
            if (names.of(elaborator.outline.files.wordAt(source_place)) == called) return @intCast(row);
        }
        return elaborator.refuse(.unknown, place, "no voltage source of this body is called '{s}'", .{names.spelled(&called)});
    }

    /// The card of a linear controlled source of `gain`, written at `at` of the element at `place`.
    pub fn linear(elaborator: *Elaborator, letter: u8, gain: f64, at: Place, place: Place) Error!u32 {
        const name = switch (letter) {
            'e' => "vcvs",
            'g' => "vccs",
            'f' => "cccs",
            else => "ccvs",
        };
        const kind = models.kindOf(name) orelse return elaborator.refuse(.unsupported, place, "this build has no model '{s}' (zig build -Dmodels=... names those it has)", .{name});
        const parameters = try elaborator.arena.dupe(device.Parameter, &.{.{ .name = "gain", .value = gain }});
        return elaborator.cards.add(try elaborator.cards.own(kind, letter, parameters, at), &.{}, place);
    }

    /// Per current source the card that turns its source's volts into amperes.
    fn driversOf(elaborator: *Elaborator, rows: *const templates.Rows, currents: []const source.Source, parallel: f64) Error![]const Placed {
        const made = try elaborator.arena.alloc(Placed, currents.len);
        for (made, currents, rows.place) |*into, current, place| {
            into.* = .{ .card = 0, .parallel = 1 };
            into.card = elaborator.linear('g', parallel * current.parallel, place, place) catch |err| switch (err) {
                error.Refused => continue,
                error.OutOfMemory => return err,
            };
        }
        return made;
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
        for (0..nodes) |_| _ = cursor.nodeName();
        while (cursor.take(')')) {}
        _ = cursor.peek();
        const named = cursor.place();
        const scope = elaborator.outline.subcircuit(from, cursor.nodeName()) orelse return elaborator.refuse(.unknown, named, "no .subckt is called this", .{});
        const body = &elaborator.outline.scopes.items[scope];
        if (body.ports.len != nodes) return elaborator.refuse(.form, place, "this call names {d} nodes and its subcircuit {d}", .{ nodes, body.ports.len });
        const frame = try elaborator.arena.create(Frame);
        frame.* = try .init(elaborator.arena, elaborator.outline, scope, evaluator.frame, .absent);
        // What stands on this card for each of the body's parameters.
        const given = try elaborator.arena.alloc(?Place, frame.states.len);
        @memset(given, null);
        var together = parallel;
        while (cursor.item()) |item| {
            if (item.key == 0) {
                if (cursor.name() == comptime names.of("params:")) continue;
                return elaborator.refuse(.form, item.place, "a value without its name", .{});
            }
            if (!body.parameters.contains(item.key)) {
                if (item.key == comptime names.of("m")) {
                    const value = try evaluator.value(&cursor);
                    if (!(value > 0)) return elaborator.refuse(.value, item.place, "m={e} calls side by side", .{value});
                    together *= value;
                    continue;
                }
                try evaluator.notes.warn(files, .ignored, item.place, "the subcircuit has no parameter '{s}': left out, as ngspice does", .{names.spelled(&item.key)});
                cursor.skipValue();
                continue;
            }
            given[body.parameters.getIndex(item.key).?] = cursor.place();
            cursor.skipValue();
        }
        // ngspice's order (`nupa_subcktcall`): the plain numbers, the body's own defaults among them; then what is computed, in
        // the order of the body's parameters. Each names those before it, whatever the caller calls so, and else the caller's.
        for (given, body.parameters.values(), frame.values, frame.states) |here, default, *value, *state| {
            value.* = files.at(here orelse default).plainNumber() orelse continue;
            state.* = .known;
        }
        {
            const caller = evaluator.frame;
            defer evaluator.frame = caller;
            evaluator.frame = frame;
            for (given, frame.values, frame.states) |here, *value, *state| if (state.* == .absent) {
                var value_at = files.at(here orelse continue);
                value.* = try evaluator.value(&value_at);
                state.* = .known;
            };
        }
        // The rest is the body's to work out, when it is asked for.
        for (given, frame.states) |here, *state| {
            if (here == null) state.* = .unread;
        }
        return elaborator.call(frame, together, place);
    }

    pub fn refuse(elaborator: *Elaborator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error {
        return elaborator.evaluator.notes.refuse(&elaborator.outline.files, code, place, format, arguments);
    }

    fn fault(elaborator: *Elaborator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error!void {
        return elaborator.evaluator.notes.fault(&elaborator.outline.files, code, place, format, arguments);
    }
};

/// The most calls inside each other.
const depth_max = 64;

/// The most elements of one unknown letter named.
const faults_max = 3;

/// A body and a hash of the values it was called with.
const Call = struct { scope: u32, hash: u128 };

/// The keys of a transistor's card this reader looks at itself.
const Size = enum { m, l, w, nf, wnflag, temp, dtemp, ic, ad, as, pd, ps, sa, sb, sd, other };
