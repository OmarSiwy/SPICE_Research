//! A window of time steps on a card: a transient whose start a window of one
//! lane has evaluated in; its accepted points, as that window's own rounds
//! give them, out. Every step's system is solved at once, by GMRES behind
//! held inverses. The host decides, on one thread and by the window's own
//! rules; a queue (`exec.Queue`) does the arithmetic (`kernels.zig`), a
//! card's or the host's, with the same bits.
//!
//! An iterate is never copied: a step keeps its slot. Where a step moves, the
//! window's rule runs on weights of the slots, a unit vector each, and the
//! card sums.
//! Cites: `research/campaign/card/core/README.md`; Saad and Schultz 1986
//! (GMRES); docs/DECISIONS.md TW11.
//!
//! Contents:
//! - `pub fn run(comptime backend: exec.Backend, window: anytype, team: *exec.Pool, lanes: u32, start: []const f64) Error!Totals`
//! - `pub fn admits(circuit: *const Circuit, structure: *const Structure, split: *const Reduction) bool`: whether a card can run it.
//! - `pub const Error`: a card's, the allocator's, or more lengths of step than `inverses_max` serve.
//! - `pub const Totals = struct`: what the rounds did.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const solver = @import("solver");
const abi = @import("vera_abi");
const grid = @import("../grid.zig");
const passing = @import("../pass.zig");
const grading = @import("../grade.zig");
const sweep = @import("../sweep.zig");
const Turn = @import("../lane.zig").Turn;
const tables = @import("tables.zig");
const kernels = @import("kernels.zig");
const layout = @import("view.zig");
const inverse = @import("inverse.zig");
const Inverse = inverse.Inverse;
const Round = layout.Round;
const View = layout.View;
const clock = solver.integrate.clock;
const held = solver.linear.held;
const lanes_max = layout.lanes_max;
const slots_max = layout.slots_max;
const parts = layout.parts;
const basis_max = layout.basis_max;

/// The residual a solve stops at, as a share of its first (`research/campaign/card/core/inverse.sh`).
const stop = 1e-3;
/// How far the held inverses' weights lie apart, as a ratio: no step is over its root from one. What their factor leaves out.
const apart = 4.0;
const cut = 1e-5;
/// Entries in a piece of a held row, but where the row would need over a group's.
const piece_entries = 64;
/// Tolerances from its answer at which a step's bounds are trusted (`sweep.zig`).
const near_tolerances = 30;
/// The most held inverses of a run: twice what one was ever seen to need.
const inverses_max = 16;
/// The most rounds before a bug is assumed.
const rounds_max = 1 << 24;

/// Whether the kernels know all of `circuit` (`tables.admits`), and a held inverse can number its unknowns.
pub fn admits(circuit: *const core.circuit.Circuit, structure: *const held.Structure, split: *const solver.linear.reduction.Reduction) bool {
    return structure.n < inverse.unknowns_max and tables.admits(circuit, split);
}

pub const Error = exec.Error || Allocator.Error || error{TooManyInverses};

pub const Totals = struct { end: clock.State, rounds: u32 = 0, iterations: u32 = 0, moves: u32 = 0 };

/// The kernels of a queue.
const every = kernels.all ++ tables.production_kernels;

/// One step in the window.
const Step = struct {
    turn: Turn,
    slot: u32,
    seed: u32,
    iterates: u32,
    led: u32,
    /// Whether its next iterate moves, and its weights on the slots.
    moves: bool,
    weights: [slots_max]f64,
};

/// A published step still read.
const Kept = struct { time: f64, slot: u32 };

/// Runs the transient of `window`, started and of one lane, `lanes` steps at a time on `backend`, from `start`.
/// Appends each accepted point to its waveform. Allocates what it needs before the first round, but for a held
/// inverse where a length of step asks for one. `team` makes the tables and the inverses.
pub fn run(comptime backend: exec.Backend, window: anytype, team: *exec.Pool, lanes: u32, start: []const f64) Error!Totals {
    assert(lanes >= 1 and lanes <= lanes_max);
    const site = window.context.site;
    const making = probe.begin(site.io);
    var loop: Loop(backend, @TypeOf(window)) = undefined;
    var arena: std.heap.ArenaAllocator = .init(window.gpa);
    defer arena.deinit();
    try loop.init(arena.allocator(), window, team, lanes);
    defer loop.deinit();
    probe.end(making, site.io, site.ledger, site.worker, site.query, .schedule, lanes);
    try loop.begin(start);
    try loop.join(.init(window.track.lane, window.track.breakpoints[0]));
    while (true) {
        assert(loop.totals.rounds < rounds_max);
        try loop.send();
        try loop.close(try loop.solve());
        loop.totals.rounds += 1;
        loop.totals.end = try loop.judge() orelse continue;
        // The last points are still on the card.
        if (loop.published > 0) {
            try loop.fetch();
            try loop.wait();
            try loop.record();
        }
        return loop.totals;
    }
}

// ---- private ----

fn Loop(comptime backend: exec.Backend, comptime Window: type) type {
    const Queue = exec.Queue(backend, &every);
    return struct {
        gpa: Allocator,
        window: Window,
        team: *exec.Pool,
        queue: Queue,
        view: View,
        made: tables.Tables,
        structure: *const held.Structure,
        /// The host's side of what goes down and comes up.
        round: *Round,
        sums: []f64,
        fed: []f64,
        source_x: []f64,
        out: []f64,
        /// The applications and the start of a round, as recorded for the inverses in use and the steps there are.
        records: [basis_max]Queue.Record,
        opening: Queue.Record,
        in_use: u32,
        recorded_live: u32,
        /// The held inverses: their weights, and either product's first group of each and of the next; the pieces and entries taken, and the room there is.
        shifts: std.ArrayList(f64),
        groups: [inverses_max + 1][2]u32,
        used: [2][2]usize,
        room: [2]usize,
        /// The window, oldest step first; the last three published steps, newest first; the slots nobody reads.
        steps: [lanes_max]Step,
        count: usize,
        past: [3]Kept,
        free: std.ArrayList(u32),
        last_promoted: f64,
        /// By source and slot: its branch's current at the step's iterate.
        branch: []f64,
        /// Published steps whose unknowns are still on their way, and what of them the host knows: times, and a source's volts and current.
        published: usize,
        times: [lanes_max]f64,
        known: [][2]f64,
        totals: Totals,

        const Self = @This();

        fn init(loop: *Self, memory: Allocator, window: Window, team: *exec.Pool, lanes: u32) Error!void {
            const context = &window.context;
            loop.* = undefined;
            loop.gpa = window.gpa;
            loop.window = window;
            loop.team = team;
            loop.structure = context.linear.member.held_factor.structure;
            loop.totals = .{ .end = undefined };
            loop.records = @splat(.{});
            loop.opening = .{};
            loop.in_use = 0;
            loop.recorded_live = 0;
            loop.shifts = .empty;
            loop.groups[0] = .{ 0, 0 };
            loop.used = @splat(.{ 0, 0 });
            loop.count = 0;
            loop.past = @splat(.{ .time = 0, .slot = 0 });
            loop.last_promoted = std.math.inf(f64);
            loop.published = 0;
            const sources = loop.split().sources.len;
            loop.free = try .initCapacity(memory, slots_max);
            for (1..lanes + 3) |slot| loop.free.appendAssumeCapacity(@intCast(slot));
            loop.branch = try memory.alloc(f64, sources * slots_max);
            loop.known = try memory.alloc([2]f64, sources * lanes);
            try loop.queue.init(loop.gpa, 0);
            errdefer loop.queue.deinit();
            const view = &loop.view;
            loop.made = try .init(memory, loop.gpa, &loop.queue, view, .{ .circuit = context.circuit, .split = loop.split(), .structure = loop.structure, .accuracy = context.accuracy, .lanes = lanes, .pool = team });
            loop.round = &(try loop.queue.staging(Round, 1))[0];
            loop.round.* = std.mem.zeroes(Round);
            loop.round.band = window.band;
            loop.sums = try loop.queue.staging(f64, parts * (basis_max + 2));
            loop.fed = try loop.queue.staging(f64, loop.made.source_of_part.len * lanes);
            loop.source_x = try loop.queue.staging(f64, sources * lanes);
            loop.out = try loop.queue.staging(f64, view.unknowns * lanes);
        }

        fn deinit(loop: *Self) void {
            loop.forgetAll();
            loop.shifts.deinit(loop.gpa);
            loop.queue.deinit();
        }

        /// The start point: evaluated, its charges and the sites' at rest.
        fn begin(loop: *Self, start: []const f64) Error!void {
            const view = &loop.view;
            const values = try loop.queue.staging(f64, view.rows * view.slots);
            @memset(values, 0);
            for (loop.made.row_of, start) |row, value| {
                if (row != tables.none) values[row * view.slots] = value;
            }
            try loop.queue.upload(f64, view.x, values);
            for (loop.split().sources, 0..) |source, s| @memset(loop.branch[s * slots_max ..][0..slots_max], start[source.branch]);
            loop.round.live = 1;
            loop.clear();
            try loop.queue.upload(Round, view.round, loop.round[0..1]);
            try loop.assemble();
            try loop.launch(kernels.Close, groupsOf(view.matrix_rows, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Sites, groupsOf(view.sites, lanes_max), .{ .view = view.* });
            try loop.wait();
        }

        /// Clears what the card writes into the round.
        fn clear(loop: *Self) void {
            loop.round.worst = @splat(0);
            loop.round.bound = @splat(@splat(std.math.inf(f64)));
            loop.round.limited = @splat(0);
        }

        /// The round as the host has it, down; the published points on their way up; every iterate where it stands now.
        fn send(loop: *Self) Error!void {
            const view = &loop.view;
            const round = loop.round;
            const lane = &loop.window.lanes[0];
            assert(loop.count > 0);
            round.live = @intCast(loop.count);
            round.settled = loop.past[0].slot;
            loop.clear();
            for (loop.steps[0..loop.count], 0..) |*step, k| {
                const turn = &step.turn;
                round.slot[k] = step.slot;
                round.seed[k] = step.seed;
                for (0..3) |back| round.before[back][k] = if (back < k) loop.steps[k - 1 - back].slot else loop.past[back - k].slot;
                round.current[k] = turn.weights.current;
                round.previous[k] = turn.weights.previous;
                round.slope[k] = turn.weights.slope;
                assert(turn.weights.before == 0);
                const h = [3]f64{ turn.attempt.step, turn.attempt.taken, turn.attempt.taken_before };
                for ([6]f64{ h[0], h[1], h[2], h[0] + h[1], h[1] + h[2], h[0] + h[1] + h[2] }, 0..) |over, q| round.per[q][k] = 1 / over;
                round.moves[k] = @intFromBool(step.moves);
                round.weights[k] = step.weights;
                round.held[k] = try loop.heldFor(turn.weights.current);
                lane.sourcesAt(loop.window.context, turn.attempt.target);
                for (loop.split().sources, 0..) |source, s| {
                    const volts = lane.volts[source.branch - loop.window.context.circuit.nodeCount()];
                    loop.source_x[s * view.lanes + k] = if (source.negative) -volts else volts;
                }
            }
            // A branch's current moves as its step does.
            for (0..loop.split().sources.len) |s| {
                const row = loop.branch[s * slots_max ..][0..slots_max];
                const old = row.*;
                for (loop.steps[0..loop.count]) |*step| if (step.moves) {
                    row[step.slot] = 0;
                    for (step.weights[0..view.slots], old[0..view.slots]) |weight, value| row[step.slot] += weight * value;
                };
            }
            try loop.queue.upload(f64, view.source_x, loop.source_x);
            try loop.fetch();
            var in_use: u32 = 0;
            for (round.held[0..loop.count]) |index| in_use |= @as(u32, 1) << @intCast(index);
            if (in_use != loop.in_use or round.live != loop.recorded_live) loop.forgetAll();
            loop.in_use = in_use;
            loop.recorded_live = round.live;
            try loop.queue.replay(&loop.opening, loop, open);
        }

        /// Every iterate placed, its system, and the first direction.
        fn open(loop: *Self) exec.Error!void {
            const view = &loop.view;
            try loop.launch(kernels.Place, groupsOf(view.rows, lanes_max), .{ .view = view.* });
            try loop.assemble();
            try loop.launch(kernels.System, groupsOf(view.unknowns, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Dots, parts, .{ .view = view.* });
            try loop.launch(kernels.Update, groupsOf(view.unknowns * view.lanes, 1), .{ .view = view.* });
            try loop.queue.download(f64, loop.sums[0..parts], view.sums);
        }

        fn forgetAll(loop: *Self) void {
            for (&loop.records) |*recorded| loop.queue.forget(recorded);
            loop.queue.forget(&loop.opening);
        }

        /// Sends the round, and asks for the unknowns of the published steps, if any.
        fn fetch(loop: *Self) exec.Error!void {
            const view = &loop.view;
            try loop.queue.upload(Round, view.round, loop.round[0..1]);
            const size = view.unknowns * loop.published;
            try loop.launch(kernels.Publish, groupsOf(size, 1), .{ .view = view.*, .index = @intCast(loop.published) });
            try loop.queue.download(f64, loop.out[0..size], view.out);
        }

        /// Appends the published points, now here.
        fn record(loop: *Self) Error!void {
            const points = &loop.window.waveform.points;
            for (0..loop.published) |step| {
                try points.append(loop.gpa, loop.times[step]);
                loop.write(try points.addManyAsSlice(loop.gpa, loop.made.row_of.len), step);
            }
            loop.published = 0;
        }

        /// Writes the unknowns of published step `step`.
        fn write(loop: *const Self, point: []f64, step: usize) void {
            const n: usize = loop.view.unknowns;
            for (point, loop.made.row_of) |*value, row| {
                if (row < n) value.* = loop.out[step * n + row];
            }
            for (loop.split().sources, 0..) |source, s| point[source.node], point[source.branch] = loop.known[s * loop.view.lanes + step];
        }

        /// Every step's system at its iterate.
        fn assemble(loop: *Self) exec.Error!void {
            const view = &loop.view;
            for (loop.made.kinds) |*batch| {
                batch.args.live = loop.round.live;
                inline for (tables.production_kernels, 0..) |K, index| {
                    if (index == batch.kernel) try loop.launch(K, @divCeil(batch.args.instances * view.lanes, K.size), batch.args);
                }
            }
            try loop.launch(kernels.Rows, groupsOf(view.matrix_rows, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Entries, groupsOf(view.entries, lanes_max), .{ .view = view.* });
        }

        /// GMRES over all steps; leaves the solution in the round and returns its directions. The points published
        /// came with the round's first wait: the card works while they are written down.
        fn solve(loop: *Self) Error!u32 {
            const site = loop.window.context.site;
            const solving = probe.begin(site.io);
            try loop.wait();
            const first = @sqrt(sumOf(loop.sums[0..parts]));
            var h: [basis_max][basis_max + 1]f64 = undefined;
            var turns: [basis_max][2]f64 = undefined;
            var g: [basis_max + 1]f64 = undefined;
            g[0] = first;
            var used: u32 = 0;
            while (first > 0 and @abs(g[used]) > stop * first and used < basis_max) : (used += 1) {
                const Applied = struct {
                    loop: *Self,
                    j: u32,

                    fn apply(of: @This()) exec.Error!void {
                        try of.loop.apply(of.j);
                    }
                };
                const j = used;
                try loop.queue.replay(&loop.records[j], Applied{ .loop = loop, .j = j }, Applied.apply);
                try loop.record();
                try loop.wait();
                const column = &h[j];
                var left = sumOf(loop.sums[(j + 1) * parts ..][0..parts]);
                for (column[0 .. j + 1], 0..) |*value, k| {
                    value.* = sumOf(loop.sums[k * parts ..][0..parts]);
                    left -= value.* * value.*;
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

        /// What one application of the window's matrix behind the held inverses launches, its sums on their way up.
        fn apply(loop: *Self, j: u32) exec.Error!void {
            const view = &loop.view;
            const stage_groups = groupsOf(view.unknowns, layout.piece_lanes);
            for (0..2) |stage| {
                const at: u32 = @intCast(stage);
                try loop.launch(kernels.Right, stage_groups, .{ .view = view.*, .index = j, .stage = at });
                for (0..2) |up| for (0..loop.shifts.items.len) |index| {
                    if (loop.in_use >> @intCast(index) & 1 == 0) continue;
                    const first = loop.groups[index][up];
                    try loop.launch(kernels.Held, loop.groups[index + 1][up] - first, .{ .view = view.*, .index = @intCast(up), .stage = at, .held = @intCast(index), .first = first });
                };
                try loop.launch(kernels.Correct, stage_groups, .{ .view = view.*, .index = j, .stage = at });
            }
            try loop.launch(kernels.Apply, groupsOf(view.unknowns, lanes_max), .{ .view = view.*, .index = j });
            try loop.launch(kernels.Dots, parts * (j + 2), .{ .view = view.*, .index = j + 1 });
            try loop.launch(kernels.Update, groupsOf(view.unknowns * view.lanes, 1), .{ .view = view.*, .index = j + 1 });
            try loop.queue.download(f64, loop.sums[0 .. parts * (j + 2)], view.sums);
        }

        /// The iterates after the update of `directions`, and what the host judges them by.
        fn close(loop: *Self, directions: u32) Error!void {
            const view = &loop.view;
            const queue = &loop.queue;
            const far = &view.round[0];
            try queue.upload(f64, &far.solution, loop.round.solution[0..directions]);
            try loop.launch(kernels.Solution, groupsOf(view.unknowns, lanes_max), .{ .view = view.*, .index = directions });
            try loop.launch(kernels.Close, groupsOf(view.matrix_rows, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Sites, groupsOf(view.sites, lanes_max), .{ .view = view.* });
            try queue.download(f64, &loop.round.worst, &far.worst);
            for (&loop.round.bound, &far.bound) |*bound, *there| try queue.download(f64, bound, there);
            try queue.download(u32, &loop.round.limited, &far.limited);
            try queue.download(f64, loop.fed, view.fed);
            try loop.wait();
        }

        /// ngspice's verdict on the steps in front (`pass.zig`), the grid ahead of them (`grade.zig`) and where
        /// every step goes next (`enter.zig`). The clock's last state once the run ended.
        fn judge(loop: *Self) Error!?clock.State {
            const view = &loop.view;
            const track = loop.window.track;
            const accuracy = loop.window.context.accuracy;
            const steps = loop.steps[0..loop.count];
            // The window as this round had it, for the steps that follow its trajectory.
            var path: [3 + lanes_max]Kept = undefined;
            for (0..3) |back| path[back] = loop.past[2 - back];
            loop.published = 0;
            for (steps, 0..) |*step, k| {
                const turn = &step.turn;
                var leads = k == 0;
                turn.published = false;
                turn.rejected = false;
                if (k > 0 and steps[k - 1].turn.published) {
                    const exact, const weights = clock.propose(track.lane, track.breakpoints, steps[k - 1].turn.after);
                    leads = grid.same(exact, turn.attempt);
                    if (leads) turn.attempt = exact;
                    if (leads) turn.weights = weights;
                }
                path[3 + k] = .{ .time = turn.attempt.target, .slot = step.slot };
                loop.totals.iterations += 1;
                step.iterates += 1;
                step.led += @intFromBool(leads);
                const worst = @max(loop.round.worst[k], loop.branches(step.slot, k));
                turn.near = worst <= near_tolerances;
                turn.lost = !std.math.isFinite(worst);
                if (!leads) continue;
                const passed = worst <= 1 and loop.round.limited[k] == 0 and step.iterates >= 2;
                const converged = passed and (loop.window.room.len == 0 or turn.attempt.accepted > 0 or try loop.balances(step, k));
                const limit = if (passed) @max(accuracy.itl1, accuracy.itl4) else accuracy.itl4;
                if (!converged and !turn.lost and step.led < limit) continue;
                const bounds = loop.boundsOf(k);
                turn.after, const result = clock.verdict(track.lane, track.breakpoints, turn.attempt, .{ .converged = converged, .bound = bounds.bound, .promoted = bounds.promoted });
                turn.published = result == .accepted;
                turn.rejected = result == .rejected;
                if (turn.published) {
                    loop.last_promoted = bounds.promoted;
                    loop.round.published[loop.published] = step.slot;
                    loop.times[loop.published] = turn.after.time;
                    loop.know(step.slot, k, loop.published);
                    loop.published += 1;
                }
                if (turn.after.status != .running) return turn.after;
            }

            // The grid of the next round, step after step.
            var alive: usize = steps.len;
            for (steps, 0..) |*step, k| {
                const turn = &step.turn;
                if (turn.published) {
                    turn.onward = turn.after;
                    continue;
                }
                turn.move = .keep;
                turn.next = turn.attempt;
                turn.next_weights = turn.weights;
                turn.changed = false;
                grading.regrid(track, turn, if (k == 0) null else &steps[k - 1].turn);
                if (turn.move == .keep and turn.lost and k > 0) turn.move = .enter;
                if (turn.move == .idle) {
                    alive = k;
                    break;
                }
                turn.onward = grid.forecast(track, turn.next, if (turn.move == .keep and !turn.rejected) loop.boundsOf(k) else null, loop.last_promoted);
            }

            // The published steps go into the past, the others to the front, new ones behind.
            for (steps[0..loop.published]) |step| {
                const gone = loop.past[2].slot;
                std.mem.copyBackwards(Kept, loop.past[1..], loop.past[0..2]);
                loop.past[0] = .{ .time = step.turn.after.time, .slot = step.slot };
                for (loop.past) |kept| {
                    if (kept.slot == gone) break;
                } else loop.free.appendAssumeCapacity(gone);
            }
            for (steps[alive..]) |step| loop.free.appendAssumeCapacity(step.slot);
            const onward = steps[alive - 1].turn.onward; // a front that moves runs
            loop.count = alive - loop.published;
            std.mem.copyForwards(Step, loop.steps[0..loop.count], loop.steps[loop.published..alive]);
            for (loop.steps[0..loop.count], 0..) |*step, k| {
                const turn = &step.turn;
                turn.attempt = turn.next;
                turn.weights = turn.next_weights;
                step.seed = abi.no_seed;
                step.moves = turn.move != .keep;
                switch (turn.move) {
                    .keep => step.weights = unit(step.slot),
                    .follow => {
                        follow(path[0 .. 3 + steps.len], turn.attempt.target, step.weights[0..view.slots]);
                        loop.totals.moves += 1;
                    },
                    .enter => loop.enter(k),
                    .idle => unreachable,
                }
            }
            try loop.join(onward);
            return null;
        }

        /// The current of each source at the iterate of step `k`; how far the last update moved one, in its tolerances.
        fn branches(loop: *Self, slot: u32, k: usize) f64 {
            const accuracy = loop.window.context.accuracy;
            var worst: f64 = 0;
            for (loop.split().sources, 0..) |source, s| {
                var current: f64 = 0;
                for (loop.made.source_of_part, 0..) |of, part| {
                    if (of == s) current += loop.fed[part * loop.view.lanes + k];
                }
                if (!source.negative) current = -current;
                const before = &loop.branch[s * slots_max + slot];
                const ratio = @abs(current - before.*) / (accuracy.reltol * @max(@abs(current), @abs(before.*)) + accuracy.abstol);
                worst = if (ratio == ratio) @max(worst, ratio) else std.math.inf(f64);
                before.* = current;
            }
            return worst;
        }

        /// Keeps what the host knows of the step in `slot`, step `k` of the window, as published step `at`.
        fn know(loop: *Self, slot: u32, k: usize, at: usize) void {
            const lanes = loop.view.lanes;
            for (0..loop.split().sources.len) |s| loop.known[s * lanes + at] = .{ loop.source_x[s * lanes + k], loop.branch[s * slots_max + slot] };
        }

        /// Whether the first step from given voltages balances its currents at its iterate, which comes up for it: the
        /// window's own test, on its lane (`pass.zig`, DECISIONS C12).
        fn balances(loop: *Self, step: *Step, k: usize) Error!bool {
            const window = loop.window;
            const lane = &window.lanes[0];
            loop.round.published[0] = step.slot;
            loop.know(step.slot, k, 0);
            loop.published = 1;
            try loop.fetch();
            loop.published = 0;
            try loop.wait();
            const turn = &step.turn;
            turn.live = true;
            turn.front = true;
            turn.point = lane.points[0];
            turn.past = @splat(&window.origin_point);
            loop.write(turn.point.x[0..loop.made.row_of.len], 0);
            lane.sourcesAt(window.context, turn.attempt.target);
            const origin = &window.origin_point;
            solver.integrate.companion.history(window.context.pool, window.context.width, turn.onPast(), .{ origin.carried, origin.carried, origin.rate }, lane.history);
            lane.assemble(window.context, &window.charges, turn);
            return passing.balanced(window, window.context, lane, turn);
        }

        /// Fills the window with new steps, the first of them starting from `from`.
        fn join(loop: *Self, from: clock.State) Error!void {
            const track = loop.window.track;
            var state = from;
            while (loop.count < loop.view.lanes and state.status == .running) {
                const step = &loop.steps[loop.count];
                step.turn = undefined;
                step.turn.live = true;
                step.turn.attempt, step.turn.weights = clock.propose(track.lane, track.breakpoints, state);
                step.slot = loop.free.pop().?;
                loop.enter(loop.count);
                loop.count += 1;
                state = grid.forecast(track, step.turn.attempt, null, loop.last_promoted);
            }
        }

        /// Step `k` starts on the line through the two before it.
        fn enter(loop: *Self, k: usize) void {
            const step = &loop.steps[k];
            const last = if (k == 0) unit(loop.past[0].slot) else loop.steps[k - 1].weights;
            const second = if (k == 0) unit(loop.past[1].slot) else if (k == 1) unit(loop.past[0].slot) else loop.steps[k - 2].weights;
            for (&step.weights, last, second) |*weight, a, b| weight.* = a + step.turn.weights.predict * (a - b);
            step.seed = if (k == 0) loop.past[0].slot else loop.steps[k - 1].slot;
            step.moves = true;
            step.iterates = 0;
            step.led = 0;
        }

        fn boundsOf(loop: *const Self, k: usize) grid.Bounds {
            const bound = &loop.round.bound;
            const second = @sqrt(bound[1][k]);
            return .{ .bound = if (loop.steps[k].turn.attempt.order == 1) bound[0][k] else second, .promoted = second };
        }

        /// The held inverse of a step of weight `weight`, made when the first step asks for it. They stand a factor
        /// `apart` from one another, the longest step's among them: most steps of a layout are that long.
        fn heldFor(loop: *Self, weight: f64) Error!u32 {
            const longest = 2 / loop.window.track.lane.grid.step_max;
            const nearest = longest * std.math.pow(f64, apart, @round(std.math.log(f64, apart, weight / longest)));
            if (std.mem.findScalar(f64, loop.shifts.items, nearest)) |index| return @intCast(index);
            const site = loop.window.context.site;
            const factored = probe.begin(site.io);
            try loop.makeInverse(nearest);
            probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, 1);
            return @intCast(loop.shifts.items.len - 1);
        }

        fn makeInverse(loop: *Self, weight: f64) Error!void {
            const gpa = loop.gpa;
            const view = &loop.view;
            const queue = &loop.queue;
            const context = &loop.window.context;
            const lane = &loop.window.lanes[0];
            const n = loop.structure.n;
            const index = loop.shifts.items.len;
            if (index == inverses_max) return error.TooManyInverses;
            var symbolic = context.linear.member.held_factor;
            symbolic.options.cut = cut;
            symbolic.price = null;
            var numeric: held.Numeric = try .init(gpa, symbolic, 1);
            defer numeric.deinit(gpa);
            const linearised: @typeInfo(Window).pointer.child.Technique.Linearised = .{ .circuit = context.circuit, .layout = context.layout, .system = context.system, .stage = &lane.stage, .planes = &lane.planes };
            _ = try held.factor(symbolic, &numeric, .{ .jacobian = lane.planes.jacobian[0..loop.structure.slot_count], .jacobian_step = &.{}, .weights = &.{weight}, .passive = linearised.passive() }, .{}, gpa, loop.team, .w4);
            const sweeps = numeric.lanes[0].shelf.sweeps();
            var made: Inverse = try .init(gpa, loop.team, loop.structure, sweeps.lists);
            defer made.deinit(gpa);

            const entries = made.others[0].len;
            if (index == 0) {
                loop.room = .{ inverses_max * entries * 5 / 4, inverses_max * (entries / piece_entries + 2 * n) };
                for (&view.products) |*product| product.* = .{
                    .groups = try queue.column(u32, loop.room[1] + 1),
                    .pieces = try queue.column(layout.Piece, loop.room[1]),
                    .others = try queue.column(u16, loop.room[0]),
                    .values = try queue.column(f32, loop.room[0]),
                };
                view.held_pivot = try queue.column(f32, inverses_max * n);
            }
            for (&view.products, 0..) |*product, up| {
                // Down reads the inverse by rows, up by columns.
                const order = 1 - up;
                const at_entry, const at_piece = loop.used[up];
                var pieces: std.ArrayList(layout.Piece) = .empty;
                defer pieces.deinit(gpa);
                var cuts: std.ArrayList(u32) = .empty;
                defer cuts.deinit(gpa);
                try cuts.append(gpa, @intCast(at_piece));
                var in_group: usize = 0;
                for (made.starts[order][0..n], made.starts[order][1..], 0..) |from, to, row| {
                    const size = @max(piece_entries, @divCeil(to - from, layout.group_pieces));
                    const count = @max(1, @divCeil(to - from, size));
                    if (in_group + count > layout.group_pieces) {
                        try cuts.append(gpa, @intCast(at_piece + pieces.items.len));
                        in_group = 0;
                    }
                    for (0..count) |k| {
                        const start = from + @as(u32, @intCast(k)) * size;
                        try pieces.append(gpa, .{ .from = @intCast(at_entry + start), .to = @intCast(at_entry + @min(to, start + size)), .row = @intCast(row), .count = if (k == 0) count else 0 });
                    }
                    in_group += count;
                }
                try cuts.append(gpa, @intCast(at_piece + pieces.items.len));
                if (at_entry + entries > loop.room[0] or at_piece + pieces.items.len > loop.room[1]) return error.TooManyInverses;
                try loop.place(u32, product.groups + loop.groups[index][up], cuts.items);
                try loop.place(layout.Piece, product.pieces + at_piece, pieces.items);
                try loop.place(u16, product.others + at_entry, made.others[order]);
                try loop.place(f32, product.values + at_entry, made.values[order]);
                loop.groups[index + 1][up] = loop.groups[index][up] + @as(u32, @intCast(cuts.items.len - 1));
                loop.used[up] = .{ at_entry + entries, at_piece + pieces.items.len };
            }
            try loop.place(f32, view.held_pivot + index * n, sweeps.inverse);
            try loop.shifts.append(gpa, weight);
        }

        /// Queues `values` to `to`.
        fn place(loop: *Self, comptime V: type, to: [*]V, values: []const V) Error!void {
            const own = try loop.queue.staging(V, values.len);
            @memcpy(own, values);
            try loop.queue.upload(V, to, own);
        }

        fn launch(loop: *Self, comptime K: type, groups: u32, args: K.Args) exec.Error!void {
            try loop.queue.launch(K, groups, args);
        }

        fn split(loop: *const Self) *const solver.linear.reduction.Reduction {
            return loop.window.context.linear.split.?;
        }

        fn wait(loop: *Self) exec.Error!void {
            const site = loop.window.context.site;
            const waiting = probe.begin(site.io);
            try loop.queue.wait();
            probe.end(waiting, site.io, site.ledger, site.worker, site.query, .launch_sync, 1);
        }
    };
}

/// All of one slot.
fn unit(slot: u32) [slots_max]f64 {
    var weights: [slots_max]f64 = @splat(0);
    weights[slot] = 1;
    return weights;
}

/// The weights of the window's trajectory `path` at `time` (`enter.zig`, `follow`).
fn follow(path: []const Kept, time: f64, weights: []f64) void {
    var units: [3 + lanes_max][slots_max]f64 = undefined;
    var trajectory: sweep.Trajectory = .{};
    var later: u32 = 0;
    for (path, units[0..path.len], 0..) |point, *own, k| {
        if (later == 2) break;
        own.* = unit(point.slot);
        trajectory.append(point.time, own[0..weights.len]);
        if (k >= 3) later += @intFromBool(point.time >= time);
    }
    trajectory.through(time, weights);
}

/// Groups for `rows` rows of `threads` threads each.
fn groupsOf(rows: usize, threads: usize) u32 {
    return @intCast(@divCeil(rows * threads, exec.group.size));
}

fn sumOf(values: []const f64) f64 {
    var sum: f64 = 0;
    for (values) |value| sum += value;
    return sum;
}
