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
//! - `pub const Inner = struct`: a node of the reader's own that formulas follow.
//! - `pub const Start = struct`: where a capacitor or a coil starts.
//! - `pub const Variant = struct`: a body called with one set of values.
//! - `pub const device_letters`: the elements that are cards of the engine's models.
//! - `pub const Elaborator = struct`
//!     - `pub fn run(elaborator: *Elaborator) Notes.Error!void`
//!     - `pub fn nodeOf(elaborator: *Elaborator, template: *const Template, name: Key) Allocator.Error!?u32`
//!     - `pub fn rowOf(elaborator: *Elaborator, template: *const Template, letter: ?u8, name: Key) Allocator.Error!?u32`
//!     - `pub fn linear(elaborator: *Elaborator, letter: u8, gain: f64, parallel: f64, at: Place, place: Place) Error!u32`
//!     - `pub fn refuse(elaborator: *Elaborator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const device = @import("device");
const exec = @import("exec");
const cards_module = @import("cards.zig");
const cursors = @import("reader").cursor;
const behaviour = @import("behaviour.zig");
const calls = @import("calls.zig");
const coupling = @import("coupling.zig");
const expression = @import("reader").expression;
const formulas = @import("reader").formula;
const ladder = @import("ladder.zig");
const line = @import("line.zig");
const models = @import("models.zig");
const names = @import("reader").names;
const outlines = @import("reader").outline;
const passes = @import("reader").passes;
const passive = @import("passive.zig");
const source = @import("source.zig");
const starts_module = @import("starts.zig");
const templates = @import("reader").template;
const Cards = cards_module.Cards;
const Cursor = cursors.Cursor;
const Evaluator = expression.Evaluator;
const Frame = expression.Frame;
const Key = names.Key;
const Notes = @import("reader").notes.Notes;
const Code = @import("reader").notes.Code;
const unlessRefused = @import("reader").notes.unlessRefused;
const Outline = outlines.Outline;
const Place = cursors.Place;
const Reached = @import("reached.zig").Reached;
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
    /// Whether an analysis is a sensitivity.
    sensitivity: bool = false,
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
/// `is_beside`: it stands beside a resistor, not in its place.
pub const Placed = struct {
    card: u32,
    parallel: f64,
    sensed: u32 = outlines.none,
    lead: u32 = outlines.none,
    /// Of an N the nodes its card names; its letter does not say.
    nodes: u8 = 0,
    is_formula: bool = false,
    is_beside: bool = false,
    controls: []const u32 = &.{},
};

/// A node that formulas follow and no element of the body is at, for the most part the reader's own. Its volts are the amperes of row `row` of
/// the elements of `letter`, `placed` an H of gain 1; or with no letter what a part of a formula comes to, for which the card of the whole had
/// no room. `inside`: what stands inside a call, by its path from here: the element whose current it is, or with no letter the node itself.
pub const Inner = struct { letter: u8 = 0, row: u32 = 0, inside: Key = 0, placed: Placed = .{ .card = outlines.none, .parallel = 1 }, place: Place };

/// Row `row` of a body's capacitors (`c`) or coils (`l`) starts at `value`, volts or amperes: its `ic`.
pub const Start = struct { letter: u8, row: u32, value: f64 };

/// A body called with one set of values. Rows are its template's.
pub const Variant = struct {
    template: *const Template,
    frame: *Frame,
    /// The frame that called it first, and what it asked of that one.
    caller: ?*Frame,
    asked: []const expression.Argument = &.{},
    /// Whether it uses a card written in a body around it, which another caller may not share.
    bound: bool = false,
    /// Whether something of it or of what it calls was drawn at random: then no other call is it.
    drew: bool = false,
    /// The next variant whose own values hash the same; `none` ends them.
    next: u32 = outlines.none,
    /// Ohms, farads and henries of R, C and L.
    values: [3][]const f64 = @splat(&.{}),
    /// The capacitors and coils that say where they start, under `uic`.
    starts: std.ArrayList(Start) = .empty,
    /// What its own `.ic` and `.nodeset` cards say.
    told: []const starts_module.Told = &.{},
    /// Per resistor its ohms over those its card says, for a sensitivity; empty where none differ or none are asked for.
    shares: []const f64 = &.{},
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
    coupled: coupling.Coupled = .{},
    inner: []const Inner = &.{},
    /// Per rank of a line's text what it is made of.
    ladders: []const ladder.Ladder = &.{},
    lines: [line.letters.len][]const line.Line = @splat(&.{}),
};

/// The letters whose elements are cards of the engine's models. A current
/// source is one too, driven by a voltage source of its own (`place.zig`).
pub const device_letters = "mqdjzegfhswbn";

/// Evaluates bodies, the deck's own first.
pub const Elaborator = struct {
    /// Until the circuit is built; as long as the job; as long as the deck;
    /// and one that several workers may ask.
    arena: Allocator,
    kept: Allocator,
    deck: Allocator,
    gpa: Allocator,
    pool: *exec.Pool,
    outline: *Outline,
    /// What reads a body's cards anew: files its branches name.
    io: std.Io,
    /// Per scope its template, read when it is first called; kept between rows.
    templates: *std.ArrayList(?*const Template),
    evaluator: Evaluator,
    settings: Settings,
    cards: Cards,
    variants: std.ArrayList(Variant) = .empty,
    /// The variants, every one after those it calls.
    order: std.ArrayList(u32) = .empty,
    /// By scope and the values handed over, the first variant that has them.
    known: std.AutoHashMapUnmanaged(Call, u32) = .empty,
    depth: u32 = 0,
    /// Per body whose names a formula or a card asks for, the rows of its elements by letter and of its nodes (`rowOf`).
    rows: std.AutoHashMapUnmanaged(struct { scope: u32, letter: ?u8, name: Key }, u32) = .empty,
    /// Of the body at hand, until its own elements are read.
    inner: std.ArrayList(Inner) = .empty,
    /// The card of `rshunt` in a deck that asks for noise: ngspice's makes none, so each is a source that follows its own node.
    shunt: u32 = outlines.none,

    /// Evaluates the deck's body and all it calls. The deck's own is the last of `order`.
    pub fn run(elaborator: *Elaborator) Error!void {
        assert(elaborator.variants.items.len == 0);
        _ = try elaborator.vary(elaborator.evaluator.frame, null, 1, .{ .scope = 0, .hash = 0 });
        const everywhere = elaborator.outline.scopes.items[0].place;
        if (elaborator.settings.noise and elaborator.settings.shunt > 0) elaborator.shunt = try elaborator.linear('g', elaborator.settings.shunt, 1, everywhere, everywhere);
        try elaborator.evaluator.notes.settled();
    }

    /// The number of the node called `name` in the body of `template`; null where no card is at one.
    pub fn nodeOf(elaborator: *Elaborator, template: *const Template, name: Key) Allocator.Error!?u32 {
        return template.fixedOf(elaborator.outline, name) orelse elaborator.rowOf(template, null, name);
    }

    /// The row of the first element of `letter` called `name` in the body of `template`, without a letter that of its own
    /// node of this name; null for none. The names of a letter are read once a body, however many are asked for.
    pub fn rowOf(elaborator: *Elaborator, template: *const Template, letter: ?u8, name: Key) Allocator.Error!?u32 {
        const all = try elaborator.rows.getOrPutValue(elaborator.arena, .{ .scope = template.scope, .letter = letter, .name = 0 }, 0);
        if (all.value_ptr.* == 0) {
            all.value_ptr.* = 1;
            for (if (letter) |of| template.of(of).place else template.named, 0..) |place, row| {
                _ = try elaborator.rows.getOrPutValue(elaborator.arena, .{ .scope = template.scope, .letter = letter, .name = names.of(elaborator.outline.files.wordAt(place)) }, @intCast(row));
            }
        }
        return elaborator.rows.get(.{ .scope = template.scope, .letter = letter, .name = name });
    }

    // ---- private ----

    /// The variant of the body of `frame`, whose known parameters are what its caller gives.
    pub fn call(elaborator: *Elaborator, frame: *Frame, parallel: f64, place: Place) Error!u32 {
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
            const variant = &elaborator.variants.items[candidate];
            if (!try elaborator.serves(variant, caller, place)) continue;
            if (Reached.behind(evaluator)) |reached| try reached.toCall(evaluator, variant, frame, place);
            return candidate;
        }
        if (elaborator.depth == depth_max) return evaluator.refuse(.structure, place, "calls are inside each other more than {d} deep", .{depth_max});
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
        if (variant.drew) return false;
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
        const drawn = if (evaluator.dice) |dice| dice.count else 0;
        var quiet: std.ArrayList(u32) = .empty;
        var warm: std.ArrayList(behaviour.Warm) = .empty;
        var flickering: std.ArrayList(behaviour.Flickering) = .empty;
        const moved: []const passes.Override = if (caller == null) elaborator.settings.overrides else &.{};
        for ("rcl", &made.values, made.carried[0..3]) |letter, *values, *carried| values.* = try elaborator.passives(template, letter, parallel, .{ .quiet = &quiet, .warm = &warm, .flickering = &flickering, .carried = carried, .shares = &made.shares, .starts = &made.starts }, moved);
        made.sources = try elaborator.sourcesOf(template.of('v'));
        made.currents = try elaborator.sourcesOf(template.of('i'));
        try behaviour.portsOf(elaborator, template.of('v'), made.sources, &made.carried[3]);
        for (made.currents, template.of('i').place) |current, place| if (current.port != 0) try elaborator.fault(.form, place, "a current source is no port: 'portnum' is a voltage source's", .{});
        made.drivers = try elaborator.driversOf(template.of('i'), made.currents, parallel);
        if (caller == null) for (elaborator.settings.overrides) |override| if (override.target == .element) try elaborator.put(&made, override);
        if (elaborator.settings.noise) {
            try behaviour.quieted(elaborator, template.of('r'), made.values[0], quiet.items, &made.carried[0]);
            try behaviour.warmed(elaborator, &made, warm.items);
            try behaviour.flickered(elaborator, &made, flickering.items);
        }
        for (device_letters) |letter| made.devices[letter - 'a'] = try elaborator.devicesOf(template, letter, parallel, &made.bound);
        made.inner = try elaborator.inner.toOwnedSlice(elaborator.arena);
        made.calls = try calls.of(elaborator, template, parallel);
        made.coupled = try unlessRefused(coupling.of(elaborator, template, made.values[2]), .{});
        for (template.letters, 'a'..) |rows, letter| {
            if (std.mem.findScalar(u8, "rclvixku" ++ line.letters ++ device_letters, @intCast(letter)) != null) continue;
            for (rows.place[0..@min(rows.place.len, faults_max)]) |place| try elaborator.fault(.unsupported, place, "the engine has no '{c}' element", .{std.ascii.toUpper(@intCast(letter))});
        }
        made.told = try starts_module.of(elaborator, template);
        made.ladders = try ladder.of(elaborator, template, parallel);
        for (&made.lines, line.letters) |*lines, letter| lines.* = try line.of(elaborator, template, letter, parallel);
        made.asked = evaluator.outside.items;
        if (evaluator.dice) |dice| made.drew = dice.count != drawn;
        const row: u32 = @intCast(elaborator.variants.items.len);
        try elaborator.variants.append(elaborator.arena, made);
        try elaborator.order.append(elaborator.arena, row);
        return row;
    }

    /// Puts the volts or amperes of `override` in the place of a source's of the deck's own body; a resistor, a capacitor or a
    /// coil has its own since it was read (`passives`).
    fn put(elaborator: *Elaborator, made: *Variant, override: passes.Override) Error!void {
        for ("rclvi") |letter| {
            for (made.template.of(letter).place, 0..) |place, row| {
                if (names.of(elaborator.outline.files.wordAt(place)) != override.name) continue;
                if (letter != 'v' and letter != 'i') return;
                const into = if (letter == 'v') &made.sources else &made.currents;
                const sources = try elaborator.arena.dupe(source.Source, into.*);
                sources[row].constant = override.value;
                sources[row].shape = null;
                into.* = sources;
                return;
            }
        }
        const place = elaborator.outline.scopes.items[0].place;
        return elaborator.refuse(.unknown, place, "a sweep or a step moves '{s}', which the deck's own body does not have", .{names.spelled(&override.name)});
    }

    fn templateOf(elaborator: *Elaborator, scope: u32) Error!*const Template {
        const read = elaborator.templates;
        if (scope >= read.items.len) try read.appendNTimes(elaborator.deck, null, scope + 1 - read.items.len);
        if (read.items[scope]) |known| return known;
        const made = try elaborator.deck.create(Template);
        made.* = try templates.read(elaborator.deck, elaborator.gpa, elaborator.outline, elaborator.pool, elaborator.evaluator.notes, scope, elaborator.evaluator.dice != null);
        read.items[scope] = made;
        return made;
    }

    /// The values of R, C or L: the template's own column where every one is a plain number.
    /// `beside` gets what they are more than a value; one that `moved` names has the value from there, and all else from its card.
    fn passives(elaborator: *Elaborator, template: *const Template, letter: u8, parallel: f64, beside: Beside, moved: []const passes.Override) Error![]const f64 {
        const rows = template.of(letter);
        const are_astray = elaborator.strays();
        if (!rows.has_text and parallel == 1 and !are_astray and moved.len == 0) return rows.value;
        const values = try elaborator.arena.dupe(f64, rows.value);
        const of_cards: []f64 = if (letter == 'r' and elaborator.settings.names) try elaborator.arena.alloc(f64, values.len) else &.{};
        @memset(of_cards, 1);
        if (of_cards.len > 0) beside.shares.* = of_cards;
        for (values, rows.place, 0..) |*value, place, row| {
            var formula: formulas.Formula = .{};
            const name = if (moved.len > 0 or are_astray or std.math.isNan(value.*)) names.of(elaborator.outline.files.wordAt(place)) else 0;
            const before = elaborator.evaluator.drawFor(.element, name);
            defer elaborator.evaluator.giveBack(before);
            const from = elaborator.evaluator.notedCount();
            var moved_to: ?f64 = null;
            for (moved) |override| if (override.target == .element and override.name == name) {
                moved_to = override.value;
            };
            // Inlined here, where every element passes, though a run by the list calls it too: 0.5% of reading a deck of calls.
            if (moved_to != null or std.math.isNan(value.*)) if (@call(.always_inline, passive.read, .{ &elaborator.evaluator, &elaborator.cards, letter, place, passive.Surroundings{ .settings = &elaborator.settings, .moved_to = moved_to }, &formula })) |read| {
                if (read.start) |start| try beside.starts.append(elaborator.arena, .{ .letter = letter, .row = @intCast(row), .value = start });
                if (read.is_charge or formulas.isFollowing(read.amount)) {
                    if (beside.carried.len == 0) beside.carried.* = try behaviour.places(elaborator.arena, values.len);
                    beside.carried.*[row] = try unlessRefused(behaviour.passiveAt(elaborator, template, letter, place, read, &formula, parallel, from), beside.carried.*[row]);
                    value.* = 1;
                    continue;
                }
                value.* = read.amount;
                if (of_cards.len > 0) of_cards[row] = read.share;
                const heat = (read.celsius - absolute_zero) / (elaborator.settings.temperature - absolute_zero);
                if (read.quiet or heat <= 0) try beside.quiet.append(elaborator.arena, @intCast(row)) else if (read.flicker) |flicker|
                    try beside.flickering.append(elaborator.arena, .{ .row = @intCast(row), .celsius = read.celsius, .parallel = flicker.parallel * parallel, .of = flicker })
                else if (letter == 'r' and heat != 1) try beside.warm.append(elaborator.arena, .{ .row = @intCast(row), .heat = heat });
            } else |err| switch (err) {
                error.Refused => value.* = 1, // it is in the notes, and the next card may have more to say
                error.OutOfMemory => return err,
            };
            const alone = value.*;
            if (are_astray) value.* = try elaborator.astray(value.*, from);
            // One that a sweep moves has its value from there.
            if (Reached.behind(&elaborator.evaluator)) |reached| if (moved_to == null) try reached.toElement(from, @intFromPtr(value), if (letter == 'c') alone * parallel else alone / parallel);
            value.* = if (letter == 'c') value.* * parallel else value.* / parallel;
            if (of_cards.len > 0 and alone != 0) of_cards[row] *= value.* / alone;
        }
        return values;
    }

    /// Whether every element strays by a share of itself (`.mc runs sigma`).
    fn strays(elaborator: *const Elaborator) bool {
        const dice = elaborator.evaluator.dice orelse return false;
        return dice.draw.sigma != 0;
    }

    /// `value`, of the element that is drawn for and read since `from` were noted, by as much as it strays.
    fn astray(elaborator: *Elaborator, value: f64, from: usize) Error!f64 {
        const dice = elaborator.evaluator.dice.?;
        if (Reached.behind(&elaborator.evaluator)) |reached| try reached.toStrayed(from, elaborator.evaluator.frame, value, dice.owner);
        return value * (1 + dice.draw.sigma * dice.normal());
    }


    fn sourcesOf(elaborator: *Elaborator, rows: *const templates.Rows) Error![]const source.Source {
        const made = try elaborator.arena.alloc(source.Source, rows.place.len);
        for (made, rows.value, rows.place) |*into, value, place| {
            const before = elaborator.evaluator.drawFor(.element, names.of(elaborator.outline.files.wordAt(place)));
            defer elaborator.evaluator.giveBack(before);
            const from = elaborator.evaluator.notedCount();
            into.* = .{ .constant = value };
            if (std.math.isNan(value)) {
                var cursor = elaborator.outline.files.behind(place, 3);
                into.* = try unlessRefused(source.read(&elaborator.evaluator, &cursor, elaborator.settings.clock), .{ .constant = 0 });
            }
            const rest = into.constant orelse continue;
            if (elaborator.strays()) into.constant = try elaborator.astray(rest, from);
            // One with a shape stands at rest where that says.
            if (Reached.behind(&elaborator.evaluator)) |reached| if (into.shape == null) try reached.toElement(from, @intFromPtr(into), rest);
        }
        return made;
    }

    /// The card of each different text after the nodes of the elements of `letter`.
    fn devicesOf(elaborator: *Elaborator, template: *const Template, letter: u8, parallel: f64, bound: *bool) Error![]const Placed {
        const rows = template.of(letter);
        const made = try elaborator.arena.alloc(Placed, rows.first.len);
        for (made, rows.first) |*into, row| {
            const place = rows.place[row];
            const before = elaborator.evaluator.drawFor(.element, names.of(elaborator.outline.files.wordAt(place)));
            defer elaborator.evaluator.giveBack(before);
            const read = if (std.mem.findScalar(u8, "begfh", letter) != null) behaviour.elementAt(elaborator, template, letter, place, parallel) else elaborator.deviceAt(template, letter, place, parallel, bound);
            into.* = try unlessRefused(read, .{ .card = 0, .parallel = 1 });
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
                break :short next == null or next.?.key != 0 or (std.ascii.eqlIgnoreCase(cursor.word(), "off") and evaluator.knowsModel(fourth));
            },
            else => nodes < 4,
        };
        if (short) nodes = 3;
        cursor = before;
        if (letter == 'd') {
            cursor = elaborator.outline.files.behind(place, 3);
            nodes = 2;
        }
        if (nodes == 4) _ = cursor.nodeName();
        // An N is what its model is, the way ngspice names the devices it loads; its nodes are those before that name.
        if (letter == 'n') {
            cursor = elaborator.outline.files.behind(place, 1);
            var ahead = cursor;
            // Four where none of them is a model, so that the fifth is named as one that is not there.
            nodes = for (0..templates.references(letter) + 1) |count| {
                if (evaluator.knowsModel(ahead.nodeName())) break @intCast(count);
            } else 4;
            for (0..nodes) |_| _ = cursor.nodeName();
        }
        while (cursor.take(')')) {}
        const named = cursor.nextPlace();
        const name = cursor.name();
        const from = elaborator.evaluator.notedCount();
        // Of the two sizes that choose a bin.
        var size_moves = false;
        var geometry: std.ArrayList(device.Parameter) = .empty;
        var size: [2]?f64 = @splat(null);
        var fingers: f64 = 1;
        var own: ?f64 = null;
        var warmer: f64 = 0;
        var by_finger = elaborator.settings.by_finger;
        const switched = letter == 's' or letter == 'w';
        var placed: Placed = .{ .card = 0, .parallel = 1 };
        if (letter == 'w') placed.sensed = try behaviour.followed(elaborator, template, third, place);
        if (switched) placed.lead = try elaborator.linear(if (letter == 's') 'e' else 'h', 1, 1, place, place);
        // One value alone is the area, right behind the model's name and nowhere else (`inp2q.c`).
        const unnamed: ?Place = if (letter != 'm' and letter != 'n' and std.mem.findScalar(u8, "0123456789.+-{'\"", cursor.peek()) != null) cursor.place() else null;
        if (unnamed != null) try geometry.append(elaborator.arena, .{ .name = "area", .value = try evaluator.value(&cursor) });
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
                return elaborator.refuse(.form, item.place, "a value without its name; an area may go without, right behind the model", .{});
            }
            const at = elaborator.outline.files.at(item.place);
            const written = at.text[at.at..][0..std.mem.findAny(u8, at.text[at.at..at.end], " \t\r\n=").?];
            const key = std.meta.stringToEnum(Size, names.spelled(&item.key)) orelse .other;
            if (key == .ic) {
                if (elaborator.settings.starts) return elaborator.refuse(.unsupported, item.place, "under 'uic' an 'ic' is a capacitor's, a coil's or a line's: give the nodes of this element with .ic", .{});
                if (elaborator.settings.moves) try evaluator.notes.once(&elaborator.outline.files, .ignored, item.place, starts_module.idle_note);
                cursor.skipUnbroken();
                for (1..@as(usize, if (letter == 'm') 3 else if (letter == 'd') 1 else 2)) |_| if (cursor.another()) cursor.skipUnbroken();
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
            const scales: u8 = switch (key) {
                .l, .w, .pd, .ps, .sa, .sb, .sd => 1,
                .ad, .as => 2,
                else => 0,
            };
            evaluator.becomes(.{ .geometry = @intCast(geometry.items.len) }, scales);
            try geometry.append(elaborator.arena, .{ .name = written, .value = if (scales == 0) value else if (scales == 1) value * scale else value * scale * scale });
            size_moves = size_moves or evaluator.moves and (key == .l or key == .w or key == .nf);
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
        if ((letter != 'n' and model.letter != letter) or model.kind == null) return elaborator.refuse(.value, named, "this model is another element's", .{});
        const kind = model.kind.?;
        if (unnamed) |at| if (std.mem.eql(u8, @tagName(kind), "mes")) try evaluator.notes.once(&elaborator.outline.files, .ignored, at, "ngspice 47 forgets the area of a MESFET of level 1 that is written without its name: with 'area=' both have it");
        for (geometry.items) |*given| given.name = models.synonymOf(@tagName(kind), given.name) orelse given.name;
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
        const is_resistor = std.mem.eql(u8, @tagName(kind), "r2_cmc"); // by its own text without a charge
        if (settings.moves and layout.site_count == 0 and !switched and !is_resistor) return elaborator.refuse(.unsupported, named, "{t} has no charges here, so it runs in .op, .dc, .tf and .sens only", .{kind});
        const terminals = layout.terminal_count;
        if (terminals != nodes and !(letter == 'q' and terminals == 4) and !switched and !(models.isWarm(@tagName(kind)) and (nodes + 1 == terminals or letter == 'q'))) return elaborator.refuse(.unsupported, named, "{t} has {d} nodes and this element names {d}", .{ kind, terminals, nodes });
        for (models.idle) |row| if (std.mem.eql(u8, row[0], @tagName(kind))) {
            const asked = for (geometry.items) |given| {
                if (std.ascii.eqlIgnoreCase(given.name, row[1])) break given.value;
            } else model.worth(row[1]) orelse 0;
            if (asked != 0) return elaborator.refuse(.unsupported, place, "'{s}={d}' is not built: the engine's model takes the word and would leave out what it stands for", .{ row[1], asked });
        };
        const together = placed.parallel * parallel;
        if (model.unlikeRelease(geometry.items, together, if (own == null) warmer else 0)) |what| try evaluator.notes.once(&elaborator.outline.files, .ignored, model.place, what);
        const counts = together != 1 and try elaborator.cards.countsItself(elaborator.gpa, model);
        if (counts) try geometry.append(elaborator.arena, .{ .name = "m", .value = together });
        placed.parallel = if (counts) 1 else together;
        if (letter == 'n') placed.nodes = @intCast(nodes);
        placed.card = try elaborator.cards.add(model, geometry.items, place);
        const reached = Reached.behind(evaluator) orelse return placed;
        // Another size may be another bin's.
        if (size_moves and elaborator.outline.scopes.items[found.frame.scope].models.get(name).?.exact != found.row) reached.is_whole = false;
        reached.toCard(from, placed.card, geometry.items);
        return placed;
    }

    /// The card of `parallel` linear controlled sources of `gain`, written at `at` of the element at `place`.
    pub fn linear(elaborator: *Elaborator, letter: u8, gain: f64, parallel: f64, at: Place, place: Place) Error!u32 {
        const name = switch (letter) {
            'e' => "vcvs",
            'g' => "vccs",
            'f' => "cccs",
            else => "ccvs",
        };
        const kind = models.kindOf(name) orelse return elaborator.refuse(.unsupported, place, "this build has no model '{s}' (zig build -Dmodels=... names those it has)", .{name});
        const parameters = try elaborator.arena.dupe(device.Parameter, &.{ .{ .name = "gain", .value = gain }, .{ .name = "m", .value = parallel } });
        return elaborator.cards.add(try elaborator.cards.own(kind, letter, parameters[0..if (parallel == 1) 1 else 2], at), &.{}, place);
    }

    /// Per current source the card that turns its source's volts into amperes.
    fn driversOf(elaborator: *Elaborator, rows: *const templates.Rows, currents: []const source.Source, parallel: f64) Error![]const Placed {
        const made = try elaborator.arena.alloc(Placed, currents.len);
        for (made, currents, rows.place) |*into, current, place| {
            into.* = .{ .card = try unlessRefused(elaborator.linear('g', parallel * current.parallel, 1, place, place), 0), .parallel = 1 };
        }
        return made;
    }

    pub fn refuse(elaborator: *Elaborator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error {
        return elaborator.evaluator.refuse(code, place, format, arguments);
    }

    fn fault(elaborator: *Elaborator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error!void {
        return elaborator.evaluator.notes.fault(&elaborator.outline.files, code, place, format, arguments);
    }
};

/// What resistors, capacitors and coils are more than a value: the rows of those that make no noise and of those of a
/// temperature of their own or of 1/f noise, the cards of those that follow the circuit, a resistor's share (`Variant.shares`), and where one starts.
const Beside = struct { quiet: *std.ArrayList(u32), warm: *std.ArrayList(behaviour.Warm), flickering: *std.ArrayList(behaviour.Flickering), carried: *[]Placed, shares: *[]const f64, starts: *std.ArrayList(Start) };

/// Zero degrees Celsius in kelvin.

/// The most calls inside each other.
const depth_max = 64;

/// The most elements of one unknown letter named.
const faults_max = 3;

/// A body and a hash of the values it was called with.
const Call = struct { scope: u32, hash: u128 };

/// The keys of a transistor's card this reader looks at itself.
const Size = enum { m, l, w, nf, wnflag, temp, dtemp, ic, ad, as, pd, ps, sa, sb, sd, other };
