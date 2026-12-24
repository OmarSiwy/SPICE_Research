//! Which of the engine's models a `.model` card means, and what a card's
//! values are called there: a letter, a type and a LEVEL in; a model of this
//! build, or why there is none, out.
//! Cites: ngspice 47 `spicelib/parser/inpdomod.c` (the types and levels);
//! ESpice `docs/using/devices.md` (the numbers ngspice does not have: 1040,
//! HSPICE's 6 and 72 to 78); ngspice `spicelib/devices/bsim4/b4temp.c` (a
//! mobility above one is in square centimetres).
//!
//! Contents:
//! - `pub const Type = struct`: what a `.model`'s type says.
//! - `pub fn typeOf(word: []const u8) ?Type`
//! - `pub fn nameOf(letter: u8, level: f64) ?[]const u8`
//! - `pub fn kindOf(name: []const u8) ?device.Kind`
//! - `pub fn polarityOf(name: []const u8) ?[]const u8`
//! - `pub fn isBinned(name: []const u8) bool`
//! - `pub fn inMetres(name: []const u8, parameters: []device.Parameter) void`
//! - `pub fn multiplierOf(kind: device.Kind) ?[]const u8`

const std = @import("std");
const device = @import("device");

/// What a `.model`'s type says: the letter its elements open with, the sign
/// of its carriers, and the model itself where the type names one.
pub const Type = struct { letter: u8, polarity: f64 = 1, name: ?[]const u8 = null };

/// The type `word`, in any case, names; null for one no card here takes.
pub fn typeOf(word: []const u8) ?Type {
    var buffer: [16]u8 = undefined;
    if (word.len > buffer.len) return null;
    return types.get(std.ascii.lowerString(&buffer, word));
}

/// The model `level` means for the elements of `letter`; null for a level nobody has.
pub fn nameOf(letter: u8, level: f64) ?[]const u8 {
    for (levels) |row| if (row[0] == letter and row[1] == level) return row[2];
    return null;
}

/// The model of this build called `name`; null for one it was built without (`-Dmodels`).
pub fn kindOf(name: []const u8) ?device.Kind {
    return std.meta.stringToEnum(device.Kind, name);
}

/// The parameter of model `name` that holds the sign of its carriers; null for one that has none.
pub fn polarityOf(name: []const u8) ?[]const u8 {
    for ([_]struct { []const u8, []const []const u8 }{
        .{ "jtype", &.{ "jfet", "jfet2" } },
        .{ "ztype", &.{"mes"} },
        .{ "type_nfet", &.{"hfet2"} },
    }) |row| for (row[1]) |model| if (std.mem.eql(u8, model, name)) return row[0];
    for ([_][]const u8{ "mesa", "vdmos", "diode", "juncap200" }) |model| if (std.mem.eql(u8, model, name)) return null;
    return "type";
}

/// Whether ngspice picks among the bins of model `name` by a transistor's length and width.
pub fn isBinned(name: []const u8) bool {
    return std.mem.eql(u8, name, "bsim3") or std.mem.eql(u8, name, "bsim4va") or std.mem.startsWith(u8, name, "hisim");
}

/// Turns the mobility of a BSIM4 card in square centimetres into square
/// metres, its dependences on length and width with it. ngspice does so to
/// the mobility at hand, which is above one exactly where the card's is.
pub fn inMetres(name: []const u8, parameters: []device.Parameter) void {
    if (!std.mem.eql(u8, name, "bsim4va")) return;
    const mobilities = [_][]const u8{ "u0", "lu0", "wu0", "pu0" };
    var last: f64 = 0;
    for (parameters) |parameter| last = if (std.ascii.eqlIgnoreCase(parameter.name, "u0")) parameter.value else last;
    if (last <= 1) return;
    for (parameters) |*parameter| for (mobilities) |mobility| {
        if (std.ascii.eqlIgnoreCase(parameter.name, mobility)) parameter.value /= 1e4;
    };
}

/// The instance field of `kind` that counts devices side by side; null for a
/// model that takes the number as a parameter of its card.
pub fn multiplierOf(kind: device.Kind) ?[]const u8 {
    const layout = device.layoutOf(kind);
    for (layout.field_names[0..layout.field_count]) |field| {
        const name = std.mem.span(field);
        if (std.ascii.eqlIgnoreCase(name, "mfactor")) return name;
    }
    return null;
}

// ---- private ----

const types: std.StaticStringMap(Type) = .initComptime(.{
    .{ "nmos", Type{ .letter = 'm' } },                          .{ "pmos", Type{ .letter = 'm', .polarity = -1 } },
    .{ "vdmos", Type{ .letter = 'm', .name = "vdmos" } },        .{ "npn", Type{ .letter = 'q' } },
    .{ "pnp", Type{ .letter = 'q', .polarity = -1 } },           .{ "d", Type{ .letter = 'd' } },
    .{ "njf", Type{ .letter = 'j' } },                           .{ "pjf", Type{ .letter = 'j', .polarity = -1 } },
    .{ "nmf", Type{ .letter = 'z' } },                           .{ "pmf", Type{ .letter = 'z', .polarity = -1 } },
    .{ "nhfet", Type{ .letter = 'z' } },                         .{ "phfet", Type{ .letter = 'z', .polarity = -1 } },
    .{ "r", Type{ .letter = 'r' } },                             .{ "res", Type{ .letter = 'r' } },
    .{ "c", Type{ .letter = 'c' } },                             .{ "cap", Type{ .letter = 'c' } },
    // The names a deck written for OSDI loads its models under.
    .{ "psp103va", Type{ .letter = 'm', .name = "psp103" } },    .{ "psp103tva", Type{ .letter = 'm', .name = "psp103t" } },
    .{ "psp104va", Type{ .letter = 'm', .name = "psp104" } },    .{ "psp104tva", Type{ .letter = 'm', .name = "psp104t" } },
    .{ "bsim4va", Type{ .letter = 'm', .name = "bsim4va" } },    .{ "juncap200", Type{ .letter = 'd', .name = "juncap200" } },
    .{ "l_utsoi", Type{ .letter = 'm', .name = "l_utsoi" } },    .{ "diode_cmc", Type{ .letter = 'd', .name = "diode_cmc" } },
    .{ "hicuml2va", Type{ .letter = 'q', .name = "hicumL2_va" } }, .{ "hicuml0va", Type{ .letter = 'q', .name = "hicumL0" } },
    .{ "bjt505", Type{ .letter = 'q', .name = "mextram" } },     .{ "bjt505_va", Type{ .letter = 'q', .name = "mextram" } },
});

const levels = [_]struct { u8, f64, []const u8 }{
    .{ 'm', 1, "mos1" },       .{ 'm', 2, "mos2" },         .{ 'm', 3, "mos3" },        .{ 'm', 4, "bsim1" },
    .{ 'm', 5, "bsim2" },      .{ 'm', 6, "mos6" },         .{ 'm', 8, "bsim3" },       .{ 'm', 9, "mos9" },
    .{ 'm', 10, "bsimsoi_va" }, .{ 'm', 14, "bsim4va" },    .{ 'm', 49, "bsim3" },      .{ 'm', 54, "bsim4va" },
    .{ 'm', 55, "b3soifd" },   .{ 'm', 56, "b3soidd" },     .{ 'm', 58, "bsimsoi_va" }, .{ 'm', 68, "hisim2_va" },
    .{ 'm', 72, "bsimcmg" },   .{ 'm', 73, "hisimhv_va" },  .{ 'm', 76, "l_utsoi" },    .{ 'm', 77, "bsimbulk" },
    .{ 'm', 78, "bsimimg" },   .{ 'm', 1040, "psp103" },    .{ 'q', 1, "gummel_poon" }, .{ 'q', 2, "gummel_poon" },
    .{ 'q', 4, "vbic13_4t" },  .{ 'q', 9, "vbic13_4t" },    .{ 'q', 6, "mextram" },     .{ 'q', 8, "hicumL2_va" },
    .{ 'd', 1, "diode" },      .{ 'd', 3, "diode" },        .{ 'd', 6, "juncap200" },   .{ 'j', 1, "jfet" },
    .{ 'j', 2, "jfet2" },      .{ 'z', 1, "mes" },          .{ 'z', 2, "mesa" },        .{ 'z', 3, "mesa" },
    .{ 'z', 4, "mesa" },       .{ 'z', 5, "hfet1" },        .{ 'z', 6, "hfet2" },
};

// ---- tests ----

const testing = std.testing;

test "types and levels name ngspice's models" {
    // Oracle: the rows of `inpdomod.c`, by hand.
    try testing.expectEqual(@as(f64, -1), typeOf("PMOS").?.polarity);
    try testing.expectEqualStrings("bsim4va", nameOf('m', 54).?);
    try testing.expectEqual(@as(?[]const u8, null), nameOf('m', 57));
    try testing.expectEqualStrings("jtype", polarityOf("jfet").?);
    try testing.expectEqual(@as(?[]const u8, null), polarityOf("vdmos"));
    try testing.expectEqual(@as(?Type, null), typeOf("switch"));
}

test "a mobility in square centimetres is one in square metres, and one in metres stays" {
    // Oracle: `b4temp.c`: `if (u0 > 1.0) u0 /= 1.0e4`.
    var card = [_]device.Parameter{ .{ .name = "U0", .value = 100 }, .{ .name = "lu0", .value = 2 }, .{ .name = "ua", .value = 5 } };
    inMetres("bsim4va", &card);
    try testing.expectEqual([3]f64{ 0.01, 2e-4, 5 }, [3]f64{ card[0].value, card[1].value, card[2].value });
    inMetres("bsim4va", &card);
    try testing.expectEqual(@as(f64, 0.01), card[0].value);
}
