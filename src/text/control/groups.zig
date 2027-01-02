//! What of a deck's passes goes side by side, and what is asked once they have run: the passes in; groups of them, and what the
//! `.meas`, `.four` and `.fft` cards ask of a step, out. The passes of one step or one run are a group. A deck of one step that sweeps what no
//! run can move, a temperature, a resistor or the outer of two sources, is cut along its sweeps, whose points hang on none before them.
//! Cites: docs/DECISIONS.md NL27 and KR19.
//!
//! Contents:
//! - `pub const Asked = struct`: what is asked of a step's waves.
//!     - `pub fn read(deck: *Deck, gpa: Allocator, arena: Allocator, notes: *Notes, pass: Pass) Notes.Error!Asked`
//!     - `pub fn deinit(asked: *Asked) void`
//!     - `pub fn tell(asked: *const Asked, deck: *const Deck, notes: *Notes, answers: *Answers) Allocator.Error!void`
//! - `pub fn count(passes: []const Pass) u32`: how many groups may go side by side.
//! - `pub fn isCut(passes: []const Pass) bool`: whether they are parts of one step.
//! - `pub fn of(arena: Allocator, passes: []const Pass) Allocator.Error![]const []const Pass`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const measure = @import("measure.zig");
const moments = @import("moments.zig");
const spectra = @import("spectra.zig");
const Answers = @import("answers.zig").Answers;
const Deck = @import("root.zig").Deck;
const Notes = @import("reader").notes.Notes;
const Pass = @import("reader").passes.Pass;

/// What the cards ask of the waves of one step or run, by the values of its first pass, for the others are the points of its sweeps.
pub const Asked = struct {
    way: std.heap.ArenaAllocator,
    measured: []const core.Measure = &.{},
    spectrums: []const spectra.Card = &.{},
    instants: []const moments.Card = &.{},

    /// Reads them for the step of `pass`; what the answers keep of them is in `arena`. The caller must `deinit`.
    pub fn read(deck: *Deck, gpa: Allocator, arena: Allocator, notes: *Notes, pass: Pass) Notes.Error!Asked {
        var asked: Asked = .{ .way = .init(gpa) };
        errdefer asked.deinit();
        // A circuit of a spread is no run of the deck's own.
        if (pass.trial) |trial| if (trial.taken != null) return asked;
        for (deck.outline.controls.items) |control| switch (control.kind) {
            .measure, .four, .fft, .moments => break,
            else => {},
        } else return asked;
        const own = asked.way.allocator();
        var within = try deck.under(own, notes, pass);
        asked.measured = try measure.list(&within.evaluator, arena);
        try notes.settled();
        var spectrums: std.ArrayList(spectra.Card) = .empty;
        var instants: std.ArrayList(moments.Card) = .empty;
        for (within.evaluator.outline.controls.items, 0..) |control, row| if (pass.asks(control.kind)) switch (control.kind) {
            .four, .fft => try spectrums.append(own, try spectra.read(&within.evaluator, arena, @intCast(row))),
            .moments => try instants.append(own, try moments.read(&within.evaluator, arena, @intCast(row))),
            else => {},
        };
        asked.spectrums, asked.instants = .{ spectrums.items, instants.items };
        return asked;
    }

    /// Frees what is not in the answers' arena.
    pub fn deinit(asked: *Asked) void {
        asked.way.deinit();
    }

    /// Adds the spectra and the moments to `answers`, which hold this step and no other, and gives its rows what is measured of them.
    pub fn tell(asked: *const Asked, deck: *const Deck, notes: *Notes, answers: *Answers) Allocator.Error!void {
        for (asked.spectrums) |*card| try answers.addSpectra(&deck.outline.files, notes, card);
        for (asked.instants) |*card| try answers.addMoments(card);
        for (answers.rows.items) |*row| row.measures = asked.measured;
    }
};

/// The most parts a step is cut into behind its first: some for every core there is, and a part's own cost, 20 us, stays small beside its points.
const parts_max = 64;

/// How many steps and runs `passes` are, or parts of the only one: more than so many workers have nothing to do.
pub fn count(passes: []const Pass) u32 {
    var groups: u32 = 1;
    for (1..passes.len) |at| groups += @intFromBool(begins(passes, at));
    return groups;
}

/// Whether the groups of `passes` are parts of one step, whose waves are whole once all have run. Not of a run of a Monte Carlo or a point of a
/// search, which have others beside them.
pub fn isCut(passes: []const Pass) bool {
    return passes.len > 2 and passes[0].step == passes[passes.len - 1].step and passes[0].draw == null and passes[0].trial == null;
}

/// The groups of `passes`, in `arena`.
pub fn of(arena: Allocator, passes: []const Pass) Allocator.Error![]const []const Pass {
    const groups = try arena.alloc([]const Pass, count(passes));
    var from: usize = 0;
    var made: usize = 0;
    for (1..passes.len + 1) |at| {
        if (at < passes.len and !begins(passes, at)) continue;
        groups[made] = passes[from..at];
        made += 1;
        from = at;
    }
    std.debug.assert(made == groups.len);
    return groups;
}

// ---- private ----

/// Whether a group begins at pass `at`, which is not the first. The first part of a step has a point too, on which the others stand.
fn begins(passes: []const Pass, at: usize) bool {
    if (passes[at].step != passes[at - 1].step) return true;
    if (at < 2 or !isCut(passes)) return false;
    return (at - 2) % (std.math.divCeil(usize, passes.len - 2, parts_max) catch unreachable) == 0;
}

// ---- tests ----

test count {
    // Oracle: counted by hand. A step of 2 + 5 passes is a first part of two and five of one; 2 + 130 are 1 + 44 of three at the most; two steps are two.
    var passes: [132]Pass = @splat(.{ .overrides = &.{}, .step = 0, .label = "" });
    try std.testing.expectEqual(1, count(passes[0..2]));
    try std.testing.expectEqual(6, count(passes[0..7]));
    try std.testing.expectEqual(1 + 44, count(&passes));
    for (passes[3..7]) |*pass| pass.step = 1;
    try std.testing.expectEqual(2, count(passes[0..7]));
}
