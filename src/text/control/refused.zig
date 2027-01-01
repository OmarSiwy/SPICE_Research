//! What a report's refusals say of the deck: a run and the job it was of in; notes at the card, the source or the line that they come
//! from out, or the deck refused.
//! Cites: docs/frontend/README.md; docs/DECISIONS.md CH1.
//!
//! Contents:
//! - `pub fn sayCard(deck: *const Deck, notes: *Notes, job: *const Job, why: run.Refusal) Allocator.Error!void`
//! - `pub fn sayHeld(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Error!void`
//! - `pub fn sayDelay(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void`
//! - `pub fn saySteps(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Error!void`
//! - `pub fn stopOf(arena: Allocator, job: *const Job, at: u32) Allocator.Error!?[]const u8`
//! - `pub fn missedAt(arena: Allocator, job: *const Job, climb: anytype) Allocator.Error![]const u8`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const run = @import("run");
const hidden = @import("netlist").place.hidden;
const Deck = @import("root.zig").Deck;
const Job = @import("root.zig").Job;
const Notes = @import("reader").notes.Notes;
const Error = Notes.Error;

/// Says that the card which was to run `job` did not, and the processor did.
pub fn sayCard(deck: *const Deck, notes: *Notes, job: *const Job, why: run.Refusal) Allocator.Error!void {
    const card = deck.outline.controls.items[job.asks[0].control].card;
    if (why == .card) return notes.warn(&deck.outline.files, .ignored, card, "the processor ran this: the graphics card {f}", .{why.card});
    try notes.warn(&deck.outline.files, .ignored, card, "the processor ran this: {s}", .{if (why == .pin) "no graphics card opens" else "no graphics card can"});
}

/// Refuses the deck where its `.ic` has a node at volts that it cannot have.
pub fn sayHeld(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Error!void {
    for (report.refusals) |refusal| if (refusal) |why| if (why == .held) {
        const card = for (deck.outline.controls.items) |control| {
            if (control.kind == .initial) break control.card;
        } else unreachable; // nothing else asks for a node to be held
        const name = job.built.circuit.nodeName(.from(why.held.node.index()));
        if (std.math.isNan(why.held.stands)) return notes.refuse(&deck.outline.files, .value, card, "the .ic has v({s}) at {d:.4} V, and a controlled source gives it its volts: leave it out, or start with 'uic'", .{ name, why.held.asked });
        return notes.refuse(&deck.outline.files, .value, card, "the .ic has v({s}) at {d:.4} V, and a source, or a node of the .ic behind a coil or a line, has it at {d:.4} V when the transient starts", .{ name, why.held.asked, why.held.stands });
    };
}

/// Names the deck's lines on the card of an analysis that cannot have any.
pub fn sayDelay(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void {
    for (report.refusals, job.asks) |refusal, asked| if (refusal) |why| if (why == .delay) {
        const lines = job.built.names.devices[why.delay.index()];
        const arena = notes.arena.allocator();
        var named: std.ArrayList(u8) = .empty;
        for (lines[0..@min(lines.len, 8)]) |name| try named.print(arena, " {s}", .{name});
        if (lines.len > 8) try named.print(arena, " and {d} more", .{lines.len - 8});
        try notes.warn(&deck.outline.files, .unsupported, deck.outline.controls.items[asked.control].card, "this analysis has no way to say a delay, and the deck has lines:{s}", .{named.items});
    };
}

/// Refuses the deck where a transient's steps cannot be numbers beside its end: by the line whose delay asks for them, else by its card.
pub fn saySteps(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Error!void {
    for (report.refusals, job.asks) |refusal, asked| if (refusal) |why| if (why == .steps) {
        const card = deck.outline.controls.items[asked.control].card;
        const steps = why.steps;
        if (steps.line) |line| {
            const name = std.mem.trimStart(u8, job.built.names.devices[line[0]][line[1]], &.{hidden});
            return notes.refuse(&deck.outline.files, .value, card, "{s} has a delay of {e} s, and a run takes steps of half the shortest: added to {e} s, where this one ends, they are no numbers", .{ name, 2 * steps.longest, steps.end });
        }
        return notes.refuse(&deck.outline.files, .value, card, "steps of {e} s at the longest cannot be taken to {e} s: added to it they change nothing, or the shortest that goes with them is no number", .{ steps.longest, steps.end });
    };
}

/// That the model of a device, `at` counted through the batches in their order, stops: by its name, or by its nodes where no analysis asked for names; null
/// past the last one.
pub fn stopOf(arena: Allocator, job: *const Job, at: u32) Allocator.Error!?[]const u8 {
    const circuit = &job.built.circuit;
    var left = at;
    const batch, const names = for (circuit.batches, job.built.names.devices) |batch, names| {
        if (left < batch.instance_count) break .{ batch, names };
        left -= batch.instance_count;
    } else return null;
    var who: std.ArrayList(u8) = .empty;
    if (names.len > 0) try who.appendSlice(arena, std.mem.trimStart(u8, names[left], &.{hidden})) else {
        try who.appendSlice(arena, "the device at");
        for (0..batch.terminal_count) |terminal| {
            const node = batch.terminal(@intCast(terminal))[left];
            try who.print(arena, " {s}", .{if (node == core.circuit.ground) "0" else circuit.nodeName(node)});
        }
    }
    return try arena.print("the model of {s}, {s}, calls '$fatal' or has no value", .{ who.items, device.nameOf(device.modelOfKernel(device.kindOf(batch))) });
}

/// Where a climb that found no operating point gave up (its `stopped` and `unbalanced`), for the end of a sentence; empty where every row balances there.
pub fn missedAt(arena: Allocator, job: *const Job, climb: anytype) Allocator.Error![]const u8 {
    if (try stopOf(arena, job, climb.stopped)) |stop| return arena.print(": {s} at a point on the way", .{stop});
    const missing = climb.unbalanced orelse return "";
    if (missing.unknown >= job.built.circuit.nodeCount()) return ": the last point tried does not balance inside a device or at a source";
    const name = job.built.circuit.nodeName(.from(missing.unknown));
    if (!std.math.isFinite(missing.amount)) return std.fmt.allocPrint(arena, ": the last point tried has no number at {s}", .{name});
    return std.fmt.allocPrint(arena, ": at the last point tried {e:.2} A at {s} have nowhere to go", .{ @abs(missing.amount), name });
}
