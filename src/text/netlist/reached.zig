//! The values of a deck that a draw or a step reaches: noted while a circuit is elaborated, each with where it is written,
//! what it is drawn for and what becomes of it; for another run of the deck those values alone worked out anew, and the
//! circuit with the cards that they change. An expression is read by the same evaluator, in a copy of the same frames, for
//! the same owner, so its numbers are those of a circuit read whole. What nobody says the use of (`noted.Into.none`), and a value
//! with which a card has another shape, have the run read its deck whole instead: nothing is guessed.
//! Cites: docs/DECISIONS.md KR16.
//!
//! Contents:
//! - `pub const Reached = struct`
//!     - `pub fn behind(evaluator: *const Evaluator) ?*Reached`
//!     - `pub fn toCard(reached: *Reached, from: usize, card: u32, geometry: []const device.Parameter) void`
//!     - `pub fn toElement(reached: *Reached, from: usize, at: usize, amount: f64) Allocator.Error!void`
//!     - `pub fn toStrayed(reached: *Reached, from: usize, frame: *Frame, value: f64, stray: Stray) Allocator.Error!void`
//!     - `pub fn addTo(reached: *Reached, entry: *Entry, stray: Stray) Allocator.Error!void`
//!     - `pub fn toSpot(reached: *Reached, at: *const anyopaque, table: Table, rows: usize) Allocator.Error!void`
//!     - `pub fn toCall(reached: *Reached, evaluator: *Evaluator, variant: *const Variant, frame: *Frame, place: Place) Notes.Error!void`
//!     - `pub fn toModel(reached: *Reached, from: usize, model: *Model, version: f64) Allocator.Error!void`
//!     - `pub fn settle(reached: *Reached, elaborator: *const Elaborator, circuit: *const Circuit, part_of: []const u32) Allocator.Error!void`
//!     - `pub fn isUnder(reached: *const Reached, settings: Settings) bool`
//!     - `pub fn builtOf(reached: *const Reached, arena: Allocator, evaluator: *Evaluator, built: *const Built) Notes.Error!?Built`
//! - `pub const Computed = struct`: an element whose card is read again.
//! - `pub fn toFormula(elaborator: *Elaborator, from: usize, computed: Computed) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const Circuit = core.circuit.Circuit;
const none = @import("reader").outline.none;
const Card = @import("cards.zig").Card;
const Model = @import("cards.zig").Model;
const Exchange = @import("exchange.zig").Exchange;
const Hoard = @import("exchange.zig").Hoard;
const Like = @import("exchange.zig").Like;
const Built = @import("place.zig").Built;
const Key = @import("reader").names.Key;
const Source = @import("source.zig").Source;
const ohms_min = @import("passive.zig").ohms_min;
const Elaborator = @import("elaborate.zig").Elaborator;
const Placed = @import("elaborate.zig").Placed;
const Template = @import("reader").template.Template;
const Variant = @import("elaborate.zig").Variant;
const behaviour = @import("behaviour.zig");
const templates = @import("reader").template;
const models = @import("models.zig");
const Evaluator = @import("reader").expression.Evaluator;
const Settings = @import("elaborate.zig").Settings;
const Frame = @import("reader").expression.Frame;
const Entry = @import("reader").noted.Entry;
const Noted = @import("reader").noted.Noted;
const Notes = @import("reader").notes.Notes;
const Stray = @import("reader").dice.Stray;
const Place = @import("reader").cursor.Place;

/// An element that a card of its own computes, a source of a gain or one that follows the circuit by formula: what reads it again.
pub const Computed = struct { letter: u8, place: Place, template: *const Template, parallel: f64, placed: Placed };

/// What the elaboration of one circuit noted, and where its cards are. The arena of its list holds the elaborator's own tables too: the frames, the names.
pub const Reached = struct {
    noted: Noted,
    /// What the options of the deck said.
    settings: Settings = .{},
    /// Whether every value noted has its use, and no other way was found in which one moves the circuit.
    is_whole: bool = true,
    /// Per card that changes its part, which of `sets` are its own and by which card it is told; those of one such card stand together.
    changed: []const Changed = &.{},
    sets: []const Set = &.{},
    hoard: ?Hoard = null,
    /// Which entries are the values of one parameter of one card or of one formula, and which parameters those of one body, for two
    /// elements or calls whose values were equal: where a run parts them it has other cards.
    twins: std.ArrayList([2]u32) = .empty,
    alike: std.ArrayList(Alike) = .empty,
    formulas: std.ArrayList(Computed) = .empty,
    /// Per formula the part of its card (`Circuit.parts`), once the circuit stands, and by which card it is told; and the elaborator that read it all.
    parts: []const u32 = &.{},
    likes: []const Like = &.{},
    elaborator: ?Elaborator = null,
    /// The entry of each element, and where the elements stand in the circuit.
    elements: std.AutoHashMapUnmanaged(usize, u32) = .empty,
    spots: std.ArrayList(Spot) = .empty,
    /// Whether a run reads the text of a value: then it has frames of its own, in which a name is worth what it is there.
    reads_text: bool = true,
    /// The `.model` cards that move.
    units: std.ArrayList(Units) = .empty,

    const Changed = struct {
        part: u32,
        first: u32,
        count: u32,
        like: Like,
        /// What all cards have in common that differ in these values alone.
        family: u64,

        /// By the card that tells them, then in the order of the parts.
        fn before(_: void, one: Changed, other: Changed) bool {
            const a, const b = .{ @intFromPtr(one.like.card.ptr), @intFromPtr(other.like.card.ptr) };
            return if (a != b) a < b else one.part < other.part;
        }
    };
    /// `value` is that of the noted circuit, as its card has it.
    const Set = struct { entry: u32, name: []const u8, value: f64 };
    const Alike = struct { name: Key, one: u32, other: u32 };
    const Spot = struct { entry: u32, row: u32, table: Table };
    const Units = struct { kind: device.Kind, version: f64, first: u32, end: u32 };
    /// The tables of a circuit that hold elements of one value.
    pub const Table = enum { resistors, grounded, coupling, sources, coils };

    /// Whose list `evaluator` notes in; null where nobody asks. Every such list is one of a `Reached`.
    pub fn behind(evaluator: *const Evaluator) ?*Reached {
        return if (evaluator.reached) |noted| @fieldParentPtr("noted", noted) else null;
    }

    /// The entries from `from` on that are values of the geometry of a device: they are of `card`, which another of the same values
    /// may have too.
    pub fn toCard(reached: *Reached, from: usize, card: u32, geometry: []const device.Parameter) void {
        for (reached.noted.entries.items[from..]) |*entry| switch (entry.into) {
            .geometry => |which| entry.into = .{ .card = .{ .card = card, .name = geometry[which].name } },
            else => {},
        };
    }

    /// The entry from `from` on that is the value of the element which the elaborator keeps at `at`, where it is `amount` now.
    pub fn toElement(reached: *Reached, from: usize, at: usize, amount: f64) Allocator.Error!void {
        var found: ?u32 = null;
        for (reached.noted.entries.items[from..], from..) |entry, row| if (entry.into == .value) {
            // Of two the later would hold: it is left to a reading of the deck.
            if (found != null) return;
            found = @intCast(row);
        };
        const entry = &reached.noted.entries.items[found orelse return];
        const factor = if (isSame(amount, entry.value)) 1 else amount / entry.value;
        if (!std.math.isFinite(factor)) return;
        entry.into = .{ .element = .{ .at = at, .factor = factor } };
        try reached.elements.put(reached.noted.arena.allocator(), at, found.?);
    }

    /// The element whose value is read from `from` on, `value` before it strayed, does so by `stray`, behind those it has.
    pub fn toStrayed(reached: *Reached, from: usize, frame: *Frame, value: f64, stray: Stray) Allocator.Error!void {
        if (reached.noted.count() == from) try reached.noted.note(frame, .{ .place = null, .value = value, .into = .value });
        for (reached.noted.entries.items[from..]) |*entry| try reached.addTo(entry, stray);
    }

    /// Has the value of `entry` stray by `stray` too.
    pub fn addTo(reached: *Reached, entry: *Entry, stray: Stray) Allocator.Error!void {
        entry.strays = try std.mem.concat(reached.noted.arena.allocator(), Stray, &.{ entry.strays, &.{stray} });
    }

    /// The element that the elaborator keeps at `at` has just become the last of the `rows` rows of `table` in the circuit.
    pub fn toSpot(reached: *Reached, at: *const anyopaque, table: Table, rows: usize) Allocator.Error!void {
        @branchHint(.cold);
        const entry = reached.elements.get(@intFromPtr(at)) orelse return;
        try reached.spots.append(reached.noted.arena.allocator(), .{ .entry = entry, .row = @intCast(rows - 1), .table = table });
    }

    /// The call of `frame`, from the frame of `evaluator`, has the body of `variant`, for their values are equal: a run may part them.
    pub fn toCall(reached: *Reached, evaluator: *Evaluator, variant: *const Variant, frame: *Frame, place: Place) Notes.Error!void {
        for (evaluator.outline.scopes.items[frame.scope].parameters.keys(), frame.states, frame.moved, variant.frame.moved) |name, state, one, other| {
            if (state == .known and (one or other)) try reached.toAlike(name, variant.frame, frame);
        }
        const caller = variant.caller orelse return;
        if (caller == evaluator.frame) return;
        for (variant.asked) |argument| {
            if (try evaluator.movesIn(caller, argument.name, place) or try evaluator.movesIn(evaluator.frame, argument.name, place)) try reached.toAlike(argument.name, caller, evaluator.frame);
        }
    }

    /// The entries from `from` on that are values of the `.model` just read, of `version`, as `model` has them now: one that it
    /// left out changes nothing. Its level, which chose the model, has no use here.
    pub fn toModel(reached: *Reached, from: usize, model: *Model, version: f64) Allocator.Error!void {
        const read = reached.noted.entries.items[from..];
        for (read) |*entry| switch (entry.into) {
            .parameter => |written| {
                model.is_moved = true;
                entry.into = if (std.ascii.eqlIgnoreCase(written, "level")) .none else .nothing;
                const name = models.synonymOf(device.nameOf(model.kind.?), written) orelse written;
                for (model.parameters) |parameter| if (std.ascii.eqlIgnoreCase(parameter.name, name)) {
                    entry.into = .{ .model = .{ .model = model, .name = parameter.name } };
                };
            },
            else => {},
        };
        if (!model.is_moved) return;
        const units: Units = .{ .kind = model.kind.?, .version = version, .first = @intCast(from), .end = @intCast(from + read.len) };
        try reached.units.append(reached.noted.arena.allocator(), units);
        // What else was done to a value is not known here. Of a name given twice the last one holds.
        const turned = try reached.noted.arena.allocator().alloc(f64, reached.noted.count());
        for (turned[from..], read) |*value, entry| value.* = entry.value;
        try reached.turn(reached.noted.arena.allocator(), units, turned);
        for (read, turned[from..]) |*entry, value| switch (entry.into) {
            .model => |of| if (!isSame(model.worth(of.name).?, value)) {
                entry.into = .none;
            },
            else => {},
        };
    }

    /// Ends the notes of `circuit`, which stands: which cards change by which of them, card `k` of `elaborator` being part `part_of[k]`, `none`
    /// for one that no element has.
    pub fn settle(reached: *Reached, elaborator: *const Elaborator, circuit: *const Circuit, part_of: []const u32) Allocator.Error!void {
        const arena = reached.noted.arena.allocator();
        const cards = &elaborator.cards;
        reached.elaborator = elaborator.*;
        const stands = try arena.alloc(bool, reached.noted.entries.items.len);
        for (stands, reached.noted.entries.items) |*is, entry| is.* = switch (entry.into) {
            .nothing, .argument, .card, .model, .formula => true,
            .none, .geometry, .parameter, .value, .element => false,
        };
        // One that became a card, or stands nowhere, has no spot.
        for (reached.spots.items) |spot| stands[spot.entry] = true;
        for (stands) |is| reached.is_whole = reached.is_whole and is;
        if (!reached.is_whole) return;
        reached.reads_text = reached.formulas.items.len + reached.alike.items.len > 0 or for (reached.noted.entries.items) |entry| {
            if (entry.place != null and entry.tape == null) break true;
        } else false;
        var by_model: std.AutoHashMapUnmanaged(*const anyopaque, std.ArrayList(u32)) = .empty;
        const by_card = try arena.alloc(std.ArrayList(u32), cards.rows.items.len);
        @memset(by_card, .empty);
        const by_formula = try arena.alloc(std.ArrayList(u32), cards.rows.items.len);
        @memset(by_formula, .empty);
        const parts = try arena.alloc(u32, reached.formulas.items.len);
        const likes = try arena.alloc(Like, parts.len);
        for (parts, likes, reached.formulas.items) |*part, *like, computed| {
            var first: ?[]const f64 = null;
            part.* = part_of[computed.placed.card];
            like.* = if (part.* == none) .{} else try .of(arena, circuit, part.*, &first);
        }
        var firsts: std.AutoHashMapUnmanaged(*const anyopaque, ?[]const f64) = .empty;
        for (reached.noted.entries.items, 0..) |entry, row| switch (entry.into) {
            .model => |of| try (try by_model.getOrPutValue(arena, of.model, .empty)).value_ptr.append(arena, @intCast(row)),
            .card => |of| try by_card[of.card].append(arena, @intCast(row)),
            .formula => |which| try by_formula[reached.formulas.items[which].placed.card].append(arena, @intCast(row)),
            else => {},
        };
        var changed: std.ArrayList(Changed) = .empty;
        var sets: std.ArrayList(Set) = .empty;
        for (cards.rows.items, by_card, by_formula, part_of) |*card, own, computed, part| {
            if (part == none) continue;
            for (computed.items[@min(1, computed.items.len)..]) |row| try reached.twins.append(arena, .{ computed.items[0], row });
            // All who ask for the card have to move it, and by the same names.
            if (computed.items.len > 0 and computed.items.len != card.asked) reached.is_whole = false;
            const first = sets.items.len;
            // A later value of a name wins, and the element's come behind the model's.
            if (by_model.get(card.model.read orelse card.model)) |list| for (list.items) |row| {
                const name = reached.noted.entries.items[row].into.model.name;
                if (isAmong(card.model.parameters, name) and !isAmong(card.geometry, name)) try sets.append(arena, .{ .entry = row, .name = name, .value = card.model.worth(name).? });
            };
            const begun = sets.items.len;
            for (own.items) |row| {
                const name = reached.noted.entries.items[row].into.card.name;
                const twin = for (sets.items[first..]) |set| {
                    if (std.mem.eql(u8, set.name, name)) break set.entry;
                } else {
                    const value = for (card.geometry) |given| {
                        if (std.mem.eql(u8, given.name, name)) break given.value;
                    } else unreachable; // the entry is of this geometry
                    try sets.append(arena, .{ .entry = row, .name = name, .value = value });
                    continue;
                };
                try reached.twins.append(arena, .{ twin, row });
                reached.is_whole = reached.is_whole and isSame(reached.noted.entries.items[twin].value, reached.noted.entries.items[row].value);
            }
            if (own.items.len != card.asked * (sets.items.len - begun) and own.items.len > 0) reached.is_whole = false;
            if (sets.items.len == first) continue;
            const like: Like = try .of(arena, circuit, part, (try firsts.getOrPutValue(arena, card.model, null)).value_ptr);
            try changed.append(arena, .{ .part = part, .first = @intCast(first), .count = @intCast(sets.items.len - first), .like = like, .family = familyOf(card, circuit.parts[part].batch, sets.items[first..]) });
        }
        std.mem.sort(Changed, changed.items, {}, Changed.before);
        reached.changed, reached.sets, reached.parts, reached.likes = .{ changed.items, sets.items, parts, likes };
        reached.hoard = try .init(arena, changed.items.len);
    }

    /// `built`, which was noted, with the values that `evaluator`, in the frame of the deck's own body, gives the entries;
    /// null where one of them does not fit it, or parts what is one there. What is its own lives in `arena`, and all else is
    /// `built`'s: it is freed with the arena. Errors: a value that cannot be worked out.
    pub fn builtOf(reached: *const Reached, arena: Allocator, evaluator: *Evaluator, built: *const Built) Notes.Error!?Built {
        assert(reached.is_whole);
        assert(evaluator.reached == null);
        const circuit = &built.circuit;
        const computed = try arena.alloc([]const device.Parameter, reached.formulas.items.len);
        const values = try reached.valuesOf(arena, evaluator, computed) orelse return null;
        for (reached.twins.items) |twin| switch (reached.noted.entries.items[twin[0]].into) {
            .formula => |first| if (!isEqual(computed[first], computed[reached.noted.entries.items[twin[1]].into.formula])) return null,
            else => if (!isSame(values[twin[0]], values[twin[1]])) return null,
        };
        var exchange: Exchange = try .init(arena, circuit);
        for (reached.formulas.items, computed, reached.parts, reached.likes) |*of, now, part, *like| {
            // One that shares its card has done it.
            if (part == none or exchange.is_done[part]) continue;
            var moved: std.ArrayList(device.Parameter) = .empty;
            const before = reached.elaborator.?.cards.rows.items[of.placed.card].model.parameters;
            if (before.len != now.len) return null;
            for (before, now) |old, new| {
                if (!std.mem.eql(u8, old.name, new.name)) return null;
                if (!isSame(old.value, new.value)) try moved.append(arena, new);
            }
            if (moved.items.len == 0) continue;
            if (!try exchange.change(part, like, moved.items)) return null;
        }
        const parameters = try arena.alloc(device.Parameter, reached.sets.len);
        const hoard: ?*const Hoard = if (evaluator.dice) |dice| if (!dice.draw.repeats()) null else if (reached.hoard) |*known| known else null else null;
        for (reached.changed) |*changed| {
            const sets = reached.sets[changed.first..][0..changed.count];
            var is_still = true;
            for (parameters[0..sets.len], sets) |*parameter, set| {
                parameter.* = .{ .name = set.name, .value = values[set.entry] };
                is_still = is_still and isSame(set.value, values[set.entry]);
            }
            // Most of them where one number alone is moved.
            if (is_still) continue;
            if (hoard) |known| if (known.find(changed.family, parameters[0..sets.len])) |kept| {
                try exchange.put(changed.part, kept.card, kept.moved);
                continue;
            };
            if (!try exchange.change(changed.part, &changed.like, parameters[0..sets.len])) return null;
            if (hoard) |known| try known.keep(changed.family, parameters[0..sets.len], &exchange.parts[changed.part]);
        }
        try exchange.finish();
        const batches = exchange.batches;
        var other = built.*;
        other.circuit.arena, other.circuit.adopted, other.circuit.batches, other.circuit.parts = .{ .init(arena), &.{}, batches, exchange.parts };
        if (reached.spots.items.len == 0) return other;
        const coils: []f64 = if (built.coil_batch) |batch| try arena.dupe(f64, circuit.batches[batch].values) else &.{};
        if (built.coil_batch) |row| {
            // Each is a class of its own: those that were equal in the noted circuit may not be so here.
            const batch = &batches[row];
            const classes = try arena.alloc(u32, batch.instance_count);
            for (classes, 0..) |*class, coil| class.* = @intCast(coil);
            batch.values, batch.class_of, batch.class_count = .{ coils, classes, batch.instance_count };
        }
        const siemens = try arena.dupe(f64, circuit.resistors.siemens);
        const grounded = try arena.dupe(f64, circuit.grounded_capacitors.farads);
        const coupling = try arena.dupe(f64, circuit.coupling_capacitors.farads);
        const volts = try arena.dupe(f64, circuit.voltage_sources.volts);
        const parameters_of = try arena.dupe(f64, circuit.voltage_sources.parameters);
        const signals = try arena.dupe(Source, built.signals);
        for (reached.spots.items) |spot| {
            const amount = values[spot.entry] * reached.noted.entries.items[spot.entry].into.element.factor;
            if (!std.math.isFinite(amount)) return null;
            switch (spot.table) {
                // Under the least it is another element's.
                .resistors => if (amount < ohms_min) return null else {
                    siemens[spot.row] = 1 / amount;
                },
                .coils => if (amount < 0) return null else {
                    coils[spot.row] = amount;
                },
                .grounded => grounded[spot.row] = amount,
                .coupling => coupling[spot.row] = amount,
                .sources => {
                    volts[spot.row], signals[spot.row].constant = .{ amount, amount };
                    parameters_of[circuit.voltage_sources.parameter_starts[spot.row]] = amount;
                },
            }
        }
        other.circuit.resistors.siemens = siemens;
        other.circuit.grounded_capacitors.farads = grounded;
        other.circuit.coupling_capacitors.farads = coupling;
        other.circuit.voltage_sources.volts, other.circuit.voltage_sources.parameters = .{ volts, parameters_of };
        other.signals = signals;
        return other;
    }

    /// Whether options that say `settings` say what those of the circuit did, the steps' own values aside.
    pub fn isUnder(reached: *const Reached, settings: Settings) bool {
        inline for (@typeInfo(Settings).@"struct".field_names) |name| if (comptime !std.mem.eql(u8, name, "overrides")) {
            if (!std.meta.eql(@field(reached.settings, name), @field(settings, name))) return false;
        };
        if (reached.settings.overrides.len != settings.overrides.len) return false;
        for (reached.settings.overrides, settings.overrides) |one, other| {
            if (one.target != other.target or one.name != other.name or one.target != .parameter and one.value != other.value) return false;
        }
        return true;
    }

    // ---- private ----

    /// Parameter `name` has one value in both frames.
    fn toAlike(reached: *Reached, name: Key, one: *Frame, other: *Frame) Allocator.Error!void {
        const ranks: [2]u32 = .{ try reached.noted.rankOf(one), try reached.noted.rankOf(other) };
        try reached.alike.append(reached.noted.arena.allocator(), .{ .name = name, .one = ranks[0], .other = ranks[1] });
    }

    /// Turns those of `values` that are of one `.model` into the units of the engine's, as they are turned where it is read.
    fn turn(reached: *const Reached, arena: Allocator, units: Units, values: []f64) Allocator.Error!void {
        var list: std.ArrayList(device.Parameter) = .empty;
        for (reached.noted.entries.items[units.first..units.end], values[units.first..units.end]) |entry, value| switch (entry.into) {
            .model => |of| try list.append(arena, .{ .name = of.name, .value = value }),
            else => {},
        };
        models.inUnits(device.nameOf(units.kind), units.version, list.items);
        var row: usize = 0;
        for (reached.noted.entries.items[units.first..units.end], values[units.first..units.end]) |entry, *value| if (entry.into == .model) {
            value.* = list.items[row].value;
            row += 1;
        };
    }

    /// The parameters of the card of `of`, read again by `evaluator`, in its frame and for its owner; null where it follows other nodes.
    fn compute(reached: *const Reached, arena: Allocator, evaluator: *const Evaluator, of: *const Computed) Notes.Error!?[]const device.Parameter {
        var elaborator = reached.elaborator.?;
        elaborator.arena, elaborator.kept = .{ arena, arena };
        elaborator.evaluator = evaluator.*;
        elaborator.cards = .{ .arena = arena, .noise = elaborator.cards.noise, .gmin = elaborator.cards.gmin, .nominal = elaborator.cards.nominal };
        elaborator.inner = .empty;
        const placed = try behaviour.elementAt(&elaborator, of.template, of.letter, of.place, of.parallel);
        if (!std.mem.eql(u32, placed.controls, of.placed.controls)) return null;
        return elaborator.cards.rows.items[placed.card].model.parameters;
    }

    /// Per entry its value in this run, in the order they were noted: one may hang on an argument before it. Null where two calls
    /// of one body part, or a formula follows other nodes. `computed`: per formula the parameters of its card.
    fn valuesOf(reached: *const Reached, arena: Allocator, evaluator: *Evaluator, computed: [][]const device.Parameter) Notes.Error!?[]const f64 {
        const root = evaluator.frame;
        const dice = evaluator.dice;
        const owner = if (dice) |own| own.owner else undefined;
        defer {
            evaluator.frame = root;
            if (dice) |own| own.owner = owner;
        }
        // A run that draws nothing goes by the text: no tape has a function's nominal value.
        const frames = try arena.alloc(Frame, if (reached.reads_text or dice == null) reached.noted.frames.items.len else 0);
        for (frames, reached.noted.frames.items[0..frames.len]) |*own, given| {
            own.* = given.*;
            own.up = if (given.up) |up| &frames[reached.noted.ranks.get(up).?] else null;
            own.values = try arena.dupe(f64, given.values);
            own.states = try arena.dupe(@typeInfo(@TypeOf(given.states)).pointer.child, given.states);
            // What moves is asked anew: the deck's own parameters as this run has them, every other when it is asked for. A call's
            // argument waits for its entry, which comes before all that ask for it.
            for (own.states, given.moved, 0..) |*state, is_moved, row| if (is_moved) {
                state.* = if (given.up == null) root.states[row] else .unread;
                if (given.up == null) own.values[row] = root.values[row];
            };
        }
        const values = try arena.alloc(f64, reached.noted.entries.items.len);
        for (values, reached.noted.entries.items) |*value, entry| {
            value.* = entry.value;
            if (entry.place != null and entry.tape != null and dice != null) {
                value.* = entry.tape.?.value(dice.?);
                // A reading of the deck says what is wrong with it.
                if (!std.math.isFinite(value.*)) return null;
            } else if (frames.len > 0) {
                evaluator.frame = &frames[entry.frame];
                if (dice) |own| own.owner = entry.owner;
                if (entry.place) |place| {
                    var cursor = evaluator.outline.files.at(place);
                    value.* = try evaluator.value(&cursor);
                }
            }
            for (entry.strays) |stray| value.* = stray.from(value.*, evaluator.dice.?);
            if (entry.into == .formula) computed[entry.into.formula] = try reached.compute(arena, evaluator, &reached.formulas.items[entry.into.formula]) orelse return null;
            for (0..entry.scales) |_| value.* *= reached.settings.scale;
            switch (entry.into) {
                .argument => |of| if (frames.len > 0) {
                    const frame = &frames[reached.noted.ranks.get(of.frame) orelse continue];
                    frame.values[of.row], frame.states[of.row] = .{ value.*, .known };
                },
                else => {},
            }
        }
        for (reached.units.items) |units| try reached.turn(arena, units, values);
        for (reached.alike.items) |alike| {
            var both: [2]f64 = undefined;
            for (&both, [2]u32{ alike.one, alike.other }) |*value, rank| {
                evaluator.frame = &frames[rank];
                value.* = try evaluator.parameter(alike.name, evaluator.outline.scopes.items[0].place);
            }
            if (!isSame(both[0], both[1])) return null;
        }
        return values;
    }
};

/// The card of `computed` is what `elaborator` made of all it noted from `from` on: a run reads the element again.
pub fn toFormula(elaborator: *Elaborator, from: usize, computed: Computed) Allocator.Error!void {
    const reached = Reached.behind(&elaborator.evaluator) orelse return;
    if (reached.noted.count() == from) return;
    const first = reached.noted.entries.items[from];
    // A model that was read for it is another's too; and what follows a node of the reader's own hangs on what stands there.
    for (reached.noted.entries.items[from..]) |entry| if (entry.into == .parameter or entry.into == .model) {
        reached.is_whole = false;
    };
    for (computed.placed.controls) |control| if (control & templates.inner_bit != 0) {
        reached.is_whole = false;
    };
    reached.noted.entries.shrinkRetainingCapacity(from);
    const arena = reached.noted.arena.allocator();
    try reached.noted.entries.append(arena, .{ .place = null, .owner = .{ .hash = first.owner.hash }, .value = 0, .into = .{ .formula = @intCast(reached.formulas.items.len) }, .frame = first.frame });
    try reached.formulas.append(arena, computed);
}

// ---- private ----

/// Whether two cards are given the same.
fn isEqual(one: []const device.Parameter, other: []const device.Parameter) bool {
    if (one.len != other.len) return false;
    return for (one, other) |a, b| {
        if (!isSame(a.value, b.value) or !std.mem.eql(u8, a.name, b.name)) break false;
    } else true;
}

/// Whether both have the same bits, as two values must for one card.
fn isSame(one: f64, other: f64) bool {
    return @as(u64, @bitCast(one)) == @as(u64, @bitCast(other));
}

/// A hash of all that a card is made of but the values of `sets`: cards that have it in common and are given the same values are the same words.
/// In one batch `batch`, for what a card may be changed to is its kernel's to say.
fn familyOf(card: *const Card, batch: u32, sets: anytype) u64 {
    var hash: std.hash.Wyhash = .init(batch);
    hash.update(std.mem.asBytes(&@backingInt(card.model.kind.?)));
    for ([_][]const device.Parameter{ card.model.parameters, card.geometry }) |list| for (list) |parameter| {
        hash.update(parameter.name);
        const moves = for (sets) |set| {
            if (std.ascii.eqlIgnoreCase(set.name, parameter.name)) break true;
        } else false;
        hash.update(if (moves) "?" else std.mem.asBytes(&parameter.value));
    };
    return hash.final();
}

fn isAmong(parameters: []const device.Parameter, name: []const u8) bool {
    return for (parameters) |parameter| {
        if (std.ascii.eqlIgnoreCase(parameter.name, name)) break true;
    } else false;
}
