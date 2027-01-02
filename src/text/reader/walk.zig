//! The walk over a deck's dot cards that gives it its structure: the main
//! file in; the outline out, every included file and library section read,
//! every branch of an `.if` chosen, every element card given to the body it
//! stands in. Only the first letter of an element is looked at. An `.if` in
//! a body is the calls' to answer: the body is read again for each set of
//! answers, one more body of the outline.
//! Cites: ngspice 47 `frontend/inpcom.c` (`.lib` sections, `.control` set
//! aside, `.end` read past) and `frontend/inp.c` `dotifeval`; ESpice
//! `docs/using/reference.md` for the cards.
//!
//! Contents:
//! - `pub fn walk(outline: *Outline, arena: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, main: u32) Notes.Error!void`
//! - `pub fn walkWithin(outline: *Outline, arena: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, main: u32, pass: Pass) Notes.Error!void`
//! - `pub fn frameOf(evaluator: *const expression.Evaluator, outline: *const Outline, scope: u32, given: []const expression.Argument) Error!expression.Frame`
//! - `pub fn answered(outline: *Outline, arena: Allocator, io: std.Io, pool: *exec.Pool, evaluator: *expression.Evaluator, scope: u32, given: []const expression.Argument) Error!u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const device = @import("device");
const exec = @import("exec");
const brought = @import("brought.zig");
const cursors = @import("cursor.zig");
const expression = @import("expression.zig");
const names = @import("names.zig");
const outlines = @import("outline.zig");
const passes = @import("passes.zig");
const Dice = @import("dice.zig").Dice;
const Notes = @import("notes.zig").Notes;
const unlessRefused = @import("notes.zig").unlessRefused;
const Block = @import("variation.zig").Block;
const Control = outlines.Control;
const Cursor = cursors.Cursor;
const Place = cursors.Place;
const Key = names.Key;
const Pass = passes.Pass;
const Outline = outlines.Outline;
const Error = Notes.Error;

/// The most files inside each other.
const depth_max = 32;

/// The most sets of branches one body is read with.
const sets_max = 256;

/// What a dot card does, by its keyword.
const Card = enum { source, subcircuit, ends, parameter, function, model, include, library, end_library, when, otherwise_when, otherwise, end_when, global, control, variation, silent, unsupported };

const Meaning = union(enum) { structure: Card, ask: outlines.Control.Kind };

const meanings: std.StaticStringMap(Meaning) = .initComptime(.{
    .{ ".hdl", Meaning{ .structure = .source } },
    .{ ".subckt", Meaning{ .structure = .subcircuit } },     .{ ".macro", Meaning{ .structure = .subcircuit } },
    .{ ".ends", Meaning{ .structure = .ends } },             .{ ".eom", Meaning{ .structure = .ends } },
    .{ ".param", Meaning{ .structure = .parameter } },       .{ ".params", Meaning{ .structure = .parameter } },
    .{ ".parameter", Meaning{ .structure = .parameter } },   .{ ".parameters", Meaning{ .structure = .parameter } },
    .{ ".csparam", Meaning{ .structure = .silent } },        .{ ".func", Meaning{ .structure = .function } },
    .{ ".model", Meaning{ .structure = .model } },           .{ ".global", Meaning{ .structure = .global } },
    .{ ".include", Meaning{ .structure = .include } },       .{ ".inc", Meaning{ .structure = .include } },
    .{ ".incl", Meaning{ .structure = .include } },          .{ ".lib", Meaning{ .structure = .library } },
    .{ ".endl", Meaning{ .structure = .end_library } },      .{ ".if", Meaning{ .structure = .when } },
    .{ ".elseif", Meaning{ .structure = .otherwise_when } }, .{ ".else", Meaning{ .structure = .otherwise } },
    .{ ".endif", Meaning{ .structure = .end_when } },        .{ ".control", Meaning{ .structure = .control } },
    .{ ".end", Meaning{ .structure = .silent } },            .{ ".title", Meaning{ .structure = .silent } },
    .{ ".print", Meaning{ .ask = .print } },                 .{ ".plot", Meaning{ .ask = .print } },
    .{ ".probe", Meaning{ .ask = .probe } },                 .{ ".graph", Meaning{ .structure = .silent } },
    .{ ".width", Meaning{ .structure = .silent } },          .{ ".protect", Meaning{ .structure = .silent } },
    .{ ".unprotect", Meaning{ .structure = .silent } },      .{ ".prot", Meaning{ .structure = .silent } },
    .{ ".unprot", Meaning{ .structure = .silent } },         .{ ".option", Meaning{ .ask = .option } },
    .{ ".options", Meaning{ .ask = .option } },              .{ ".opt", Meaning{ .ask = .option } },
    .{ ".opts", Meaning{ .ask = .option } },                 .{ ".temp", Meaning{ .ask = .temperature } },
    .{ ".temperature", Meaning{ .ask = .temperature } },     .{ ".ic", Meaning{ .ask = .initial } },
    .{ ".dcvolt", Meaning{ .ask = .initial } },              .{ ".nodeset", Meaning{ .ask = .nodeset } },
    .{ ".step", Meaning{ .ask = .step } },                   .{ ".save", Meaning{ .ask = .save } },
    .{ ".meas", Meaning{ .ask = .measure } },                .{ ".measure", Meaning{ .ask = .measure } },
    .{ ".op", Meaning{ .ask = .op } },                       .{ ".dc", Meaning{ .ask = .dc } },
    .{ ".ac", Meaning{ .ask = .ac } },                       .{ ".tran", Meaning{ .ask = .tran } },
    .{ ".noise", Meaning{ .ask = .noise } },                 .{ ".tf", Meaning{ .ask = .tf } },
    .{ ".sens", Meaning{ .ask = .sens } },                   .{ ".pz", Meaning{ .ask = .pz } },
    .{ ".sp", Meaning{ .ask = .sp } },                       .{ ".four", Meaning{ .ask = .four } },
    .{ ".fft", Meaning{ .ask = .fft } },                     .{ ".pss", Meaning{ .ask = .pss } },
    .{ ".hb", Meaning{ .ask = .hb } },                       .{ ".pac", Meaning{ .ask = .pac } },
    .{ ".hbac", Meaning{ .ask = .hbac } },                   .{ ".pnoise", Meaning{ .ask = .pnoise } },
    .{ ".hbnoise", Meaning{ .ask = .hbnoise } },             .{ ".trannoise", Meaning{ .ask = .trannoise } },
    .{ ".mc", Meaning{ .ask = .scatter } },                  .{ ".ptdnoise", Meaning{ .ask = .ptdnoise } },
    .{ ".pxf", Meaning{ .ask = .pxf } },                     .{ ".hbxf", Meaning{ .ask = .hbxf } },
    .{ ".dcmatch", Meaning{ .ask = .dcmatch } },             .{ ".dcsens", Meaning{ .ask = .dcsens } },
    .{ ".acmatch", Meaning{ .ask = .acmatch } },             .{ ".qpss", Meaning{ .ask = .qpss } },
    .{ ".matex", Meaning{ .ask = .tran } },                  .{ ".variation", Meaning{ .structure = .variation } },
});

/// One `.if` still open: whether its branch at hand is read, and whether one was.
const Choice = struct { reading: bool, chosen: bool };

/// What a body is read for: what a call gives it, and the evaluator that stands in the caller's frame.
const Call = struct {
    evaluator: *expression.Evaluator,
    given: []const expression.Argument,
    /// The body that is made, and the one its card stands in.
    scope: u32,
    above: u32,

    /// Whether the condition at `place` holds in body `scope` of this call.
    fn ask(call: *const Call, outline: *const Outline, scope: u32, place: Place) Error!bool {
        const caller = call.evaluator;
        const frame = try caller.arena.create(expression.Frame);
        frame.* = try frameOf(caller, outline, scope, call.given);
        var evaluator = caller.*;
        evaluator.frame = frame;
        evaluator.watched = frame;
        evaluator.outside = .empty;
        var cursor = outline.files.at(place);
        const holds = try evaluator.value(&cursor) != 0;
        // What it asked of the caller, that one may ask of its own.
        for (evaluator.outside.items) |one| _ = try caller.parameter(one.name, place);
        return holds;
    }
};

const Walker = struct {
    outline: *Outline,
    arena: Allocator,
    io: std.Io,
    pool: *exec.Pool,
    notes: *Notes,
    /// The body cards go to.
    scope: u32 = 0,
    depth: u32 = 0,
    choices: std.ArrayList(Choice) = .empty,
    in_control: bool = false,
    /// The `.variation` that is open, whose rows are no elements.
    block: ?Block = null,
    /// The call that a body is read for, and what its conditions said; null while the deck itself is read.
    call: ?Call = null,
    answers: std.ArrayList(outlines.Answer) = .empty,
    /// What a condition is asked with: the pass's values in place of the deck's, and its random numbers.
    pass: Pass = .{},

    /// Walks the cards of file `row` that open at `from` or later: its library
    /// section `section`, or, for zero, all that stands in no section.
    fn file(walker: *Walker, row: u32, section: Key, from: u32) Error!void {
        const files = &walker.outline.files;
        const first, const count = .{ files.rows.items[row].first_piece, files.rows.items[row].pieces };
        const open = walker.choices.items.len;
        var reading = section == 0;
        var found = section == 0;
        for (first..first + count) |piece| {
            // By value: a file included on the way may move the table.
            const words = files.pieces.items[piece].words;
            const text = files.rows.items[row].text;
            var at: u32 = 0;
            while (at < words.count() and words.starts[words.cards[at]] < from) at += 1;
            while (at < words.count()) {
                const dot: u32 = @intCast(std.mem.findScalarPos(u8, words.letters, at, '.') orelse words.letters.len);
                if (dot > at and reading and walker.isReading()) {
                    if (walker.block) |*block| {
                        for (at..dot) |element| try unlessRefused(block.read(walker.outline, walker.arena, walker.notes, .{ .at = words.starts[words.cards[element]], .file = row }), {});
                    } else try walker.outline.scopes.items[walker.scope].stretches.append(walker.arena, .{ .piece = @intCast(piece), .first = at, .last = dot });
                }
                at = dot + 1;
                if (dot == words.count()) break;
                const start = words.starts[words.cards[dot]];
                assert(text[start] == '.');
                const card: Place = .{ .at = start, .file = row };
                try unlessRefused(walker.structure(card, section, &reading, &found), {});
                if (walker.call) |call| if (walker.scope == call.above) return;
            }
        }
        const place: Place = .{ .at = 0, .file = row };
        if (!found) try walker.notes.fault(files, .unknown, place, "this library has no such section", .{});
        if (walker.choices.items.len != open) {
            walker.choices.shrinkRetainingCapacity(@min(open, walker.choices.items.len));
            try walker.notes.fault(files, .structure, place, "an .if of this file has no .endif in it, or an .endif no .if", .{});
        }
    }

    /// Whether cards are read at all: no branch left out, no control block.
    fn isReading(walker: *const Walker) bool {
        if (walker.in_control) return false;
        return walker.choices.items.len == 0 or walker.choices.items[walker.choices.items.len - 1].reading;
    }

    fn structure(walker: *Walker, card: Place, section: Key, reading: *bool, found: *bool) Error!void {
        var cursor = walker.outline.files.at(card);
        const word = cursor.word();
        var buffer: [24]u8 = undefined;
        const lower = std.ascii.lowerString(&buffer, word[0..@min(word.len, buffer.len)]);
        if (walker.in_control) {
            walker.in_control = !std.mem.eql(u8, lower, ".endc");
            return;
        }
        if (walker.block) |*block| {
            const ends = std.mem.eql(u8, lower, ".end_variation");
            if (ends or block.turn(lower)) {
                if (ends) walker.block = null;
                return walker.alone(&cursor);
            }
        }
        const meaning: Meaning = meanings.get(lower) orelse .{ .structure = .unsupported };
        // What decides whether the rest is read, first: it is read in what is left out too.
        switch (meaning) {
            .ask => |kind| {
                if (!reading.* or !walker.isReading()) return;
                // `.temp=27` is `.temp 27`, in ESpice and in ngspice.
                _ = cursor.take('=');
                // An `.op` with something behind it is of moments of a transient.
                const control: Control = .{ .kind = if (kind == .op and cursor.peek() != 0) .moments else kind, .card = card, .rest = cursor.place() };
                if (walker.scope == 0) {
                    try walker.outline.controls.append(walker.arena, control);
                    walker.outline.has_spread = walker.outline.has_spread or control.isOfSpread();
                    return if (kind == .dc or kind == .ac or kind == .tran) walker.search(control, &cursor);
                }
                if (kind == .initial or kind == .nodeset) return walker.outline.scopes.items[walker.scope].starts.append(walker.arena, control);
                if (kind == .save) return walker.keepAll(card, &cursor);
                return walker.refuse(.unsupported, card, "'{s}' inside a subcircuit", .{word});
            },
            .structure => |what| switch (what) {
                .library => return walker.library(card, &cursor, section, reading, found),
                .end_library => {
                    reading.* = section == 0;
                    return;
                },
                .when, .otherwise_when, .otherwise, .end_when => return if (reading.*) walker.choose(what, card, &cursor),
                else => {
                    if (!reading.* or !walker.isReading()) return;
                    return walker.define(what, card, word, &cursor);
                },
            },
        }
    }

    /// Refuses what stands behind a card of one word.
    fn alone(walker: *Walker, cursor: *Cursor) Error!void {
        if (cursor.peek() != 0) return walker.refuse(.form, cursor.place(), "nothing stands behind this card's own word: its rows are lines of their own", .{});
    }

    /// A `.save` in a body, which names nodes of each of its calls: all there is holds them.
    fn keepAll(walker: *Walker, card: Place, cursor: *Cursor) Error!void {
        while (cursor.peek() != 0) : (cursor.at += 1) {
            if (cursor.text[cursor.at] == '@') return walker.refuse(.unsupported, card, "a value inside a device is saved outside of the subcircuit, by its path: '.save @m.x1.m1[gm]'", .{});
        }
        walker.outline.keeps_all = true;
        try walker.notes.once(&walker.outline.files, .ignored, card, "a .save inside a subcircuit is not read call by call: every node and current is kept, those it names among them; '.save v(x1.out)' outside of it keeps one alone");
    }

    /// Ends `control`, whose words are at the cursor, before a `sweep optimize=` on it, which becomes a card of its own.
    fn search(walker: *Walker, control: Control, cursor: *Cursor) Error!void {
        while (cursor.peek() != 0) {
            const end = cursor.at;
            const word = cursor.name();
            const rest = cursor.nextPlace();
            if (word == comptime names.of("sweep")) if (cursor.item()) |item| switch (item.key) {
                names.of("optimize"), names.of("results"), names.of("result"), names.of("model") => {
                    try walker.outline.files.ends.put(walker.arena, control.rest, end);
                    return walker.outline.controls.append(walker.arena, .{ .kind = .optimize, .card = control.card, .rest = rest });
                },
                else => {},
            };
            // A word is empty where a bracket, a comma or a sign stands.
            cursor.at = rest.at + @intFromBool(word == 0);
        }
    }

    fn define(walker: *Walker, what: Card, card: Place, word: []const u8, cursor: *Cursor) Error!void {
        const arena = walker.arena;
        const scope = &walker.outline.scopes.items[walker.scope];
        switch (what) {
            .subcircuit => return walker.subcircuit(cursor),
            .ends => {
                if (walker.scope == 0) return walker.refuse(.structure, card, "an {s} with no subcircuit open", .{word});
                walker.scope = scope.up;
            },
            .parameter => {
                var values: std.ArrayList(Place) = .empty;
                var count: usize = 0;
                while (cursor.item()) |item| : (count += 1) {
                    if (item.key != 0) {
                        try scope.parameters.put(arena, item.key, cursor.place());
                        try values.append(arena, cursor.place());
                        cursor.skipValue();
                    } else try walker.functionOf(cursor);
                }
                if (count > 1) for (values.items) |value| try walker.cut(value);
            },
            .function => return walker.functionOf(cursor),
            .model => return walker.model(card, cursor),
            .global => while (cursor.peek() != 0) {
                const name = cursor.name();
                if (name == 0) return walker.refuse(.form, card, "a name is missing", .{});
                if (name == names.ground) try walker.notes.once(&walker.outline.files, .ignored, card, names.ground_note);
                try walker.outline.globals.append(arena, name);
            },
            .source, .include => {
                const path = cursor.string();
                if (what == .include and !brought.isSource(path)) return walker.include(card, path, 0);
                if (cursor.peek() != 0) return walker.refuse(.form, cursor.place(), "what stands from here on this card is not read: a module has its parameters at its elements, or on a .model", .{});
                return walker.bring(card, path);
            },
            .control => {
                walker.in_control = true;
                try walker.notes.warn(&walker.outline.files, .ignored, card, "the control block is not run: the deck's own cards are", .{});
            },
            .variation => {
                if (walker.scope != 0) return walker.refuse(.unsupported, card, "a '.variation' inside a subcircuit: it is the whole deck's", .{});
                walker.block = .{};
                return walker.alone(cursor);
            },
            .silent => {},
            .unsupported => return walker.refuse(.unsupported, card, "'{s}' is no card this reader knows{s}", .{ word, if (std.ascii.findIgnoreCase(word, "osdi") != null) ": bring the source of the model, '.hdl \"file.va\"'" else "" }),
            .library, .end_library, .when, .otherwise_when, .otherwise, .end_when => unreachable, // `structure` took them
        }
    }

    /// `.subckt name ports... [params:] [key=value ...]`: a new body, which cards go to from here on.
    fn subcircuit(walker: *Walker, cursor: *Cursor) Error!void {
        const up = walker.scope;
        const name = try walker.body(cursor);
        const known = try walker.outline.scopes.items[up].subcircuits.getOrPut(walker.arena, name);
        // The first definition holds, as in ngspice; the second is read, so that its cards go nowhere.
        if (!known.found_existing) known.value_ptr.* = walker.scope else try walker.notes.warn(&walker.outline.files, .ignored, walker.outline.scopes.items[walker.scope].place, "this subcircuit is defined before: that one holds", .{});
    }

    /// The body whose card stands at `cursor`, behind its first word, empty yet and the one cards go to; its name.
    fn body(walker: *Walker, cursor: *Cursor) Error!Key {
        const arena = walker.arena;
        const place = cursor.nextPlace();
        const name = cursor.name();
        if (name == 0) return walker.refuse(.form, place, "a subcircuit without a name", .{});
        var scope: outlines.Scope = .{ .up = walker.scope, .place = place };
        var ports: std.ArrayList(Key) = .empty;
        while (cursor.item()) |item| {
            if (item.key != 0) {
                try scope.parameters.put(arena, item.key, cursor.place());
                cursor.skipValue();
            } else {
                const port = cursor.name();
                if (port == 0) return walker.refuse(.form, item.place, "no node can be called this", .{});
                if (port == names.ground) try walker.notes.once(&walker.outline.files, .ignored, item.place, names.ground_note);
                if (port != comptime names.of("params:")) try ports.append(arena, port);
            }
        }
        scope.ports = ports.items;
        walker.scope = @intCast(walker.outline.scopes.items.len);
        try walker.outline.scopes.append(arena, scope);
        return name;
    }

    /// Ends the value at `place`, one of several on its `.param` card, where ngspice does (`inp_split_multi_param_lines`):
    /// at the first blank or comma that no bracket encloses. What is left out so is told.
    fn cut(walker: *Walker, place: Place) Error!void {
        const files = &walker.outline.files;
        var cursor = files.at(place);
        cursor.skipUnbroken();
        const end = cursor.at;
        // Behind it the card's end, the next one's name, or what is lost.
        const left = cursor.item() orelse return;
        if (left.key != 0) return;
        cursor.at = left.place.at;
        try files.ends.put(walker.arena, place, end);
        try walker.notes.warn(files, .ignored, left.place, "of several values on one .param card each ends at a blank, as in ngspice: what stands from '{s}' on is left out; put the value in braces", .{cursor.word()});
    }

    /// `name(a, b) = body`, `name(a, b) {body}`: the cursor stands at the name.
    fn functionOf(walker: *Walker, cursor: *Cursor) Error!void {
        const place = cursor.nextPlace();
        const name = cursor.name();
        if (name == 0 or !cursor.take('(')) return walker.refuse(.form, place, "neither 'name=value' nor 'name(arguments)=value'", .{});
        var arguments: std.ArrayList(Key) = .empty;
        while (!cursor.take(')')) {
            _ = cursor.take(',');
            const argument = cursor.name();
            if (argument == 0) return walker.refuse(.form, place, "a function's arguments are names", .{});
            try arguments.append(walker.arena, argument);
        }
        _ = cursor.take('=');
        if (cursor.peek() == 0) return walker.refuse(.form, place, "a function without a body", .{});
        try walker.outline.scopes.items[walker.scope].functions.put(walker.arena, name, .{ .arguments = arguments.items, .body = cursor.place() });
        cursor.skipValue();
    }

    /// `.model name type ...`: filed under its name and, for `name.3`, as a bin of `name`.
    fn model(walker: *Walker, card: Place, cursor: *Cursor) Error!void {
        const arena = walker.arena;
        const word = cursor.word();
        if (word.len == 0 or cursor.peek() == 0) return walker.refuse(.form, card, "a model without a name or a type", .{});
        const row: u32 = @intCast(walker.outline.models.items.len);
        const models = &walker.outline.scopes.items[walker.scope].models;
        const exact = try models.getOrPutValue(arena, names.of(word), .{});
        if (exact.value_ptr.exact != outlines.none and !walker.outline.models.items[exact.value_ptr.exact].is_module) {
            return walker.notes.warn(&walker.outline.files, .ignored, card, "model '{s}' is defined before: that one holds", .{word});
        }
        exact.value_ptr.exact = row;
        try walker.outline.models.append(arena, .{ .name = names.of(word), .place = cursor.place(), .scope = walker.scope });
        const point = std.mem.findScalarLast(u8, word, '.') orelse return;
        if (point == 0 or point + 1 == word.len) return;
        for (word[point + 1 ..]) |byte| if (!std.ascii.isDigit(byte)) return;
        const bins = (try models.getOrPutValue(arena, names.of(word[0..point]), .{})).value_ptr;
        if (bins.first == outlines.none) bins.first = row else walker.outline.models.items[bins.last].next = row;
        bins.last = row;
    }

    /// `.lib 'file' section` reads one section; `.lib section` opens one.
    fn library(walker: *Walker, card: Place, cursor: *Cursor, section: Key, reading: *bool, found: *bool) Error!void {
        const named = cursor.string();
        if (named.len == 0) return walker.refuse(.form, card, "a .lib without a name", .{});
        if (cursor.peek() == 0) {
            const wanted = section != 0 and names.of(named) == section;
            found.* = found.* or wanted;
            reading.* = wanted;
            return;
        }
        if (!reading.* or !walker.isReading()) return;
        return walker.include(card, named, names.of(cursor.string()));
    }

    /// Reads the file `path` names, from the folder of the file that names it.
    fn include(walker: *Walker, card: Place, path: []const u8, section: Key) Error!void {
        // Behind a blank a `$` opens a comment, and the path is empty.
        const named = if (path.len > 0) path else walker.lineOf(card);
        const told = if (std.mem.findAny(u8, named, "$~") != null) ": no variable of the environment and no '~' is read in a path, write it out" else "";
        if (path.len == 0) return walker.refuse(.form, card, "a file is not named{s}", .{told});
        if (walker.depth == depth_max) return walker.refuse(.file, card, "files are inside each other more than {d} deep", .{depth_max});
        const files = &walker.outline.files;
        const whole = try walker.beside(card, path);
        const row = files.open(walker.arena, walker.io, walker.pool, whole) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return walker.refuse(.file, card, "'{s}' cannot be read: {t}{s}", .{ whole, err, told }),
        };
        walker.depth += 1;
        defer walker.depth -= 1;
        const scope = walker.scope;
        try walker.file(row, section, 0);
        if (walker.scope != scope) {
            walker.scope = scope;
            return walker.refuse(.structure, card, "'{s}' opens a subcircuit it does not end, or ends one it did not open", .{whole});
        }
    }

    /// The line that `place` is on, from there.
    fn lineOf(walker: *const Walker, place: Place) []const u8 {
        const row = walker.outline.files.rows.items[place.file];
        return std.mem.sliceTo(row.text[place.at .. row.bytes + 1], '\n');
    }

    /// Brings in the module of the Verilog-A source at `path`: a model of its own name from here on, as if the deck had the card `.model name name`,
    /// until it has one.
    fn bring(walker: *Walker, card: Place, path: []const u8) Error!void {
        if (path.len == 0) return walker.refuse(.form, card, "a file is not named", .{});
        const arena = walker.arena;
        const outline = walker.outline;
        const whole = try walker.beside(card, path);
        var said: []const u8 = "";
        const module = brought.open(arena, walker.io, whole, &said) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Failed => return walker.refuse(.file, card, "'{s}' is not brought in: {s}", .{ whole, said }),
        };
        const name = device.nameOf(module.kind)[device.Brought.mark.len..];
        if (outline.modules.get(names.of(name))) |known| {
            if (known.kind != module.kind) try walker.notes.warn(&outline.files, .ignored, card, "a module '{s}' is there before: that one holds", .{name});
            return;
        }
        // A body is read for a call while others read theirs, and what it has in common with them does not change.
        if (walker.call != null) return walker.refuse(.unsupported, card, "a module inside an .if of a subcircuit: put it outside", .{});
        for (module.notes) |note| try walker.notes.once(&outline.files, .ignored, card, note);
        try outline.modules.put(arena, names.of(name), module);
        outline.widest = @max(outline.widest, device.layoutOf(module.kind).terminal_count);
        const exact = try outline.scopes.items[0].models.getOrPutValue(arena, names.of(name), .{});
        if (exact.value_ptr.exact != outlines.none) return;
        exact.value_ptr.exact = @intCast(outline.models.items.len);
        const row = outline.files.named.get(whole) orelse try outline.files.add(arena, walker.pool, whole, name);
        try outline.models.append(arena, .{ .name = names.of(name), .place = .{ .at = 0, .file = row }, .scope = 0, .is_module = true });
    }

    /// The path that a card writes, from the folder of the file it stands in.
    fn beside(walker: *Walker, card: Place, path: []const u8) Error![]const u8 {
        const folder = std.fs.path.dirname(walker.outline.files.rows.items[card.file].path) orelse ".";
        return std.fs.path.resolveAlloc(walker.arena, &.{ folder, path });
    }

    fn choose(walker: *Walker, what: Card, card: Place, cursor: *Cursor) Error!void {
        const choices = &walker.choices;
        if (what == .when) {
            // Inside a branch left out nothing is asked, and no branch is ever chosen.
            const enclosing = walker.isReading();
            // In a body it is a call's to say.
            if (enclosing and walker.scope != 0 and (walker.call == null or walker.call.?.scope != walker.scope)) {
                walker.outline.scopes.items[walker.scope].has_choices = true;
                return choices.append(walker.arena, .{ .reading = false, .chosen = true });
            }
            const holds = enclosing and (walker.condition(cursor) catch |err| {
                // Its `.else` and `.endif` are not to be told that none is open.
                if (err == error.Refused) try choices.append(walker.arena, .{ .reading = false, .chosen = true });
                return err;
            });
            return choices.append(walker.arena, .{ .reading = holds, .chosen = holds or !enclosing });
        }
        if (choices.items.len == 0) return walker.refuse(.structure, card, "no .if is open here", .{});
        const open = &choices.items[choices.items.len - 1];
        switch (what) {
            .otherwise_when => {
                open.reading = !open.chosen and try walker.condition(cursor);
                open.chosen = open.chosen or open.reading;
            },
            .otherwise => open.* = .{ .reading = !open.chosen, .chosen = true },
            .end_when => _ = choices.pop(),
            else => unreachable, // the four cards `structure` hands over
        }
    }

    /// Whether the condition at the cursor holds, in the parameters read so far.
    fn condition(walker: *Walker, cursor: *Cursor) Error!bool {
        _ = cursor.peek();
        if (walker.call) |*call| {
            const place = cursor.place();
            const holds = try call.ask(walker.outline, walker.scope, place);
            try walker.answers.append(walker.arena, .{ .condition = place, .holds = holds });
            return holds;
        }
        var frame: expression.Frame = try .init(walker.arena, walker.outline, 0, null, .unread);
        passes.give(&frame, walker.outline, walker.pass.overrides);
        var dice: Dice = .{ .draw = walker.pass.draw orelse .{ .run = 0 } };
        // A `.temp` may stand in the very branch that is asked for: no temperature is one yet.
        var evaluator: expression.Evaluator = .{ .outline = walker.outline, .notes = walker.notes, .arena = walker.arena, .frame = &frame, .temperature = std.math.nan(f64), .dice = if (walker.pass.draw != null) &dice else null };
        const holds = try evaluator.value(cursor) != 0;
        try walker.outline.turns.append(walker.arena, holds);
        walker.outline.drawn += dice.count;
        return holds;
    }

    fn refuse(walker: *Walker, code: @import("notes.zig").Code, place: Place, comptime format: []const u8, arguments: anytype) Error {
        return walker.notes.refuse(&walker.outline.files, code, place, format, arguments);
    }
};

/// Fills `outline` from file `main` of its files, whose first line is the
/// title. Errors: `Refused`, once the whole deck was read, `OutOfMemory`.
pub fn walk(outline: *Outline, arena: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, main: u32) Error!void {
    return walkWithin(outline, arena, io, pool, notes, main, .{});
}

/// `walk`, each `.if` asked with what `pass` has in place of the deck's values.
pub fn walkWithin(outline: *Outline, arena: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, main: u32, pass: Pass) Error!void {
    assert(outline.scopes.items.len == 0);
    const file = outline.files.rows.items[main];
    const title_end: u32 = @intCast(std.mem.findScalar(u8, file.text[0 .. file.bytes + 1], '\n').?);
    outline.title = std.mem.trim(u8, file.text[0..title_end], " \t\r");
    try outline.scopes.append(arena, .{ .up = outlines.none, .place = .{ .at = 0, .file = main } });
    var walker: Walker = .{ .outline = outline, .arena = arena, .io = io, .pool = pool, .notes = notes, .pass = pass };
    // ngspice reads an '.include' there; here, as in ESpice, the first line is the title whatever it says.
    var cursor: Cursor = .{ .text = file.text, .at = 0, .end = title_end, .file = main };
    const word = cursor.word();
    var buffer: [16]u8 = undefined;
    const meaning = meanings.get(std.ascii.lowerString(&buffer, word[0..@min(word.len, buffer.len)]));
    if (meaning != null and !std.meta.eql(meaning.?, .{ .structure = .silent })) try notes.warn(&outline.files, .ignored, .{ .at = 0, .file = main }, "the first line is the title, so this '{s}' is not read: put a title above it", .{word});
    try walker.file(main, 0, title_end);
    if (walker.block != null) try notes.fault(&outline.files, .structure, .{ .at = 0, .file = main }, "a .variation of this deck has no .end_variation", .{});
    if (walker.scope != 0) try notes.fault(&outline.files, .structure, outline.scopes.items[walker.scope].place, "this subcircuit has no .ends", .{});
    try notes.settled();
}

/// The frame of a call of body `scope` from where `evaluator` stands: `given` is known, the rest the body's to work out.
pub fn frameOf(evaluator: *const expression.Evaluator, outline: *const Outline, scope: u32, given: []const expression.Argument) Error!expression.Frame {
    var frame: expression.Frame = try .init(evaluator.arena, outline, scope, evaluator.frame, .unread);
    if (evaluator.reached != null) try frame.note(evaluator.arena);
    const parameters = &outline.scopes.items[scope].parameters;
    for (given) |one| if (parameters.getIndex(one.name)) |row| {
        frame.values[row], frame.states[row] = .{ one.value, .known };
    };
    return frame;
}

/// The body that `scope`, one with conditions, is for a call that gives it `given`: read anew where no call before had the same
/// answers. `outline` grows by it; `arena` lives as long as that.
pub fn answered(outline: *Outline, arena: Allocator, io: std.Io, pool: *exec.Pool, evaluator: *expression.Evaluator, scope: u32, given: []const expression.Argument) Error!u32 {
    const files = &outline.files;
    const place = outline.scopes.items[scope].place;
    var call: Call = .{ .evaluator = evaluator, .given = given, .scope = @intCast(outline.scopes.items.len), .above = outline.scopes.items[scope].up };
    for (outline.scopes.items[scope].sets.items) |set| {
        for (set.answers) |answer| {
            if (try call.ask(outline, set.scope, answer.condition) != answer.holds) break;
        } else return set.scope;
    }
    if (outline.scopes.items[scope].sets.items.len == sets_max) return evaluator.refuse(.unsupported, place, "the conditions of this subcircuit come out in more than {d} ways", .{sets_max});
    var walker: Walker = .{ .outline = outline, .arena = arena, .io = io, .pool = pool, .notes = evaluator.notes, .scope = call.above, .call = call };
    var cursor = files.at(place);
    _ = try walker.body(&cursor);
    assert(walker.scope == call.scope);
    _ = cursor.peek();
    const before = evaluator.notes.refusals;
    try walker.file(place.file, 0, cursor.at);
    if (evaluator.notes.refusals != before) return error.Refused;
    try outline.scopes.items[scope].sets.append(arena, .{ .answers = walker.answers.items, .scope = call.scope });
    return call.scope;
}

// ---- tests ----

const testing = std.testing;

/// Walks `body` as a deck beside the fixtures and gives `check` its outline.
fn walked(body: []const u8, notes: *Notes, check: *const fn (outline: *const Outline) anyerror!void) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]u32{ 1, 3 }) |workers| {
        var pool: exec.Pool = try .init(testing.allocator, testing.io, workers);
        defer pool.deinit(testing.allocator);
        var outline: Outline = .{};
        try walk(&outline, arena.allocator(), testing.io, &pool, notes, try outline.files.add(arena.allocator(), &pool, "src/frontend/deck.sp", body));
        try check(&outline);
    }
}

test "every card goes to its own body, and a branch left out to none" {
    // Oracle: the bodies written by hand.
    var notes: Notes = .init(testing.allocator);
    defer notes.deinit();
    try walked(
        \\r0 is the title 1k
        \\.param fast=1
        \\r1 a b 1k
        \\.subckt Cell in out w=1u
        \\.model n nmos level=1
        \\m1 out in 0 0 n w={w}
        \\.subckt inner a
        \\r2 a 0 1
        \\.ends
        \\x1 in inner
        \\.ends Cell
        \\.if (fast == 1)
        \\r3 a 0 1
        \\r4 a 0 1
        \\.elseif (nobody)
        \\r5 a 0 1
        \\.else
        \\.include 'no such file'
        \\.endif
        \\.model p.1 pmos level=1
        \\.model p.2 pmos level=1
        \\.tran 1n 10n
        \\.control
        \\run
        \\.endc
        \\x2 a b CELL
        \\.end
    , &notes, struct {
        fn check(outline: *const Outline) !void {
            try testing.expectEqualStrings("r0 is the title 1k", outline.title);
            const cards = [_]u32{ 4, 2, 1 };
            try testing.expectEqual(cards.len, outline.scopes.items.len);
            for (outline.scopes.items, cards) |scope, wanted| {
                var found: u32 = 0;
                for (scope.stretches.items) |stretch| found += stretch.last - stretch.first;
                try testing.expectEqual(wanted, found);
            }
            try testing.expectEqual(@as(?u32, 1), outline.subcircuit(0, names.of("cell")));
            try testing.expectEqual(@as(?u32, 2), outline.subcircuit(1, names.of("INNER")));
            try testing.expectEqual(@as(?u32, null), outline.subcircuit(0, names.of("inner")));
            const bins = outline.scopes.items[0].models.get(names.of("p")).?;
            try testing.expectEqual(names.of("p.2"), outline.models.items[outline.models.items[bins.first].next].name);
            try testing.expectEqual(@as(usize, 1), outline.controls.items.len);
        }
    }.check);
    try testing.expectEqual(@as(u32, 0), notes.refusals);
}

test "a deck with three faults is told of three" {
    // Oracle: the faults put there, with their lines.
    var notes: Notes = .init(testing.allocator);
    defer notes.deinit();
    try testing.expectError(error.Refused, walked("t\n.endif\n.include 'nothing.sp'\n.frobnicate 1\n.subckt a b\n", &notes, struct {
        fn check(_: *const Outline) !void {}
    }.check));
    const wanted = [_]struct { @import("notes.zig").Code, u32 }{ .{ .structure, 2 }, .{ .file, 3 }, .{ .unsupported, 4 }, .{ .structure, 5 } };
    for (wanted, notes.rows.items[0..wanted.len]) |want, note| {
        try testing.expectEqual(want[0], note.code);
        try testing.expectEqual(want[1], note.line);
    }
}
