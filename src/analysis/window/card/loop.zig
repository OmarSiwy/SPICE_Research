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
//! (GMRES); docs/DECISIONS.md TW12.
//!
//! Contents:
//! - `pub fn run(comptime backend: exec.Backend, window: anytype, team: *exec.Pool, lanes: u32, worth: ?exec.Worth, start: []const f64, last: []f64) Error!Totals`
//! - `pub fn barOf(circuit: *const Circuit, structure: *const Structure, split: *const Reduction) ?Bar`: what keeps it off a card.
//! - `pub const Error`: a card's, the allocator's, or its own (`exec.Fault`).
//! - `pub const Totals = struct`: what the rounds did.
//!
//! `Loop` shows `solve.zig` and `judge.zig` its fields; the first `launch`, `wait` and `record`, which writes down the points that came; the other `branches`, `know` and `balances`: what a step's
//! sources carry, are kept as, and whether a step's currents balance.

const std = @import("std");
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const assembly = @import("assembly");
const matrix = @import("matrix");
const grid = @import("../grid.zig");
const passing = @import("../pass.zig");
const judging = @import("judge.zig");
const solving = @import("solve.zig");
const tables = @import("tables.zig");
const kernels = @import("kernels.zig");
const layout = @import("view.zig");
const inverse = @import("inverse.zig");
const Host = @import("host.zig").Host;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Round = layout.Round;
const View = layout.View;
const clock = @import("integrate").clock;
const held = @import("held");
const lanes_max = layout.lanes_max;
const slots_max = layout.slots_max;
const parts = layout.parts;
const groupsOf = layout.groupsOf;
const basis_max = layout.basis_max;

/// Why the rounds stopped.
pub const Error = exec.Fault;
/// What the rounds did, and where the clock ended.
pub const Totals = struct { end: clock.State, rounds: u32 = 0, iterations: u32 = 0, moves: u32 = 0 };

/// What making the inverses counts for, in applications: by the held solver's rule (`held/shelf.zig`) they are worn when a
/// solve costs more than the mean, their making in it. From 200 to 400 the count is flat (`research/campaign/card/core/README.md`, section 10).
const price = 200;
/// The most rounds before a bug is assumed.
const rounds_max = 1 << 24;
/// The kernels of a queue.
const every = kernels.all ++ tables.production_kernels;

/// What keeps `circuit` off a card (`tables.barOf`), a matrix of more unknowns than a held inverse can number among it; null for nothing.
pub fn barOf(circuit: *const core.circuit.Circuit, structure: *const held.Structure, split: *const matrix.reduction.Reduction) ?tables.Bar {
    return if (structure.n >= inverse.unknowns_max) .matrix else tables.barOf(circuit, split);
}

/// Runs the transient of `window`, started and of one lane, `lanes` steps at a time on `backend`, from `start`.
/// Appends each accepted point to its waveform, and leaves the last one whole in `last`; where a column has no room it says so in `lacked`. Allocates what it needs before the first round, but for a held
/// inverse where a length of step asks for one. `team` makes the inverses. With a `worth` it stops where the processor would be done sooner.
pub fn run(comptime backend: exec.Backend, window: anytype, team: *exec.Pool, lanes: u32, worth: ?exec.Worth, start: []const f64, last: []f64) Error!Totals {
    assert(lanes >= 1 and lanes <= lanes_max);
    const site = window.context.site;
    const making = probe.begin(site.io, site.ledger);
    var loop: Loop(backend, @TypeOf(window)) = undefined;
    var arena: std.heap.ArenaAllocator = .init(window.gpa);
    defer arena.deinit();
    try loop.init(arena.allocator(), window, team, lanes);
    defer loop.deinit();
    errdefer window.waveform.lacked = .{ .asked = loop.queue.lacked.asked, .free = loop.queue.lacked.free, .at = loop.past[0].time };
    probe.end(making, site.io, site.ledger, site.worker, site.query, .schedule, lanes);
    @memcpy(last, start);
    loop.last = last;
    try loop.begin(start);
    judging.join(&loop, .init(window.track.lane, window.track.breakpoints[0]));
    var counted: exec.Counted = .{};
    var look: u32 = exec.Worth.first_look;
    while (true) {
        assert(loop.totals.rounds < rounds_max);
        if (backend == .cpu and loop.totals.rounds == @import("../root.zig").card_on_host.?) return error.Stopped;
        try loop.send();
        const used = try solving.solve(&loop);
        try loop.close(used);
        loop.solves += 1;
        if (loop.unsolved or used > window.context.linear.member.held_factor.options.renew and used * loop.solves > loop.spent) loop.renew();
        loop.totals.rounds += 1;
        const end = try judging.judge(&loop);
        counted = .{ .rounds = counted.rounds + 1, .directions = counted.directions + @as(f64, @floatFromInt(used)), .steps = counted.steps + @as(f64, @floatFromInt(loop.published)) };
        if (loop.totals.rounds == look and end == null) {
            if (worth) |told| if (!told.holds(counted, lanes, loop.past[0].time / window.track.lane.end)) return error.Dearer;
            look, counted = .{ 2 * look, .{} };
        }
        loop.totals.end = end orelse continue;
        // The last points are still on the card.
        if (loop.published > 0) {
            try loop.fetch();
            try loop.wait();
            try loop.record();
        }
        window.waveform.lacked = try loop.queue.room();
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
        /// Evaluates the devices without an image; null where every one has its own.
        host: ?Host,
        inverses: inverse.Shelf(Queue),
        /// The host's side of what goes down and comes up.
        round: *Round,
        sums: []f64,
        fed: []f64,
        source_x: []f64,
        out: []f64,
        /// By row of the matrix, what the past gives of a step's rates (`balances`).
        behind: []f64,
        /// The applications and the start of a round, as recorded for the inverses in use and the steps there are.
        records: [basis_max]Queue.Record,
        opening: Queue.Record,
        /// Beside devices of the host: the iterates placed, and theirs on their way up.
        placing: Queue.Record,
        in_use: u32,
        recorded_live: u32,
        /// Solves behind the inverses there are, and their applications, the making among them.
        solves: u64,
        spent: u64,
        /// Whether the round's solve ended at its last direction with most of the residual left: no step converges on such an update.
        unsolved: bool,
        /// The window, oldest step first; the last three published steps, newest first; the slots nobody reads.
        steps: [lanes_max]judging.Step,
        count: usize,
        /// How many steps it may hold now, and the rounds since that last changed.
        wide: u32,
        calm: u32,
        past: [3]judging.Kept,
        free: std.ArrayList(u32),
        last_promoted: f64,
        /// By source and slot: its branch's current at the step's iterate.
        branch: []f64,
        /// Published steps whose unknowns are still on their way, and what of them the host knows: times, and a source's volts and current.
        published: usize,
        /// The last point written down, every unknown of it.
        last: []f64,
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
            loop.inverses = .{ .gpa = loop.gpa, .queue = &loop.queue, .view = &loop.view };
            loop.totals = .{ .end = undefined };
            loop.records = @splat(.{});
            loop.opening = .{};
            loop.placing = .{};
            loop.in_use = 0;
            loop.recorded_live = 0;
            loop.solves, loop.spent = .{ 0, price };
            loop.count = 0;
            loop.wide, loop.calm = .{ lanes, 0 };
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
            errdefer window.waveform.lacked = loop.queue.lacked;
            const view = &loop.view;
            loop.made = try .init(memory, loop.gpa, &loop.queue, view, .{ .circuit = context.circuit, .split = loop.split(), .structure = context.linear.member.held_factor.structure, .layout = context.layout, .charges = &window.charges, .stage = &window.lanes[0].stage, .accuracy = window.track.lane.kind.tested(context.accuracy), .lanes = lanes });
            loop.host = null;
            if (loop.made.beside.len > 0) {
                loop.host = @as(Host, undefined);
                try loop.host.?.init(memory, &loop.queue, view, context.circuit, &loop.made);
            }
            loop.round = &(try loop.queue.staging(Round, 1))[0];
            loop.round.* = std.mem.zeroes(Round);
            loop.round.band = window.band;
            loop.round.stride = window.stride;
            loop.sums = try loop.queue.staging(f64, parts * (basis_max + 2));
            loop.fed = try loop.queue.staging(f64, loop.made.source_of_part.len * lanes);
            loop.source_x = try loop.queue.staging(f64, sources * lanes);
            loop.out = try loop.queue.staging(f64, view.unknowns * lanes);
            loop.behind = try loop.queue.staging(f64, view.matrix_rows);
        }

        fn deinit(loop: *Self) void {
            loop.forgetAll();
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
            if (loop.host != null) {
                try loop.show();
                try loop.evaluate();
            }
            try loop.assemble();
            try loop.launch(kernels.Close, groupsOf(view.matrix_rows, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Sites, groupsOf(view.sites, lanes_max), .{ .view = view.* });
            try loop.wait();
        }

        /// Has the next round make its inverses again, of the matrix at the last point written down: they wear out as the
        /// circuit leaves the point they are of.
        fn renew(loop: *Self) void {
            const window = loop.window;
            const lane = &window.lanes[0];
            var turn = loop.steps[0].turn;
            turn.live, turn.front, turn.point = .{ true, true, lane.points[0] };
            @memcpy(turn.point.x[0..loop.last.len], loop.last);
            var context = window.context;
            context.pool = loop.team;
            lane.assemble(context, &window.charges, &turn);
            loop.inverses.count, loop.inverses.used = .{ 0, @splat(@splat(0)) };
            loop.in_use = 0;
            loop.solves, loop.spent = .{ 0, price };
        }

        /// Clears what the card writes into the round.
        fn clear(loop: *Self) void {
            loop.round.worst = @splat(0);
            loop.round.bound = @splat(@splat(std.math.inf(f64)));
            loop.round.limited = @splat(0);
            loop.round.loose = @splat(0);
            loop.round.leaps = @splat(0);
            loop.round.size = @splat(1);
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
            // A long run meets more lengths of step than there is room for: the shelf begins again, with this round's.
            if (!try loop.hold()) {
                loop.renew();
                if (!try loop.hold()) return error.InverseTooLarge;
            }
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
                round.moves[k] = if (step.moves) 1 else if (k > 0 and std.math.isFinite(round.stride)) 2 else 0;
                round.weights[k] = step.weights;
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
                    for (step.weights[0..view.slots], old[0..view.slots]) |weight, value| row[step.slot] += if (weight == 0) 0 else weight * value;
                };
            }
            try loop.queue.upload(f64, view.source_x, loop.source_x);
            try loop.fetch();
            var in_use: u32 = 0;
            for (round.held[0..loop.count]) |index| in_use |= @as(u32, 1) << @intCast(index);
            if (in_use != loop.in_use or round.live != loop.recorded_live) loop.forgetAll();
            loop.in_use = in_use;
            loop.recorded_live = round.live;
            if (loop.host != null) {
                try loop.queue.replay(&loop.placing, loop, place);
                try loop.evaluate();
            }
            try loop.queue.replay(&loop.opening, loop, open);
        }

        /// Gives every step the inverse of its length, made where there is none; false where the shelf has no room for one.
        fn hold(loop: *Self) Error!bool {
            for (loop.steps[0..loop.count], loop.round.held[0..loop.count]) |*step, *index| {
                index.* = loop.inverseOf(step.turn.weights.current) catch |err| switch (err) {
                    error.Full => return false,
                    else => |stopped| return stopped,
                };
            }
            return true;
        }

        /// The inverse of a step of weight `weight`. At voltages the caller gave a junction far forward may tie its nodes too tightly for one: it is then of the devices
        /// as they come up from zero volts, where the first step finds them that stands (`judge.zig`, `enter`).
        fn inverseOf(loop: *Self, weight: f64) !u32 {
            const window = loop.window;
            return loop.inverses.of(window, loop.team, weight) catch |err| {
                if (err != error.Inseparable or !window.given or loop.past[0].time > 0) return err;
                const context = &window.context;
                const lane = &window.lanes[0];
                assembly.zeroLimits(&lane.stage, 0);
                assembly.linearize(.iteration, context.circuit, context.layout, &lane.stage, window.origin_point.x, context.pool, context.width, context.site);
                return loop.inverses.of(window, loop.team, weight);
            };
        }

        /// Every iterate placed, and what the host's devices read of them on its way up.
        fn place(loop: *Self) exec.Error!void {
            try loop.launch(kernels.Place, groupsOf(loop.view.rows, lanes_max), .{ .view = loop.view });
            if (loop.host != null) try loop.show();
        }

        fn show(loop: *Self) exec.Error!void {
            const view = &loop.view;
            try loop.launch(kernels.Show, groupsOf(view.shown_rows, view.slots), .{ .view = view.* });
            try loop.queue.download(f64, loop.host.?.shown, view.shown);
        }

        /// The host's devices at the iterates shown, and what they stage on its way down. The card waits meanwhile.
        fn evaluate(loop: *Self) exec.Error!void {
            const view = &loop.view;
            const host = &loop.host.?;
            const context = &loop.window.context;
            try loop.wait();
            host.evaluate(loop.round, view.lanes, loop.team, context.width, context.site);
            try loop.queue.upload(f64, view.cells + @as(usize, loop.made.filled[0][0]) * view.lanes, host.cells);
            try loop.queue.upload(f32, view.partials + @as(usize, loop.made.filled[1][0]) * view.lanes, host.partials);
        }

        /// Every iterate placed, its system, and the first direction.
        fn open(loop: *Self) exec.Error!void {
            const view = &loop.view;
            if (loop.host == null) try loop.place();
            try loop.assemble();
            try loop.launch(kernels.System, groupsOf(view.unknowns, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Weigh, groupsOf(view.unknowns, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Dots, parts, .{ .view = view.* });
            try loop.launch(kernels.Update, groupsOf(view.unknowns * view.lanes, 1), .{ .view = view.* });
            try loop.queue.download(f64, loop.sums[0..parts], view.sums);
        }

        fn forgetAll(loop: *Self) void {
            for (&loop.records) |*recorded| loop.queue.forget(recorded);
            loop.queue.forget(&loop.opening);
            loop.queue.forget(&loop.placing);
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
        pub fn record(loop: *Self) Error!void {
            for (0..loop.published) |step| {
                loop.write(loop.last, step);
                _ = try loop.window.waveform.append(loop.gpa, loop.times[step], loop.last, 0, 1);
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

        /// The iterates after the update of `directions`, and what the host judges them by.
        fn close(loop: *Self, directions: u32) Error!void {
            const view = &loop.view;
            const queue = &loop.queue;
            const far = &view.round[0];
            try queue.upload(f64, &far.solution, loop.round.solution[0..directions]);
            try loop.launch(kernels.Solution, groupsOf(view.unknowns, lanes_max), .{ .view = view.*, .index = directions });
            try loop.launch(kernels.Close, groupsOf(view.matrix_rows, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Leaps, groupsOf(view.unknowns, lanes_max), .{ .view = view.* });
            try loop.launch(kernels.Sites, groupsOf(view.sites, lanes_max), .{ .view = view.* });
            try queue.download(f64, &loop.round.worst, &far.worst);
            for (&loop.round.bound, &far.bound) |*bound, *there| try queue.download(f64, bound, there);
            inline for (.{ "limited", "loose", "leaps" }) |field| try queue.download(u32, &@field(loop.round, field), &@field(far, field));
            try queue.download(f64, loop.fed, view.fed);
            try loop.wait();
            @memset(loop.round.worst[loop.round.live..loop.count], std.math.inf(f64));
            if (loop.unsolved) @memset(loop.round.limited[0..loop.count], 1);
            if (loop.host) |*host| for (loop.round.limited[0..loop.round.live], loop.round.slot[0..loop.round.live]) |*limited, slot| {
                limited.* |= @intFromBool(host.limited[slot]);
            };
        }

        /// The current of each source at the iterate of step `k`; how far the last update moved one, in its tolerances.
        pub fn branches(loop: *Self, slot: u32, k: usize) f64 {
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
        pub fn know(loop: *Self, slot: u32, k: usize, at: usize) void {
            const lanes = loop.view.lanes;
            for (0..loop.split().sources.len) |s| loop.known[s * lanes + at] = .{ loop.source_x[s * lanes + k], loop.branch[s * slots_max + slot] };
        }

        /// Whether step `k`, every step before which is published, balances its currents at its iterate, which comes up for it with
        /// what the past gives: the window's own test, on its lane (`pass.zig`, DECISIONS C12 and T23), the devices at that very point.
        pub fn balances(loop: *Self, step: *judging.Step, k: usize) Error!bool {
            const window = loop.window;
            const lane = &window.lanes[0];
            // It comes up behind those the round has published, as it will again where it is one of them.
            const at = loop.published;
            loop.round.published[at] = step.slot;
            loop.know(step.slot, k, at);
            loop.published = at + 1;
            try loop.fetch();
            loop.published = at;
            try loop.launch(kernels.Behind, groupsOf(loop.view.matrix_rows, 1), .{ .view = loop.view, .index = @intCast(k) });
            try loop.queue.download(f64, loop.behind, loop.view.static);
            try loop.wait();
            const turn = &step.turn;
            turn.live = true;
            turn.front = true;
            turn.point = lane.points[0];
            loop.write(turn.point.x[0..loop.made.row_of.len], at);
            lane.sourcesAt(window.context, turn.attempt.target);
            for (lane.history, loop.made.row_of) |*sum, row| sum.* = if (row < loop.view.unknowns) loop.behind[row] else 0;
            for (loop.behind[loop.view.unknowns..], loop.made.source_of_part) |sum, source| lane.history[loop.split().sources[source].node] += sum;
            assembly.seedLimits(window.context.circuit, window.context.layout, &lane.stage, turn.point.x, window.context.pool);
            lane.assemble(window.context, &window.charges, turn);
            return passing.balanced(window, window.context, lane, turn);
        }

        pub fn launch(loop: *Self, comptime K: type, groups: u32, args: K.Args) exec.Error!void {
            try loop.queue.launch(K, groups, args);
        }

        /// The sources taken out of the system.
        fn split(loop: *const Self) *const matrix.reduction.Reduction {
            return loop.window.context.linear.split.?;
        }

        pub fn wait(loop: *Self) exec.Error!void {
            const site = loop.window.context.site;
            const waiting = probe.begin(site.io, site.ledger);
            try loop.queue.wait();
            probe.end(waiting, site.io, site.ledger, site.worker, site.query, .launch_sync, 1);
        }
    };
}
