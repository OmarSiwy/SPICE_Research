//! What a deck says before there is a circuit: its options, its temperature,
//! and of its analysis cards what the circuit has to be made for, in; the
//! settings it is made under and the core's own options out.
//! Cites: ngspice 47 `spicelib/analysis/cktsopt.c` (the names); HSPICE's names for four of them; ESpice
//! `src/frontend/analysis_options.zig` (which of ngspice's the language has).
//!
//! Contents:
//! - `pub const Asked = struct`: what the options say.
//! - `pub fn read(evaluator: *Evaluator) Error!Asked`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const names = @import("reader").names;
const exec = @import("exec");
const periodic = @import("periodic.zig");
const Code = @import("reader").notes.Code;
const Control = @import("reader").outline.Control;
const Cursor = @import("reader").cursor.Cursor;
const Evaluator = @import("reader").expression.Evaluator;
const Notes = @import("reader").notes.Notes;
const unlessRefused = @import("reader").notes.unlessRefused;
const Place = @import("reader").cursor.Place;
const Row = @import("session.zig").Row;
const Settings = @import("netlist").elaborate.Settings;
const Error = Notes.Error;

/// What the options say, before there is a circuit.
pub const Asked = struct {
    settings: Settings = .{},
    accuracy: core.Accuracy = .{},
    method: @FieldType(Row("tran"), "method") = .trapezoid,
    /// Our steps; ngspice's for a deck that names `trtol`, which is the factor of ngspice's own test (docs/DECISIONS.md SC28).
    grid: @FieldType(Row("tran"), "grid") = .own,
    damping: f64 = 0.5,
    /// Whether no method is to go over order one.
    first_order: bool = false,
    /// The longest step of a transient that names none; 0 for ngspice's own bound.
    longest: f64 = 0,
    /// Of `gshunt`, which stands beside an `rshunt`.
    siemens: f64 = 0,
    /// Whether equal parts of the circuit are run once.
    folds: bool = true,
    /// Where its transients run; null leaves it to whoever runs the deck.
    evaluate: ?exec.Backend = null,
    /// Whether a `.save` names what is kept, and whether any card may name a source's current, or everything.
    saves: bool = false,
    currents: bool = false,
};

/// The options this reader looks at itself; the core's own are the fields of `core.Accuracy`.
const Option = enum { scale, temp, tnom, wnflag, rshunt, gshunt, cshunt, delmax, maxord, xmu, fold };

/// Options of ngspice's that change an answer, which ESpice does not have either, and what does the same. Nothing is changed by a zero.
const unbuilt = [_][2][]const u8{
    .{ "defw", "write 'w=' on each transistor" },
    .{ "defl", "write 'l=' on each transistor" },
    .{ "defad", "write 'ad=' on each transistor" },
    .{ "defas", "write 'as=' on each transistor" },
    .{ "rseries", "put a resistor in series with each coil" },
    .{ "diode_rser", "write 'rs=' on the .model of each diode" },
    .{ "diode_cj0", "write 'cjo=' on the .model of each diode" },
    .{ "ramptime", "let each source begin with a ramp of its own" },
    .{ "badmos3", "without it level 3 is ngspice's corrected one" },
};

/// Reads the option and temperature cards, and the step and end of the first
/// transient. An option nothing here reads is named once and set aside.
pub fn read(evaluator: *Evaluator) Error!Asked {
    var asked: Asked = .{};
    var rests = false;
    for (evaluator.outline.controls.items) |control| {
        var cursor = evaluator.outline.files.at(control.rest);
        try unlessRefused(option(evaluator, control, &cursor, &asked, &rests), {});
    }
    for (evaluator.outline.controls.items) |control| if (control.kind == .temperature) {
        var cursor = evaluator.outline.files.at(control.rest);
        asked.settings.temperature = try unlessRefused(evaluator.value(&cursor), asked.settings.temperature);
    };
    asked.settings.rests = rests;
    if (asked.first_order) asked.method = .backward_euler;
    asked.settings.gmin = asked.accuracy.gmin;
    asked.settings.reltol = asked.accuracy.reltol;
    asked.settings.abstol = asked.accuracy.abstol;
    asked.settings.vntol = asked.accuracy.vntol;
    if (core.accuracy.invalidOption(asked.accuracy)) |name| {
        for (evaluator.outline.controls.items) |control| if (control.kind == .option) {
            try evaluator.notes.fault(&evaluator.outline.files, .value, control.card, "'{t}' is out of its range", .{name});
            break;
        };
    }
    asked.settings.shunt += asked.siemens;
    try evaluator.notes.settled();
    return asked;
}

// ---- private ----

fn option(evaluator: *Evaluator, control: Control, cursor: *Cursor, asked: *Asked, rests: *bool) Error!void {
    switch (control.kind) {
        .op, .dc, .ac, .noise, .tf, .sens, .pz, .sp, .dcmatch, .dcsens, .acmatch => {
            rests.* = true;
            asked.settings.noise = asked.settings.noise or control.kind == .noise;
            asked.settings.sensitivity = asked.settings.sensitivity or control.kind == .sens;
            asked.settings.names = asked.settings.names or control.kind == .noise or control.kind == .sens;
            asked.settings.moves = asked.settings.moves or control.kind == .ac or control.kind == .noise or control.kind == .pz or control.kind == .sp or control.kind == .acmatch;
        },
        .trannoise => {
            asked.settings.noise = true;
            asked.settings.names = true;
        },
        // The sources move as in a transient of one period.
        .pss, .hb, .qpss, .pac, .hbac, .pnoise, .hbnoise, .ptdnoise, .pxf, .hbxf => {
            asked.settings.moves = true;
            asked.settings.noise = asked.settings.noise or control.kind == .pnoise or control.kind == .hbnoise or control.kind == .ptdnoise;
            asked.settings.names = asked.settings.names or asked.settings.noise;
            const tone = try periodic.toneOf(evaluator, control) orelse return;
            if (asked.settings.clock == null) asked.settings.clock = .{ .step = 1 / (100 * tone), .end = 1 / tone };
        },
        .temperature => {}, // read last, below: it holds over `.option temp`, wherever the two stand, as in ngspice
        .tran => {
            asked.settings.moves = true;
            const step = try evaluator.value(cursor);
            const end = try evaluator.value(cursor);
            if (!(step > 0) or !(end > 0) or !std.math.isFinite(end)) return evaluator.refuse(.value, control.card, "a transient's step and end are positive", .{});
            if (asked.settings.clock == null) asked.settings.clock = .{ .step = step, .end = end };
            while (cursor.item()) |item| {
                if (std.ascii.isAlphabetic(cursor.peek())) {
                    // Taken first: an `or` that knows its answer would leave the word, and this loop has no end then.
                    const word = cursor.name();
                    asked.settings.starts = asked.settings.starts or word == comptime names.of("uic");
                } else cursor.skipUnbroken();
                assert(cursor.at > item.place.at);
            }
        },
        .option => while (cursor.item()) |item| {
            // An option without a value is a switch.
            const key = if (item.key != 0) item.key else cursor.name();
            const name = names.spelled(&key);
            if (item.key != 0 and std.mem.eql(u8, name, "method")) {
                const word = cursor.word();
                asked.method = if (std.ascii.startsWithIgnoreCase(word, "trap")) .trapezoid else if (std.ascii.startsWithIgnoreCase(word, "gear") or std.ascii.eqlIgnoreCase(word, "bdf")) .gear2 else return evaluator.refuse(.unsupported, item.place, "no method is called '{s}'", .{word});
                continue;
            }
            if (item.key != 0 and std.mem.eql(u8, name, "evaluate")) {
                const word = cursor.word();
                asked.evaluate = std.meta.stringToEnum(exec.Backend, word) orelse return evaluator.refuse(.unsupported, item.place, "a transient runs on 'cpu', 'cuda' or 'hip', and not on '{s}'", .{word});
                continue;
            }
            const settings = &asked.settings;
            const missing = for (unbuilt) |row| {
                if (std.mem.eql(u8, name, row[0])) break row;
            } else null;
            if (missing) |row| {
                if (item.key == 0 or try evaluator.value(cursor) != 0) return evaluator.refuse(.unsupported, item.place, "option '{s}' is ngspice's, would change the answer and is not built: {s}", .{ row[0], row[1] });
                continue;
            }
            if (item.key != 0) {
                if (std.meta.stringToEnum(Option, name)) |known| {
                    const value = try evaluator.value(cursor);
                    switch (known) {
                        .scale => settings.scale = value,
                        .temp => settings.temperature = value,
                        .tnom => settings.nominal = value,
                        .wnflag => settings.by_finger = value != 0,
                        .rshunt => settings.shunt = 1 / value,
                        .gshunt => asked.siemens = value,
                        .cshunt => settings.shunt_farads = value,
                        .delmax => asked.longest = value,
                        .fold => asked.folds = value != 0,
                        .maxord => {
                            if (!(value >= 1 and value <= 6 and value == @trunc(value))) return evaluator.refuse(.value, item.place, "'maxord' is a whole number from 1 to 6", .{});
                            if (value > 2) try evaluator.notes.warn(&evaluator.outline.files, .ignored, item.place, "no method goes over order 2, in ngspice neither: 'maxord={d}' is 2", .{value});
                            asked.first_order = value == 1;
                        },
                        .xmu => {
                            if (!(value >= 0 and value <= 0.5)) return evaluator.refuse(.value, item.place, "'xmu' is 0 to 0.5: above that a ringing grows from step to step", .{});
                            asked.damping = value;
                        },
                    }
                    continue;
                }
                if (std.mem.eql(u8, name, "trtol")) asked.grid = .ngspice;
                if (try accuracy(evaluator, cursor, &asked.accuracy, name)) continue;
                cursor.skipUnbroken();
            }
            if (!isSettled(name)) try evaluator.notes.warn(&evaluator.outline.files, .ignored, item.place, "option '{s}' is not read", .{evaluator.outline.files.wordAt(item.place)});
        },
        // A value inside a device is asked for by the device's name.
        .save, .probe, .print, .measure, .four, .fft => {
            asked.saves = asked.saves or control.kind == .save;
            asked.currents = asked.currents or evaluator.outline.keeps_all;
            while (cursor.peek() != 0) : (cursor.at += 1) {
                const rest = cursor.text[cursor.at..cursor.end];
                switch (rest[0]) {
                    '@' => {
                        asked.settings.names = true;
                        asked.currents = true;
                    },
                    '#' => asked.currents = true,
                    'i', 'I' => asked.currents = asked.currents or std.mem.startsWith(u8, std.mem.trimStart(u8, rest[1..], " \t"), "("),
                    'a', 'A' => asked.currents = asked.currents or std.ascii.startsWithIgnoreCase(rest, "all"),
                    else => {},
                }
            }
        },
        .initial, .nodeset, .step, .moments, .optimize => {},
        .scatter => rests.* = true,
    }
}

/// Sets the field of the core's options called `name`; false when there is none.
fn accuracy(evaluator: *Evaluator, cursor: *Cursor, into: *core.Accuracy, written: []const u8) Error!bool {
    // HSPICE's names for four of them.
    const others: std.StaticStringMap([]const u8) = .initComptime(.{ .{ "relv", "reltol" }, .{ "absv", "vntol" }, .{ "absi", "abstol" }, .{ "gmindc", "gmin" } });
    const name = others.get(written) orelse written;
    inline for (@typeInfo(core.Accuracy).@"struct".field_names) |field| if (std.mem.eql(u8, name, field)) {
        const at = cursor.place();
        const value = try evaluator.value(cursor);
        const Field = @FieldType(core.Accuracy, field);
        if (Field == f64) {
            @field(into, field) = value;
        } else {
            if (!(value >= 0 and value <= std.math.maxInt(Field)) or value != @trunc(value)) return evaluator.refuse(.value, at, "'{s}' is a count", .{name});
            @field(into, field) = @intFromFloat(value);
        }
        return true;
    };
    return false;
}

/// Options that change no answer here: the solver ngspice is told to use, what it prints; `noopac`, which leaves out the operating point of a
/// linear circuit alone; and `seed`, which `passes.zig` reads.
fn isSettled(name: []const u8) bool {
    for ([_][]const u8{ "klu", "sparse", "numdgt", "nopage", "noacct", "acct", "list", "node", "nomod", "opts", "post", "probe", "ingold", "filetype", "noopac", "seed" }) |known| {
        if (std.mem.eql(u8, known, name)) return true;
    }
    return false;
}
