//! What a report's refusals say of the deck, and what its coils have to do with a rest it has not: a run and the job it was of in; notes at the card, the
//! source or the line that they come from out, or the deck refused.
//! Cites: docs/frontend/README.md; docs/DECISIONS.md CH1.
//!
//! Contents:
//! - `pub fn sayCard(deck: *const Deck, notes: *Notes, job: *const Job, why: run.Refusal) Allocator.Error!void`
//! - `pub fn sayHeld(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Error!void`
//! - `pub fn sayDelay(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void`
//! - `pub fn saySteps(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Error!void`
//! - `pub fn sayForward(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void`
//! - `pub fn shortedOf(job: *const Job, report: *const run.Report) ?starts.Coil`
//! - `pub fn sayLoop(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!bool`
//! - `pub fn sayRound(deck: *const Deck, notes: *Notes, job: *const Job, current: u32) Allocator.Error!void`
//! - `pub fn stopOf(arena: Allocator, job: *const Job, at: u32) Allocator.Error!?[]const u8`
//! - `pub fn missedAt(arena: Allocator, job: *const Job, climb: anytype) Allocator.Error![]const u8`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const run = @import("run");
const hidden = @import("netlist").place.hidden;
const starts = @import("netlist").starts;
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

/// Says of a transient from given volts that they put a junction so far forward that it starts with the charge of a current that no part has (`Steps.forward`), and how to give them without.
pub fn sayForward(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void {
    for (report.steps, job.asks, job.session.queries) |steps, asked, query| {
        const control = deck.outline.controls.items[asked.control];
        if (control.kind != .tran) continue;
        const row = job.session.parameters.tran[query.params];
        if (row.start != .initial or row.charged) continue;
        const batch, const instance = deviceAt(&job.built.circuit, steps.forward) orelse continue;
        const arena = notes.arena.allocator();
        var volts: std.ArrayList(u8) = .empty;
        for (0..job.built.circuit.batches[batch].terminal_count) |terminal| {
            const node = job.built.circuit.batches[batch].terminal(@intCast(terminal))[instance];
            if (node == core.circuit.ground) continue;
            try volts.print(arena, "{s}v({s}) at {d:.4} V", .{ if (volts.items.len > 0) ", " else "", std.mem.trimStart(u8, job.built.circuit.nodeName(node), &.{hidden}), row.start.initial[node.index()] });
        }
        try notes.warn(&deck.outline.files, .unsettled, control.card, "{s} begins far forward, with {s}: it starts with the charge of a current that no part has, and what follows is off until that is gone. Give the volts to the capacitor that holds them, by its own 'ic=' and not by an .ic, and it starts without", .{ try nameOf(arena, job, batch, instance), volts.items });
    }
}

/// That the model of a device, `at` counted through the batches in their order, stops: by its name, or by its nodes where no analysis asked for names; null
/// past the last one.
pub fn stopOf(arena: Allocator, job: *const Job, at: u32) Allocator.Error!?[]const u8 {
    const batch, const instance = deviceAt(&job.built.circuit, at) orelse return null;
    return try arena.print("the model of {s}, {s}, calls '$fatal' or has no value", .{ try nameOf(arena, job, batch, instance), device.nameOf(device.modelOfKernel(device.kindOf(job.built.circuit.batches[batch]))) });
}

/// The coil that is left with volts across it at rest, where that is why an analysis of `job` has no operating point: it closes a loop of coils and sources. Another
/// coil's row may be the one that misses most where a climb gave up, and says nothing of why.
pub fn shortedOf(job: *const Job, report: *const run.Report) ?starts.Coil {
    const loop = report.loop orelse return null;
    return for (report.statuses, report.waited, report.continuation) |status, waited, climb| {
        if (status == .complete) continue;
        const missing = (if (waited) |needed| needed.unbalanced else climb.unbalanced) orelse continue;
        if (missing.unknown == loop.coil.index()) break starts.coilOf(job.built, missing.unknown);
    } else null;
}

/// Names the coil that is left with volts across it at rest, where that is why an analysis of `job` has no operating point, or that closes a loop, where a period was
/// not found beside it: one a user can mend. Whether it is.
pub fn sayLoop(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!bool {
    const coil = shortedOf(job, report) orelse {
        const loop = report.loop orelse return false;
        const coil = starts.coilOf(job.built, loop.coil.index()) orelse return false;
        for (report.statuses, job.asks) |status, asked| if (status == .failed) switch (deck.outline.controls.items[asked.control].kind) {
            .hb, .pss => {
                try notes.warn(&deck.outline.files, .unsettled, deck.outline.controls.items[asked.control].card, "{s} closes a loop of coils and sources alone: nothing brings what goes round it to a period. Give it its resistance in series", .{coil.name});
                return true;
            },
            else => {},
        };
        return false;
    };
    const card = deck.outline.controls.items[job.asks[0].control].card;
    if (coil.source) |source| {
        try notes.warn(&deck.outline.files, .unsettled, card, "{s} lies straight across {s}: at rest a coil is a wire, and nothing limits the current. Give it its resistance in series, or start a transient with 'uic'", .{ coil.name, source });
    } else try notes.warn(&deck.outline.files, .unsettled, card, "{s} closes a loop of coils and sources alone, whose volts do not cancel: at rest a coil is a wire, and nothing limits the current. Give it its resistance in series, or start a transient with 'uic'", .{coil.name});
    return true;
}

/// Says that the operating point has a current that its loop's flux alone decides, in the coil whose current is `current`.
pub fn sayRound(deck: *const Deck, notes: *Notes, job: *const Job, current: u32) Allocator.Error!void {
    const coil = starts.coilOf(job.built, current) orelse return;
    try notes.warn(&deck.outline.files, .unsettled, deck.outline.controls.items[job.asks[0].control].card, "{s} closes a loop of coils and sources alone, and at rest nothing says what current goes round it: here the one that leaves the loop without a flux, as when every source rises from zero. Its resistance in series decides it", .{coil.name});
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

// ---- private ----

/// The batch and the instance of the device `at`, counted through the batches in their order; null past the last one.
fn deviceAt(circuit: *const core.circuit.Circuit, at: u32) ?struct { usize, u32 } {
    var left = at;
    return for (circuit.batches, 0..) |batch, index| {
        if (left < batch.instance_count) break .{ index, left };
        left -= batch.instance_count;
    } else null;
}

/// The name of a device, or its nodes where no analysis asked for names.
fn nameOf(arena: Allocator, job: *const Job, index: usize, instance: u32) Allocator.Error![]const u8 {
    const names = job.built.names.devices[index];
    if (names.len > 0) return std.mem.trimStart(u8, names[instance], &.{hidden});
    const batch = job.built.circuit.batches[index];
    var who: std.ArrayList(u8) = .empty;
    try who.appendSlice(arena, "the device at");
    for (0..batch.terminal_count) |terminal| {
        const node = batch.terminal(@intCast(terminal))[instance];
        try who.print(arena, " {s}", .{if (node == core.circuit.ground) "0" else job.built.circuit.nodeName(node)});
    }
    return who.items;
}
