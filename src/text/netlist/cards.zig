//! The device cards of a circuit: `.model` cards and the sizes of the
//! elements that use them in; one prepared card per different set of values
//! out, however many elements, subcircuits and files it came through. Only a
//! `.model` an element names is read. Preparing a card is a pass of the
//! model's own set-up code and most of what reading a deck costs, so the
//! cards are prepared side by side, each apart from the others.
//! A value goes to the model as the deck gives it: none is moved into range,
//! and one the model refuses is named.
//! Cites: ngspice 47 `spicelib/parser/inpgmod.c` (`INPgetModBin`, `in_range`).
//!
//! Contents:
//! - `pub const Model = struct`: a `.model` evaluated.
//!     - `pub fn worth(model: *const Model, name: []const u8) ?f64`
//!     - `pub fn unlikeRelease(model: *const Model, geometry: []const device.Parameter, together: f64, warmer: f64) ?[]const u8`
//! - `pub const Card = struct`: a model at a size.
//!     - `pub fn whole(card: *const Card, room: *[held_words_max]f64) []const f64`
//! - `pub const Cards = struct`
//!     - `pub fn find(cards: *Cards, evaluator: *Evaluator, name: Key, place: Place, size: ?[2]f64) Error!Found`
//!     - `pub fn choose(cards: *Cards, evaluator: *Evaluator, name: Key, size: ?[2]f64) Error!?Found`
//!     - `pub fn evaluate(cards: *Cards, evaluator: *Evaluator, found: Found) Error!*const Model`
//!     - `pub fn own(cards: *Cards, kind: device.Kind, letter: u8, parameters: []device.Parameter, place: Place) Allocator.Error!*const Model`
//!     - `pub fn add(cards: *Cards, model: *const Model, geometry: []const device.Parameter, place: Place) Allocator.Error!u32`
//!     - `pub fn prepare(cards: *Cards, gpa: Allocator, pool: *exec.Pool, evaluator: *const Evaluator) Error!void`
//!     - `pub fn countsItself(cards: *Cards, gpa: Allocator, model: *const Model) Allocator.Error!bool`
//!     - `pub fn release(cards: *Cards, gpa: Allocator) void`
//! - `pub fn differing(one: []const f64, other: []const f64, room: *[held_words_max]u16) []const u16`: where two cards differ.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const cursors = @import("reader").cursor;
const elsewhere = @import("reader").builtin.elsewhere;
const expression = @import("reader").expression;
const models = @import("models.zig");
const names = @import("reader").names;
const outlines = @import("reader").outline;
const passive = @import("passive.zig");
const Notes = @import("reader").notes.Notes;
const Moved = core.circuit.Moved;
const held_words_max = core.circuit.held_words_max;
const Evaluator = expression.Evaluator;
const Frame = expression.Frame;
const Key = names.Key;
const Place = cursors.Place;
const Error = Notes.Error;
const Reached = @import("reached.zig").Reached;

/// A `.model` card evaluated: its letter, the engine's model for it (null for
/// a resistor's, a capacitor's or a coil's, which the reader computes with), its values
/// in the card's order, its carriers' sign first, and their hash.
pub const Model = struct {
    letter: u8,
    kind: ?device.Kind,
    parameters: []device.Parameter,
    place: Place,
    hash: u128,
    /// Whether some of its values are noted (`reached.zig`), and the model they are noted of where this one has fewer.
    is_moved: bool = false,
    read: ?*const Model = null,

    /// The last value given to `name`, in small letters; null for none.
    pub fn worth(model: *const Model, name: []const u8) ?f64 {
        var at = model.parameters.len;
        while (at > 0) {
            at -= 1;
            if (std.ascii.eqlIgnoreCase(model.parameters[at].name, name)) return model.parameters[at].value;
        }
        return null;
    }

    /// What release 47 of ngspice does with this diode, bipolar, BSIM4 or level-2 transistor and the core does not (docs/DECISIONS.md
    /// M13), as a sentence; null where both agree. `together`: devices side by side; `warmer`: its `dtemp`.
    pub fn unlikeRelease(model: *const Model, geometry: []const device.Parameter, together: f64, warmer: f64) ?[]const u8 {
        const name = @tagName(model.kind.?);
        if (std.mem.eql(u8, name, "mos2")) {
            if ((model.worth("vmax") orelse 0) == 0) return null;
            if ((model.worth("gamma") orelse model.worth("nsub") orelse 0) == 0) return "ngspice 47 gives this transistor NaN or, by a rounding, one of two laws at each gate voltage, for it has vmax and no body effect (gamma, nsub); here its velocity limit always holds";
            if ((model.worth("nfs") orelse 0) != 0) return null;
            return "ngspice 47 lets this transistor conduct under its threshold, for it has vmax and no nfs, and its current then jumps at 0 V between drain and source; not here";
        }
        if (std.mem.eql(u8, name, "bsim4va")) {
            return if (warmer == 0) null else "ngspice reads 'dtemp' of a BSIM4 transistor and leaves it as cold as the rest; here it is as much warmer as it says, as ngspice's manual has it (1.4)";
        }
        // `b3soiddtemp.c` works a size out once, and gives it to the transistor it does it for.
        if (std.mem.eql(u8, name, "b3soidd")) return "ngspice gives the leakage that holds a floating body to the first transistor of each size alone, so that a second equal one draws up to 2% less under its threshold; here equal ones are equal";
        if (std.mem.eql(u8, name, "bsim3")) {
            if ((model.worth("version") orelse 3.3) >= 3.15 or (model.worth("alpha0") orelse 0) <= 0) return null;
            return "ngspice's BSIM3 of version 3.1 takes the ionised current (alpha0) from the source, and its later ones from the drain, which the carriers run into; here it is the drain's at every version";
        }
        const bipolar = std.mem.eql(u8, name, "gummel_poon");
        if (!bipolar and !std.mem.eql(u8, name, "diode")) return null;
        var area: f64 = 1;
        var sides: u32 = 0;
        for (geometry) |parameter| {
            if (std.ascii.eqlIgnoreCase(parameter.name, "area")) area = parameter.value;
            sides += @intFromBool(std.ascii.eqlIgnoreCase(parameter.name, "w") or std.ascii.eqlIgnoreCase(parameter.name, "l"));
        }
        // With both currents of its own given each is multiplied once.
        if (bipolar) return if (area == 1 or (model.worth("ibe") != null and model.worth("ibc") != null)) null else "ngspice 47 multiplies a bipolar's base-collector current by its area twice; " ++ since;
        const by_sides = model.worth("level") == 3;
        if ((model.worth("isr") orelse 0) != 0) return "ngspice 47 holds its recombination current (isr) in reverse at the value of -3 kT/q; " ++ since;
        if ((model.worth("bv") orelse 0) != 0 and area != 1 and !by_sides) return "ngspice 47 leaves the area out of its breakdown current (ibv); " ++ since;
        if (by_sides and sides == 2 and together != 1) return "ngspice 47 counts its 'm' twice beside 'w' and 'l'; " ++ since;
        return null;
    }

    const since = "not here, nor in ngspice's own source since";

    /// The first thing a BSIM4 card of `version` says that ngspice's model of that version takes otherwise than the one of 4.8, which every card has here.
    fn unlikeVersion(model: *const Model, version: f64) ?[]const u8 {
        const told = "ngspice runs a BSIM4 card of this version by that version's equations, which take '{s}' otherwise than those of 4.8 or do not know it; here every card has those of 4.8";
        inline for (models.before_4_8) |row| {
            comptime var names_of = std.mem.tokenizeScalar(u8, row[2], ' ');
            inline while (comptime names_of.next()) |name| if (version < row[0] and @abs(model.worth(name) orelse 0) > row[1]) return std.fmt.comptimePrint(told, .{name});
        }
        // Without TOXE 4.7 has the fringe's capacitance from its default oxide (`b4v7set.c`), and 4.5 the length of the drain's field without EPSROX (`b4v5temp.c`, `litl`).
        if (version < 4.8 and model.worth("toxp") != null and model.worth("toxe") == null) return comptime std.fmt.comptimePrint(told, .{"toxp"});
        if (version < 4.6 and @abs((model.worth("epsrox") orelse 3.9) - 3.9) > 1e-9) return comptime std.fmt.comptimePrint(told, .{"epsrox"});
        return null;
    }
};

/// A model at one size: what the engine prepares, and `words` once it has.
pub const Card = struct {
    model: *const Model,
    geometry: []const device.Parameter,
    /// The first element that asks for it.
    place: Place,
    /// How many elements, or texts of them, ask for it.
    asked: u32 = 1,
    /// Its words where nothing is `moved`, else those of the first card of its model.
    words: []f64 = &.{},
    moved: Moved = .{},
    /// The kernel whose batch may hold it with others' (`device.joins`).
    joins: ?device.Kind = null,
    failure: ?device.CardError = null,

    /// All its words, in `room` where they are held as another's.
    pub fn whole(card: *const Card, room: *[held_words_max]f64) []const f64 {
        return (core.circuit.Part{ .card = card.words, .moved = card.moved, .batch = 0, .first = 0, .count = 0 }).words(room);
    }
};

/// A row of `Outline.models` and the frame whose names its card is read in.
pub const Found = struct { row: u32, frame: *Frame };

/// Every card of one circuit.
pub const Cards = struct {
    arena: Allocator,
    /// Whether the deck asks for a noise: `models.noisy` is read only then.
    noise: bool = false,
    /// The options', for a model that asks its card for them.
    gmin: f64 = 1e-12,
    nominal: f64 = 27,
    rows: std.ArrayList(Card) = .empty,
    /// The prepared words of every row, one card behind the other: `prepare` asks for them, and the circuit takes them.
    words: []f64 = &.{},
    /// Whether some of them may be held by another (`Card.moved`).
    holds: bool = false,
    ranked: std.AutoHashMapUnmanaged(u128, u32) = .empty,
    evaluated: std.AutoHashMapUnmanaged(Found, *const Model) = .empty,
    /// By the first bin of a name, the limits of all of them, where they are plain numbers.
    limits: std.AutoHashMapUnmanaged(u32, []const Limits) = .empty,
    /// Whether a model has a parameter of a name: asked once a model that refused one.
    known: std.AutoHashMapUnmanaged(struct { device.Kind, Key }, bool) = .empty,
    /// Per model that was refused a parameter, the model without it.
    trimmed: std.AutoHashMapUnmanaged(*const Model, *const Model) = .empty,

    /// The model `name` means to an element of `size` (its length and width in
    /// metres) in the evaluator's frame: the one of that name, else of its
    /// bins the one that holds the size, and on an edge the one that begins there (`beginsLater`). `place` is where it is named.
    pub fn find(cards: *Cards, evaluator: *Evaluator, name: Key, place: Place, size: ?[2]f64) Error!Found {
        if (try cards.choose(evaluator, name, size)) |found| return found;
        if (!evaluator.knowsModel(name)) return evaluator.refuse(.unknown, place, "no .model is called this", .{});
        const wanted = size orelse return evaluator.refuse(.unknown, place, "this model has bins, and the element no length and width to choose one", .{});
        return evaluator.refuse(.unknown, place, "no bin of this model holds a length of {e} and a width of {e}", .{ wanted[0], wanted[1] });
    }

    /// As `find`, and null where there is none.
    pub fn choose(cards: *Cards, evaluator: *Evaluator, name: Key, size: ?[2]f64) Error!?Found {
        const outline = evaluator.outline;
        var at: ?*Frame = evaluator.frame;
        while (at) |frame| : (at = frame.up) {
            if (frame.scope == outlines.none) continue;
            const bins = outline.scopes.items[frame.scope].models.get(name) orelse continue;
            if (bins.exact != outlines.none) return .{ .row = bins.exact, .frame = frame };
            const wanted = size orelse return null;
            var held: ?Found = null;
            var best: Limits = undefined;
            var row = bins.first;
            for (try cards.limitsOf(evaluator, bins.first, frame)) |limits| {
                defer row = outline.models.items[row].next;
                if (!within(wanted[0], limits.length) or !within(wanted[1], limits.width)) continue;
                if (held != null and !beginsLater(limits, best)) continue;
                held, best = .{ .{ .row = row, .frame = frame }, limits };
            }
            return held;
        }
        return null;
    }

    /// The card of `found` read in its frame, once.
    pub fn evaluate(cards: *Cards, evaluator: *Evaluator, found: Found) Error!*const Model {
        if (cards.evaluated.get(found)) |known| return known;
        const outline = evaluator.outline;
        const caller = evaluator.enter(found.frame);
        defer evaluator.leave(caller);
        const before = evaluator.drawFor(.model, outline.models.items[found.row].name);
        defer evaluator.giveBack(before);
        var cursor = outline.files.at(outline.models.items[found.row].place);
        const card = cursor.nextPlace();
        const word = cursor.word();
        const kind = models.typeOf(word) orelse return evaluator.refuse(.unsupported, card, "'{s}' is no type of a model this reader knows{s}", .{ word, elsewhere(word) });

        var list: std.ArrayList(device.Parameter) = .empty;
        try list.append(cards.arena, .{ .name = "type", .value = kind.polarity orelse 1 });
        var level: f64 = 1;
        // ngspice's own where a card names none.
        var version: f64 = 4.8;
        var released = false;
        const from = evaluator.notedCount();
        while (true) {
            const item = cursor.item() orelse break;
            if (item.key == 0) {
                const flag = cursor.word();
                // ngspice's word for the sign of a power transistor's carriers.
                if (std.ascii.startsWithIgnoreCase(word, "vdmos")) if (std.ascii.eqlIgnoreCase(flag, "pchan") or std.ascii.eqlIgnoreCase(flag, "nchan")) {
                    list.items[0].value = if (std.ascii.toLower(flag[0]) == 'p') -1 else 1;
                    continue;
                };
                if (kind.letter == 'o' and models.manners.has(names.spelled(&names.of(flag)))) continue;
                if (flag.len == 0 or !std.ascii.isAlphabetic(flag[0])) return evaluator.refuse(.form, item.place, "a value without a name", .{});
                return evaluator.refuse(.unsupported, item.place, "'{s}' in a .model is not read", .{flag});
            }
            // Which release of ngspice's own code to run: BSIM3's card asks, and `inUnits`. `3.2.4` is 3.24.
            if (item.key == comptime names.of("version")) {
                var at = cursor.at;
                version = @import("reader").number.read(cursor.text, &at) orelse version;
                if (cursor.text[at] == '.' and std.ascii.isDigit(cursor.text[at + 1])) version += @as(f64, @floatFromInt(cursor.text[at + 1] - '0')) / 100;
                released = true;
                cursor.skipUnbroken();
                continue;
            }
            const value = try evaluator.value(&cursor);
            if (item.key == comptime names.of("level")) level = value;
            // Cut here, not read as a word: 0.3% of reading a deck of cards.
            const spelled = outline.files.at(item.place);
            const end = std.mem.findAnyPos(u8, spelled.text[0..spelled.end], spelled.at, " \t\r\n=").?;
            try list.append(cards.arena, .{ .name = spelled.text[spelled.at..end], .value = value });
            evaluator.becomes(.{ .parameter = spelled.text[spelled.at..end] }, 0);
        }
        const made = try cards.arena.create(Model);
        made.* = .{ .letter = kind.letter, .kind = null, .parameters = list.items, .place = card, .hash = 0 };
        const is_ours = std.mem.findScalar(u8, "rcluoy", kind.letter) != null;
        if (!is_ours) {
            const name = kind.name orelse models.nameOf(kind.letter, level) orelse return evaluator.refuse(.unsupported, card, "no model of type {s} has level {d}", .{ word, level });
            made.kind = models.kindOf(name) orelse return evaluator.refuse(.unsupported, card, "this build has no model '{s}' (zig build -Dmodels=... names those it has)", .{name});
            // ngspice's HICUM is 2.4: a card of a release under 2.3, or that names none, has its delay whatever its FLNQS says (hicum2setup.c:477).
            if (kind.name == null and std.mem.eql(u8, name, "hicumL2_va") and (made.worth("flcomp") orelse 0) < 2.3) {
                try list.append(cards.arena, .{ .name = "flnqs", .value = 1 });
                // Silent, it would be of the engine's own release, 3.1, by which HJEI does nothing: it is of the oldest the engine has.
                if (made.worth("flcomp") == null) try list.append(cards.arena, .{ .name = "flcomp", .value = 0 });
                made.parameters = list.items;
                try evaluator.notes.once(&outline.files, .ignored, card, "a HICUM card that names no release, or one before 2.3, runs in ngspice by the equations of before 2.3, which the engine has not: write 'flcomp=2.4', and both run the same");
            }
            // Of a card by its level alone: a module's own name means the engine's text.
            if (kind.name == null) for (models.of_release) |row| {
                const is_meant = switch (row.of) {
                    .every => true,
                    .enhancement => (made.worth("codep") orelse 0) == 0,
                    .holes => list.items[0].value < 0,
                };
                if (!is_meant or !std.mem.eql(u8, name, row.model) or made.worth(row.name) != null) continue;
                try list.append(cards.arena, .{ .name = row.name, .value = row.value });
                made.parameters = list.items;
            };
            // ngspice's own HiSIM2 has the option's `gmin` across its junctions; the engine's asks its card for it.
            if (kind.name == null and std.mem.eql(u8, name, "hisim2_va") and made.worth("gmin") == null) {
                try list.append(cards.arena, .{ .name = "gmin", .value = cards.gmin });
                made.parameters = list.items;
            }
            if (kind.name == null and cards.nominal != 27 and passive.isIn(&models.nominal, name) and made.worth("tnom") == null and made.worth("tref") == null) {
                try list.append(cards.arena, .{ .name = "tnom", .value = cards.nominal });
                made.parameters = list.items;
            }
            // A type that says no sign leaves it to the model.
            const sign = if (kind.polarity != null or list.items[0].value < 0) models.polarityOf(name) else null;
            if (sign) |parameter| list.items[0].name = parameter else if (list.items[0].value > 0) made.parameters = list.items[1..] else return evaluator.refuse(.unsupported, card, "'{s}' has no {s}", .{ name, word });
            // Its LEVEL chose the model; these two read it themselves.
            if (!passive.isIn(&.{ "diode", "mesa" }, name)) made.parameters = dropped(made.parameters, "level");
            if (!models.isShaped(name) and made.worth("m") != null) {
                try evaluator.notes.warn(&outline.files, .ignored, card, "'m' on a .model is left out, as ngspice does: devices side by side are an element's to count", .{});
                made.parameters = dropped(made.parameters, "m");
            }
            for (made.parameters) |*parameter| parameter.name = models.synonymOf(name, parameter.name) orelse parameter.name;
            for (models.unread) |row| if (std.mem.eql(u8, row[0], name) and made.worth(row[1]) != null) {
                try evaluator.notes.warn(&outline.files, .ignored, card, "'{s}' of this .model is left out, as ngspice does{s}", .{ row[1], row[2] });
                made.parameters = dropped(made.parameters, row[1]);
            };
            if (!cards.noise) for (models.noisy) |row| {
                if (std.mem.eql(u8, row[0], name)) made.parameters = dropped(made.parameters, row[1]);
            };
            if (version < 4.6 and std.mem.eql(u8, name, "bsim4va")) try cards.asBefore46(made);
            models.inUnits(name, version, made.parameters);
            if (std.mem.eql(u8, name, "bsim4va")) if (made.unlikeVersion(version)) |what| try evaluator.notes.once(&outline.files, .ignored, card, what);
            // Its share of the channel's tunnelling is then below zero and huge where the gate is near the threshold (docs/DECISIONS.md M13, ST17).
            if (std.mem.eql(u8, name, "bsim4va") and (made.worth("igcmod") orelse 0) != 0 and made.worth("pigcd") == null) try evaluator.notes.once(&outline.files, .unsettled, card, "a BSIM4 card whose gate leaks (igcmod) and that gives no 'pigcd' has it from a formula of BSIM4's that fails near the threshold: microamperes to amperes then run from gate to drain, in ngspice too, and a gate may stand at more than one voltage; published cards give 'pigcd=1'");
            if (released and std.mem.eql(u8, name, "bsim3")) made.parameters = try ofRelease(cards, evaluator, &outline.files, card, made.parameters, version);
        } else made.parameters = try passive.heard(evaluator, kind.letter, made.parameters, card);
        if (Reached.behind(evaluator)) |reached| if (made.kind != null) try reached.toModel(from, made, version);
        made.hash = hashOf(if (made.kind) |engine| @backingInt(engine) else 0, made.parameters);
        // A model that moves is no other of the same values: its first entry is its own.
        if (made.is_moved) made.hash ^= from + 1;
        try cards.evaluated.put(cards.arena, found, made);
        return made;
    }

    /// A model no `.model` of the deck gives, for the element at `place`. `parameters` must outlive the cards.
    pub fn own(cards: *Cards, kind: device.Kind, letter: u8, parameters: []device.Parameter, place: Place) Allocator.Error!*const Model {
        const made = try cards.arena.create(Model);
        made.* = .{ .letter = letter, .kind = kind, .parameters = parameters, .place = place, .hash = hashOf(@backingInt(kind), parameters) };
        return made;
    }

    /// The row of the card of `model` with `geometry`, a new one or an equal
    /// one an element asked for before. `geometry` must outlive the cards.
    pub fn add(cards: *Cards, model: *const Model, geometry: []const device.Parameter, place: Place) Allocator.Error!u32 {
        const entry = try cards.ranked.getOrPut(cards.arena, model.hash ^ hashOf(1, geometry));
        if (!entry.found_existing) {
            entry.value_ptr.* = @intCast(cards.rows.items.len);
            try cards.rows.append(cards.arena, .{ .model = model, .geometry = geometry, .place = place });
        } else cards.rows.items[entry.value_ptr.*].asked += 1;
        return entry.value_ptr.*;
    }

    /// Prepares every card, side by side, each in the room of its worker, and
    /// keeps what a circuit holds of it in `words`, asked of `gpa`: of a deck of
    /// many the first of each model, and of the others what they have otherwise. A
    /// parameter of a `.model` that its model does not have is left out with a
    /// warning; one of an element is refused.
    pub fn prepare(cards: *Cards, gpa: Allocator, pool: *exec.Pool, evaluator: *const Evaluator) Error!void {
        const files = &evaluator.outline.files;
        var room: usize = 0;
        var total: usize = 0;
        for (cards.rows.items) |card| {
            const needed = device.cardWords(card.model.kind.?);
            room = @max(room, needed);
            total += needed;
        }
        // The most they take: what is not written is never touched.
        cards.words = try gpa.alloc(f64, total);
        const rooms = try gpa.alignedAlloc(f64, .@"64", std.mem.alignForward(usize, room, 8) * pool.workerCount());
        defer gpa.free(rooms);
        cards.holds = cards.rows.items.len > whole_max;
        var task: Task = .{ .rows = cards.rows.items, .words = cards.words, .rooms = rooms, .workers = pool.workerCount(), .holds = cards.holds };
        // Once as they are; what a model does not know is then taken out, and those cards prepared again.
        for (0..2) |attempt| {
            // The parameters of a model with several sizes are looked up once.
            for (cards.rows.items, 0..) |*card, row| if (card.words.len == 0) {
                const entry = try task.begun.getOrPut(cards.arena, card.model);
                if (!entry.found_existing) entry.value_ptr.* = .{ .first = @intCast(row) } else if (entry.value_ptr.words == null) {
                    const words = try cards.arena.alloc(f64, device.cardWords(card.model.kind.?));
                    entry.value_ptr.words = if (device.begin(card.model.kind.?, words, card.model.parameters)) words else |err| err;
                }
            };
            if (task.holds) pool.run(@intCast(cards.rows.items.len), &task, Task.prepareFirst);
            pool.run(@intCast(cards.rows.items.len), &task, Task.prepare);
            var again = false;
            for (cards.rows.items) |*card| {
                const failure = card.failure orelse continue;
                if (failure == error.UnknownParameter and attempt == 0) {
                    const kind = card.model.kind.?;
                    for (card.geometry) |given| {
                        if (!try cards.has(gpa, kind, given.name)) try evaluator.notes.fault(files, .value, card.place, "'{s}' is no parameter of {t}", .{ given.name, kind });
                    }
                    card.model = try cards.trim(gpa, card.model, evaluator);
                    again = true;
                } else try evaluator.notes.fault(files, .card, card.place, "{t} refuses this element's card: {t}, {s}", .{ card.model.kind.?, failure, try cards.culprit(gpa, card, failure) });
            }
            try evaluator.notes.settled();
            if (!again) return;
        }
    }

    /// Frees what `prepare` asked of `gpa`, but where a circuit has taken it.
    pub fn release(cards: *Cards, gpa: Allocator) void {
        gpa.free(cards.words);
        cards.words = &.{};
    }

    /// Whether devices side by side are a parameter of this model's card: its
    /// `gmin` is then one, as ngspice's is, however many devices there are.
    pub fn countsItself(cards: *Cards, gpa: Allocator, model: *const Model) Allocator.Error!bool {
        // On a power MOS card `m` is its diode's grading (`mj` here); the model's own `m` still counts.
        const name = @tagName(model.kind.?);
        return (std.mem.eql(u8, name, "vdmos") or !models.isShaped(name)) and try cards.has(gpa, model.kind.?, "m");
    }

    // ---- private ----

    /// The limits of each bin from `first` on, in the order of the cards.
    fn limitsOf(cards: *Cards, evaluator: *Evaluator, first: u32, frame: *Frame) Error![]const Limits {
        if (cards.limits.get(first)) |known| return known;
        const outline = evaluator.outline;
        const caller = evaluator.enter(frame);
        defer evaluator.leave(caller);
        var list: std.ArrayList(Limits) = .empty;
        var plain = true;
        var row = first;
        while (row != outlines.none) : (row = outline.models.items[row].next) {
            var cursor = outline.files.at(outline.models.items[row].place);
            _ = cursor.word();
            var limits: Limits = .{ .length = .{ 0, 0 }, .width = .{ 0, 0 } };
            var left: u8 = 4;
            while (left > 0) {
                const item = cursor.item() orelse break;
                const into = switch (item.key) {
                    names.of("lmin") => &limits.length[0],
                    names.of("lmax") => &limits.length[1],
                    names.of("wmin") => &limits.width[0],
                    names.of("wmax") => &limits.width[1],
                    else => {
                        cursor.skipValue();
                        continue;
                    },
                };
                plain = plain and cursor.plainNumber() != null;
                into.* = try evaluator.value(&cursor);
                left -= 1;
            }
            // A bin without its four limits is none, and holds nothing.
            if (left > 0) limits = .{ .length = @splat(std.math.nan(f64)), .width = @splat(std.math.nan(f64)) };
            try list.append(cards.arena, limits);
        }
        if (plain) try cards.limits.put(cards.arena, first, list.items);
        return list.items;
    }

    /// Gives a BSIM4 card under 4.6 what ngspice's model of 4.5, which runs them all, takes where the card is silent: `ud` of 1e14 for
    /// none (`b4v5set.c`; of 763 defaults the one that differs and acts alone). It has mobility 0 for the forms past 2, and in form 2
    /// divides by the oxide twice before `ud` counts, so that it does nothing there (`b4v5ld.c`).
    fn asBefore46(cards: *Cards, made: *Model) Allocator.Error!void {
        const form = made.worth("mobmod") orelse 0;
        if (form > 2) made.parameters = dropped(made.parameters, "mobmod");
        if (form == 2) {
            made.parameters = dropped(made.parameters, "ud");
        } else if (made.worth("ud") == null) {
            made.parameters = try std.mem.concat(cards.arena, device.Parameter, &.{ made.parameters, &.{.{ .name = "ud", .value = 1e14 }} });
        }
    }

    /// Whether the model `kind` has a parameter `name`.
    fn has(cards: *Cards, gpa: Allocator, kind: device.Kind, name: []const u8) Allocator.Error!bool {
        const entry = try cards.known.getOrPut(cards.arena, .{ kind, names.of(name) });
        if (!entry.found_existing) {
            const words = device.prepare(gpa, kind, &.{.{ .name = name, .value = 1 }}, &.{}) catch |err| {
                if (err == error.OutOfMemory) return error.OutOfMemory;
                entry.value_ptr.* = err != error.UnknownParameter;
                return entry.value_ptr.*;
            };
            gpa.free(words);
            entry.value_ptr.* = true;
        }
        return entry.value_ptr.*;
    }

    /// `model` without the parameters its engine model does not have, which are named in one sentence, said once of all models with
    /// the same: nMOS and pMOS of a kit have their limits of safe operation in common.
    fn trim(cards: *Cards, gpa: Allocator, model: *const Model, evaluator: *const Evaluator) Error!*const Model {
        const entry = try cards.trimmed.getOrPut(cards.arena, model);
        if (entry.found_existing) return entry.value_ptr.*;
        const made = try cards.arena.create(Model);
        made.* = model.*;
        made.read = model;
        entry.value_ptr.* = made;
        var kept: std.ArrayList(device.Parameter) = .empty;
        var unknown: std.ArrayList(u8) = .empty;
        var count: usize = 0;
        for (model.parameters) |parameter| {
            if (try cards.has(gpa, model.kind.?, parameter.name)) {
                try kept.append(cards.arena, parameter);
            } else if (parameter.value != 0 and (models.isMissing(@tagName(model.kind.?), parameter.name) or try cards.isBinning(gpa, model.kind.?, parameter.name))) {
                return evaluator.refuse(.unsupported, model.place, "{t} has no '{s}' here, which ngspice's model has: its answer would be another's", .{ model.kind.?, parameter.name });
            } else if (passive.isIn(&models.carriers, parameter.name)) {
                return evaluator.refuse(.unsupported, model.place, "'{s}' says which carriers {t} has, and left out it would be the other transistor: say it by the type, nmos or pmos, npn or pnp", .{ parameter.name, model.kind.? });
            } else if (!passive.isIn(&.{ "lmin", "lmax", "wmin", "wmax" }, parameter.name)) {
                count += 1;
                if (count <= named_max) try unknown.print(cards.arena, "{s}'{s}'", .{ if (count == 1) "" else ", ", parameter.name });
            }
        }
        if (count > named_max) try unknown.print(cards.arena, " and {d} more", .{count - named_max});
        if (count > 0) try evaluator.notes.once(&evaluator.outline.files, .ignored, model.place, try cards.arena.print("{t} has no parameter{s} {s}: left out", .{ model.kind.?, if (count == 1) "" else "s", unknown.items }));
        made.parameters = kept.items;
        return made;
    }

    /// Whether `name` is how a parameter the model does have changes with
    /// length, width or both, `lvth0` of `vth0`: a limit of a bin is none.
    fn isBinning(cards: *Cards, gpa: Allocator, kind: device.Kind, name: []const u8) Allocator.Error!bool {
        return name.len > 1 and std.mem.findScalar(u8, "lwp", std.ascii.toLower(name[0])) != null and try cards.has(gpa, kind, name[1..]);
    }

    /// The parameter that alone draws `failure` from the card's model, as `name=value`; else what is known.
    fn culprit(cards: *Cards, gpa: Allocator, card: *const Card, failure: anyerror) Allocator.Error![]const u8 {
        for ([_][]const device.Parameter{ card.geometry, card.model.parameters }) |list| for (list) |parameter| {
            const words = device.prepare(gpa, card.model.kind.?, &.{parameter}, &.{}) catch |err| {
                if (err == error.OutOfMemory) return error.OutOfMemory;
                if (err == failure) return cards.arena.print("{s}={e}", .{ parameter.name, parameter.value });
                continue;
            };
            gpa.free(words);
        };
        return "no parameter alone, but all together";
    }
};

/// The lengths and widths of one bin, least and most, in metres.
const Limits = struct { length: [2]f64, width: [2]f64 };

/// The most unknown parameters of a model that are named: any of them may be the one mistyped.
const named_max = 20;

/// The cards of a deck being prepared.
const Task = struct {
    rows: []Card,
    begun: std.AutoHashMapUnmanaged(*const Model, Begun) = .empty,
    /// Where the cards go, and how much of it is taken: which card lies first hangs on the workers, and nothing hangs on that.
    words: []f64,
    taken: std.atomic.Value(usize) = .init(0),
    /// A card's room a worker.
    rooms: []f64,
    workers: u32,
    /// Whether the cards of one model are held by the first of them.
    holds: bool,

    /// Of a model with cards to prepare the first of them and, where there are several, its words before a size is set, or why it has none.
    const Begun = struct { first: u32, words: ?device.CardError![]f64 = null };

    fn prepareFirst(task: *Task, row: u32, worker: u32) void {
        const card = &task.rows[row];
        if (card.words.len == 0 and task.begun.get(card.model).?.first == row) task.prepare(row, worker);
    }

    fn prepare(task: *Task, row: u32, worker: u32) void {
        const card = &task.rows[row];
        if (card.words.len != 0) return;
        card.failure = null;
        task.prepared(card, row, worker) catch |err| {
            card.failure = err;
        };
    }

    fn prepared(task: *Task, card: *Card, row: u32, worker: u32) device.CardError!void {
        const kind = card.model.kind.?;
        const room = task.rooms[task.rooms.len / task.workers * worker ..][0..device.cardWords(kind)];
        const begun = task.begun.get(card.model).?;
        if (begun.words) |words| @memcpy(room, try words) else try device.begin(kind, room, card.model.parameters);
        const made = try device.finish(kind, room, card.geometry);
        card.joins = device.joins(kind, made);
        // The first of the model stands since `prepareFirst`, unless it was refused.
        const first: []f64 = if (task.holds) task.rows[begun.first].words else &.{};
        const may_hold = row != begun.first and first.len == made.len and made.len <= held_words_max;
        if (may_hold) if (card.joins != null and task.hold(card, first, made)) return;
        const kept = task.words[task.taken.fetchAdd(made.len, .monotonic)..][0..made.len];
        @memcpy(kept, made);
        card.words = kept;
    }

    /// Keeps of `made` the words where `first` has others, and behind them their places, four to a word: a quarter more, so worth it up to half of
    /// the card. False, and nothing kept, past that. Apart, for its room of places on the stack is for decks of many cards.
    noinline fn hold(task: *Task, card: *Card, first: []f64, made: []const f64) bool {
        var room: [held_words_max]u16 = undefined;
        const which = differing(first, made, &room);
        if (which.len >= made.len / 2) return false;
        const taken = which.len + @divCeil(which.len, 4);
        const kept = task.words[task.taken.fetchAdd(taken, .monotonic)..][0..taken];
        for (kept[0..which.len], which) |*word, at| word.* = made[at];
        const places = @as([*]u16, @ptrCast(kept[which.len..].ptr))[0..which.len];
        @memcpy(places, which);
        card.words = first;
        card.moved = .{ .which = places, .words = kept[0..which.len] };
        return true;
    }
};

/// Up to so many cards a deck's are kept whole, 12 MB of BSIM4's: to find what each has otherwise costs 5,000 instructions a card, 1.6% of
/// reading 300 sizes.
const whole_max = 1000;

/// Where the bits of two cards differ, ascending, in `room`. Eight words at a time: a card has some hundred such of 1,500.
pub fn differing(one: []const f64, other: []const f64, room: *[held_words_max]u16) []const u16 {
    assert(one.len == other.len and one.len <= held_words_max);
    const Words = @Vector(8, u64);
    var count: usize = 0;
    var at: usize = 0;
    while (at + 8 <= one.len) : (at += 8) {
        var bits: u8 = @bitCast(@as(Words, @bitCast(one[at..][0..8].*)) != @as(Words, @bitCast(other[at..][0..8].*)));
        while (bits != 0) : (bits &= bits - 1) {
            room[count] = @intCast(at + @ctz(bits));
            count += 1;
        }
    }
    while (at < one.len) : (at += 1) if (@as(u64, @bitCast(one[at])) != @as(u64, @bitCast(other[at]))) {
        room[count] = @intCast(at);
        count += 1;
    };
    return room[0..count];
}

// ---- private ----

/// ngspice's `in_range`, its nanometre of play at both ends.
fn within(value: f64, limits: [2]f64) bool {
    return @abs(value - limits[0]) < 1e-9 or @abs(value - limits[1]) < 1e-9 or (limits[0] < value and value < limits[1]);
}

/// Whether of two bins that both hold a size `one` begins later: `min <= size < max`, HSPICE's rule. ngspice 47 has it for the
/// models inside a subcircuit in its HSPICE mode, which SkyWater's kit asks for (`subckt.c`), and takes the later card else (`inpgmod.c`).
fn beginsLater(one: Limits, other: Limits) bool {
    const longer = one.length[0] - other.length[0];
    return if (@abs(longer) < 1e-9) one.width[0] >= other.width[0] - 1e-9 else longer > 0;
}

/// `parameters`, in place, without those called `name`.
fn dropped(parameters: []device.Parameter, name: []const u8) []device.Parameter {
    var kept: usize = 0;
    for (parameters) |parameter| {
        parameters[kept] = parameter;
        kept += @intFromBool(!std.ascii.eqlIgnoreCase(parameter.name, name));
    }
    return parameters[0..kept];
}

/// The card of a BSIM3 with its `version` in it, and at 3.1 without what ngspice's of that release does not know.
fn ofRelease(cards: *Cards, evaluator: *Evaluator, files: anytype, card: Place, parameters: []device.Parameter, version: f64) Error![]device.Parameter {
    var kept = parameters;
    // `b3v1ld.c` has no such model, and gives the channel no charge at all.
    if (version < 3.15) for (parameters) |parameter| if (std.ascii.eqlIgnoreCase(parameter.name, "capmod") and parameter.value > 2) return evaluator.refuse(.unsupported, card, "BSIM3 of version 3.1 has 'capmod' 0 to 2", .{});
    var names_of = std.mem.tokenizeScalar(u8, models.since_3_2, ' ');
    if (version < 3.15) while (names_of.next()) |name| {
        const before = kept.len;
        kept = dropped(kept, name);
        if (kept.len != before) try evaluator.notes.warn(files, .ignored, card, "'{s}' of this .model is left out, as ngspice does at version 3.1", .{name});
    };
    return std.mem.concat(cards.arena, device.Parameter, &.{ kept, &.{.{ .name = "version", .value = version }} });
}

/// A hash of the names and bits of `parameters`, in their order.
fn hashOf(seed: u64, parameters: []const device.Parameter) u128 {
    var halves = [2]std.hash.Wyhash{ .init(seed), .init(~seed) };
    for (parameters) |parameter| {
        const row = [3]u64{ @bitCast(parameter.value), @truncate(names.of(parameter.name)), @truncate(names.of(parameter.name) >> 64) };
        for (&halves) |*half| half.update(std.mem.asBytes(&row));
    }
    return @as(u128, halves[0].final()) << 64 | halves[1].final();
}
