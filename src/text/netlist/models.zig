//! Which of the engine's models a `.model` card means, and what a card's
//! values are called there: a letter, a type and a LEVEL in; a model of this
//! build, or why there is none, out.
//! Cites: ngspice 47 `spicelib/parser/inpdomod.c` (the types and levels);
//! ESpice `docs/using/devices.md` (the numbers ngspice does not have: 1040,
//! HSPICE's 6 and 72 to 78); ngspice `spicelib/devices/*/*mpar.c` and
//! `bsim4/b4temp.c` (the units a card's values are taken in).
//!
//! Contents:
//! - `pub const Type = struct`: what a `.model`'s type says.
//! - `pub const saturation_least`: the least saturation current of a diode.
//! - `pub const of_release`: what a silent card is worth in ngspice's release of a model, by model.
//! - `pub const bounded`: the models that hold their temperature between two of their own.
//! - `pub const nominal`: the models that do not ask for `.options tnom` themselves.
//! - `pub const carriers`: the words that say an n-channel from a p-channel.
//! - `pub const cold_readers`: the models that read their temperature's node when cold.
//! - `pub const unread`: what ngspice's models do not read of a card, by model.
//! - `pub const idle`: what the engine's models take and do nothing with, by model.
//! - `pub const since_3_2`: what ngspice's BSIM3 of 3.1 leaves out of a card.
//! - `pub const manners`: the words that stand alone in an `ltra` model.
//! - `pub const before_4_8`: what ngspice's older BSIM4 take otherwise of a card, by version.
//! - `pub const noisy`: what acts only where the deck asks for a noise, by model.
//! - `pub fn typeOf(word: []const u8) ?Type`
//! - `pub fn nameOf(letter: u8, level: f64) ?[]const u8`
//! - `pub fn kindOf(name: []const u8) ?device.Kind`
//! - `pub fn polarityOf(name: []const u8) ?[]const u8`
//! - `pub fn synonymOf(model: []const u8, written: []const u8) ?[]const u8`
//! - `pub fn isMissing(model: []const u8, written: []const u8) bool`
//! - `pub fn inUnits(name: []const u8, version: f64, parameters: []device.Parameter) void`
//! - `pub fn isShaped(name: []const u8) bool`
//! - `pub fn isWarm(model: []const u8) bool`
//! - `pub fn culprit(arena: Allocator, gpa: Allocator, kind: device.Kind, parameters: []const device.Parameter, failure: device.CardError) Allocator.Error![]const u8`

const std = @import("std");
const Allocator = std.mem.Allocator;
const device = @import("device");

/// The least saturation current of a diode's card: ngspice raises any other to it.
pub const saturation_least = 1e-28;

/// What a `.model`'s type says: the letter its elements open with, the sign
/// of its carriers where the type says it, else the model's own default
/// holds, -1 in `r3_cmc`, and the model itself where the type names one.
pub const Type = struct { letter: u8, polarity: ?f64 = null, name: ?[]const u8 = null };

/// What a silent card is worth in the release of a model it is written for, where the engine's release takes another value: of
/// every card, of one that is no depletion transistor (`codep`), or of a p-channel.
/// HiSIM2 is 2.8.0 in ngspice (`hsm2set.c`), 3.2.0 here.
pub const of_release = [_]struct { model: []const u8, name: []const u8, value: f64, of: enum { every, enhancement, holes } = .every }{
    .{ .model = "hisim2_va", .name = "muecb0", .value = 1e3 },
    .{ .model = "hisim2_va", .name = "muecb1", .value = 100 },
    .{ .model = "hisim2_va", .name = "muesr1", .value = 1e15, .of = .enhancement },
    .{ .model = "hisim2_va", .name = "mueph1", .value = 9e3, .of = .holes },
    .{ .model = "hisim2_va", .name = "depleak", .value = 0.5 },
    .{ .model = "hisim2_va", .name = "cvbk", .value = 0 },
    // Whatever `.option tnom` says.
    .{ .model = "hisim2_va", .name = "tnom", .value = 27 },
    // VBIC is 1.2 there, which has no bounds of its temperature; 1.3, here, has -100 and 500 degrees. These are the widest it takes.
    .{ .model = "vbic13_4t", .name = "tminclip", .value = bounded[0].least },
    .{ .model = "vbic13_4t", .name = "tmaxclip", .value = bounded[0].most },
};

/// The models whose text holds the temperature of a device between two of its own, in degrees Celsius, and answers as at the nearer one beyond.
pub const bounded = [_]struct { model: []const u8, least: f64, most: f64 }{
    .{ .model = "vbic13_4t", .least = -250, .most = 1000 },
    .{ .model = "hicumL2_va", .least = -200, .most = 326.85 },
    .{ .model = "hicumL0", .least = -100, .most = 326.85 },
    .{ .model = "asmesd", .least = -100, .most = 1026.85 },
    .{ .model = "asmesd_dio", .least = -100, .most = 1026.85 },
};

/// The models whose text has 27 degrees for a card that says no `tnom`, where the deck's `.options tnom` is meant, as by every other
/// of a level (of HICUM ngspice's C has it, `hicum2setup.c:42`).
pub const nominal = [_][]const u8{ "hicumL2_va", "bsimcmg" };

/// The words by which a card, not its type, may say an n-channel from a p-channel: ngspice's flags, which turn a transistor
/// whatever their value, and those of modules.
pub const carriers = [_][]const u8{ "type", "devtype", "nmos", "pmos", "npn", "pnp", "njf", "pjf", "nmf", "pmf", "nhfet", "phfet", "nchan", "pchan" };

/// The models whose card without self-heating still adds what stands on their temperature's node, in ngspice; the engine grounds it.
pub const cold_readers = [_][]const u8{ "asmesd", "asmesd_dio" };

/// A model and a parameter the engine's has and ngspice's does not read on a `.model`.
pub const unread = [_][3][]const u8{
    .{ "hfet1", "tnom", "" },
    .{ "hfet2", "tnom", "" },
    .{ "mesa", "tnom", "" },
    .{ "bsim1", "temp", "" },
    // `inp2q.c` ties the fifth node to ground where a transistor names four.
    .{ "vbic13_4t", "rth", " for a transistor of four nodes: ngspice heats one that names a fifth, its temperature, and none can here" },
};

/// What the engine's model takes, on the card or on the element, and does nothing with, where ngspice's has another transistor:
/// BSIM4's channel whose charge comes late, in time and in small signals. Refused where it is not zero.
pub const idle = [_][2][]const u8{ .{ "bsim4va", "trnqsmod" }, .{ "bsim4va", "acnqsmod" } };

/// What ngspice's BSIM3 of 3.1 (`b3v1.c`) does not know of a card and 3.2.4's does: it leaves them out with a warning.
pub const since_3_2 = "acde alpha1 ijth lacde lalpha1 llc lmoin lnoff lvfb lvoffcv lwc lwlc moin noff pacde palpha1 pmoin pnoff pvfb pvoffcv " ++
    "tcj tcjsw tcjswg toxm tpb tpbsw tpbswg vfb voffcv wacde walpha1 wlc wmoin wnoff wvfb wvoffcv wwc wwlc xl xw";

/// What ngspice 47's BSIM4 of a version under the first number (`bsim4v5` to `bsim4v7`) takes otherwise than its 4.8, or does not know, where the
/// value is over the second: each name alone moved a current by over 2e-4, or is missing in that version's table and acts only off TNOM or beside another.
/// What the name of a mode has already said is not here: MTRLMOD's thirteen, MOBMOD 3's two.
pub const before_4_8 = [_]struct { f64, f64, []const u8 }{
    .{ 4.8, 3, "mobmod" },
    .{ 4.8, 1, "rgeomod" },
    .{ 4.8, 0, "mtrlmod" },
    .{ 4.7, 0, "dmcgt dvtp2 dvtp3 dvtp4 dvtp5 gidlmod igcmod teta0 tnfactor tvoffcv" },
    .{ 4.6, 2, "mobmod tempmod" },
    .{ 4.6, 0, "ados agisl aigd aigs bdos bgisl bigd bigs cgisl cigd cigs cvchargemod dlcigd egisl geomod jtweff njtsd njtsswd njtsswgd tnjtsd tnjtsswd tnjtsswgd voffcvl" },
};

/// A model and a parameter that ngspice 47 reads in a noise analysis alone (`b4noi.c`), or for one: `b4set.c` makes
/// the two nodes of TNOIMOD 1 only where the deck has a `.noise`, and the engine's model makes them for every card
/// that says 1. Without a noise in the deck they say nothing, and are taken out.
pub const noisy = [_][2][]const u8{ .{ "bsim4va", "tnoimod" }, .{ "bsim4va", "idovvds" } };

/// The words that stand alone in an `ltra` model (`ltra.c`): how ngspice steps and what it does with the past of a line, which
/// the core does its own way.
pub const manners: std.StaticStringMap(void) = .initComptime(.{
    .{"nocontrol"}, .{"steplimit"}, .{"nosteplimit"}, .{"lininterp"}, .{"quadinterp"}, .{"mixedinterp"}, .{"truncnr"}, .{"truncdontcut"},
});

const types: std.StaticStringMap(Type) = .initComptime(.{
    .{ "nmos", Type{ .letter = 'm', .polarity = 1 } },                    .{ "pmos", Type{ .letter = 'm', .polarity = -1 } },
    .{ "vdmosn", Type{ .letter = 'm', .polarity = 1, .name = "vdmos" } }, .{ "vdmosp", Type{ .letter = 'm', .polarity = -1, .name = "vdmos" } },
    .{ "vdmos", Type{ .letter = 'm', .name = "vdmos" } },                 .{ "npn", Type{ .letter = 'q', .polarity = 1 } },
    .{ "pnp", Type{ .letter = 'q', .polarity = -1 } },                    .{ "d", Type{ .letter = 'd' } },
    .{ "njf", Type{ .letter = 'j', .polarity = 1 } },                     .{ "pjf", Type{ .letter = 'j', .polarity = -1 } },
    .{ "nmf", Type{ .letter = 'z', .polarity = 1 } },                     .{ "pmf", Type{ .letter = 'z', .polarity = -1 } },
    .{ "nhfet", Type{ .letter = 'z', .polarity = 1 } },                   .{ "phfet", Type{ .letter = 'z', .polarity = -1 } },
    .{ "r", Type{ .letter = 'r' } },                                      .{ "res", Type{ .letter = 'r' } },
    .{ "c", Type{ .letter = 'c' } },                                      .{ "cap", Type{ .letter = 'c' } },
    .{ "l", Type{ .letter = 'l' } },                                      .{ "ind", Type{ .letter = 'l' } },
    .{ "ltra", Type{ .letter = 'o' } },                                   .{ "txl", Type{ .letter = 'y' } },
    .{ "urc", Type{ .letter = 'u' } },                                    .{ "sw", Type{ .letter = 's', .name = "ideal_switch" } },
    .{ "csw", Type{ .letter = 'w', .name = "ideal_switch" } },
    // The names a deck written for OSDI loads its models under.
    .{ "psp103va", Type{ .letter = 'm', .name = "psp103" } },             .{ "psp103tva", Type{ .letter = 'm', .name = "psp103t" } },
    .{ "mosvar", Type{ .letter = 'n', .name = "mosvar" } },
    // Known by name, and in no build: a card of one says so.
    .{ "stops", Type{ .letter = 'n', .name = "stops" } },                 .{ "pspnqs103va", Type{ .letter = 'n', .name = "psp103_nqs" } },
    .{ "pspnqs104va", Type{ .letter = 'n', .name = "psp104_nqs" } },
    .{ "r3_cmc", Type{ .letter = 'n', .name = "r3_cmc" } },               .{ "psp104va", Type{ .letter = 'm', .name = "psp104" } },
    .{ "psp104tva", Type{ .letter = 'm', .name = "psp104t" } },           .{ "bsim4va", Type{ .letter = 'm', .name = "bsim4va" } },
    .{ "juncap200", Type{ .letter = 'd', .name = "juncap200" } },         .{ "l_utsoi", Type{ .letter = 'm', .name = "l_utsoi" } },
    .{ "hisim2_va", Type{ .letter = 'm', .name = "hisim2_va" } },
    .{ "diode_cmc", Type{ .letter = 'd', .name = "diode_cmc" } },         .{ "hicuml2va", Type{ .letter = 'q', .name = "hicumL2_va" } },
    .{ "hicuml0va", Type{ .letter = 'q', .name = "hicumL0" } },           .{ "bsimcmg_va", Type{ .letter = 'm', .name = "bsimcmg" } },   .{ "bjt505t_va", Type{ .letter = 'n', .name = "mextram_t" } },
    .{ "asmesd", Type{ .letter = 'n', .name = "asmesd" } },        .{ "asmesd_dio", Type{ .letter = 'n', .name = "asmesd_dio" } },
    .{ "r2_cmc", Type{ .letter = 'n', .name = "r2_cmc" } },
    .{ "bjt505", Type{ .letter = 'q', .name = "mextram" } },
    .{ "bjt505_va", Type{ .letter = 'q', .name = "mextram" } },
});

const levels = [_]struct { u8, f64, []const u8 }{
    .{ 'm', 1, "mos1" },        .{ 'm', 2, "mos2" },        .{ 'm', 3, "mos3" },        .{ 'm', 4, "bsim1" },
    .{ 'm', 5, "bsim2" },       .{ 'm', 6, "mos6" },        .{ 'm', 8, "bsim3" },       .{ 'm', 9, "mos9" },
    .{ 'm', 10, "bsimsoi_va" }, .{ 'm', 14, "bsim4va" },    .{ 'm', 49, "bsim3" },      .{ 'm', 54, "bsim4va" },
    .{ 'm', 55, "b3soifd" },    .{ 'm', 56, "b3soidd" },    .{ 'm', 58, "bsimsoi_va" }, .{ 'm', 68, "hisim2_va" },
    .{ 'm', 72, "bsimcmg" },    .{ 'm', 73, "hisimhv_va" }, .{ 'm', 76, "l_utsoi" },    .{ 'm', 77, "bsimbulk" },
    .{ 'm', 78, "bsimimg" },    .{ 'm', 1040, "psp103" },   .{ 'q', 1, "gummel_poon" }, .{ 'q', 2, "gummel_poon" },
    .{ 'q', 4, "vbic13_4t" },   .{ 'q', 9, "vbic13_4t" },   .{ 'q', 6, "mextram" },     .{ 'q', 8, "hicumL2_va" },
    .{ 'd', 1, "diode" },       .{ 'd', 3, "diode" },       .{ 'd', 6, "juncap200" },   .{ 'j', 1, "jfet" },
    .{ 'j', 2, "jfet2" },       .{ 'z', 1, "mes" },         .{ 'z', 2, "mesa" },        .{ 'z', 3, "mesa" },
    .{ 'z', 4, "mesa" },        .{ 'z', 5, "hfet1" },       .{ 'z', 6, "hfet2" },
};

/// Per model `written=read`, from the parameter tables of ngspice 47
/// (`spicelib/devices/*/`, two names with one number, where the engine's
/// source has one of them); `*` is any model, asked last.
const synonyms = [_][2][]const u8{
    .{ "diode", "tref=tnom trs1=trs cj0=cjo cj=cjo pb=vj ik=ikf nz=nbv ctc=cta tvj=tpb vb=bv vrb=bv var=bv ib=ibv tbv1=tcv" },
    .{ "gummel_poon", "c2=ise c4=isc tref=tnom va=vaf ik=ikf vb=var vje=pe me=mje vjc=pc mc=mjc csub=cjs ccs=cjs vjs=ps ms=mjs trb=trb1 trc=trc1 tre=tre1 nk=nkf" },
    // One model for both: the control of a W is its amperes as volts (`place.zig`).
    .{ "ideal_switch", "it=vt ih=vh" },
    .{ "vbic13_4t", "tref=tnom v0=vo cbe0=cbeo cbc0=cbco qc0=qco xv0=xvo" },
    .{ "jfet2", "vbi=pb" },
    .{ "mesa", "tphib=phib1 tggr=xchi alphat=tvto" },
    .{ "vdmos", "vth0=vto vtotc=tcvth bex=mu m=mj" },
    .{ "bsim3", "vtho=vth0 lvtho=lvth0 wvtho=wvth0 pvtho=pvth0" },
    .{ "bsim4va", "vtho=vth0 lvtho=lvth0 wvtho=wvth0 pvtho=pvth0 delvt0=delvto min=minsd" },
    .{ "*", "vt0=vto" },
};

/// What stands in the place of a card's value: the least or the most there is, so many times it, its size without a sign, or for a 1 what is beside it.
const Correction = union(enum) { least: f64, most: f64, times: f64, magnitude, beside: f64 };

/// What ngspice's set-up puts in the place of a card's value before it works with it, or what its units are, by models and parameter.
const corrected = [_]struct { models: []const []const u8, name: []const u8, how: Correction }{
    .{ .models = &.{"diode"}, .name = "xom", .how = .{ .times = 1e-10 } },
    .{ .models = &.{"diode"}, .name = "xoi", .how = .{ .times = 1e-10 } },
    // `diosetup.c:230`, `vdmosset.c:251`.
    .{ .models = &.{ "diode", "vdmos" }, .name = "is", .how = .{ .least = saturation_least } },
    // A current that breaks down too low is raised to what flows there anyway, zero too; the engine's takes none that is zero.
    .{ .models = &.{"diode"}, .name = "ibv", .how = .{ .least = saturation_least } },
    // `vdmostemp.c:140`: makers write a p channel's with its sign.
    .{ .models = &.{"vdmos"}, .name = "bv", .how = .magnitude },
    // `bjtsetup.c:335`.
    .{ .models = &.{"gummel_poon"}, .name = "nkf", .how = .{ .most = 1 } },
    // `bjttemp.c:59`; `jfettemp.c:64`, `jfet2temp.c:70`, `vdmosset.c`. The others' C divides by 1 - fc, and a 1 says that the junction's law holds up to its potential.
    .{ .models = &.{ "gummel_poon", "diode", "mos1", "mos2", "mos3", "mos6", "mos9" }, .name = "fc", .how = .{ .most = 0.9999 } },
    .{ .models = &.{"diode"}, .name = "fcs", .how = .{ .most = 0.9999 } },
    .{ .models = &.{ "jfet", "jfet2", "vdmos" }, .name = "fc", .how = .{ .most = 0.95 } },
    // A grading of 1 has a logarithm for its charge, where C and the engine's text divide by 0. Nearer to 1 its rounding moves a transient's steps.
    .{ .models = &.{ "diode", "vdmos" }, .name = "m", .how = .{ .beside = 0.9999 } },
    .{ .models = &.{ "vdmos", "mos1", "mos2", "mos3", "mos6", "mos9", "bsim3" }, .name = "mj", .how = .{ .beside = 0.9999 } },
    .{ .models = &.{ "diode", "mos1", "mos2", "mos3", "mos6", "mos9", "bsim3" }, .name = "mjsw", .how = .{ .beside = 0.9999 } },
};

/// Per model what ngspice 47's reads and the engine's has no parameter for:
/// `research/frontend/missing.py` finds them and fails where this list and
/// the engine's models differ; the names it leaves out, each with its reason,
/// are in that script. A dependence on length or width needs no row.
const missing = [_][2][]const u8{
    .{ "diode", "rsw ttt1 ttt2 vp" },
    .{ "hfet1", "delf fgds kappa rf ri" },
    .{ "mos6", "nvth" },
    .{ "vdmos", "vp" },
    .{ "bsim3", "lmlt" },
    .{ "b3soifd", "shmod" },
    .{ "b3soidd", "shmod" },
    .{ "bsim4va", "gidlclamp idovvds ketac lketac pketac wketac mult_i mult_q" },
};

/// Whether the last terminal of `model` is its temperature, which an element need not name: a node of its own then,
/// held at the circuit's temperature by a card without self-heating.
pub fn isWarm(model: []const u8) bool {
    const warm = [_][]const u8{ "bsimcmg", "hicumL2_va", "hicumL0", "psp103t", "psp104t", "l_utsoi" };
    return for (warm) |name| {
        if (std.mem.eql(u8, name, model)) break true;
    } else false;
}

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
        .{ "ty", &.{"vdmos"} },
    }) |row| for (row[1]) |model| if (std.mem.eql(u8, model, name)) return row[0];
    for ([_][]const u8{ "mesa", "diode", "juncap200", "ideal_switch" }) |model| if (std.mem.eql(u8, model, name)) return null;
    return "type";
}

/// What model `model` calls the parameter ngspice also spells `written`; null
/// for a name with one spelling. ngspice's tables give both one number.
pub fn synonymOf(model: []const u8, written: []const u8) ?[]const u8 {
    for (synonyms) |row| {
        if (std.mem.findScalar(u8, row[0], '*') == null and !std.mem.eql(u8, row[0], model)) continue;
        var pairs = std.mem.tokenizeScalar(u8, row[1], ' ');
        while (pairs.next()) |pair| {
            const split = std.mem.findScalar(u8, pair, '=').?;
            if (std.ascii.eqlIgnoreCase(pair[0..split], written)) return pair[split + 1 ..];
        }
    }
    return null;
}

/// Whether ngspice's model reads `written`, in any case, and the engine's `model` has nothing like it.
pub fn isMissing(model: []const u8, written: []const u8) bool {
    for (missing) |row| {
        if (!std.mem.eql(u8, row[0], model)) continue;
        var words = std.mem.tokenizeScalar(u8, row[1], ' ');
        while (words.next()) |word| if (std.ascii.eqlIgnoreCase(word, written)) return true;
    }
    return false;
}

/// Turns a card's values into the units its engine model reads, and into those that ngspice's set-up puts in their place (`corrected`):
/// a diode's oxides from angstrom into metres; a body diode's breakdown into a positive one; BSIM4's concentrations from one per cubic metre into one per cubic
/// centimetre where they are too large to be that; and its mobility in square
/// centimetres into square metres, its dependences on length and width with
/// it. ngspice does so to the mobility at hand, which is above one exactly
/// where the card's is. `version` is the card's: before 4.8
/// ngspice's limit for two of the concentrations is ten times higher.
pub fn inUnits(name: []const u8, version: f64, parameters: []device.Parameter) void {
    for (corrected) |row| {
        for (row.models) |model| {
            if (std.mem.eql(u8, model, name)) break;
        } else continue;
        for (parameters) |*parameter| {
            if (!std.ascii.eqlIgnoreCase(parameter.name, row.name)) continue;
            parameter.value = switch (row.how) {
                .least => |least| @max(parameter.value, least),
                .most => |most| @min(parameter.value, most),
                .times => |factor| parameter.value * factor,
                .magnitude => @abs(parameter.value),
                .beside => |one| if (parameter.value == 1) one else parameter.value,
            };
        }
    }
    if (!std.mem.eql(u8, name, "bsim4va")) return;
    const early: f64 = if (version < 4.75) 1.000001e24 else 1e23;
    const concentrations = [_]struct { []const u8, f64 }{ .{ "ndep", 1e20 }, .{ "nsd", early }, .{ "ngate", early } };
    for (parameters) |*parameter| {
        // `lngate`, how `ngate` changes with length: its limit is one in every release.
        const binned = std.mem.findScalar(u8, "lwp", std.ascii.toLower(parameter.name[0])) != null;
        for (concentrations) |row| {
            if (!std.ascii.eqlIgnoreCase(parameter.name[@intFromBool(binned)..], row[0])) continue;
            if (parameter.value > if (binned) @min(row[1], 1e23) else row[1]) parameter.value *= 1e-6;
        }
    }
    const mobilities = [_][]const u8{ "u0", "lu0", "wu0", "pu0" };
    var last: f64 = 0;
    for (parameters) |parameter| last = if (std.ascii.eqlIgnoreCase(parameter.name, "u0")) parameter.value else last;
    if (last <= 1) return;
    for (parameters) |*parameter| for (mobilities) |mobility| {
        if (std.ascii.eqlIgnoreCase(parameter.name, mobility)) parameter.value /= 1e4;
    };
}

/// Whether an `m` on a `.model` card shapes a curve, a junction's grading or
/// a drain's knee; in every other model it counts devices side by side, which
/// ngspice reads of an element alone.
pub fn isShaped(name: []const u8) bool {
    for ([_][]const u8{ "diode", "mesa", "hfet1", "hfet2", "juncap200", "diode_cmc", "vdmos" }) |model| if (std.mem.eql(u8, model, name)) return true;
    return false;
}

/// What of a card of `parameters` draws `failure` from the model `kind`, as `name=value`, in `arena`: the first that does so alone, else
/// every one without which the rest does not.
pub fn culprit(arena: Allocator, gpa: Allocator, kind: device.Kind, parameters: []const device.Parameter, failure: device.CardError) Allocator.Error![]const u8 {
    for (parameters) |parameter| {
        if (try refuses(gpa, kind, &.{parameter}, failure)) return arena.print("{s}={e}", .{ parameter.name, parameter.value });
    }
    var said: std.ArrayList(u8) = .empty;
    const others = try arena.dupe(device.Parameter, parameters[@min(1, parameters.len)..]);
    for (parameters, 0..) |parameter, at| {
        if (!try refuses(gpa, kind, others, failure)) try said.print(arena, "{s}{s}={e}", .{ if (said.items.len == 0) "" else " beside ", parameter.name, parameter.value });
        if (at < others.len) others[at] = parameter;
    }
    return if (said.items.len > 0) said.items else "no parameter alone, but all together";
}

// ---- private ----

/// Whether `kind` refuses a card of `parameters` by `failure`.
fn refuses(gpa: Allocator, kind: device.Kind, parameters: []const device.Parameter, failure: device.CardError) Allocator.Error!bool {
    gpa.free(device.prepare(gpa, kind, parameters, &.{}) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else err == failure);
    return false;
}

// ---- tests ----

const testing = std.testing;

test "types and levels name ngspice's models" {
    // Oracle: the rows of `inpdomod.c`, by hand.
    try testing.expectEqual(@as(f64, -1), typeOf("PMOS").?.polarity);
    try testing.expectEqualStrings("bsim4va", nameOf('m', 54).?);
    try testing.expectEqual(@as(?[]const u8, null), nameOf('m', 57));
    try testing.expectEqualStrings("jtype", polarityOf("jfet").?);
    try testing.expectEqual(@as(?[]const u8, null), polarityOf("mesa"));
    try testing.expectEqual(@as(?Type, null), typeOf("switch"));
}

test "a second spelling is the parameter ngspice gives the same number" {
    // Oracle: ngspice 47 `dio.c`, `bjt.c` and `mos1.c`, by hand: `vb` is a breakdown in one and an Early voltage in the other.
    try testing.expect(isMissing("vdmos", "VP") and isMissing("diode", "rsw") and !isMissing("diode", "is"));
    try testing.expectEqualStrings("bv", synonymOf("diode", "VB").?);
    try testing.expectEqualStrings("var", synonymOf("gummel_poon", "vb").?);
    // `vdmos.c:121`: a card's `m` is the body diode's grading.
    try testing.expectEqualStrings("mj", synonymOf("vdmos", "m").?);
    try testing.expectEqualStrings("vto", synonymOf("mos1", "VT0").?);
    // `jfet2parm.h`: both are number 131.
    try testing.expectEqualStrings("pb", synonymOf("jfet2", "vbi").?);
    try testing.expectEqual(@as(?[]const u8, null), synonymOf("mos1", "vb"));
}

test "a mobility in square centimetres is one in square metres, and one in metres stays" {
    // Oracle: `b4temp.c`: `if (u0 > 1.0) u0 /= 1.0e4`.
    var card = [_]device.Parameter{ .{ .name = "U0", .value = 100 }, .{ .name = "lu0", .value = 2 }, .{ .name = "ua", .value = 5 } };
    inUnits("bsim4va", 4.8, &card);
    try testing.expectEqual([3]f64{ 0.01, 2e-4, 5 }, [3]f64{ card[0].value, card[1].value, card[2].value });
    inUnits("bsim4va", 4.8, &card);
    try testing.expectEqual(@as(f64, 0.01), card[0].value);
}

test "a concentration per cubic metre is one per cubic centimetre from the limit of its release on" {
    // Oracle: ngspice 47, `print @n1[ngate]` and the others with 17 digits, a BSIM4 card a release and a value.
    // 1.0000000000000001e23 is how it reads `1e+23`, and 9.9999999999999992e22 how it reads `1.0e+23`.
    for ([_]struct { f64, f64, [4]f64 }{
        .{ 4.5, 1.0000000000000001e23, .{ 1.0000000000000001e23, 1.0000000000000001e23, 2e14, 1e17 } },
        .{ 4.5, 9.9999999999999992e22, .{ 9.9999999999999992e22, 9.9999999999999992e22, 2e14, 9.9999999999999992e22 } },
        .{ 4.7, 5.0000000000000006e23, .{ 5.0000000000000006e23, 5.0000000000000006e23, 2e14, 5.0000000000000006e17 } },
        .{ 4.7, 2e24, .{ 2e18, 2e18, 2e14, 2e18 } },
        .{ 4.8, 1.0000000000000001e23, .{ 1e17, 1e17, 2e14, 1e17 } },
        .{ 4.8, 9.9999999999999992e22, .{ 9.9999999999999992e22, 9.9999999999999992e22, 2e14, 9.9999999999999992e22 } },
        .{ 4.8, 5.0000000000000006e23, .{ 5.0000000000000006e17, 5.0000000000000006e17, 2e14, 5.0000000000000006e17 } },
    }) |case| {
        var card = [_]device.Parameter{ .{ .name = "ngate", .value = case[1] }, .{ .name = "NSD", .value = case[1] }, .{ .name = "ndep", .value = 2e20 }, .{ .name = "lngate", .value = case[1] } };
        inUnits("bsim4va", case[0], &card);
        for (case[2], card) |wanted, found| try testing.expectApproxEqRel(wanted, found.value, 1e-15);
    }
}

test "a diode's oxides are in angstrom" {
    // Oracle: ngspice 47 on an AC of a diode with `xom=5000 xoi=2000 lm=wm=10u lp=wp=5u` and no junction:
    // 7.05141973e-8 S at 1 MHz, which is 3.9 e0 (100e-12/500e-9 + 25e-12/200e-9) times 2 pi 1e6.
    var card = [_]device.Parameter{ .{ .name = "xom", .value = 5000 }, .{ .name = "XOI", .value = 2000 } };
    inUnits("diode", 4.8, &card);
    try testing.expectApproxEqRel(@as(f64, 500e-9), card[0].value, 1e-15);
    try testing.expectApproxEqRel(@as(f64, 200e-9), card[1].value, 1e-15);
}
