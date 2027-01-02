//! What a deck saves: the `.save` cards in, and what a `.print` and a `.meas` ask of the inside of a device; of each result the
//! columns asked for, in the order they are asked for. A name that asks for a value inside a device, `@m1[gm]`, has it worked
//! out here, from the points a run has already solved.
//! Cites: ngspice 47 `frontend/outitf.c`.
//!
//! Contents:
//! - `pub const Saved = struct`
//! - `pub fn read(evaluator: *Evaluator, arena: Allocator) Error!struct { []Saved, bool }`
//! - `pub fn parts(evaluator: *Evaluator, arena: Allocator) Allocator.Error!Asked`
//! - `pub fn withInside(arena: Allocator, saved: []Saved, built: *const Built, solved: Result, named: Result) Allocator.Error!Result`
//! - `pub fn kept(arena: Allocator, result: Result, saved: []Saved, all: bool) Allocator.Error!Result`
//! - `pub fn sayMissing(evaluator: *Evaluator, arena: Allocator, saved: []const Saved) Allocator.Error!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const device = @import("device");
const Result = @import("core").Result;
const names = @import("reader").names;
const Asked = @import("netlist").naming.Asked;
const passive = @import("netlist").passive;
const plots = @import("plots.zig");
const Cursor = @import("reader").cursor.Cursor;
const Evaluator = @import("reader").expression.Evaluator;
const Built = @import("netlist").place.Built;
const Error = @import("reader").notes.Notes.Error;

/// A name of a `.save` card as a column, where it stands, and whether a plot
/// has it. For a value inside a device that is there, what its model names, and whether that is a module of the deck's own that remembers
/// something of the points before: its values are worked out a point by itself (`device.inside`), and would be another's.
pub const Saved = struct { column: []const u8, place: @import("reader").cursor.Place, is_probe: bool = false, found: bool = false, offers: ?[]const [*:0]const u8 = null, remembers: bool = false };

/// What the `.save` cards name, and whether every column is kept: where they
/// name nothing, or `all`. Of a `.print` and a `.meas` only what is inside a
/// device is read, the one thing a plot has not got by itself.
pub fn read(evaluator: *Evaluator, arena: Allocator) Error!struct { []Saved, bool } {
    var list: std.ArrayList(Saved) = .empty;
    var inside: std.StringHashMapUnmanaged(void) = .empty;
    var all = evaluator.outline.keeps_all;
    var names_some = false;
    for (evaluator.outline.controls.items) |control| if (control.kind == .save or control.kind == .probe or control.kind == .print or control.kind == .measure) {
        var cursor = evaluator.outline.files.at(control.rest);
        if (control.kind == .probe and cursor.peek() == 0) try evaluator.notes.warn(&evaluator.outline.files, .ignored, control.card, "a .probe that names nothing is not read: a source of 0 V in series with an element gives its current", .{});
        while (cursor.peek() != 0) {
            const place = cursor.place();
            // ngspice's `@m1[id]`: a current, a slope or a voltage inside a device.
            if (cursor.insideName()) |word| {
                names_some = names_some or control.kind == .save;
                const column = try arena.dupe(u8, word);
                _ = std.ascii.lowerString(column, column);
                if (!(try inside.getOrPut(arena, column)).found_existing) try list.append(arena, .{ .column = column, .place = place });
                continue;
            }
            if (control.kind != .save and control.kind != .probe) {
                cursor.at += 1;
                continue;
            }
            // A `.probe` alone restricts nothing; beside a `.save` its names are kept too, as in ngspice.
            names_some = names_some or control.kind == .save;
            if (cursor.take(',')) continue;
            if (control.kind == .probe) {
                try probed(evaluator, arena, &cursor, &list);
                continue;
            }
            const word = cursor.word();
            if (std.ascii.eqlIgnoreCase(word, "all")) {
                all = true;
                continue;
            }
            if (word.len == 0) return evaluator.refuse(.form, place, "a name to save is missing", .{});
            // A name alone is a node's voltage, `v1#branch` a current; `v(a,b)`
            // keeps both, and `v(a)/10` keeps `v(a)`, as ngspice does.
            const current = std.mem.cutSuffix(u8, word, "#branch");
            const enclosed = cursor.take('(');
            const letter: u8 = if (enclosed) std.ascii.toLower(word[0]) else if (current != null) 'i' else 'v';
            var name = if (enclosed) cursor.word() else current orelse word;
            if (name.len == 0) return evaluator.refuse(.form, place, "a name to save is missing", .{});
            if (!enclosed and word[0] == '/' or word[0] == '*') continue;
            while (name.len != 0) {
                try list.append(arena, .{ .column = try plots.columnOf(evaluator, arena, letter, name), .place = place });
                name = if (enclosed and cursor.take(',')) cursor.word() else "";
            }
            if (enclosed and !cursor.take(')')) return evaluator.refuse(.form, place, "a '(' without its ')'", .{});
        }
    };
    all = all or !names_some;
    if (!all) try sayUnkept(evaluator, arena, list.items);
    // Beside `all`, only what is inside a device has to be looked for, and what a `.probe` names: it may be no column at all.
    if (all) for (list.items) |*one| {
        one.found = one.column[0] != '@' and !one.is_probe;
    };
    return .{ list.items, all };
}

/// The parts of a noise that the cards name, `onoise_m1`, or by its total, `inoise_total_m1`, in small letters: a noise gives no other, unless it is
/// asked for all.
pub fn parts(evaluator: *Evaluator, arena: Allocator) Allocator.Error!Asked {
    var asked: Asked = .{};
    for (evaluator.outline.controls.items) |control| if (control.kind == .save or control.kind == .probe or control.kind == .print or control.kind == .measure) {
        var cursor = evaluator.outline.files.at(control.rest);
        while (cursor.peek() != 0) : (cursor.at += 1) {
            const left = cursor.text[cursor.at..cursor.end];
            if (!std.ascii.startsWithIgnoreCase(left, "onoise") and !std.ascii.startsWithIgnoreCase(left, "inoise_total")) continue;
            var ahead = cursor;
            var word = try std.ascii.allocLowerString(arena, ahead.word());
            const own = word["onoise".len..];
            for ([_][]const u8{ "_spectrum", "_total", "_integral" }) |whole| {
                if (std.mem.eql(u8, own, whole)) break;
            } else {
                if (std.mem.cutPrefix(u8, own, "_total")) |part| word = try arena.print("onoise{s}", .{part});
                _ = try asked.put(arena, word, 0);
            }
        }
    };
    return asked;
}

/// `named` and, behind its columns, the saved values inside the devices
/// of `built`, each worked out at every point of `solved`: the same
/// result as the core gave it, a scale at most and then every unknown.
pub fn withInside(arena: Allocator, saved: []Saved, built: *const Built, solved: Result, named: Result) Allocator.Error!Result {
    var rows: std.ArrayList(u32) = .empty;
    var asked: std.ArrayList([]const u8) = .empty;
    for (saved, 0..) |one, row| {
        if (one.column[0] != '@' or !std.mem.endsWith(u8, one.column, "]")) continue;
        const open = std.mem.findScalar(u8, one.column, '[') orelse continue;
        try rows.append(arena, @intCast(row));
        try asked.append(arena, one.column[1..open]);
    }
    if (rows.items.len == 0) return named;
    const scale = solved.varnames.len - built.circuit.unknown_count;
    const places = try built.names.find(arena, asked.items);
    var columns: std.ArrayList([]const u8) = try .initCapacity(arena, rows.items.len);
    const points = named.npoints;
    const worked_out = try arena.alloc(f64, rows.items.len * points);
    for (rows.items, asked.items, places) |row, name, place| {
        const batch_row, const instance = place orelse continue;
        const one = &saved[row];
        const batch = built.circuit.batches[batch_row];
        const offers = device.insideOf(batch);
        one.offers = offers;
        const kind = device.kindOf(batch);
        one.remembers = device.isBrought(kind) and device.layoutOf(kind).state_count > 0;
        if (one.remembers) continue;
        const word = one.column["@[".len + name.len .. one.column.len - 1];
        const which = for (offers, 0..) |offer, at| {
            // A diode's `charge` is its `qd` too (`dio.c`); no other model names one.
            if (std.ascii.eqlIgnoreCase(std.mem.span(offer), word) or (std.mem.eql(u8, word, "qd") and std.mem.eql(u8, std.mem.span(offer), "charge"))) break at;
        } else continue;
        one.found = true;
        const values = try arena.alloc(f64, offers.len * points);
        // The arena takes the last of its blocks back.
        defer arena.free(values);
        try device.inside(arena, batch, instance, .{ .data = solved.data, .stride = solved.varnames.len, .first = scale, .timed = std.mem.eql(u8, solved.varnames[0], "time") }, values);
        @memcpy(worked_out[columns.items.len * points ..][0..points], values[which * points ..][0..points]);
        columns.appendAssumeCapacity(one.column);
    }
    const stride = named.varnames.len;
    const wide = stride + columns.items.len;
    const data = try arena.alloc(f64, points * wide);
    for (0..points) |point| {
        @memcpy(data[point * wide ..][0..stride], named.data[point * stride ..][0..stride]);
        for (data[point * wide + stride ..][0..columns.items.len], 0..) |*into, column| into.* = worked_out[column * points + point];
    }
    var result = named;
    result.varnames = try std.mem.concat(arena, []const u8, &.{ named.varnames, columns.items });
    result.data = data;
    return result;
}

/// `result` with its first column, where that is a scale, and the columns
/// `saved` names; marks those found. A result that has none of them, like
/// a noise spectrum, stays whole.
pub fn kept(arena: Allocator, result: Result, saved: []Saved, all: bool) Allocator.Error!Result {
    if (all and for (saved) |one| {
        if (one.is_probe) break false;
    } else true) return result;
    var asked: Asked = .{};
    const firsts = try arena.alloc(u32, saved.len);
    for (saved, firsts, 0..) |one, *first, row| first.* = try asked.put(arena, one.column, @intCast(row));
    // Of each column every row that asks for it, the row first: they stand in the order they are asked for.
    var hits: std.ArrayList([2]u32) = .empty;
    var bare: std.ArrayList(u8) = .empty;
    for (result.varnames, 0..) |name, column| {
        const at: u32 = @intCast(column);
        if (asked.get(name)) |row| try hits.append(arena, .{ row, at });
        // What reaches an output from a node or a source that is asked for: `pxf_h0(out)`, `pxf_h0(vdd#branch)`.
        if (std.mem.startsWith(u8, name, "pxf_h")) {
            const from = name[std.mem.findScalar(u8, name, '(').? + 1 .. name.len - 1];
            const source = std.mem.cutSuffix(u8, from, "#branch");
            bare.clearRetainingCapacity();
            try bare.print(arena, "{c}({s})", .{ @as(u8, if (source == null) 'v' else 'i'), source orelse from });
            if (asked.get(bare.items)) |row| try hits.append(arena, .{ row, at });
        }
        // A voltage and a current end so, and are neither of the two below.
        if (std.mem.endsWith(u8, name, ")")) continue;
        // A name read as a node's voltage, of a column that is no voltage: `s_1_1`, `onoise_spectrum`.
        bare.clearRetainingCapacity();
        try bare.print(arena, "v({s})", .{name});
        if (asked.get(bare.items)) |row| try hits.append(arena, .{ row, at });
        // One of the sidebands of what is asked for: `v(out)_h0`.
        var from: usize = 0;
        while (std.mem.findPos(u8, name, from, "_h")) |cut| : (from = cut + 1) {
            if (asked.get(name[0..cut])) |row| try hits.append(arena, .{ row, at });
        }
    }
    std.mem.sort([2]u32, hits.items, {}, isEarlier);
    var columns: std.ArrayList(usize) = .empty;
    var is_taken: std.DynamicBitSetUnmanaged = try .initEmpty(arena, result.varnames.len);
    var is_met: std.DynamicBitSetUnmanaged = try .initEmpty(arena, saved.len);
    for (hits.items) |hit| {
        is_met.set(hit[0]);
        if (is_taken.isSet(hit[1])) continue;
        is_taken.set(hit[1]);
        try columns.append(arena, hit[1]);
    }
    for (saved, firsts) |*one, first| one.found = one.found or is_met.isSet(first);
    if (all or columns.items.len == 0) return result;
    const is_scale = result.npoints != 1 or !std.mem.eql(u8, result.plotname, "Operating Point");
    if (is_scale and columns.items[0] != 0) try columns.insert(arena, 0, 0);
    return plots.picked(arena, result, columns.items);
}

/// Warns of each name no plot had: nobody is called so, or its model does not give that value.
pub fn sayMissing(evaluator: *Evaluator, arena: Allocator, saved: []const Saved) Allocator.Error!void {
    for (saved) |one| {
        if (one.found) continue;
        const files = &evaluator.outline.files;
        if (one.column[0] == 'i') {
            try evaluator.notes.warn(files, .unknown, one.place, "no current is called '{s}' here: a plot has those of sources and coils, and a source of 0 V in series with an element gives its own", .{one.column});
        } else if (one.column[0] != '@') {
            try evaluator.notes.warn(files, .unknown, one.place, "nothing called '{s}' to save", .{one.column});
        } else if (one.remembers) {
            try evaluator.notes.warn(files, .unsupported, one.place, "'{s}' is not given: its module remembers something of the points before, and a value inside a device is worked out from one point alone", .{one.column});
        } else if (one.offers) |offers| {
            var list: std.ArrayList(u8) = .empty;
            for (offers) |offer| try list.print(arena, " {s}", .{offer});
            _ = std.ascii.lowerString(list.items, list.items);
            try evaluator.notes.warn(files, .unsupported, one.place, "'{s}' is not given: its model names{s}", .{ one.column, if (offers.len == 0) " no value of its own" else list.items });
        } else try evaluator.notes.warn(files, .unsupported, one.place, "'{s}' is not given: it is no transistor or diode of an '.op', '.dc' or '.tran'", .{one.column});
    }
}

// ---- private ----

/// Adds what the word of a `.probe` at `cursor` names, `v(a)`, `v(a,b)` or `i(v1)`. Any other is told and passed over, as ngspice
/// does with it: a deck written for HSPICE has formulas there.
fn probed(evaluator: *Evaluator, arena: Allocator, cursor: *Cursor, list: *std.ArrayList(Saved)) Error!void {
    const place = cursor.place();
    const rest = cursor.text[place.at..cursor.end];
    const quoted = if (rest[0] == '\'' or rest[0] == '"') std.mem.findScalarPos(u8, rest, 1, rest[0]) else null;
    const written = if (quoted) |end| rest[0 .. end + 1] else plots.writtenAt(rest)[0];
    const word = cursor.word();
    const is_output = word.len != 0 and std.mem.findScalar(u8, "vViI", word[0]) != null and isPart(word[1..]) and cursor.take('(');
    var named: [2][]const u8 = undefined;
    var count: usize = 0;
    if (is_output) while (count < 2) {
        named[count] = cursor.word();
        count += 1;
        if (!cursor.take(',')) break;
    };
    const is_read = is_output and named[count - 1].len != 0 and cursor.take(')') and (cursor.at == place.at + written.len or cursor.text[cursor.at] == ',');
    if (is_read) {
        for (named[0..count]) |name| try list.append(arena, .{ .column = try plots.columnOf(evaluator, arena, std.ascii.toLower(word[0]), name), .place = place, .is_probe = true });
        return;
    }
    if (word.len != written.len or !isAnalysis(word)) {
        try evaluator.notes.warn(&evaluator.outline.files, .ignored, place, "'{s}' on a .probe is not read: it names 'v(node)' or 'i(source)'; a source of 0 V in series with an element gives its current, a B source a formula", .{written});
    }
    cursor.at = place.at + @as(u32, @intCast(@max(1, written.len)));
}

/// Whether `part` stands between the letter of an output and its bracket: `vm(a)`, `vdb(a)`.
fn isPart(part: []const u8) bool {
    return part.len == 0 or passive.isIn(&.{ "m", "p", "r", "i", "db" }, part);
}

/// Whether hit `a`, the row that asks and the column, stands before `b`.
fn isEarlier(_: void, a: [2]u32, b: [2]u32) bool {
    return if (a[0] != b[0]) a[0] < b[0] else a[1] < b[1];
}

/// Warns of each `.print` and `.plot` that names an output no `.save` keeps: a run without one has every output in its file.
fn sayUnkept(evaluator: *Evaluator, arena: Allocator, saved: []const Saved) Allocator.Error!void {
    var asked: Asked = .{};
    const files = &evaluator.outline.files;
    for (evaluator.outline.controls.items) |control| if (control.kind == .print) {
        // Filled at the first of them: most decks have none, and may save thousands of names.
        if (asked.rows.count() == 0) for (saved, 0..) |one, row| {
            _ = try asked.put(arena, one.column, @intCast(row));
        };
        var cursor = files.at(control.rest);
        while (cursor.peek() != 0) {
            const word = cursor.word();
            // What stands between is a sign, a quote or an analysis; `par(` opens a formula with outputs in it, `2*v(a)`.
            if (word.len == 0) cursor.at += 1;
            var from = word.len;
            while (from > 0 and std.ascii.isAlphabetic(word[from - 1])) from -= 1;
            const letter = if (from == word.len) 0 else std.ascii.toLower(word[from]);
            // `i(`, `v(`, and of a small signal `vm(` to `vdb(`; `int(` is a function.
            if (!cursor.take('(') or !(letter == 'v' and word.len - from <= 3 or letter == 'i' and word.len - from == 1)) continue;
            const one = cursor.called();
            const column = try plots.columnOf(evaluator, arena, letter, one.word);
            if (one.word.len == 0 or names.isGround(names.of(one.word)) or asked.get(column) != null) continue;
            try evaluator.notes.warn(files, .ignored, one.at, "'{s}' of this card is not in the file: beside a .save only what that names is kept", .{column});
            break;
        }
    };
}

fn isAnalysis(word: []const u8) bool {
    for ([_][]const u8{ "tran", "ac", "dc", "op", "noise" }) |known| if (std.ascii.eqlIgnoreCase(known, word)) return true;
    return false;
}
