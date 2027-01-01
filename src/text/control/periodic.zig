//! Circuits that repeat: the cards of the periodic steady state and of what
//! rests on it in, the core's rows out; and the core's results turned into
//! what the cards ask for: a period by its harmonics, and a response at the
//! sidebands as columns of one row a frequency.
//! `.pss` is solved by shooting, whose points are the steps of one period;
//! `.hb` and every card about small signals by harmonic balance, whose
//! samples hold a smooth wave without an error of steps. What a wave has
//! above the last harmonic solved for folds onto the others, so a period is
//! solved with twice the harmonics that are given out, and no fewer than 32:
//! a rectifier asked for four was 6% off in its first when solved with
//! eight. Each period names its solver, so a deck may ask for both.
//! An oscillator has no source that says when a period is over: its card
//! names a node, and the frequency is a guess. It is let go from rest with
//! that node pushed aside, and the last period of a transient of forty is
//! where the search for the orbit starts (`findStarts`).
//! `.sn`, `.snac`, `.snxf` and `.snnoise` are HSPICE's words for `.pss`, `.pac`,
//! `.pxf` and `.pnoise` (`inShooting`); `.snosc` and `.hbosc` are a `.pss` and a `.hb` in every word.
//! Cites: docs/DECISIONS.md P1 to P8; HSPICE's `.hb`, `.hbac`, `.hbnoise`, `.sn...`
//! as ESpice reads them.
//!
//! Contents:
//! - `pub const Shape = union(enum)`: what a result becomes.
//! - `pub const Above = union(enum)`: what the periods above a card have in common.
//! - `pub const Orbit = struct`: a period that others are about.
//! - `pub fn is(kind: Control.Kind) bool`: whether a card rests on a period.
//! - `pub fn toneOf(evaluator: *Evaluator, control: Control) Error!?f64`
//! - `pub fn ask(asker: *Asker, control: Control, cursor: *Cursor) Error!void`
//! - `pub fn oscillation(arena: Allocator, orbit: core.Result) Allocator.Error!core.Result`
//! - `pub fn findStarts(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, asked: *run.Session, initial: []const Nodeset, folded: *?run.Sizes) (Allocator.Error || run.Error)!?u32`
//! - `pub fn runAlone(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, asked: *run.Session, comptime name: []const u8, folded: *?run.Sizes) (Allocator.Error || run.Error)!?Result`
//! - `pub fn shaped(arena: Allocator, shape: Shape, result: core.Result) Allocator.Error!core.Result`
//! - `pub const harmonics_max: u16`: the most a period can give out.
//! - `pub fn solvedWith(given: u16) u16`: the harmonics behind those given out.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const run = @import("run");
const spectral = @import("steady").spectral;
const hidden = @import("netlist").place.hidden;
const names = @import("reader").names;
const session = @import("session.zig");
const Asker = session.Asker;
const Control = @import("reader").outline.Control;
const Cursor = @import("reader").cursor.Cursor;
const Evaluator = @import("reader").expression.Evaluator;
const Notes = @import("reader").notes.Notes;
const Place = @import("reader").cursor.Place;
const Result = core.Result;
const Nodeset = session.Nodeset;
const Row = session.Row;
const Error = Notes.Error;

/// The most harmonics a card may ask for, in its own number: the core, which refuses more by the ones it solves with, has room for so many samples of one, and a harmonic given out takes four.
pub const harmonics_max: u16 = (spectral.samples_max - 1) / 4;

/// What a result of the core becomes on its way to the deck's writer, and what it is called then.
pub const Shape = union(enum) {
    as_it_is,
    /// The samples of a period, as the harmonics they hold up to this one.
    harmonics: u16,
    /// Rows of a frequency's sidebands `-k .. k`, as columns: of each output, or of the transfers from each node and source.
    sidebands: struct { count: u16, name: []const u8, is_transfer: bool = false },
    /// A noise, under this name.
    named: []const u8,
    /// A noise at this time of the period: its density in the square of the output's unit.
    moment: f64,
};

/// What the `.pss` and `.hb` cards above one have in common that is about a period and names none.
pub const Above = union(enum) { nothing, tone: f64, oscillator, unlike };

/// A period that small signals or noise are about: its row, and how many of its harmonics are given out.
pub const Orbit = struct { row: u32, given: u16 };

/// Steps of a `.pss` and harmonics of a `.hb` that name none.
const steps_default = 256;
const harmonics_default = 8;

/// Harmonics of the period under a `.pac`, a `.pxf`, a `.pnoise` or a `.ptdnoise`, which have no word for them.
const harmonics_under = 32;

/// The guessed periods an oscillator runs before its period is measured, and the points of each.
const run_up = 40;
const run_up_points = 64;

/// How far a node at rest is pushed: a tenth of its level, and no less volts than this.
const push_min = 0.1;

/// Below this many volts from top to bottom nothing swings.
const swing_min = 1e-3;

/// The least and the most a card may ask for.
const steps_min = 8;
const steps_max = 1 << 20;

/// Sidebands on each side of a `.pxf`, and of a `.pac` that names no number.
const sidebands_default: u16 = 3;

const about_oscillator = "small signals and noise about an oscillator are not built";

/// Whether a card of `kind` is about a circuit that repeats.
pub fn is(kind: Control.Kind) bool {
    return switch (kind) {
        .pss, .hb, .pac, .hbac, .pnoise, .hbnoise, .ptdnoise, .pxf, .hbxf => true,
        else => false,
    };
}

/// The fundamental in hertz the card `control` names; null for one that takes that of a card above it.
pub fn toneOf(evaluator: *Evaluator, control: Control) Error!?f64 {
    var cursor = evaluator.outline.files.at(control.rest);
    if (inShooting(evaluator, control)) return if (control.kind == .pss) (try shooting(evaluator, control, &cursor)).tone else null;
    switch (control.kind) {
        .hbac, .pnoise, .hbnoise, .hbxf => {
            // An output and a source, and `dec points from to`, stand before it.
            if (control.kind != .hbac) {
                _ = cursor.word();
                if (cursor.peek() == '(') cursor.skipEnclosed('(', ')');
                if (control.kind != .hbxf) _ = cursor.word();
            }
            _ = cursor.word();
            for (0..3) |_| _ = try evaluator.value(&cursor);
            if (cursor.peek() == 0 and control.kind != .pnoise) return null;
        },
        .pss, .hb => {
            const before = cursor;
            _ = cursor.word();
            if (cursor.peek() == '(') cursor.skipEnclosed('(', ')') else cursor = before;
            const ahead = cursor;
            // `tones=1k` is HSPICE's word for it.
            const item = cursor.item() orelse return evaluator.refuse(.form, control.card, "a frequency is missing", .{});
            if (item.key == 0) cursor = ahead;
        },
        .pxf => if (namesOutput(cursor)) {
            _ = cursor.word();
            cursor.skipEnclosed('(', ')');
        },
        .pac => {},
        .ptdnoise => return null,
        else => unreachable, // `is` says which come here
    }
    if (cursor.peek() == 0) return evaluator.refuse(.form, control.card, "a frequency is missing", .{});
    const at = cursor.place();
    const tone = try evaluator.value(&cursor);
    if (!(tone > 0) or !std.math.isFinite(tone)) return evaluator.refuse(.value, at, "a circuit repeats with a frequency above zero, not {d}", .{tone});
    return tone;
}

/// Puts the rows and queries of `control`, a card `is` knows, into `asker`; `cursor` stands behind its keyword.
pub fn ask(asker: *Asker, control: Control, cursor: *Cursor) Error!void {
    const evaluator = asker.evaluator;
    // Its card has no word for a tone.
    const is_borrowed = control.kind == .ptdnoise or control.kind != .pss and inShooting(evaluator, control);
    const tone = if (is_borrowed) try toneAbove(asker, control) else try toneOf(evaluator, control);
    switch (control.kind) {
        .pss, .hb => {
            var row: Row("pss") = .{ .period = 1 / tone.?, .solver = if (control.kind == .pss) .shooting else .harmonic_balance, .steps = steps_default, .harmonics = harmonics_default };
            var ahead = cursor.*;
            _ = ahead.word();
            if (ahead.peek() == '(') {
                const place = cursor.place();
                const entry, const against = try asker.quantity(cursor);
                if (against != .none) return evaluator.refuse(.form, place, "an oscillator is named by one node", .{});
                row.oscillator = .{ .entry = entry, .level = 0 };
            }
            if (control.kind == .pss and inShooting(evaluator, control)) row.steps = (try shooting(evaluator, control, cursor)).steps else try card(evaluator, control, cursor, &row);
            const given = row.harmonics;
            row.harmonics = solvedWith(given);
            try mustRepeat(asker, control, if (row.oscillator == null) tone.? else null, if (control.kind == .hb) 2 * @as(u32, row.harmonics) + 1 else row.steps);
            if (control.kind == .hb) asker.balance = .{ .row = @intCast(asker.pss.items.len), .given = given };
            asker.above = if (row.oscillator != null) .oscillator else if (asker.above == .nothing or std.meta.eql(asker.above, .{ .tone = tone.? })) .{ .tone = tone.? } else .unlike;
            try asker.pss.append(asker.arena, row);
            try asker.query("pss", asker.pss.items.len - 1);
            if (control.kind == .hb) asker.last().shape = .{ .harmonics = given };
            asker.last().oscillates = row.oscillator != null;
        },
        .pac, .hbac => {
            if (control.kind == .pac and !is_borrowed) _ = try evaluator.value(cursor);
            const sweep = try asker.sweepOf(control, cursor);
            const orbit = try orbitOf(asker, control, tone, cursor);
            var sidebands = if (control.kind == .pac) @min(orbit.given, sidebands_default) else orbit.given;
            if (cursor.peek() != 0) sidebands = try count(u16, evaluator, cursor, "sidebands", 0, orbit.given);
            const before = asker.pac.items.len;
            // As in `.ac`, each source is asked alone, and `Answers` turns and sums them.
            for (asker.built.signals, 0..) |signal, source| if (signal.magnitude != 0) {
                try asker.pac.append(asker.arena, .{ .periodic = orbit.row, .source = .from(source), .magnitude = signal.magnitude, .sweep = sweep, .sidebands = sidebands });
                try asker.query("pac", asker.pac.items.len - 1);
                asker.last().phase = signal.phase;
                asker.last().shape = .{ .sidebands = .{ .count = sidebands, .name = if (control.kind == .pac) "Periodic AC Analysis" else "Harmonic Balance AC Analysis" } };
            };
            if (asker.pac.items.len == before) return evaluator.refuse(.form, control.card, "no source has a small signal ('ac 1')", .{});
        },
        .pxf, .hbxf => {
            const output, const against = if (control.kind == .hbxf or namesOutput(cursor.*)) try asker.quantity(cursor) else try lastNode(asker, control);
            if (control.kind == .pxf and !is_borrowed) _ = try evaluator.value(cursor);
            const sweep = try asker.sweepOf(control, cursor);
            const orbit = try orbitOf(asker, control, tone, cursor);
            const sidebands = if (control.kind == .pxf) @min(orbit.given, sidebands_default) else orbit.given;
            try asker.pac.append(asker.arena, .{ .periodic = orbit.row, .output = output, .against = against, .sweep = sweep, .sidebands = sidebands });
            try asker.query("pac", asker.pac.items.len - 1);
            asker.last().shape = .{ .sidebands = .{ .count = sidebands, .name = if (control.kind == .pxf) "Periodic Transfer Function Analysis" else "Harmonic Balance Transfer Function Analysis", .is_transfer = true } };
        },
        .pnoise, .hbnoise => {
            const output, const against = try asker.quantity(cursor);
            _ = try asker.source(cursor);
            const sweep = try asker.sweepOf(control, cursor);
            const orbit = try orbitOf(asker, control, tone, cursor);
            const at = cursor.place();
            if (cursor.peek() != 0) {
                // How many sidebands fold: here all the period has do. Of a `.snnoise` the band of the output, and which side of it.
                const number = try evaluator.value(cursor);
                if (is_borrowed and number != 0) return evaluator.refuse(.unsupported, at, "a noise is given at the output's own frequency, band 0, and not in band {d}", .{number});
                if (is_borrowed and cursor.peek() != 0) _ = try evaluator.value(cursor);
            }
            try asker.pnoise.append(asker.arena, .{ .periodic = orbit.row, .output = output, .against = against, .sweep = sweep });
            try asker.query("pnoise", asker.pnoise.items.len - 1);
            asker.last().shape = .{ .named = if (control.kind == .pnoise) "Periodic Noise Analysis" else "Harmonic Balance Noise Analysis" };
        },
        .ptdnoise => {
            const output, const against = try asker.quantity(cursor);
            const moments = try momentsOf(asker, control, cursor);
            const sweep = try asker.sweepOf(control, cursor);
            const orbit = try orbitOf(asker, control, tone, cursor);
            for (0..moments.count()) |at| {
                const moment = moments.frequency(@intCast(at));
                try asker.pnoise.append(asker.arena, .{ .periodic = orbit.row, .output = output, .against = against, .sweep = sweep, .instant = moment });
                try asker.query("pnoise", asker.pnoise.items.len - 1);
                asker.last().shape = .{ .moment = moment };
            }
        },
        else => unreachable, // `is` says which come here
    }
}

/// What an oscillator is asked first: its frequency and its period, from `orbit`, a period as the core gives it. In `arena`.
pub fn oscillation(arena: Allocator, orbit: Result) Allocator.Error!Result {
    assert(orbit.npoints > 0);
    const period = orbit.data[(orbit.npoints - 1) * orbit.varnames.len];
    return .{ .plotname = "Oscillation Frequency", .varnames = try arena.dupe([]const u8, &.{ "frequency", "period" }), .is_complex = false, .npoints = 1, .data = try arena.dupe(f64, &.{ 1 / period, period }) };
}

/// Finds where the oscillators among the periods of `asked` start: each is
/// let go from rest, its node pushed aside, or from what `initial` holds,
/// and runs for `run_up` of its guessed periods. The last rising pass through
/// the middle of its swing is time zero, and what lies between the last two
/// is the period to begin with. The row of `asked`'s queries whose node does
/// not swing, or null. The rows live in `arena`. `folded` receives what became of the circuit's elements where it is null and equal ones were run once.
pub fn findStarts(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, asked: *run.Session, initial: []const Nodeset, folded: *?run.Sizes) (Allocator.Error || run.Error)!?u32 {
    const rows = try arena.dupe(Row("pss"), asked.parameters.pss);
    asked.parameters.pss = rows;
    // No period is found for a circuit with a delay: the run refuses it, and says so at once.
    for (asked.circuit.batches) |batch| if (device.kindOf(batch) == .line) return null;
    for (asked.queries, 0..) |query, at| {
        if (query.analysis != comptime run.tagOf("pss")) continue;
        const row = &rows[query.params];
        const phase = if (row.oscillator) |*phase| phase else continue;
        var passing: std.heap.ArenaAllocator = .init(gpa);
        defer passing.deinit();
        const scratch = passing.allocator();
        const count_of = asked.circuit.unknown_count;
        const values = try arena.alloc(f64, count_of);
        var alone = asked.*;
        alone.overrides = .{};
        if (initial.len > 0) {
            @memset(values, 0);
            for (initial) |one| values[one.node.index()] = one.volts;
        } else {
            const rest = try runAlone(gpa, scratch, io, pool, &alone, "op", folded) orelse return @intCast(at);
            @memcpy(values, rest.data[rest.varnames.len - count_of ..][0..count_of]);
            values[phase.entry.index()] += @max(push_min, @abs(values[phase.entry.index()]) / 10);
        }
        const step = row.period / run_up_points;
        alone.parameters.tran = &.{.{ .end = run_up * row.period, .print_step = step, .step_max = step, .start = .{ .initial = values }, .trace = 0 }};
        const wave = try runAlone(gpa, scratch, io, pool, &alone, "tran", folded) orelse return @intCast(at);
        const column = 1 + phase.entry.index();
        const stride = wave.varnames.len;
        // The second half has done with the start.
        const half = wave.npoints / 2;
        var low = std.math.inf(f64);
        var high = -std.math.inf(f64);
        for (half..wave.npoints) |point| {
            low = @min(low, wave.data[point * stride + column]);
            high = @max(high, wave.data[point * stride + column]);
        }
        const level = (low + high) / 2;
        var passes: [2]f64 = undefined;
        var found: usize = 0;
        var point = wave.npoints - 1;
        while (point > half and found < 2) : (point -= 1) {
            const before = wave.data[(point - 1) * stride ..][0..stride];
            const after = wave.data[point * stride ..][0..stride];
            if (!(before[column] < level and after[column] >= level)) continue;
            const share = (level - before[column]) / (after[column] - before[column]);
            passes[found] = before[0] + share * (after[0] - before[0]);
            if (found == 0) for (values, before[1..], after[1..]) |*value, one, two| {
                value.* = one + share * (two - one);
            };
            found += 1;
        }
        if (found < 2 or !(high - low > swing_min)) return @intCast(at);
        phase.level = level;
        row.period = passes[0] - passes[1];
        row.start = .{ .initial = values };
    }
    return null;
}

/// The first row of `name` alone, of the session `asked`; null where it did not get to its end. In `arena`.
pub fn runAlone(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, asked: *run.Session, comptime name: []const u8, folded: *?run.Sizes) (Allocator.Error || run.Error)!?Result {
    asked.queries = &.{.{ .analysis = run.tagOf(name), .params = 0 }};
    const report = try run.run(gpa, arena, io, pool, null, asked.*);
    folded.* = folded.* orelse report.folded;
    return if (report.refusals[0] == null and report.statuses[0] == .complete) report.results[0] else null;
}

/// `result` as `shape` has it, its first column the time or the frequency. In `arena`.
pub fn shaped(arena: Allocator, shape: Shape, result: Result) Allocator.Error!Result {
    var made = result;
    switch (shape) {
        .as_it_is => {},
        .named => |name| {
            made.plotname = name;
            const varnames = try arena.dupe([]const u8, result.varnames);
            made.varnames = varnames;
            for (varnames) |*column| if (std.mem.eql(u8, column.*, "onoise_sigma")) {
                column.* = "onoise";
            };
        },
        .moment => |time| {
            const data = try arena.alloc(f64, 2 * result.npoints);
            for (0..result.npoints) |point| data[2 * point ..][0..2].* = .{ result.data[point * result.varnames.len], std.math.pow(f64, result.data[point * result.varnames.len + 1], 2) };
            made = .{ .plotname = try arena.print("Periodic Time-Dependent Noise Analysis (time={e})", .{time}), .varnames = try arena.dupe([]const u8, &.{ "frequency", "ptdnoise_density" }), .is_complex = false, .npoints = result.npoints, .data = data };
        },
        .harmonics => |given| return harmonicsOf(arena, result, given),
        .sidebands => |told| {
            const width = 2 * @as(usize, told.count) + 1;
            const stride = result.varnames.len;
            assert(result.is_complex and result.npoints % width == 0);
            const varnames = try arena.alloc([]const u8, 1 + (stride - 1) * width);
            varnames[0] = result.varnames[0];
            for (result.varnames[1..], 0..) |name, column| for (0..width) |band| {
                const sideband = @as(i32, @intCast(band)) - told.count;
                // `v(out)` is a node that an ampere enters, `i(v1)` a source that is a volt more.
                const inside = if (std.mem.findScalar(u8, name, '(')) |open| std.mem.trimEnd(u8, name[open + 1 ..], ")") else name;
                varnames[1 + column * width + band] = try if (told.is_transfer) arena.print("pxf_h{d}({s}{s})", .{ sideband, inside, if (name[0] == 'i') "#branch" else "" }) else arena.print("{s}_h{d}", .{ name, sideband });
            };
            const rows = result.npoints / width;
            const data = try arena.alloc(f64, 2 * rows * varnames.len);
            for (0..rows) |row| {
                const into = data[2 * row * varnames.len ..][0 .. 2 * varnames.len];
                const from = result.data[2 * row * width * stride ..][0 .. 2 * width * stride];
                // Sideband zero stands at the signal's own frequency.
                into[0..2].* = from[2 * told.count * stride ..][0..2].*;
                for (0..stride - 1) |column| for (0..width) |band| {
                    into[2 * (1 + column * width + band) ..][0..2].* = from[2 * (band * stride + 1 + column) ..][0..2].*;
                };
            }
            made = .{ .plotname = told.name, .varnames = varnames, .is_complex = true, .npoints = rows, .data = data };
        },
    }
    return made;
}

/// The harmonics a period is solved with to give out `given`; who asks for as many has them doubled.
pub fn solvedWith(given: u16) u16 {
    return @max(32, 2 * given);
}

// ---- private ----

/// A whole number of `what` from `least` to `most`.
fn count(comptime Int: type, evaluator: *Evaluator, cursor: *Cursor, comptime what: []const u8, least: u32, most: u32) Error!Int {
    const at = cursor.place();
    const value = try evaluator.value(cursor);
    if (!(value >= @as(f64, @floatFromInt(least)) and value <= @as(f64, @floatFromInt(most))) or value != @trunc(value))
        return evaluator.refuse(.value, at, "{d} " ++ what ++ ": {d} to {d}", .{ value, least, most });
    return @intFromFloat(value);
}

/// `frequency [points|harmonics]`, or `tones=frequency nharms=harmonics`, into `row`, whose period is set.
fn card(evaluator: *Evaluator, control: Control, cursor: *Cursor, row: *Row("pss")) Error!void {
    var numbers: usize = 0;
    while (cursor.item()) |item| {
        const Key = enum { tones, nharms, none };
        const key: Key = if (item.key == 0) .none else std.meta.stringToEnum(Key, names.spelled(&item.key)) orelse
            return evaluator.refuse(.unsupported, item.place, "'{s}' on this card is not read", .{names.spelled(&item.key)});
        if (key == .none and std.ascii.isAlphabetic(cursor.peek())) return evaluator.refuse(.unsupported, item.place, "'{s}' on this card is not read", .{cursor.word()});
        if (key == .tones or (key == .none and numbers == 0)) {
            _ = try evaluator.value(cursor);
            numbers += 1;
            // Two numbers behind `tones=` are two tones.
            if (key == .tones and cursor.peek() != 0 and !std.ascii.isAlphabetic(cursor.peek())) return evaluator.refuse(.unsupported, item.place, "a circuit driven by more than one tone is not built", .{});
        } else if (key == .nharms or numbers == 1) {
            if (control.kind == .hb) row.harmonics = try count(u16, evaluator, cursor, "harmonics", 1, harmonics_max) else row.steps = try count(@TypeOf(row.steps), evaluator, cursor, "points a period", steps_min, steps_max);
            numbers += 1;
        } else return evaluator.refuse(.unsupported, item.place, "what stands from here on this card is not read", .{});
    }
}

/// Whether `control` is one of HSPICE's cards of a shooting run that has a form of its own.
fn inShooting(evaluator: *const Evaluator, control: Control) bool {
    var cursor = evaluator.outline.files.at(control.card);
    return switch (cursor.name()) {
        names.of(".sn"), names.of(".snac"), names.of(".snxf"), names.of(".snnoise") => true,
        else => false,
    };
}

/// `tres=t period=T`, or `tone=f nharms=n`, of a `.sn`: its tone and its steps, those of a `.pss` where no `tres` says them. What it says besides
/// is how HSPICE gets to the period and prints it.
fn shooting(evaluator: *Evaluator, control: Control, cursor: *Cursor) Error!struct { tone: f64, steps: u32 } {
    const Key = enum { tone, period, tres, nharms, trinit, maxtrinitcycles, numperout };
    var given: [std.enums.values(Key).len]?f64 = @splat(null);
    while (cursor.item()) |item| {
        const key = std.meta.stringToEnum(Key, names.spelled(&item.key)) orelse return evaluator.refuse(.unsupported, item.place, "'{s}' on this card is not read", .{if (item.key != 0) names.spelled(&item.key) else cursor.word()});
        const value = try evaluator.value(cursor);
        if (!(value > 0) or !std.math.isFinite(value)) return evaluator.refuse(.value, item.place, "'{t}' is above zero, not {d}", .{ key, value });
        given[@backingInt(key)] = value;
    }
    const tone = if (given[@backingInt(Key.period)]) |period| 1 / period else given[@backingInt(Key.tone)] orelse return evaluator.refuse(.form, control.card, "a '.sn' says its period: 'tres=1n period=1u', or 'tone=1meg'", .{});
    const steps = if (given[@backingInt(Key.tres)]) |step| @round(1 / (tone * step)) else steps_default;
    if (!(steps >= steps_min and steps <= steps_max)) return evaluator.refuse(.value, control.card, "{d} points a period: {d} to {d}", .{ steps, steps_min, steps_max });
    return .{ .tone = tone, .steps = @intFromFloat(steps) };
}

/// Whether the word at `cursor` opens an output, `v(` or `i(`: a `.pxf` may begin with one or with its tone.
fn namesOutput(cursor: Cursor) bool {
    var ahead = cursor;
    return ahead.word().len == 1 and ahead.take('(');
}

/// The output of a `.pxf` that names none, as in ESpice, and says which: the last node of the deck's own cards.
fn lastNode(asker: *Asker, control: Control) Error![2]core.UnknownId {
    const circuit = &asker.built.circuit;
    var row: usize = circuit.nodeCount();
    while (row > 0) {
        row -= 1;
        const name = circuit.nodeName(.from(row));
        if (name[0] == hidden or std.mem.findScalar(u8, name, '.') != null) continue;
        try asker.evaluator.notes.warn(&asker.evaluator.outline.files, .ignored, control.card, "this card names no output: it is v({s}), the last node of the deck. '.pxf v(node) ...' names one", .{name});
        return .{ .from(row), .none };
    }
    return asker.evaluator.refuse(.form, control.card, "this card names no output: '.pxf v(node) ...' names one", .{});
}

/// The tone of the periods above `control`, which names none.
fn toneAbove(asker: *Asker, control: Control) Error!f64 {
    return switch (asker.above) {
        .tone => |tone| tone,
        .nothing => asker.evaluator.refuse(.form, control.card, "this card is about the period of a '.pss', a '.sn' or a '.hb' above it, and there is none", .{}),
        .oscillator => asker.evaluator.refuse(.unsupported, control.card, about_oscillator, .{}),
        .unlike => asker.evaluator.refuse(.form, control.card, "the periods above this card have different tones, and it does not say which it is about: give it a deck of its own", .{}),
    };
}

/// `time=250n` or `time=lin 3 250n 750n`, and `tdelta=`, which says how HSPICE lists an edge's jitter and changes nothing here.
fn momentsOf(asker: *Asker, control: Control, cursor: *Cursor) Error!@FieldType(Row("pnoise"), "sweep") {
    const evaluator = asker.evaluator;
    const at = cursor.nextPlace();
    const first = cursor.item();
    if (first == null or first.?.key != comptime names.of("time")) return evaluator.refuse(.form, at, "behind the output stands the moment of the period: 'time=250n', or 'time=lin 3 250n 750n'", .{});
    var ahead = cursor.*;
    const moments = switch (ahead.name()) {
        names.of("dec"), names.of("oct"), names.of("lin") => try asker.sweepOf(control, cursor),
        else => one: {
            const moment = try evaluator.value(cursor);
            if (!(moment >= 0) or !std.math.isFinite(moment)) return evaluator.refuse(.value, at, "a moment of the period is zero or later, not {e}", .{moment});
            break :one @FieldType(Row("pnoise"), "sweep"){ .scale = .linear, .points = 1, .start = moment, .stop = moment };
        },
    };
    ahead = cursor.*;
    if (ahead.item()) |item| if (item.key == comptime names.of("tdelta")) {
        cursor.* = ahead;
        _ = try evaluator.value(cursor);
    };
    return moments;
}

/// The row of the period under a small signal's card: its own at `tone`,
/// or that of the last `.hb`. Reads the tone where it stands behind the
/// sweep, and behind that of an `.hb...` its harmonics.
fn orbitOf(asker: *Asker, control: Control, tone: ?f64, cursor: *Cursor) Error!Orbit {
    const own = tone orelse {
        const balance = asker.balance orelse return asker.evaluator.refuse(.form, control.card, "this card is about the period of a '.hb' above it, and there is none", .{});
        if (asker.pss.items[balance.row].oscillator != null) return asker.evaluator.refuse(.unsupported, control.card, about_oscillator, .{});
        return balance;
    };
    var harmonics: u16 = harmonics_under;
    // Every `.hb...` card's tone stands here, and a `.pnoise`'s.
    const is_balanced = control.kind == .hbac or control.kind == .hbnoise or control.kind == .hbxf;
    if (is_balanced or control.kind == .pnoise and !inShooting(asker.evaluator, control)) _ = try asker.evaluator.value(cursor);
    if (is_balanced and cursor.peek() != 0) harmonics = try count(u16, asker.evaluator, cursor, "harmonics", 1, harmonics_max);
    // The others have no word for a number of their own.
    try mustRepeat(asker, control, own, if (is_balanced) 2 * @as(u32, solvedWith(harmonics)) + 1 else null);
    try asker.pss.append(asker.arena, .{ .period = 1 / own, .solver = .harmonic_balance, .harmonics = solvedWith(harmonics) });
    return .{ .row = @intCast(asker.pss.items.len - 1), .given = harmonics };
}

/// Refuses the card, by the name of the source, where one moves and does not repeat with `tone`: with none an oscillator's own period is asked for.
/// Warns of what `points` of a period do not see of it.
fn mustRepeat(asker: *Asker, control: Control, tone: ?f64, points: ?u32) Error!void {
    const waveform = core.circuit.waveform;
    const sources = asker.built.circuit.voltage_sources;
    for (sources.shapes, sources.parameter_starts, asker.built.names.sources) |kind, first, named| {
        const parameters = sources.parameters[first..];
        const own = tone orelse {
            const least, const most = waveform.span(kind, parameters);
            if (least == most) continue;
            return asker.evaluator.refuse(.unsupported, control.card, "'{s}' moves, and beside a source that does an oscillator is not built", .{named.name});
        };
        if (waveform.repeats(kind, parameters, 1 / own)) {
            if (points) |count_of| try sayUnseen(asker, control, own, count_of, named.name, kind, parameters);
            continue;
        }
        return asker.evaluator.refuse(.value, control.card, "'{s}' does not repeat with {d} Hz: a source that moves goes through a whole number of its periods in one of the card's, undamped, or ends within it", .{ named.name, own });
    }
}

/// Warns of source `name` where a card that is solved at `points` of its period does not see it as it is: a sine that they take for a slower
/// one, or corners between them, with nine tenths of the swing or less on them. A sawtooth's tip is always between two: it keeps 97% on 65.
fn sayUnseen(asker: *Asker, control: Control, tone: f64, points: u32, name: []const u8, kind: core.circuit.waveform.Kind, parameters: []const f64) Error!void {
    const evaluator = asker.evaluator;
    const files = &evaluator.outline.files;
    const count_of: f64 = @floatFromInt(points);
    const is_steps = control.kind == .pss;
    if (kind == .sine) {
        const turns = @round(parameters[2] / tone);
        if (parameters[1] == 0 or 2 * turns < count_of) return;
        const wanted, const of = if (is_steps) .{ 16 * turns, "steps" } else if (turns <= harmonics_max) .{ turns, "harmonics" } else .{ 16 * turns, "steps of a '.pss'" };
        return evaluator.notes.warn(files, .unsettled, control.card, "'{s}' has {d} Hz, {d} times the card's, and is taken for a slower sine: this is solved at {d} points of the period. Ask for {d} {s} or more", .{ name, parameters[2], turns, points, wanted, of });
    }
    const least, const most = core.circuit.waveform.span(kind, parameters);
    var low, var high = .{ std.math.inf(f64), -std.math.inf(f64) };
    for (0..points) |at| {
        const volts = core.circuit.waveform.steadyValue(kind, parameters, @as(f64, @floatFromInt(at)) / count_of / tone);
        low, high = .{ @min(low, volts), @max(high, volts) };
    }
    if (high - low >= 0.9 * (most - least)) return;
    const seen = 100 * (high - low) / (most - least);
    if (kind != .pulse) return evaluator.notes.warn(files, .unsettled, control.card, "'{s}' has corners that fall between the {d} points of the period this is solved at: they see {d:.0}% of its swing. Ask for more, or for a '.pss' of more steps", .{ name, points, seen });
    // High or low, whichever is shorter; over nine tenths of the swing it stands for the flat part and a tenth of both edges.
    const rise, const fall, const width, const own = parameters[3..7].*;
    const flat = @min(width, (if (own > 0) own else 1 / tone) - rise - width - fall);
    const needed = 1 / (tone * (flat + 0.1 * (rise + fall)));
    const harmonics = @ceil((needed - 1) / 4);
    const wanted, const of = if (is_steps) .{ @ceil(4 * needed), "steps" } else if (harmonics <= harmonics_max) .{ harmonics, "harmonics" } else .{ @ceil(4 * needed), "steps of a '.pss'" };
    try evaluator.notes.warn(files, .unsettled, control.card, "'{s}' has a pulse of {e:.1} s that falls between the {d} points of the period this is solved at: they see {d:.0}% of its swing. Ask for {d} {s} or more", .{ name, flat + (rise + fall) / 2, points, seen, wanted, of });
}

/// The harmonics of a period's samples: the mean, and per harmonic the
/// cosine that makes it, by the definition. The last point closes the
/// period and is the first again.
fn harmonicsOf(arena: Allocator, result: Result, given: u16) Allocator.Error!Result {
    const stride = result.varnames.len;
    if (result.npoints < 2) return .{ .plotname = "Harmonic Balance", .varnames = result.varnames, .is_complex = true, .npoints = 0, .data = &.{} };
    const samples = result.npoints - 1;
    const rows = given + 1;
    assert(2 * given < samples);
    const period = result.data[samples * stride];
    const varnames = try arena.dupe([]const u8, result.varnames);
    varnames[0] = "frequency";
    const data = try arena.alloc(f64, 2 * rows * stride);
    const F = core.lanes.Lanes(f64, 4);
    const sums = try arena.alloc(f64, 2 * stride);
    const re, const im = .{ sums[0..stride], sums[stride..] };
    for (0..rows) |harmonic| {
        const into = data[2 * harmonic * stride ..][0 .. 2 * stride];
        @memset(sums, 0);
        for (0..samples) |sample| {
            const turn = 2 * std.math.pi * @as(f64, @floatFromInt(harmonic * sample % samples)) / @as(f64, @floatFromInt(samples));
            const cosine, const sine = .{ @cos(turn), @sin(turn) };
            const wave = result.data[sample * stride ..][0..stride];
            var column: usize = 0;
            while (column + F.width <= stride) : (column += F.width) {
                F.store(re, column, F.load(re, column) + F.load(wave, column) * F.splat(cosine));
                F.store(im, column, F.load(im, column) - F.load(wave, column) * F.splat(sine));
            }
            for (wave[column..], re[column..], im[column..]) |value, *x, *y| {
                x.* += value * cosine;
                y.* -= value * sine;
            }
        }
        const share = @as(f64, if (harmonic == 0) 1 else 2) / @as(f64, @floatFromInt(samples));
        for (re, im, 0..) |x, y, column| into[2 * column ..][0..2].* = .{ x * share, y * share };
        into[0..2].* = .{ @as(f64, @floatFromInt(harmonic)) / period, 0 };
    }
    return .{ .plotname = "Harmonic Balance", .varnames = varnames, .is_complex = true, .npoints = rows, .data = data };
}
