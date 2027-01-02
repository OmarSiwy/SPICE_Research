//! What the numbers that a deck draws are called: those it asked for while it was noted, in; a name each, out, that says where in the deck it is
//! drawn and what it moves there: `x1.m1@vth0` for a parameter of a device, `xm@vth0` where the card of the subcircuit `xm` calls draws it, `x1.offset`
//! for a parameter of a body, `nch@vto` for one number of all devices of a model. A number is known by a hash of its path (`reader/dice.zig`), so the
//! names of the bodies that were noted are hashed once more and compared.
//! Cites: ESpice `docs/using/analyses.md` (`<card>@<param>`).
//!
//! Contents:
//! - `pub fn namesOf(arena: Allocator, reached: *const Reached, drawn: *const dice.Names) Allocator.Error![]const []const u8`

const std = @import("std");
const Allocator = std.mem.Allocator;
const dice = @import("reader").dice;
const names = @import("reader").names;
const outlines = @import("reader").outline;
const Files = @import("reader").files.Files;
const Key = names.Key;
const Place = @import("reader").cursor.Place;
const Reached = @import("reached.zig").Reached;

/// Who may draw: its hash, what it is called, and the parameter it moves where its name does not end in it.
const Drawer = struct { hash: u64, text: []const u8, ending: []const u8 = "", is_whole: bool = false };

/// A name for each of `drawn`, asked for by the circuit of `reached`, in `arena`. No two are equal.
pub fn namesOf(arena: Allocator, reached: *const Reached, drawn: *const dice.Names) Allocator.Error![]const []const u8 {
    const elaborator = if (reached.elaborator) |*known| known else return numbered(arena, drawn.rows.count());
    const outline = elaborator.outline;
    var wanted: std.AutoHashMapUnmanaged(u64, std.ArrayList(u32)) = .empty;
    for (drawn.rows.keys(), 0..) |owner, row| try (try wanted.getOrPutValue(arena, owner.hash, .empty)).value_ptr.append(arena, @intCast(row));
    const made = try numbered(arena, drawn.rows.count());

    // Every body is behind the one that calls it.
    const paths = try arena.alloc([]const u8, reached.noted.frames.items.len);
    var drawers: std.ArrayList(Drawer) = .empty;
    for (outline.variations.items) |row| if (!row.per_device) {
        const hash = dice.pathOf(dice.pathOf(@backingInt(dice.What.model), row.model), names.of(row.parameter));
        const model = for (outline.models.items) |known| {
            if (known.name == row.model) break wordBefore(&outline.files, known.place);
        } else continue;
        try drawers.append(arena, .{ .hash = hash, .text = model, .ending = row.parameter });
    };
    for (paths, reached.noted.frames.items) |*path, frame| {
        path.* = "";
        if (frame.scope == outlines.none) continue;
        if (frame.up) |up| if (up.scope != outlines.none) if (elaborator.templates.items[up.scope]) |above| for (above.of('x').place) |place| {
            const call = outline.files.wordAt(place);
            if (dice.pathOf(up.path, names.of(call)) == frame.path) path.* = try arena.print("{s}{s}.", .{ paths[reached.noted.ranks.get(up).?], call });
        };
        const scope = &outline.scopes.items[frame.scope];
        for (scope.parameters.keys(), scope.parameters.values()) |name, value| {
            try drawers.append(arena, .{ .hash = hashOf(frame.path, .parameter, name), .text = try arena.print("{s}{s}", .{ path.*, wordBefore(&outline.files, value) }), .is_whole = true });
        }
        var models = scope.models.iterator();
        while (models.next()) |known| if (known.value_ptr.exact != outlines.none) {
            const place = outline.models.items[known.value_ptr.exact].place;
            try drawers.append(arena, .{ .hash = hashOf(frame.path, .model, known.key_ptr.*), .text = if (path.len > 0) path.*[0 .. path.len - 1] else wordBefore(&outline.files, place) });
        };
        const template = if (frame.scope < elaborator.templates.items.len) elaborator.templates.items[frame.scope] orelse continue else continue;
        for (template.letters, 'a'..) |rows, letter| for (rows.place) |place| {
            const word = outline.files.wordAt(place);
            const hash = hashOf(frame.path, .element, names.of(word));
            const text = try arena.print("{s}{s}", .{ path.*, word });
            try drawers.append(arena, .{ .hash = hash, .text = text, .ending = switch (letter) {
                'r' => "r",
                'c' => "c",
                'l' => "l",
                'v', 'i' => "dc",
                else => "",
            } });
            for (outline.variations.items) |row| if (row.per_device) try drawers.append(arena, .{ .hash = dice.pathOf(hash, names.of(row.parameter)), .text = text, .ending = row.parameter });
        };
    }
    for (drawers.items) |drawer| for ((wanted.get(drawer.hash) orelse continue).items) |row| {
        if (made[row][0] != '#') continue;
        const entry = drawn.rows.values()[row].entry;
        const ending = if (drawer.is_whole) "" else if (drawer.ending.len > 0) drawer.ending else if (entry < reached.noted.count()) switch (reached.noted.entries.items[entry].into) {
            .model => |of| of.name,
            .card => |of| of.name,
            else => "",
        } else "";
        const text = try arena.print("{s}{s}{s}", .{ drawer.text, if (ending.len > 0) "@" else "", ending });
        made[row] = std.ascii.lowerString(text, text);
    };
    var known: std.StringHashMapUnmanaged(u32) = .empty;
    for (made) |*name| {
        const entry = try known.getOrPutValue(arena, name.*, 0);
        entry.value_ptr.* += 1;
        if (entry.value_ptr.* > 1) name.* = try arena.print("{s}#{d}", .{ name.*, entry.value_ptr.* });
    }
    return made;
}

// ---- private ----

fn hashOf(path: u64, what: dice.What, name: Key) u64 {
    return dice.pathOf(path +% @backingInt(what), name);
}

/// `#1`, `#2` and so on, for who has no name.
fn numbered(arena: Allocator, count: usize) Allocator.Error![][]const u8 {
    const made = try arena.alloc([]const u8, count);
    for (made, 1..) |*name, which| name.* = try arena.print("#{d}", .{which});
    return made;
}

/// The last word before `place`, which is where a parameter's value or a model's type stands.
fn wordBefore(files: *const Files, place: Place) []const u8 {
    const before = std.mem.trimEnd(u8, files.at(place).text[0..place.at], " \t\r\n+={'\"");
    return before[if (std.mem.findLastAny(u8, before, " \t\n,(")) |at| at + 1 else 0..];
}
