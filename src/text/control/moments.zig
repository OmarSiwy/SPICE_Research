//! The state of a circuit at moments of its transient: an `.op` with times
//! behind it and the wave in; a plot a moment out. Between two points of the
//! wave every value is on the line between them, as where a `.meas` finds it.
//! Cites: HSPICE's `.op t1 t2` as ESpice reads it (`docs/using/analyses.md`).
//!
//! Contents:
//! - `pub const Card = struct`: what a card asks.
//! - `pub fn read(evaluator: *Evaluator, arena: Allocator, row: u32) Error!Card`
//! - `pub fn nameOf(arena: Allocator, time: f64) Allocator.Error![]const u8`
//! - `pub fn at(arena: Allocator, wave: Result, time: f64) Allocator.Error!?Result`

const std = @import("std");
const Allocator = std.mem.Allocator;
const Result = @import("core").Result;
const Evaluator = @import("reader").expression.Evaluator;
const Error = @import("reader").notes.Notes.Error;

/// An `.op` with times: its row among the deck's controls, that of its transient, and the times in seconds.
pub const Card = struct { control: u32, over: u32, times: []const f64 };

/// Reads row `row` of the deck's controls. Every time is one its transient gives out.
pub fn read(evaluator: *Evaluator, arena: Allocator, row: u32) Error!Card {
    const controls = evaluator.outline.controls.items;
    const card = controls[row].card;
    var times: std.ArrayList(f64) = .empty;
    var cursor = evaluator.outline.files.at(controls[row].rest);
    while (cursor.peek() != 0) {
        if (std.ascii.isAlphabetic(cursor.peek())) return evaluator.refuse(.unsupported, cursor.place(), "behind an '.op' stand moments of the transient and nothing else: '.op 1n 5n'", .{});
        try times.append(arena, try evaluator.value(&cursor));
    }
    const over = evaluator.outline.about(.tran, row) orelse return evaluator.refuse(.form, card, "an '.op' with times is of a transient, and the deck has no .tran", .{});
    var wave = evaluator.outline.files.at(controls[over].rest);
    _ = try evaluator.value(&wave);
    const end = try evaluator.value(&wave);
    const from = if (wave.peek() == 0 or std.ascii.isAlphabetic(wave.peek())) 0 else try evaluator.value(&wave);
    for (times.items) |time| {
        if (!(time >= from and time <= end)) return evaluator.refuse(.value, card, "the transient gives out {e:.4} to {e:.4} s, and {e:.4} s is not in it", .{ from, end, time });
    }
    return .{ .control = row, .over = over, .times = times.items };
}

/// What a moment is called in its plot's name: `12n`, which ngspice's arithmetic reads as 1.2000000000000002e-8, as 1.2e-8.
pub fn nameOf(arena: Allocator, time: f64) Allocator.Error![]const u8 {
    const rounded = std.fmt.parseFloat(f64, try arena.print("{e:.11}", .{time})) catch unreachable;
    return arena.print("time={e}", .{rounded});
}

/// The state of `wave` at `time`; null where it does not reach there. In `arena`, but for the names.
pub fn at(arena: Allocator, wave: Result, time: f64) Allocator.Error!?Result {
    const stride = wave.varnames.len;
    for (1..wave.npoints) |point| {
        wave.passed(point);
        const before, const here = .{ wave.data[(point - 1) * stride ..][0..stride], wave.data[point * stride ..][0..stride] };
        if (!(before[0] <= time and here[0] >= time)) continue;
        const data = try arena.alloc(f64, stride - 1);
        for (data, before[1..], here[1..]) |*value, old, new| value.* = old + (time - before[0]) * (new - old) / (here[0] - before[0]);
        return .{ .plotname = "Operating Point", .varnames = wave.varnames[1..], .is_complex = false, .npoints = 1, .data = data };
    }
    return null;
}
