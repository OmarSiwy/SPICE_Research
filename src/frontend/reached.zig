//! The values of a deck that a draw or a step reaches: noted while a circuit is elaborated, each with where it is written,
//! what it is drawn for and what becomes of it; for another run of the deck those values alone worked out anew, and the
//! circuit with the cards that they change. An expression is read by the same evaluator, in a copy of the same frames, for
//! the same owner, so its numbers are those of a circuit read whole. What nobody says the use of (`Into.none`), and a value
//! with which a card has another shape, have the run read its deck whole instead: nothing is guessed.
//! Cites: docs/DECISIONS.md KR16.
//!
//! Contents:
//! - `pub const Into = union(enum)`: what becomes of a value.
//! - `pub const Reached = struct`
//!     - `pub fn note(reached: *Reached, frame: *Frame, entry: Entry) Allocator.Error!void`
//!     - `pub fn count(reached: *const Reached) usize`
//!     - `pub fn toCard(reached: *Reached, from: usize, card: u32, geometry: []const device.Parameter) void`
//!     - `pub fn toElement(reached: *Reached, from: usize, at: usize, amount: f64) Allocator.Error!void`
//!     - `pub fn toStrayed(reached: *Reached, from: usize, frame: *Frame, value: f64, owner: Owner) Allocator.Error!void`
//!     - `pub fn toSpot(reached: *Reached, at: *const anyopaque, table: Table, rows: usize) Allocator.Error!void`
//!     - `pub fn toCall(reached: *Reached, evaluator: *Evaluator, variant: *const Variant, frame: *Frame, place: Place) Notes.Error!void`
//!     - `pub fn toModel(reached: *Reached, from: usize, model: *Model, version: f64) Allocator.Error!void`
//!     - `pub fn settle(reached: *Reached, elaborator: *const Elaborator, part_of: []const u32) Allocator.Error!void`
//!     - `pub fn isUnder(reached: *const Reached, settings: Settings) bool`
//!     - `pub fn builtOf(reached: *const Reached, arena: Allocator, evaluator: *Evaluator, built: *const Built) Notes.Error!?Built`
//! - `pub const Computed = struct`: an element whose card is read again.
//! - `pub const Entry = struct`: a value noted.
//! - `pub fn toFormula(elaborator: *Elaborator, from: usize, computed: Computed) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const Batch = core.circuit.Batch;
const Circuit = core.circuit.Circuit;
const Part = core.circuit.Part;
const none = @import("outline.zig").none;
const cards_module = @import("cards.zig");
const Model = cards_module.Model;
const Built = @import("place.zig").Built;
const Key = @import("names.zig").Key;
const Source = @import("source.zig").Source;
const ohms_min = @import("passive.zig").ohms_min;
const Elaborator = @import("elaborate.zig").Elaborator;
const Placed = @import("elaborate.zig").Placed;
const Template = @import("template.zig").Template;
const Variant = @import("elaborate.zig").Variant;
const behaviour = @import("behaviour.zig");
const templates = @import("template.zig");
const models = @import("models.zig");
const Evaluator = @import("expression.zig").Evaluator;
const Settings = @import("elaborate.zig").Settings;
const Frame = @import("expression.zig").Frame;
const Notes = @import("notes.zig").Notes;
const Owner = @import("dice.zig").Owner;
const Place = @import("cursor.zig").Place;

/// What becomes of a value. A place in a list that is still being made is resolved once it stands (`toCard`, `toModel`).
pub const Into = union(enum) {
    /// Nobody has said.
    none,
    /// Nothing: its model leaves the parameter out.
    nothing,
    /// The parameter in row `row` of the frame that a call makes.
    argument: struct { frame: *Frame, row: u32 },
    geometry: u32,
    parameter: []const u8,
    /// Parameter `name` of a device's card, or of every card of a `.model`.
    card: struct { card: u32, name: []const u8 },
    model: struct { model: *const Model, name: []const u8 },
    /// The value of a resistor, a capacitor or a source; then where the elaborator keeps it, `factor` times it.
    value,
    element: struct { at: usize, factor: f64 },
    /// All the numbers of row `formula` of `Reached.formulas`.
    formula: u32,
};

/// An element that a card of its own computes, a source of a gain or one that follows the circuit by formula: what reads it again.
pub const Computed = struct { letter: u8, place: Place, template: *const Template, parallel: f64, placed: Placed };

/// A value noted: where its expression stands, null where it is the plain number `value`; what it is drawn for, what it came to,
/// and what becomes of it once it is multiplied `scales` times by the option's scale. `strays`: its element strays by a share of
/// itself, drawn for that.
pub const Entry = struct { place: ?Place, owner: Owner = .{}, value: f64, into: Into = .none, scales: u8 = 0, frame: u32 = 0, strays: ?Owner = null };

/// What the elaboration of one circuit noted. Its arena holds the elaborator's own tables too: the frames, the names.
pub const Reached = struct {
    arena: std.heap.ArenaAllocator,
    /// What the options of the deck said.
    settings: Settings = .{},
    entries: std.ArrayList(Entry) = .empty,
    /// Every frame an entry is read in, and those around it before it.
    frames: std.ArrayList(*Frame) = .empty,
    ranks: std.AutoHashMapUnmanaged(*const Frame, u32) = .empty,
    /// Whether every value noted has its use, and no other way was found in which one moves the circuit.
    is_whole: bool = true,
    /// Per card that changes its part, and which of `sets` are its own.
    changed: []const Changed = &.{},
    sets: []const Set = &.{},
    /// Which entries are the values of one parameter of one card or of one formula, and which parameters those of one body, for two
    /// elements or calls whose values were equal: where a run parts them it has other cards.
    twins: std.ArrayList([2]u32) = .empty,
    alike: std.ArrayList(Alike) = .empty,
    formulas: std.ArrayList(Computed) = .empty,
    /// Per formula the part of its card (`Circuit.parts`), once the circuit stands; and the elaborator that read it all.
    parts: []const u32 = &.{},
    elaborator: ?Elaborator = null,
    /// The entry of each element, and where the elements stand in the circuit.
    elements: std.AutoHashMapUnmanaged(usize, u32) = .empty,
    spots: std.ArrayList(Spot) = .empty,
    /// The `.model` cards that move.
    units: std.ArrayList(Units) = .empty,

    const Changed = struct { part: u32, first: u32, count: u32 };
    const Set = struct { entry: u32, name: []const u8 };
    const Alike = struct { name: Key, one: u32, other: u32 };
    const Spot = struct { entry: u32, row: u32, table: Table };
    const Units = struct { kind: device.Kind, version: f64, first: u32, end: u32 };
    /// The tables of a circuit that hold elements of one value.
    pub const Table = enum { resistors, grounded, coupling, sources, coils };

    /// Notes a value that is read in `frame`.
    pub fn note(reached: *Reached, frame: *Frame, entry: Entry) Allocator.Error!void {
        var own = entry;
        own.frame = try reached.rankOf(frame);
        try reached.entries.append(reached.arena.allocator(), own);
    }

    /// How many are noted: what comes behind belongs to what is read from here on.
    pub fn count(reached: *const Reached) usize {
        return reached.entries.items.len;
    }

    /// The entries from `from` on that are values of the geometry of a device: they are of `card`, which another of the same values
    /// may have too.
    pub fn toCard(reached: *Reached, from: usize, card: u32, geometry: []const device.Parameter) void {
        for (reached.entries.items[from..]) |*entry| switch (entry.into) {
            .geometry => |which| entry.into = .{ .card = .{ .card = card, .name = geometry[which].name } },
            else => {},
        };
    }

    /// The entry from `from` on that is the value of the element which the elaborator keeps at `at`, where it is `amount` now.
    pub fn toElement(reached: *Reached, from: usize, at: usize, amount: f64) Allocator.Error!void {
        var found: ?u32 = null;
        for (reached.entries.items[from..], from..) |entry, row| if (entry.into == .value) {
            // Of two the later would hold: it is left to a reading of the deck.
            if (found != null) return;
            found = @intCast(row);
        };
        const entry = &reached.entries.items[found orelse return];
        const factor = if (isSame(amount, entry.value)) 1 else amount / entry.value;
        if (!std.math.isFinite(factor)) return;
        entry.into = .{ .element = .{ .at = at, .factor = factor } };
        try reached.elements.put(reached.arena.allocator(), at, found.?);
    }

    /// The element whose value is read from `from` on, `value` before it strayed, strays by what is drawn for `owner`.
    pub fn toStrayed(reached: *Reached, from: usize, frame: *Frame, value: f64, owner: Owner) Allocator.Error!void {
        if (reached.count() == from) try reached.note(frame, .{ .place = null, .value = value, .into = .value });
        for (reached.entries.items[from..]) |*entry| entry.strays = owner;
    }

    /// The element that the elaborator keeps at `at` has just become the last of the `rows` rows of `table` in the circuit.
    pub fn toSpot(reached: *Reached, at: *const anyopaque, table: Table, rows: usize) Allocator.Error!void {
        @branchHint(.cold);
        const entry = reached.elements.get(@intFromPtr(at)) orelse return;
        try reached.spots.append(reached.arena.allocator(), .{ .entry = entry, .row = @intCast(rows - 1), .table = table });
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
        const read = reached.entries.items[from..];
        for (read) |*entry| switch (entry.into) {
            .parameter => |written| {
                model.is_moved = true;
                entry.into = if (std.ascii.eqlIgnoreCase(written, "level")) .none else .nothing;
                const name = models.synonymOf(@tagName(model.kind.?), written) orelse written;
                for (model.parameters) |parameter| if (std.ascii.eqlIgnoreCase(parameter.name, name)) {
                    entry.into = .{ .model = .{ .model = model, .name = parameter.name } };
                };
            },
            else => {},
        };
        if (!model.is_moved) return;
        const units: Units = .{ .kind = model.kind.?, .version = version, .first = @intCast(from), .end = @intCast(from + read.len) };
        try reached.units.append(reached.arena.allocator(), units);
        // What else was done to a value is not known here. Of a name given twice the last one holds.
        const turned = try reached.arena.allocator().alloc(f64, reached.count());
        for (turned[from..], read) |*value, entry| value.* = entry.value;
        try reached.turn(reached.arena.allocator(), units, turned);
        for (read, turned[from..]) |*entry, value| switch (entry.into) {
            .model => |of| if (!isSame(model.worth(of.name).?, value)) {
                entry.into = .none;
            },
            else => {},
        };
    }

    /// Ends the notes of a circuit that stands: which cards change by which of them, card `k` of `elaborator` being part `part_of[k]`, `none`
    /// for one that no element has.
    pub fn settle(reached: *Reached, elaborator: *const Elaborator, part_of: []const u32) Allocator.Error!void {
        const arena = reached.arena.allocator();
        const cards = &elaborator.cards;
        reached.elaborator = elaborator.*;
        const stands = try arena.alloc(bool, reached.entries.items.len);
        for (stands, reached.entries.items) |*is, entry| is.* = switch (entry.into) {
            .nothing, .argument, .card, .model, .formula => true,
            .none, .geometry, .parameter, .value, .element => false,
        };
        // One that became a card, or stands nowhere, has no spot.
        for (reached.spots.items) |spot| stands[spot.entry] = true;
        for (stands) |is| reached.is_whole = reached.is_whole and is;
        if (!reached.is_whole) return;
        var by_model: std.AutoHashMapUnmanaged(*const Model, std.ArrayList(u32)) = .empty;
        const by_card = try arena.alloc(std.ArrayList(u32), cards.rows.items.len);
        @memset(by_card, .empty);
        const by_formula = try arena.alloc(std.ArrayList(u32), cards.rows.items.len);
        @memset(by_formula, .empty);
        const parts = try arena.alloc(u32, reached.formulas.items.len);
        for (parts, reached.formulas.items) |*part, computed| part.* = part_of[computed.placed.card];
        for (reached.entries.items, 0..) |entry, row| switch (entry.into) {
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
                const name = reached.entries.items[row].into.model.name;
                if (isAmong(card.model.parameters, name) and !isAmong(card.geometry, name)) try sets.append(arena, .{ .entry = row, .name = name });
            };
            const begun = sets.items.len;
            for (own.items) |row| {
                const name = reached.entries.items[row].into.card.name;
                const twin = for (sets.items[first..]) |set| {
                    if (std.mem.eql(u8, set.name, name)) break set.entry;
                } else {
                    try sets.append(arena, .{ .entry = row, .name = name });
                    continue;
                };
                try reached.twins.append(arena, .{ twin, row });
                reached.is_whole = reached.is_whole and isSame(reached.entries.items[twin].value, reached.entries.items[row].value);
            }
            if (own.items.len != card.asked * (sets.items.len - begun) and own.items.len > 0) reached.is_whole = false;
            if (sets.items.len > first) try changed.append(arena, .{ .part = part, .first = @intCast(first), .count = @intCast(sets.items.len - first) });
        }
        reached.changed, reached.sets, reached.parts = .{ changed.items, sets.items, parts };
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
        for (reached.twins.items) |twin| switch (reached.entries.items[twin[0]].into) {
            .formula => |first| if (!isEqual(computed[first], computed[reached.entries.items[twin[1]].into.formula])) return null,
            else => if (!isSame(values[twin[0]], values[twin[1]])) return null,
        };
        var exchange: Exchange = try .init(arena, circuit);
        for (reached.formulas.items, computed, reached.parts) |*of, now, part| {
            // One that shares its card has done it.
            if (part == none or exchange.is_done[part]) continue;
            var moved: std.ArrayList(device.Parameter) = .empty;
            const before = reached.elaborator.?.cards.rows.items[of.placed.card].model.parameters;
            if (before.len != now.len) return null;
            for (before, now) |old, new| {
                if (!std.mem.eql(u8, old.name, new.name)) return null;
                if (!isSame(old.value, new.value)) try moved.append(arena, new);
            }
            if (!try exchange.change(part, moved.items)) return null;
        }
        const parameters = try arena.alloc(device.Parameter, reached.sets.len);
        for (reached.changed) |changed| {
            const sets = reached.sets[changed.first..][0..changed.count];
            for (parameters[0..sets.len], sets) |*parameter, set| parameter.* = .{ .name = set.name, .value = values[set.entry] };
            if (!try exchange.change(changed.part, parameters[0..sets.len])) return null;
        }
        const batches = try exchange.batches();
        var other = built.*;
        other.circuit.arena, other.circuit.adopted, other.circuit.batches, other.circuit.parts = .{ .init(arena), &.{}, batches, exchange.parts };
        if (reached.spots.items.len == 0) return other;
        const coils: []f64 = if (built.coil_batch) |batch| try arena.dupe(f64, circuit.batches[batch].values) else &.{};
        if (built.coil_batch) |batch| batches[batch].values = coils;
        const siemens = try arena.dupe(f64, circuit.resistors.siemens);
        const grounded = try arena.dupe(f64, circuit.grounded_capacitors.farads);
        const coupling = try arena.dupe(f64, circuit.coupling_capacitors.farads);
        const volts = try arena.dupe(f64, circuit.voltage_sources.volts);
        const parameters_of = try arena.dupe(f64, circuit.voltage_sources.parameters);
        const signals = try arena.dupe(Source, built.signals);
        for (reached.spots.items) |spot| {
            const amount = values[spot.entry] * reached.entries.items[spot.entry].into.element.factor;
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
        const ranks: [2]u32 = .{ try reached.rankOf(one), try reached.rankOf(other) };
        try reached.alike.append(reached.arena.allocator(), .{ .name = name, .one = ranks[0], .other = ranks[1] });
    }

    /// Turns those of `values` that are of one `.model` into the units of the engine's, as they are turned where it is read.
    fn turn(reached: *const Reached, arena: Allocator, units: Units, values: []f64) Allocator.Error!void {
        var list: std.ArrayList(device.Parameter) = .empty;
        for (reached.entries.items[units.first..units.end], values[units.first..units.end]) |entry, value| switch (entry.into) {
            .model => |of| try list.append(arena, .{ .name = of.name, .value = value }),
            else => {},
        };
        models.inUnits(@tagName(units.kind), units.version, list.items);
        var row: usize = 0;
        for (reached.entries.items[units.first..units.end], values[units.first..units.end]) |entry, *value| if (entry.into == .model) {
            value.* = list.items[row].value;
            row += 1;
        };
    }

    /// The parameters of the card of `of`, read again by `evaluator`, in its frame and for its owner; null where it follows other nodes.
    fn compute(reached: *const Reached, arena: Allocator, evaluator: *const Evaluator, of: *const Computed) Notes.Error!?[]const device.Parameter {
        var elaborator = reached.elaborator.?;
        elaborator.arena, elaborator.kept = .{ arena, arena };
        elaborator.evaluator = evaluator.*;
        elaborator.cards = .{ .arena = arena, .noise = elaborator.cards.noise, .gmin = elaborator.cards.gmin };
        elaborator.inner = .empty;
        const placed = try behaviour.elementAt(&elaborator, of.template, of.letter, of.place, of.parallel);
        if (!std.mem.eql(u32, placed.controls, of.placed.controls)) return null;
        return elaborator.cards.rows.items[placed.card].model.parameters;
    }

    fn rankOf(reached: *Reached, frame: *Frame) Allocator.Error!u32 {
        if (reached.ranks.get(frame)) |rank| return rank;
        if (frame.up) |up| _ = try reached.rankOf(up);
        const arena = reached.arena.allocator();
        const rank: u32 = @intCast(reached.frames.items.len);
        try reached.frames.append(arena, frame);
        try reached.ranks.put(arena, frame, rank);
        return rank;
    }

    /// Per entry its value in this run, in the order they were noted: one may hang on an argument before it. Null where two calls
    /// of one body part, or a formula follows other nodes. `computed`: per formula the parameters of its card.
    fn valuesOf(reached: *const Reached, arena: Allocator, evaluator: *Evaluator, computed: [][]const device.Parameter) Notes.Error!?[]const f64 {
        const root = evaluator.frame;
        const owner = if (evaluator.dice) |dice| dice.owner else undefined;
        defer {
            evaluator.frame = root;
            if (evaluator.dice) |dice| dice.owner = owner;
        }
        const frames = try arena.alloc(Frame, reached.frames.items.len);
        for (frames, reached.frames.items) |*own, given| {
            own.* = given.*;
            own.up = if (given.up) |up| &frames[reached.ranks.get(up).?] else null;
            own.values = try arena.dupe(f64, given.values);
            own.states = try arena.dupe(@typeInfo(@TypeOf(given.states)).pointer.child, given.states);
            // What moves is asked anew: the deck's own parameters as this run has them, every other when it is asked for. A call's
            // argument waits for its entry, which comes before all that ask for it.
            for (own.states, given.moved, 0..) |*state, is_moved, row| if (is_moved) {
                state.* = if (given.up == null) root.states[row] else .unread;
                if (given.up == null) own.values[row] = root.values[row];
            };
        }
        const values = try arena.alloc(f64, reached.entries.items.len);
        for (values, reached.entries.items) |*value, entry| {
            evaluator.frame = &frames[entry.frame];
            if (evaluator.dice) |dice| dice.owner = entry.owner;
            value.* = entry.value;
            if (entry.place) |place| {
                var cursor = evaluator.outline.files.at(place);
                value.* = try evaluator.value(&cursor);
            }
            if (entry.strays) |strays| {
                const dice = evaluator.dice.?;
                dice.owner = strays;
                value.* *= 1 + dice.draw.sigma * dice.normal();
            }
            if (entry.into == .formula) computed[entry.into.formula] = try reached.compute(arena, evaluator, &reached.formulas.items[entry.into.formula]) orelse return null;
            for (0..entry.scales) |_| value.* *= reached.settings.scale;
            switch (entry.into) {
                .argument => |of| {
                    const frame = &frames[reached.ranks.get(of.frame) orelse continue];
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

/// A circuit's cards while some of them are given other values. The rest stay the circuit's, and none is read by its batch,
/// which may hold several.
const Exchange = struct {
    arena: Allocator,
    circuit: *const Circuit,
    parts: []Part,
    is_done: []bool,

    fn init(arena: Allocator, circuit: *const Circuit) Allocator.Error!Exchange {
        const exchange: Exchange = .{ .arena = arena, .circuit = circuit, .parts = try arena.dupe(Part, circuit.parts), .is_done = try arena.alloc(bool, circuit.parts.len) };
        @memset(exchange.is_done, false);
        return exchange;
    }

    /// Gives the card of part `row` other `parameters`; false where it then has another shape or refuses them.
    fn change(exchange: *Exchange, row: u32, parameters: []const device.Parameter) Allocator.Error!bool {
        const given = &exchange.circuit.parts[row];
        const own = &exchange.parts[row];
        assert(!exchange.is_done[row]);
        exchange.is_done[row] = true;
        // One that is held as another's stays so, or ten thousand sizes are 120 MB a run; but the first of a batch, which speaks for it.
        var room: [core.circuit.held_words_max]f64 = undefined;
        const is_held = given.moved.which.len > 0 and given.first > 0;
        const words = given.words(&room);
        const card = if (is_held) room[0..words.len] else try exchange.arena.dupe(f64, words);
        device.changeCardAll(exchange.circuit.batches[given.batch], card, parameters) catch return false;
        if (!is_held) {
            own.card, own.moved = .{ card, .{} };
            return true;
        }
        var places: [core.circuit.held_words_max]u16 = undefined;
        const which = try exchange.arena.dupe(u16, cards_module.differing(given.card, card, &places));
        const moved = try exchange.arena.alloc(f64, which.len);
        for (moved, which) |*word, at| word.* = card[at];
        own.moved = .{ .which = which, .words = moved };
        return true;
    }

    /// The batches with these parts, in the order that the circuit's have theirs.
    fn batches(exchange: *const Exchange) Allocator.Error![]Batch {
        const all = try exchange.arena.dupe(Batch, exchange.circuit.batches);
        for (all) |*batch| if (batch.part_of.len > 0) {
            batch.parts = try exchange.arena.dupe(Part, batch.parts);
        };
        for (exchange.parts, exchange.is_done, 0..) |*part, is_done, row| {
            const batch = &all[part.batch];
            if (batch.part_of.len == 0) batch.parts = exchange.parts[row..][0..1] else @constCast(&batch.parts[batch.part_of[part.first]]).* = part.*;
            if (is_done and part.first == 0) batch.card = part.card;
        }
        return all;
    }
};

/// The card of `computed` is what `elaborator` made of all it noted from `from` on: a run reads the element again.
pub fn toFormula(elaborator: *Elaborator, from: usize, computed: Computed) Allocator.Error!void {
    const reached = elaborator.evaluator.reached orelse return;
    if (reached.count() == from) return;
    const first = reached.entries.items[from];
    // A model that was read for it is another's too; and what follows a node of the reader's own hangs on what stands there.
    for (reached.entries.items[from..]) |entry| if (entry.into == .parameter or entry.into == .model) {
        reached.is_whole = false;
    };
    for (computed.placed.controls) |control| if (control & templates.inner_bit != 0) {
        reached.is_whole = false;
    };
    reached.entries.shrinkRetainingCapacity(from);
    const arena = reached.arena.allocator();
    try reached.entries.append(arena, .{ .place = null, .owner = .{ .hash = first.owner.hash }, .value = 0, .into = .{ .formula = @intCast(reached.formulas.items.len) }, .frame = first.frame });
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

fn isAmong(parameters: []const device.Parameter, name: []const u8) bool {
    return for (parameters) |parameter| {
        if (std.ascii.eqlIgnoreCase(parameter.name, name)) break true;
    } else false;
}
