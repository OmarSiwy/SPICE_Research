//! A `.pz` as the deck writes it: the card and the circuit's names in; what
//! the core is asked for out.
//! Cites: ngspice 47 `spicelib/parser/inp2dot.c` (`.pz in+ in- out+ out- cur|vol pol|zer|pz`); HSPICE's `.pz v(out) source`.
//!
//! Contents:
//! - `pub fn read(asker: *Asker, control: Control, cursor: *Cursor) Error!Row("pz")`

const std = @import("std");
const core = @import("core");
const names = @import("reader").names;
const session = @import("session.zig");
const Asker = session.Asker;
const Control = @import("reader").outline.Control;
const Cursor = @import("reader").cursor.Cursor;
const Row = session.Row;
const Error = @import("reader").notes.Notes.Error;
const unknownOf = core.circuit.Circuit.unknownOf;

/// Reads the card `control`; `cursor` stands behind its keyword, and then behind all it knows.
pub fn read(asker: *Asker, control: Control, cursor: *Cursor) Error!Row("pz") {
    var row = try rootsOf(asker, control, cursor);
    row.nearest = try nearestOf(asker, cursor);
    return row;
}

// ---- private ----

/// `in+ in- out 0 vol|cur pol|zer|pz`; `v(out) source`; or nothing, the circuit's poles.
fn rootsOf(asker: *Asker, control: Control, cursor: *Cursor) Error!Row("pz") {
    const evaluator = asker.evaluator;
    var ahead = cursor.*;
    if (if (ahead.item()) |item| item.key != 0 else true) return .{ .wants = .poles };
    _ = ahead.word();
    if (ahead.take('(')) {
        const output, const against = try asker.quantity(cursor);
        return .{ .output = output, .against = against, .source = try asker.source(cursor) };
    }
    const ends = [2]core.circuit.NodeId{ try asker.nodeOrGround(cursor), try asker.nodeOrGround(cursor) };
    const output = try asker.node(cursor);
    const against = try asker.nodeOrGround(cursor);
    if (against == output) return evaluator.refuse(.value, control.card, "both nodes of this output are one", .{});
    var row: Row("pz") = .{ .output = unknownOf(output), .against = unknownOf(against) };
    switch (cursor.name()) {
        names.of("cur") => {
            if (ends[0] == ends[1]) return evaluator.refuse(.value, control.card, "both nodes of this input are one", .{});
            row.current = .{ unknownOf(ends[0]), unknownOf(ends[1]) };
        },
        names.of("vol") => {
            const between = for (asker.built.names.sources, 0..) |source, at| {
                // Which way round moves no root.
                if (!source.drives and (std.meta.eql(source.ends, ends) or std.meta.eql(source.ends, .{ ends[1], ends[0] }))) break at;
            } else return evaluator.refuse(.unknown, control.card, "no voltage source stands between the input's nodes; for a current into them write '.pz in 0 out 0 cur pz'", .{});
            for (asker.built.ports) |port| if (port.source == between) return evaluator.refuse(.unsupported, control.card, "the source between the input's nodes is a port and stands behind its {d} ohms, so its volts are not theirs: '.pz v(out) {s}' goes from the source itself", .{ port.ohms, asker.built.names.sources[between].name });
            row.source = .from(between);
        },
        else => return evaluator.refuse(.form, control.card, "the input is a voltage or a current: '.pz in 0 out 0 vol pz', or 'cur'", .{}),
    }
    row.wants = switch (cursor.name()) {
        names.of("pol") => .poles,
        names.of("zer") => .zeros,
        names.of("pz") => .both,
        else => return evaluator.refuse(.form, control.card, "what is asked for is 'pol', 'zer' or 'pz'", .{}),
    };
    return row;
}

/// `nearest=40` at a card's end: so many poles and so many zeros, the slowest; null for all of them.
fn nearestOf(asker: *Asker, cursor: *Cursor) Error!?u32 {
    const evaluator = asker.evaluator;
    const item = cursor.item() orelse return null;
    if (item.key != comptime names.of("nearest")) return evaluator.refuse(.form, item.place, "behind what a '.pz' asks for stands 'nearest=' and a number, or nothing", .{});
    const count = try evaluator.value(cursor);
    if (!(count >= 1 and count <= 1e9 and count == @round(count))) return evaluator.refuse(.value, item.place, "'nearest' is a whole number from one on", .{});
    return @intFromFloat(count);
}
