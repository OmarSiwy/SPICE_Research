//! Lines of resistance and capacitance: a `U` card and its `.model` of type `urc` in, the ladder ngspice makes of the two
//! out. It grows from both ends to the middle, each step `k` times the one before, so that few steps are fine where the
//! line meets the circuit; to ground it has capacitors, or diodes where the model gives `isperl`.
//! Cites: ngspice 47 `spicelib/devices/urc/urcsetup.c`, whose elements these are.
//!
//! Contents:
//! - `pub const Ladder = struct`: the steps of one line.
//!     - `pub fn nodes(ladder: Ladder) u32`
//! - `pub fn of(elaborator: *Elaborator, template: *const Template, parallel: f64) Error![]const Ladder`
//! - `pub fn put(placer: *Placer, ladder: Ladder, ends: [2]NodeId, ground: NodeId, place: Place) Error!void`

const std = @import("std");
const core = @import("core");
const device = @import("device");
const models = @import("models.zig");
const names = @import("names.zig");
const placing = @import("place.zig");
const Elaborator = @import("elaborate.zig").Elaborator;
const Notes = @import("notes.zig").Notes;
const Place = @import("cursor.zig").Place;
const Placer = placing.Placer;
const Template = @import("template.zig").Template;
const NodeId = core.circuit.NodeId;
const hidden = placing.hidden;
const Error = Notes.Error;

/// `steps` pairs of resistors, the outermost of `ohms`, each next one `growth` times that; behind each resistor `farads`
/// that grow likewise, one alone in the middle.
pub const Ladder = struct {
    steps: u32,
    growth: f64 = 1,
    ohms: f64 = 0,
    farads: f64 = 0,
    /// Per step from the outside the card of its two diodes; empty where capacitors stand.
    diodes: []const u32 = &.{},

    /// How many nodes it has between its ends, and so how many capacitors or diodes.
    pub fn nodes(ladder: Ladder) u32 {
        return 2 * ladder.steps -| 1;
    }
};

/// The most steps of a line: ngspice's own rule gives some twenty.
const steps_max = 1000;

/// Per different text of a line its ladder, `parallel` of them side by side.
pub fn of(elaborator: *Elaborator, template: *const Template, parallel: f64) Error![]const Ladder {
    const rows = template.of('u');
    const made = try elaborator.arena.alloc(Ladder, rows.first.len);
    for (made, rows.first) |*into, row| {
        into.* = at(elaborator, rows.place[row], parallel) catch |err| switch (err) {
            error.Refused => .{ .steps = 0 },
            error.OutOfMemory => return err,
        };
    }
    return made;
}

/// The resistors and capacitors, or diodes, of a line between `ends` over `ground`, from both ends to its middle.
pub fn put(placer: *Placer, ladder: Ladder, ends: [2]NodeId, ground: NodeId, place: Place) Error!void {
    const name = try placer.nameAt(place);
    var outer = ends;
    var size: f64 = 1;
    for (0..ladder.steps) |step| {
        const is_middle = step + 1 == ladder.steps;
        var inner: [2]NodeId = undefined;
        for (0..2) |side| {
            inner[side] = if (is_middle and side == 1) inner[0] else placer.builder.node(try placer.arena.print("{c}{s}#{d:0>5}", .{ hidden, name, 2 * step + side }));
            placer.builder.resistor(outer[side], inner[side], ladder.ohms * size);
            if (placer.elaborator.settings.names) try placer.resistors.append(placer.elaborator.kept, try placer.elaborator.kept.print("{s}#r{s}{d}", .{ name, if (side == 0) "lo" else "hi", step + 1 }));
            if (is_middle and side == 1) continue;
            if (ladder.diodes.len != 0) {
                try placer.device(.{ .card = ladder.diodes[step], .parallel = 1 }, &.{ inner[side], ground }, place, false);
                continue;
            }
            placer.builder.capacitor(inner[side], ground, ladder.farads * size);
            const list = if (ground == core.circuit.ground) &placer.grounded else &placer.coupling;
            if (placer.elaborator.settings.names) try list.append(placer.elaborator.kept, name);
        }
        outer = inner;
        size *= ladder.growth;
    }
}

// ---- private ----

/// `name a b ref model l=length [n=steps]`.
fn at(elaborator: *Elaborator, place: Place, parallel: f64) Error!Ladder {
    const evaluator = &elaborator.evaluator;
    var cursor = elaborator.outline.files.at(place);
    for (0..4) |_| _ = cursor.nodeName();
    _ = cursor.peek();
    const named = cursor.place();
    const model = try elaborator.cards.evaluate(evaluator, try elaborator.cards.find(evaluator, cursor.name(), named, null));
    if (model.letter != 'u') return elaborator.refuse(.value, named, "this model is another element's", .{});
    var length: f64 = 0;
    var given: ?f64 = null;
    while (cursor.item()) |item| {
        const value = try evaluator.value(&cursor);
        if (item.key == comptime names.of("l")) length = value else if (item.key == comptime names.of("n")) given = value else return elaborator.refuse(.unsupported, item.place, "a U takes 'l=' and 'n='", .{});
    }
    const growth = model.worth("k") orelse 1.5;
    const ohms = length * (model.worth("rperl") orelse 1000);
    const farads = length * (model.worth("cperl") orelse 1e-12);
    if (!(growth > 1 and ohms > 0 and farads > 0) or !std.math.isFinite(growth * ohms * farads)) return elaborator.refuse(.value, place, "a line of {e} ohms and {e} farads whose steps grow by {d}: each is above zero, and the last above one", .{ ohms, farads, growth });
    // ngspice's rule: enough steps for the highest frequency of interest.
    const turns = (model.worth("fmax") orelse 1e9) * ohms * farads * 2 * std.math.pi;
    const share = (growth - 1) / growth;
    const steps = given orelse if (turns < 35) 3 else @max(3, @trunc(@log(turns * share * share) / @log(growth)));
    if (!(steps >= 1 and steps <= steps_max) or steps != @trunc(steps)) return elaborator.refuse(.value, place, "{d} steps: 1 to {d}", .{ steps, steps_max });
    const part = (growth - 1) / (std.math.pow(f64, growth, steps - 1) * (growth + 1) - 2);
    var ladder: Ladder = .{
        .steps = @intFromFloat(steps),
        .growth = growth,
        .ohms = ohms * (growth - 1) / (2 * std.math.pow(f64, growth, steps) - 2) / parallel,
        .farads = farads * part * parallel,
    };
    const saturation = model.worth("isperl") orelse return ladder;
    const kind = models.kindOf("diode") orelse return elaborator.refuse(.unsupported, named, "this build has no model 'diode' (zig build -Dmodels=... names those it has)", .{});
    const diode = try elaborator.cards.own(kind, 'd', try elaborator.arena.dupe(device.Parameter, &.{
        .{ .name = "is", .value = @max(length * saturation * part, models.saturation_least) },
        .{ .name = "rs", .value = length * steps * (model.worth("rsperl") orelse 0) },
        .{ .name = "cjo", .value = farads * part },
    }), place);
    const cards = try elaborator.arena.alloc(u32, ladder.steps);
    for (cards, 0..) |*card, step| card.* = try elaborator.cards.add(diode, try elaborator.arena.dupe(device.Parameter, &.{
        .{ .name = "area", .value = std.math.pow(f64, growth, @floatFromInt(step)) },
    }), place);
    ladder.diodes = cards;
    return ladder;
}
