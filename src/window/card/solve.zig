//! The solve of a card's round: the window's system, its first direction and the sums of that, as `loop.zig` opened them, in; the solution
//! in the round, out. GMRES over all steps at once, behind the held inverses; the host has the small matrix, the card the vectors. A step that is
//! no number is left out with those behind it, and where a solve does not end it is made again over half of the steps.
//! Cites: Saad and Schultz 1986 (GMRES); docs/DECISIONS.md TW12, TW13; `research/campaign/card/core/README.md`.
//!
//! Contents:
//! - `pub fn solve(loop: anytype) !u32`

const std = @import("std");
const builtin = @import("builtin");
const probe = @import("probe");
const exec = @import("exec");
const kernels = @import("kernels.zig");
const layout = @import("view.zig");
const parts = layout.parts;
const basis_max = layout.basis_max;
const groupsOf = layout.groupsOf;
const lanes_max = layout.lanes_max;

/// The residual a solve stops at, as a share of its first (`research/campaign/card/core/inverse.sh`).
const stop = 1e-3;
/// The share of a vector's square under which what is left of it beside the basis is mostly rounding: read as zero it ended a solve that had solved nothing.
const digits_lost = 1e-12;
/// The solves that must end, one after another, before a window that was cut to half for one that did not takes a step more.
const widens_after = 8;

/// Leaves the solution of the steps it could solve for in the round, whose `live` says how many, and returns its directions. The loop's `spent` counts those of
/// every try, and `unsolved` says whether one step alone was too many.
pub fn solve(loop: anytype) !u32 {
    var used = try once(loop);
    loop.spent += used;
    loop.calm += 1;
    // What couples each step to the next may be more than so many at once let a solve find: half of them, on the same system.
    while (loop.unsolved and loop.round.live > 1) {
        loop.wide, loop.calm = .{ loop.round.live / 2, 0 };
        try keep(loop, loop.wide);
        used = try once(loop);
        loop.spent += used;
    }
    if (loop.calm >= widens_after and loop.wide < loop.view.lanes) loop.wide, loop.calm = .{ loop.wide + 1, 0 };
    return used;
}

// ---- private ----

/// GMRES over all steps; leaves the solution in the round and returns its directions. The points published
/// came with the round's first wait: the card works while they are written down.
fn once(loop: anytype) !u32 {
    const site = loop.window.context.site;
    const solving = probe.begin(site.io, site.ledger);
    try loop.wait();
    var first = @sqrt(sumOf(loop.sums[0..parts]));
    if (!std.math.isFinite(first)) {
        try cut(loop);
        first = @sqrt(sumOf(loop.sums[0..parts]));
    }
    var h: [basis_max][basis_max + 1]f64 = undefined;
    var turns: [basis_max][2]f64 = undefined;
    var g: [basis_max + 1]f64 = undefined;
    g[0] = first;
    var used: u32 = 0;
    const most = if (builtin.is_test) @import("../root.zig").card_directions orelse basis_max else basis_max;
    while (first > 0 and @abs(g[used]) > stop * first and used < most) : (used += 1) {
        const Applied = struct {
            loop: @TypeOf(loop),
            j: u32,

            fn launches(of: @This()) exec.Error!void {
                try apply(of.loop, of.j);
            }
        };
        const j = used;
        try loop.queue.replay(&loop.records[j], Applied{ .loop = loop, .j = j }, Applied.launches);
        try loop.record();
        try loop.wait();
        const column = &h[j];
        column.* = @splat(0);
        var left = along(loop, j, column);
        if (left <= digits_lost * sumOf(loop.sums[(j + 1) * parts ..][0..parts])) {
            try again(loop, j);
            left = along(loop, j, column);
        }
        column[j + 1] = @sqrt(@max(left, 0));
        for (turns[0..j], 0..) |turn, k| {
            const old = column[k];
            column[k] = turn[0] * old + turn[1] * column[k + 1];
            column[k + 1] = turn[0] * column[k + 1] - turn[1] * old;
        }
        const length = std.math.hypot(column[j], column[j + 1]);
        turns[j] = .{ column[j] / length, column[j + 1] / length };
        column[j] = length;
        g[j + 1] = -turns[j][1] * g[j];
        g[j] *= turns[j][0];
    }
    try loop.record();
    loop.unsolved = @abs(g[used]) > 0.1 * first;
    var j = used;
    while (j > 0) {
        j -= 1;
        for (j + 1..used) |i| g[j] -= h[i][j] * g[i];
        g[j] /= h[j][j];
        loop.round.solution[j] = g[j];
    }
    probe.end(solving, site.io, site.ledger, site.worker, site.query, .solve, used);
    return used;
}

/// Adds to `column` what the vector in the making has along the first `j + 1` of the basis, as summed; the square of the rest of it.
fn along(loop: anytype, j: usize, column: []f64) f64 {
    var left = sumOf(loop.sums[(j + 1) * parts ..][0..parts]);
    for (column[0 .. j + 1], 0..) |*value, k| {
        const share = sumOf(loop.sums[k * parts ..][0..parts]);
        value.* += share;
        left -= share * share;
    }
    return left;
}

/// The vector in the making taken out of the first `j + 1` of the basis once more: so little was left that its length had no digits.
fn again(loop: anytype, j: u32) !void {
    const view = &loop.view;
    const update_groups = groupsOf(view.unknowns * view.lanes, 1);
    try loop.launch(kernels.Update, update_groups, .{ .view = view.*, .index = j + 1, .stage = 1 });
    try loop.launch(kernels.Dots, parts * (j + 2), .{ .view = view.*, .index = j + 1 });
    try loop.launch(kernels.Update, update_groups, .{ .view = view.*, .index = j + 1 });
    try loop.queue.download(f64, loop.sums[0 .. parts * (j + 2)], view.sums);
    try loop.wait();
}

/// Takes the first step that is no number, and those behind it, out of the round, so that they do not take the steps before
/// along: a guess far ahead can lie where a model's exponentials end. The judge has them lost, as the host's window has.
fn cut(loop: anytype) !void {
    const view = &loop.view;
    const far = &view.round[0];
    try loop.queue.download(f64, &loop.round.worst, &far.worst);
    try loop.wait();
    try keep(loop, for (loop.round.worst[0..loop.round.live], 0..) |worst, k| {
        if (worst != 0) break @intCast(k);
    } else 0);
}

/// The round's system for its first `live` steps alone, ready to be solved.
fn keep(loop: anytype, live: u32) !void {
    const view = &loop.view;
    const far = &view.round[0];
    loop.round.live = live;
    loop.round.worst = @splat(0);
    try loop.queue.upload(u32, (&far.live)[0..1], (&loop.round.live)[0..1]);
    try loop.queue.upload(f64, &far.worst, &loop.round.worst);
    try loop.queue.upload(f32, &far.size, &loop.round.size);
    try loop.launch(kernels.System, groupsOf(view.unknowns, lanes_max), .{ .view = view.* });
    try loop.launch(kernels.Weigh, groupsOf(view.unknowns, lanes_max), .{ .view = view.* });
    try loop.launch(kernels.Dots, parts, .{ .view = view.* });
    try loop.launch(kernels.Update, groupsOf(view.unknowns * view.lanes, 1), .{ .view = view.* });
    try loop.queue.download(f64, loop.sums[0..parts], view.sums);
    try loop.wait();
}

/// What one application of the window's matrix behind the held inverses launches, its sums on their way up.
fn apply(loop: anytype, j: u32) exec.Error!void {
    const view = &loop.view;
    const stage_groups = groupsOf(view.unknowns, layout.piece_lanes);
    for (0..2) |stage| {
        const at: u32 = @intCast(stage);
        try loop.launch(kernels.Right, stage_groups, .{ .view = view.*, .index = j, .stage = at });
        for ([_]u32{ 0, 2, 1 }) |product| for (0..loop.inverses.count) |index| {
            if (loop.in_use >> @intCast(index) & 1 == 0) continue;
            const first, const end = loop.inverses.groups[index][product];
            if (end > first) try loop.launch(kernels.Held, end - first, .{ .view = view.*, .index = product, .stage = at, .held = @intCast(index), .first = first });
        };
        try loop.launch(kernels.Correct, stage_groups, .{ .view = view.*, .index = j, .stage = at });
    }
    try loop.launch(kernels.Apply, groupsOf(view.unknowns, lanes_max), .{ .view = view.*, .index = j });
    try loop.launch(kernels.Dots, parts * (j + 2), .{ .view = view.*, .index = j + 1 });
    try loop.launch(kernels.Update, groupsOf(view.unknowns * view.lanes, 1), .{ .view = view.*, .index = j + 1 });
    try loop.queue.download(f64, loop.sums[0 .. parts * (j + 2)], view.sums);
}

fn sumOf(values: []const f64) f64 {
    var sum: f64 = 0;
    for (values) |value| sum += value;
    return sum;
}
