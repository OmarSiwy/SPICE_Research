//! The card path of a window: one transient in, its accepted points out, as
//! `src/window/root.zig` gives them, its steps' systems solved all at once.
//! The host decides (ngspice's clock, the grid run ahead, what is accepted)
//! by the window's own rules on one thread; a queue (`exec.Queue`), a card or
//! the host, does the arithmetic (`src/window/card/kernels.zig`).
//!
//! A step's iterate is never copied: it keeps its slot. Where a step moves,
//! what the window's rule says of its new iterate is said of weights on the
//! slots: the rule runs on unit vectors, a slot each, and the card sums.
//! Cites: README.md of this folder; `src/window/` (enter, pass, grade);
//! `research/campaign/card/kernel/loop.cu`; Saad and Schultz 1986 (GMRES).
//!
//! Contents:
//! - `pub const Asked = struct`: the transient and what is known of its system.
//! - `pub const Totals = struct`: what the loop did, and where its time went.
//! - `pub const names`: the kernels' names, in the order of the times.
//! - `pub fn Loop(comptime backend: exec.Backend) type`
//!     - `pub fn run(gpa: Allocator, io: std.Io, pool: *exec.Pool, asked: Asked, out: *std.ArrayList(f64)) !?Totals`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const solver = @import("solver");
const abi = @import("vera_abi");
const card = @import("window").card;
const tables = @import("tables.zig");
const inverses = @import("inverse.zig");
const kernels = card.kernels;
const view_file = card.view;
const Round = view_file.Round;
const View = view_file.View;
const clock = solver.integrate.clock;
const held = solver.linear.held;
const lanes_max = view_file.lanes_max;
const slots_max = view_file.slots_max;
const parts = view_file.parts;
const basis_max = view_file.basis_max;

/// The residual a solve stops at, as a share of its first (`research/campaign/card/core/inverse.sh`).
const stop = 1e-3;
/// How far the held inverses' weights lie apart, as a ratio: no step is over its root from one. What factor and inverse leave out.
const apart = 4.0;
pub const cut = 1e-5;
const thin = 1e-2;
/// Tolerances from its answer at which a step's bounds are trusted (`src/window/sweep.zig`).
const near_tolerances = 30;
/// The most held inverses of a run: twice what one was ever seen to need (README.md).
const inverses_max = 16;
/// The most rounds before a bug is assumed.
const rounds_max = 1 << 24;

/// The transient, and what the session knows of its system.
pub const Asked = struct {
    tables: tables.Asked,
    passive: solver.linear.system.Passive,
    /// The held solver's part of the topology, at the cut the card wants (`cut`).
    symbolic: held.Symbolic,
    /// The start point, a value an unknown.
    start: []const f64,
    track: card.guess.Track,
    /// Every launch waited for and timed alone, no graph: a time by kernel, not of a run.
    by_kernel: bool = false,
    /// Whether a round's applications go without a look between them, as many as the round before took, less one.
    ahead: bool = false,
    /// Entries in a piece of a held row, but where the row would need over a group's.
    pieces: u32 = 64,
};

/// What the loop did; nanoseconds of the tables, the held inverses, the waits and all.
pub const Totals = struct {
    done: bool,
    accepted: u32,
    rejected: u32,
    rounds: u32 = 0,
    applications: u32 = 0,
    /// Launched and not needed.
    unread: u32 = 0,
    iterations: u32 = 0,
    inverses: u32 = 0,
    /// Solves that ran out of directions.
    given_up: u32 = 0,
    tables_ns: u64 = 0,
    inverses_ns: u64 = 0,
    waits_ns: u64 = 0,
    all_ns: u64 = 0,
    /// By kernel, `every`'s order, where asked.
    kernels_ns: [every.len]u64 = @splat(0),
    launches: [every.len]u32 = @splat(0),
};

/// The kernels of a queue.
const every = kernels.all ++ tables.production_kernels;

/// One step in the window.
const Step = struct {
    turn: card.Step,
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

/// The kernels' names, in the order of `Totals.kernels_ns`.
pub const names = list: {
    var list: [every.len][]const u8 = undefined;
    for (&list, every) |*name, K| name.* = K.name;
    break :list list;
};

/// The loop on `backend`.
pub fn Loop(comptime backend: exec.Backend) type {
    const Queue = exec.Queue(backend, &every);
    return struct {
        gpa: Allocator,
        io: std.Io,
        pool: *exec.Pool,
        asked: Asked,
        queue: Queue,
        view: View,
        made: tables.Tables,
        /// The host's side of what goes down and comes up.
        round: *Round,
        sums: []f64,
        fed: []f64,
        source_x: []f64,
        out: []f64,
        /// The applications, the start of a round and its end, as recorded for the inverses in use and the steps there are.
        records: [basis_max]Queue.Record,
        opening: Queue.Record,
        closing: Queue.Record,
        in_use: u32,
        recorded_live: u32,
        /// Applications of the round before.
        expected: u32,
        /// The held inverses: their weights, and either product's first group of each and of the next; the pieces and entries taken, and the room there is.
        shifts: std.ArrayList(f64),
        groups: [inverses_max + 1][2]u32,
        used: [2][2]usize,
        room: [3]usize,
        /// The window, oldest step first; the last three published steps, newest first; the slots nobody reads.
        steps: [lanes_max]Step,
        count: usize,
        past: [3]Kept,
        free: std.ArrayList(u32),
        last_promoted: f64,
        /// By source and slot: its branch's current at the step's iterate, its charge's part of that current's past. By source: its value.
        branch: []f64,
        /// Published steps whose unknowns are still on their way, and what of them the host knows.
        published: usize,
        times: [lanes_max]f64,
        known: []f64,
        totals: Totals,

        const Self = @This();

        /// Runs the transient; appends to `out` each accepted point, its time and
        /// every unknown. Null where the circuit is none for a card.
        pub fn run(gpa: Allocator, io: std.Io, pool: *exec.Pool, asked: Asked, out: *std.ArrayList(f64)) !?Totals {
            const started = inverses.now(io);
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            const memory = arena.allocator();
            var loop: Self = undefined;
            loop.gpa = gpa;
            loop.io = io;
            loop.pool = pool;
            loop.asked = asked;
            loop.totals = .{ .done = false, .accepted = 0, .rejected = 0 };
            try loop.queue.init(gpa, 0);
            defer loop.queue.deinit();
            loop.view = undefined;
            loop.made = try tables.Tables.init(memory, gpa, &loop.queue, &loop.view, asked.tables) orelse return null;
            const view = &loop.view;
            const lanes: usize = view.lanes;
            const sources = asked.tables.split.sources.len;
            loop.round = &(try loop.queue.staging(Round, 1))[0];
            loop.round.* = std.mem.zeroes(Round);
            loop.round.band = card.band(&asked.tables.circuit.voltage_sources, 0);
            loop.sums = try loop.queue.staging(f64, parts * (basis_max * (basis_max + 3) / 2));
            loop.fed = try loop.queue.staging(f64, loop.made.source_of_part.len * lanes);
            loop.source_x = try loop.queue.staging(f64, sources * lanes);
            loop.out = try loop.queue.staging(f64, view.unknowns * lanes);
            loop.records = @splat(.{});
            loop.opening = .{};
            loop.closing = .{};
            loop.in_use = 0;
            loop.recorded_live = 0;
            loop.expected = 0;
            defer loop.forgetAll();
            loop.shifts = .empty;
            defer loop.shifts.deinit(gpa);
            loop.groups[0] = .{ 0, 0 };
            loop.used = @splat(.{ 0, 0 });
            loop.count = 0;
            loop.past = @splat(.{ .time = 0, .slot = 0 });
            loop.free = .empty;
            defer loop.free.deinit(gpa);
            for (1..view.slots) |slot| try loop.free.append(gpa, @intCast(slot));
            loop.last_promoted = std.math.inf(f64);
            loop.branch = try memory.alloc(f64, sources * slots_max);
            loop.known = try memory.alloc(f64, 2 * sources * lanes);
            loop.published = 0;
            loop.totals.tables_ns = inverses.now(io) - started;

            try loop.begin(out);
            const first: clock.State = .init(asked.track.lane, asked.track.breakpoints[0]);
            try loop.join(first);
            while (true) : (loop.totals.rounds += 1) {
                assert(loop.totals.rounds < rounds_max);
                try loop.send();
                const directions = try loop.solve(out);
                try loop.close(directions);
                if (try loop.judge()) |end| {
                    loop.totals.rounds += 1;
                    loop.totals.done = end.status == .done;
                    loop.totals.accepted = end.accepted;
                    loop.totals.rejected = end.rejected;
                    break;
                }
            }
            // The last points are still on the card.
            if (loop.published > 0) {
                try loop.queue.upload(Round, view.round, loop.round[0..1]);
                try loop.fetch();
                try loop.wait();
                try loop.record(out);
            }
            loop.totals.all_ns = inverses.now(io) - started;
            return loop.totals;
        }

        // ---- private ----

        /// The start point: evaluated, its charges and the sites' at rest, and published.
        fn begin(loop: *Self, out: *std.ArrayList(f64)) !void {
            const view = &loop.view;
            const start = loop.asked.start;
            const values = try loop.gpa.alloc(f64, view.rows * view.slots);
            defer loop.gpa.free(values);
            @memset(values, 0);
            for (loop.made.row_of, start) |row, value| {
                if (row != tables.none) values[row * view.slots] = value;
            }
            const far = try tables.put(&loop.queue, f64, values);
            // The start's `x` is a plane of its own until here: the kernels read `view.x`.
            view.x = far;
            for (loop.made.kinds) |*batch| batch.args.x = far;
            for (loop.asked.tables.split.sources, 0..) |source, s| {
                for (loop.branch[s * slots_max ..][0..slots_max]) |*current| current.* = start[source.branch];
            }
            loop.round.live = 1;
            loop.clear();
            try loop.queue.upload(Round, view.round, loop.round[0..1]);
            try loop.assemble();
            try loop.launch(kernels.Close, groupsOf(view.matrix_rows, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Sites, groupsOf(view.sites, lanes_max), .{ .view = view.* });
            try loop.wait();
            try out.append(loop.gpa, 0);
            try out.appendSlice(loop.gpa, start);
        }

        /// Clears what the card writes into the round.
        fn clear(loop: *Self) void {
            loop.round.worst = @splat(0);
            loop.round.bound = @splat(@splat(std.math.inf(f64)));
            loop.round.limited = @splat(0);
        }

        /// The round as the host has it, down; the published points on their way up; every iterate where it stands now.
        fn send(loop: *Self) !void {
            const view = &loop.view;
            const round = loop.round;
            assert(loop.count > 0);
            round.live = @intCast(loop.count);
            round.settled = loop.past[0].slot;
            loop.clear();
            const sources = loop.asked.tables.circuit.voltage_sources;
            const split = loop.asked.tables.split;
            for (loop.steps[0..loop.count], 0..) |*step, k| {
                const turn = &step.turn;
                round.slot[k] = step.slot;
                round.seed[k] = step.seed;
                for (0..3) |back| round.before[back][k] = if (back < k) loop.steps[k - 1 - back].slot else loop.past[back - k].slot;
                round.current[k] = turn.weights.current;
                round.previous[k] = turn.weights.previous;
                round.slope[k] = turn.weights.slope;
                assert(turn.weights.before == 0 and turn.weights.stage == 0);
                const h = [3]f64{ turn.attempt.step, turn.attempt.taken, turn.attempt.taken_before };
                for ([6]f64{ h[0], h[1], h[2], h[0] + h[1], h[1] + h[2], h[0] + h[1] + h[2] }, 0..) |over, q| round.per[q][k] = 1 / over;
                round.moves[k] = @intFromBool(step.moves);
                round.weights[k] = step.weights;
                round.held[k] = try loop.heldFor(turn.weights.current);
                for (split.sources, 0..) |source, s| {
                    const index = source.branch - (loop.asked.tables.circuit.nodeCount());
                    const volts = core.circuit.waveform.value(sources.shapes[index], sources.parameters[sources.parameter_starts[index]..], turn.attempt.at);
                    loop.source_x[s * view.lanes + k] = if (source.negative) -volts else volts;
                }
            }
            // A branch's current moves as its step does.
            for (0..split.sources.len) |s| {
                const row = loop.branch[s * slots_max ..][0..slots_max];
                const old = row.*;
                for (loop.steps[0..loop.count]) |*step| if (step.moves) {
                    var sum: f64 = 0;
                    for (step.weights[0..view.slots], old[0..view.slots]) |weight, value| sum += weight * value;
                    row[step.slot] = sum;
                };
            }
            try loop.queue.upload(Round, view.round, loop.round[0..1]);
            try loop.queue.upload(f64, view.source_x, loop.source_x);
            if (loop.published > 0) try loop.fetch();
            var in_use: u32 = 0;
            for (round.held[0..loop.count]) |index| in_use |= @as(u32, 1) << @intCast(index);
            if (in_use != loop.in_use or round.live != loop.recorded_live) loop.forgetAll();
            loop.in_use = in_use;
            loop.recorded_live = round.live;
            try loop.replay(&loop.opening, loop, struct {
                fn body(of: *Self) exec.Error!void {
                    const seen = &of.view;
                    try of.launch(kernels.Place, groupsOf(seen.rows, lanes_max), .{ .view = seen.* });
                    try of.assemble();
                    try of.launch(kernels.System, groupsOf(seen.unknowns, lanes_max), .{ .view = seen.* });
                    try of.launch(kernels.Dots, parts, .{ .view = seen.* });
                    try of.launch(kernels.Update, groupsOf(seen.unknowns * seen.lanes, 1), .{ .view = seen.* });
                    try of.queue.download(f64, of.sums[0..parts], seen.sums);
                }
            }.body);
        }

        /// A stretch of launches, recorded the first time; one by one where each is timed.
        fn replay(loop: *Self, record_of: *Queue.Record, context: anytype, comptime body: anytype) !void {
            if (loop.asked.by_kernel) return body(context);
            try loop.queue.replay(record_of, context, body);
        }

        fn forgetAll(loop: *Self) void {
            for (&loop.records) |*recorded| loop.queue.forget(recorded);
            loop.queue.forget(&loop.opening);
            loop.queue.forget(&loop.closing);
        }

        /// Asks for the unknowns of the published steps.
        fn fetch(loop: *Self) !void {
            const view = &loop.view;
            const size = view.unknowns * loop.published;
            try loop.launch(kernels.Publish, groupsOf(size, 1), .{ .view = view.*, .index = @intCast(loop.published) });
            try loop.queue.download(f64, loop.out[0..size], view.out);
        }

        /// Appends the published points, now here.
        fn record(loop: *Self, out: *std.ArrayList(f64)) !void {
            const n: usize = loop.view.unknowns;
            const split = loop.asked.tables.split;
            for (0..loop.published) |step| {
                try out.append(loop.gpa, loop.times[step]);
                const point = try out.addManyAsSlice(loop.gpa, loop.made.row_of.len);
                for (point, loop.made.row_of) |*value, row| {
                    if (row < n) value.* = loop.out[step * n + row];
                }
                for (split.sources, 0..) |source, s| {
                    point[source.node] = loop.known[2 * (s * loop.view.lanes + step)];
                    point[source.branch] = loop.known[2 * (s * loop.view.lanes + step) + 1];
                }
            }
            loop.published = 0;
        }

        /// Every step's system at its iterate.
        fn assemble(loop: *Self) exec.Error!void {
            const view = &loop.view;
            for (loop.made.kinds) |*batch| {
                batch.args.live = loop.round.live;
                inline for (tables.production_kernels, 0..) |K, index| {
                    if (index == batch.kernel) try loop.launch(K, std.math.divCeil(u32, batch.args.instances * view.lanes, K.size) catch unreachable, batch.args);
                }
            }
            try loop.launch(kernels.Rows, groupsOf(view.matrix_rows, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Entries, groupsOf(view.entries, lanes_max), .{ .view = view.* });
        }

        /// GMRES over all steps; leaves the solution in the round and returns its directions.
        fn solve(loop: *Self, out: *std.ArrayList(f64)) !u32 {
            try loop.wait();
            const first = @sqrt(sumOf(loop.sums[0..parts]));
            var h: [basis_max][basis_max + 1]f64 = undefined;
            var turns: [basis_max][2]f64 = undefined;
            var g: [basis_max + 1]f64 = undefined;
            g[0] = first;
            var used: u32 = 0;
            var launched: u32 = 0;
            while (first > 0 and @abs(g[used]) > stop * first and used < basis_max) {
                const j = used;
                if (launched == j) {
                    // A round takes about as many as the one before: all but its last go without a look between them.
                    while (launched == j or (loop.asked.ahead and launched + 1 < loop.expected)) : (launched += 1) {
                        const Applied = struct { loop: *Self, j: u32 };
                        try loop.replay(&loop.records[launched], Applied{ .loop = loop, .j = launched }, struct {
                            fn body(of: Applied) exec.Error!void {
                                try of.loop.apply(of.j);
                            }
                        }.body);
                    }
                    // The points came with the round's first wait: the card works while they are written down.
                    if (loop.published > 0) try loop.record(out);
                    try loop.wait();
                }
                const column = &h[j];
                const sums = loop.sumsOf(j);
                var left = sumOf(sums[(j + 1) * parts ..][0..parts]);
                for (column[0 .. j + 1], 0..) |*value, k| {
                    value.* = sumOf(sums[k * parts ..][0..parts]);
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
                used += 1;
            }
            if (loop.published > 0) try loop.record(out);
            loop.totals.given_up += @intFromBool(used == basis_max);
            loop.totals.applications += used;
            loop.totals.unread += launched - used;
            loop.expected = used;
            var j = used;
            while (j > 0) {
                j -= 1;
                for (j + 1..used) |i| g[j] -= h[i][j] * g[i];
                g[j] /= h[j][j];
                loop.round.solution[j] = g[j];
            }
            return used;
        }

        /// What one application of the window's matrix behind the held inverses launches, its sums on their way up.
        fn apply(loop: *Self, j: u32) exec.Error!void {
            const view = &loop.view;
            const queue = &loop.queue;
            const stage_groups = groupsOf(view.unknowns, view_file.piece_lanes);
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
            try queue.download(f64, loop.sumsOf(j), view.sums);
        }

        /// Where the sums of application `j` arrive, behind those of the ones before it.
        fn sumsOf(loop: *Self, j: usize) []f64 {
            return loop.sums[parts * (j * (j + 3) / 2) ..][0 .. parts * (j + 2)];
        }

        /// The iterates after the update of `directions`, and what the host judges them by.
        fn close(loop: *Self, directions: u32) !void {
            const view = &loop.view;
            const queue = &loop.queue;
            const far = &view.round[0];
            try queue.upload(f64, &far.solution, loop.round.solution[0..directions]);
            try loop.launch(kernels.Solution, groupsOf(view.unknowns, lanes_max), .{ .view = view.*, .index = directions });
            try loop.replay(&loop.closing, loop, struct {
                fn body(of: *Self) exec.Error!void {
                    const seen = &of.view;
                    const there = &seen.round[0];
                    try of.launch(kernels.Close, groupsOf(seen.matrix_rows, lanes_max), .{ .view = seen.* });
                    try of.launch(kernels.Sites, groupsOf(seen.sites, lanes_max), .{ .view = seen.* });
                    try of.queue.download(f64, &of.round.worst, &there.worst);
                    for (&of.round.bound, 0..) |*bound, order| try of.queue.download(f64, bound, &there.bound[order]);
                    try of.queue.download(u32, &of.round.limited, &there.limited);
                    try of.queue.download(f64, of.fed, seen.fed);
                }
            }.body);
            try loop.wait();
        }

        /// ngspice's verdict on the steps in front (`src/window/pass.zig`), the grid ahead of them (`grade.zig`) and
        /// where every step goes next (`enter.zig`). The clock's last state once the run ended.
        fn judge(loop: *Self) !?clock.State {
            const view = &loop.view;
            const track = loop.asked.track;
            const accuracy = loop.asked.tables.accuracy;
            const steps = loop.steps[0..loop.count];
            const sources = loop.asked.tables.split.sources;
            // The window as this round had it, for the steps that follow its trajectory.
            var path: [3 + lanes_max]Kept = undefined;
            for (0..3) |back| path[back] = loop.past[2 - back];
            loop.published = 0;
            for (steps, 0..) |*step, k| {
                const turn = &step.turn;
                var leads = k == 0;
                turn.front = k == 0;
                turn.published = false;
                turn.rejected = false;
                if (k > 0 and steps[k - 1].turn.published) {
                    const exact, const weights = clock.propose(track.lane, track.breakpoints, steps[k - 1].turn.after);
                    leads = card.guess.same(exact, turn.attempt);
                    if (leads) turn.attempt = exact;
                    if (leads) turn.weights = weights;
                }
                path[3 + k] = .{ .time = turn.attempt.target, .slot = step.slot };
                loop.totals.iterations += 1;
                step.iterates += 1;
                step.led += @intFromBool(leads);
                var worst = loop.round.worst[k];
                for (sources, 0..) |source, s| {
                    var current: f64 = 0;
                    for (loop.made.source_of_part, 0..) |of, part| {
                        if (of == s) current += loop.fed[part * view.lanes + k];
                    }
                    if (!source.negative) current = -current;
                    const held_at = &loop.branch[s * slots_max + step.slot];
                    const ratio = @abs(current - held_at.*) / (accuracy.reltol * @max(@abs(current), @abs(held_at.*)) + accuracy.abstol);
                    worst = if (ratio == ratio) @max(worst, ratio) else std.math.inf(f64);
                    held_at.* = current;
                }
                turn.near = worst <= near_tolerances;
                turn.lost = !std.math.isFinite(worst);
                if (!leads) continue;
                const converged = worst <= 1 and loop.round.limited[k] == 0 and step.iterates >= 2;
                if (!converged and !turn.lost and step.led < accuracy.itl4) continue;
                const outcome: clock.Outcome = .{ .converged = converged, .bound = loop.boundOf(k).bound, .promoted = loop.boundOf(k).promoted };
                turn.after, const result = clock.verdict(track.lane, track.breakpoints, turn.attempt, outcome);
                turn.published = result == .accepted;
                turn.rejected = result == .rejected;
                if (turn.published) {
                    loop.last_promoted = outcome.promoted;
                    loop.round.published[loop.published] = step.slot;
                    loop.times[loop.published] = turn.after.time;
                    for (0..sources.len) |s| {
                        const volts = loop.source_x[s * view.lanes + k];
                        const at = 2 * (s * view.lanes + loop.published);
                        loop.known[at] = volts;
                        loop.known[at + 1] = loop.branch[s * slots_max + step.slot];
                    }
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
                card.regrid(track, turn, if (k == 0) null else &steps[k - 1].turn);
                if (turn.move == .keep and turn.lost and k > 0) turn.move = .enter;
                if (turn.move == .idle) {
                    alive = k;
                    break;
                }
                turn.onward = card.guess.forecast(track, turn.next, if (turn.move == .keep and !turn.rejected) loop.boundOf(k) else null, loop.last_promoted);
            }

            // The published steps go into the past, the others to the front, new ones behind.
            const path_known = path[0 .. 3 + steps.len];
            for (steps[0..loop.published]) |step| {
                const gone = loop.past[2].slot;
                // From the back: a literal that reads what it is written over would hold the newest three times.
                loop.past[2] = loop.past[1];
                loop.past[1] = loop.past[0];
                loop.past[0] = .{ .time = step.turn.after.time, .slot = step.slot };
                for (loop.past) |kept| {
                    if (kept.slot == gone) break;
                } else loop.free.appendAssumeCapacity(gone);
            }
            for (steps[alive..]) |step| loop.free.appendAssumeCapacity(step.slot);
            const onward = if (alive > 0) steps[alive - 1].turn.onward else unreachable; // a front that moves runs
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
                    .follow => follow(path_known, turn.attempt.target, step.weights[0..view.slots]),
                    .enter => loop.enter(k),
                    .idle => unreachable,
                }
            }
            try loop.join(onward);
            return null;
        }

        /// Fills the window with new steps, the first of them starting from `from`.
        fn join(loop: *Self, from: clock.State) !void {
            const track = loop.asked.track;
            var state = from;
            while (loop.count < loop.view.lanes and state.status == .running) {
                const step = &loop.steps[loop.count];
                step.turn = undefined;
                step.turn.live = true;
                step.turn.attempt, step.turn.weights = clock.propose(track.lane, track.breakpoints, state);
                step.slot = loop.free.pop().?;
                loop.enter(loop.count);
                loop.count += 1;
                state = card.guess.forecast(track, step.turn.attempt, null, loop.last_promoted);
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

        fn boundOf(loop: *const Self, k: usize) card.guess.Bounds {
            const bound = &loop.round.bound;
            const order = loop.steps[k].turn.attempt.order;
            const second = @sqrt(bound[1][k]);
            return .{ .bound = if (order == 1) bound[0][k] else second, .promoted = second };
        }

        /// The held inverse of a step of weight `weight`, made when the first step asks for it. They stand a factor
        /// `apart` from one another, the longest step's among them: most steps of a layout are that long.
        fn heldFor(loop: *Self, weight: f64) !u32 {
            const longest = 2 / loop.asked.track.lane.grid.step_max;
            const nearest = longest * std.math.pow(f64, apart, @round(std.math.log(f64, apart, weight / longest)));
            if (std.mem.findScalar(f64, loop.shifts.items, nearest)) |index| return @intCast(index);
            const started = inverses.now(loop.io);
            try loop.makeInverse(nearest);
            loop.totals.inverses += 1;
            loop.totals.inverses_ns += inverses.now(loop.io) - started;
            return @intCast(loop.shifts.items.len - 1);
        }

        fn makeInverse(loop: *Self, weight: f64) !void {
            const gpa = loop.gpa;
            const view = &loop.view;
            const queue = &loop.queue;
            const structure = loop.asked.tables.structure;
            const passive = loop.asked.passive;
            const plane = try gpa.alloc(f64, structure.slot_count);
            defer gpa.free(plane);
            var numeric: held.Numeric = try .init(gpa, loop.asked.symbolic, 1);
            defer numeric.deinit(gpa);
            _ = try held.factor(loop.asked.symbolic, &numeric, .{ .jacobian = plane, .jacobian_step = &.{}, .weights = &.{weight}, .passive = passive }, .{}, gpa, loop.pool, .w4);
            const sweeps = numeric.lanes[0].shelf.sweeps();
            var made = try inverses.Inverse.init(gpa, loop.pool, structure, sweeps.lists, thin);
            defer made.deinit(gpa);

            const index: u32 = @intCast(loop.shifts.items.len);
            const entries = made.others[0].len;
            if (index == 0) {
                const most = inverses_max;
                loop.room = .{ most * entries * 5 / 4, most * (entries / loop.asked.pieces + 2 * structure.n), most };
                for (&view.products) |*product| product.* = .{
                    .groups = try queue.column(u32, loop.room[1] + 1),
                    .pieces = try queue.column(view_file.Piece, loop.room[1]),
                    .others = try queue.column(u16, loop.room[0]),
                    .values = try queue.column(f32, loop.room[0]),
                };
                view.held_pivot = try queue.column(f32, most * structure.n);
            }
            if (index == loop.room[2]) return error.TooManyInverses;
            for (&view.products, 0..) |*product, up| {
                // Down reads the inverse by rows, up by columns.
                const order = 1 - up;
                const at_entry = loop.used[up][0];
                const at_piece = loop.used[up][1];
                var pieces: std.ArrayList(view_file.Piece) = .empty;
                defer pieces.deinit(gpa);
                var cuts: std.ArrayList(u32) = .empty;
                defer cuts.deinit(gpa);
                try cuts.append(gpa, @intCast(at_piece));
                var in_group: usize = 0;
                for (0..structure.n) |row| {
                    const from = made.starts[order][row];
                    const to = made.starts[order][row + 1];
                    const size = @max(loop.asked.pieces, std.math.divCeil(u32, to - from, view_file.group_pieces) catch unreachable);
                    const count = @max(1, std.math.divCeil(u32, to - from, size) catch unreachable);
                    if (in_group + count > view_file.group_pieces) {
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
                const groups = cuts.items.len - 1;
                if (at_entry + entries > loop.room[0] or at_piece + pieces.items.len > loop.room[1]) return error.TooManyInverses;
                try loop.place(u32, product.groups + loop.groups[index][up], cuts.items);
                try loop.place(view_file.Piece, product.pieces + at_piece, pieces.items);
                try loop.place(u16, product.others + at_entry, made.others[order]);
                try loop.place(f32, product.values + at_entry, made.values[order]);
                loop.groups[index + 1][up] = loop.groups[index][up] + @as(u32, @intCast(groups));
                loop.used[up] = .{ at_entry + entries, at_piece + pieces.items.len };
            }
            try loop.place(f32, view.held_pivot + index * structure.n, sweeps.inverse);
            try loop.shifts.append(gpa, weight);
        }

        /// Queues `values` to `to`.
        fn place(loop: *Self, comptime T: type, to: [*]T, values: []const T) !void {
            const own = try loop.queue.staging(T, values.len);
            @memcpy(own, values);
            try loop.queue.upload(T, to, own);
        }

        /// Queues a launch; where the loop is asked for its time by kernel, waits for it alone.
        fn launch(loop: *Self, comptime K: type, groups: u32, args: K.Args) exec.Error!void {
            if (!loop.asked.by_kernel) return loop.queue.launch(K, groups, args);
            try loop.queue.wait();
            const started = inverses.now(loop.io);
            try loop.queue.launch(K, groups, args);
            try loop.queue.wait();
            const index = comptime std.mem.findScalar(type, &every, K).?;
            loop.totals.kernels_ns[index] += inverses.now(loop.io) - started;
            loop.totals.launches[index] += 1;
        }

        fn wait(loop: *Self) !void {
            const started = inverses.now(loop.io);
            try loop.queue.wait();
            loop.totals.waits_ns += inverses.now(loop.io) - started;
        }
    };
}

// ---- private ----

/// All of one slot.
fn unit(slot: u32) [slots_max]f64 {
    var weights: [slots_max]f64 = @splat(0);
    weights[slot] = 1;
    return weights;
}

/// The weights of the window's trajectory `path` at `time` (`src/window/enter.zig`, `follow`).
fn follow(path: []const Kept, time: f64, weights: []f64) void {
    var units: [3 + lanes_max][slots_max]f64 = undefined;
    var trajectory: card.Trajectory = .{};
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
    return @intCast(std.math.divCeil(usize, rows * threads, exec.group.size) catch unreachable);
}

fn sumOf(values: []const f64) f64 {
    var sum: f64 = 0;
    for (values) |value| sum += value;
    return sum;
}
