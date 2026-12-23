//! How many workers a region of a repeated step wakes, tried in the run: the
//! regions' brackets and a clock in, the team each region runs on out. While
//! a trial lasts, whole steps run each region on one worker and on the whole
//! team, and each region keeps the way that took it less; then the clock is
//! no longer read. The choice may rest on a clock because it moves no bit: a
//! region gives the same bytes on every number of workers (`pool.zig`).
//! What may move bits must not be decided here.
//! Cites: docs/DECISIONS.md KR6, which has each number below and its line,
//! and HF8 (a factor is laid out for each number of workers it meets).
//!
//! Contents:
//! - `pub const Region = enum(u8)`: what gets its workers for itself.
//! - `pub const Regions = [region_count]bool`, `pub const region_count`: a way for every region, true the whole team.
//! - `pub const Record = struct`: what was tried and chosen.
//! - `pub const Trial = struct`
//!     - `pub const Options = struct`: what the regions of the step are like.
//!     - `pub fn init(io: std.Io, team: Pool, tries_workers: bool, options: Options) Trial`
//!     - `pub fn pool(trial: *Trial, region: Region) *Pool`
//!     - `pub fn begin(trial: *Trial, region: Region) *Pool`
//!     - `pub fn end(trial: *Trial, region: Region, work: u64) void`
//!     - `pub fn iteration(trial: *Trial) void`
//!     - `pub fn step(trial: *Trial) void`

const std = @import("std");
const assert = std.debug.assert;
const Pool = @import("pool.zig").Pool;

/// What gets its workers for itself: the devices' evaluation; the assembly,
/// with the update and the test of the iterate; the linear solve; and the
/// control of the step, with its history.
pub const Region = enum(u8) { evaluation, assembly, solve, step_control };
pub const region_count = std.enums.values(Region).len;
/// A way for every region: true wakes the whole team, false one worker.
pub const Regions = [region_count]bool;

/// What was tried and chosen; all zero where nothing was.
pub const Record = struct {
    /// Trials that came to a choice, and the step at which the last did.
    trials: u32 = 0,
    step: u32 = 0,
    /// Nanoseconds a sample took in the last trial, by region: an iteration
    /// (of the solve: a thousand of its units of work), of step control a
    /// step; zero for a region that was not tried.
    alone: [region_count]f32 = @splat(0),
    team: [region_count]f32 = @splat(0),
    chosen: Regions = @splat(true),
    /// What became of a choice that was not the same for every region: null
    /// where it was the same, else whether it beat the better uniform way.
    mixture_kept: ?bool = null,
};

/// The teams of a step's regions and the trial that chooses them. One thread
/// owns it, the one that calls the pool.
pub const Trial = struct {
    io: std.Io,
    /// Whether there is a choice to make; without one every region wakes the team and no clock is read.
    trying: bool,
    options: Options,
    /// One worker, and the whole team.
    teams: [2]Pool,
    /// How each region runs now.
    now: Regions = @splat(true),
    record: Record = .{},
    phase: Phase,
    /// Steps begun, and steps of this phase begun.
    steps: u32 = 0,
    into: u32 = 0,
    rounds: u32 = 0,
    way: Way = .team,
    /// The first step after the solve's workers changed: its solve is not timed.
    changed: bool = false,
    began: std.Io.Timestamp = undefined,
    open: [region_count]Open = @splat(.{}),
    samples: [way_count][region_count]Samples = @splat(@splat(.{})),
    /// The work of the trial, and of the steps watched since.
    tried: [region_count]Counted = @splat(.{}),
    watched: [region_count]Counted = @splat(.{}),
    /// What the regions chose for themselves, and the uniform way it is up against.
    mixture: Regions = @splat(true),
    uniform: Way = .team,
    /// Steps from the last choice to the earliest next trial.
    pause: u32 = steps_between,

    /// What the regions of the step are like.
    pub const Options = struct {
        /// Whether the solve's work is spread over its workers and so worth
        /// a trial. Its first step with another number of workers is then
        /// dearer than the ones that follow. Otherwise it keeps the team.
        solve: bool = false,
    };

    const Phase = enum { untimed, rounds, final, settled };

    /// The regions of a step on `team`, each to try its workers if `tries`.
    /// A team of one has nothing to try.
    pub fn init(io: std.Io, team: Pool, tries_workers: bool, options: Options) Trial {
        const trying = tries_workers and team.workerCount() > 1;
        return .{ .io = io, .trying = trying, .options = options, .teams = .{ team.first(1), team }, .phase = if (trying) .untimed else .settled };
    }

    /// The workers of `region`, for work that is not to be timed.
    pub fn pool(trial: *Trial, region: Region) *Pool {
        return &trial.teams[@intFromBool(trial.now[@backingInt(region)])];
    }

    /// The workers of `region`, whose time counts from here to `end`.
    /// Regions do not nest.
    pub fn begin(trial: *Trial, region: Region) *Pool {
        if (trial.timing()) trial.began = .now(trial.io, .awake);
        return trial.pool(region);
    }

    /// The end of what `begin` began. `work` is the region's own count of
    /// what it did: devices evaluated, entries swept; zero where it is always the same.
    pub fn end(trial: *Trial, region: Region, work: u64) void {
        if (!trial.trying) return;
        const open = &trial.open[@backingInt(region)];
        open.work += work;
        if (trial.timing()) open.nanoseconds += trial.began.durationTo(.now(trial.io, .awake)).nanoseconds;
    }

    /// One iteration is done: a sample of every region but step control.
    pub fn iteration(trial: *Trial) void {
        if (!trial.trying) return;
        for ([_]Region{ .evaluation, .assembly, .solve }) |region| trial.sample(region);
    }

    /// A step begins, so the one before is done: its sample of step control,
    /// and the workers of each region for this one.
    pub fn step(trial: *Trial) void {
        if (!trial.trying) return;
        if (trial.steps > 0) trial.sample(.step_control);
        trial.steps += 1;
        trial.into += 1;
        switch (trial.phase) {
            .untimed => if (trial.into > steps_untimed) trial.enter(.rounds),
            .rounds => if (trial.into > steps_a_round) trial.judged(),
            .final => if (trial.into > steps_a_round) trial.compared(),
            .settled => if (trial.into % steps_watched == 0) trial.look(),
        }
        if (trial.timing()) trial.turn();
    }

    // ---- private ----

    fn timing(trial: *const Trial) bool {
        return trial.phase == .rounds or trial.phase == .final;
    }

    /// Whether `region` is tried at all.
    fn tries(trial: *const Trial, region: Region) bool {
        return region != .solve or trial.options.solve;
    }

    /// Starts `phase` with the step that begins now as its first.
    fn enter(trial: *Trial, phase: Phase) void {
        trial.phase = phase;
        trial.into = 1;
        trial.rounds = if (phase == .rounds) 1 else 0;
        trial.samples = @splat(@splat(.{}));
        trial.open = @splat(.{});
        if (phase == .rounds) trial.tried = @splat(.{});
        if (phase == .settled) trial.watched = @splat(.{});
    }

    /// Sets the way of the step that begins, the `into`th of its round.
    fn turn(trial: *Trial) void {
        const first: Way, const second: Way = if (trial.phase == .rounds) .{ .alone, .team } else .{ .mixture, trial.uniform };
        const at = trial.into - 1;
        // Where a change of workers costs a step, one change a round.
        const second_now = if (trial.options.solve) at >= 2 else at == 1 or at == 2;
        trial.way = if (second_now) second else first;
        const before = trial.now;
        for (&trial.now, trial.mixture, std.enums.values(Region)) |*team, mixed, region| team.* = !trial.tries(region) or switch (trial.way) {
            .alone => false,
            .team => true,
            .mixture => mixed,
        };
        trial.changed = before[@backingInt(Region.solve)] != trial.now[@backingInt(Region.solve)];
    }

    /// Closes a sample of `region`: its time under the way of this step, its work in the phase's count.
    fn sample(trial: *Trial, region: Region) void {
        const at = @backingInt(region);
        const open = trial.open[at];
        trial.open[at] = .{};
        const counted = if (trial.timing()) &trial.tried[at] else &trial.watched[at];
        counted.work += open.work;
        counted.samples += 1;
        if (!trial.timing() or (region == .solve and (trial.changed or open.work == 0))) return;
        const nanoseconds: f32 = @floatFromInt(open.nanoseconds);
        trial.samples[@backingInt(trial.way)][at].add(if (region == .solve) nanoseconds * 1000 / @as(f32, @floatFromInt(open.work)) else nanoseconds);
    }

    /// What `region` takes of a mean step under `way`, in nanoseconds.
    fn share(trial: *const Trial, way: Way, region: Region) f64 {
        if (!trial.tries(region)) return 0;
        const at = @backingInt(region);
        const units = if (region == .solve) @as(f64, @floatFromInt(trial.tried[at].work)) / 1000 else @as(f64, @floatFromInt(trial.tried[at].samples));
        return trial.samples[@backingInt(way)][at].middle() * units / @as(f64, @floatFromInt(@max(trial.tried[@backingInt(Region.step_control)].samples, 1)));
    }

    /// The mean step under `way`, of the regions that are tried.
    fn whole(trial: *const Trial, way: Way) f64 {
        var sum: f64 = 0;
        for (std.enums.values(Region)) |region| sum += trial.share(way, region);
        return sum;
    }

    /// After a round: another where a region that matters is not clear, or each region's choice.
    fn judged(trial: *Trial) void {
        const alone, const team = .{ trial.whole(.alone), trial.whole(.team) };
        for (std.enums.values(Region)) |region| {
            const one, const all = .{ trial.share(.alone, region), trial.share(.team, region) };
            if (trial.rounds == 2 or one < weighty * alone or one > clear * all or all > clear * one) continue;
            trial.rounds += 1;
            trial.into = 1;
            return;
        }
        var same = true;
        var last: ?bool = null;
        for (&trial.mixture, std.enums.values(Region)) |*mixed, region| {
            const one, const all = .{ trial.share(.alone, region), trial.share(.team, region) };
            // Without a time there is no reason to leave the team asleep.
            mixed.* = one == 0 or all < better * one;
            if (!trial.tries(region)) continue;
            same = same and (last orelse mixed.*) == mixed.*;
            last = mixed.*;
        }
        for (&trial.record.alone, &trial.record.team, 0..) |*one, *all, at| {
            one.* = trial.samples[@backingInt(Way.alone)][at].middle();
            all.* = trial.samples[@backingInt(Way.team)][at].middle();
        }
        trial.uniform = if (team < better * alone) .team else .alone;
        if (same) return trial.settle(trial.mixture, null);
        trial.enter(.final);
    }

    /// After the round of the mixture against the better uniform way.
    fn compared(trial: *Trial) void {
        const kept = trial.whole(.mixture) < better * trial.whole(trial.uniform);
        var chosen = trial.mixture;
        if (!kept) for (&chosen, std.enums.values(Region)) |*team, region| {
            team.* = !trial.tries(region) or trial.uniform == .team;
        };
        trial.settle(chosen, kept);
    }

    /// Ends the trial with `chosen`, which waits twice as long for the next if the last chose the same.
    fn settle(trial: *Trial, chosen: Regions, mixture_kept: ?bool) void {
        const again = trial.record.trials > 0 and std.mem.eql(bool, &trial.record.chosen, &chosen);
        trial.pause = if (again) trial.pause *| 2 else steps_between;
        trial.record.trials += 1;
        trial.record.step = trial.steps;
        trial.record.chosen = chosen;
        trial.record.mixture_kept = mixture_kept;
        trial.now = chosen;
        trial.enter(.settled);
    }

    /// After every `steps_watched` steps of a settled choice: a new trial where the work has moved.
    fn look(trial: *Trial) void {
        defer trial.watched = @splat(.{});
        if (trial.into < trial.pause) return;
        for ([_]Region{ .evaluation, .solve }) |region| {
            if (!trial.tries(region)) continue;
            const before, const after = .{ trial.tried[@backingInt(region)].mean(), trial.watched[@backingInt(region)].mean() };
            if (after > moved * before or before > moved * after) return trial.enter(.rounds);
        }
    }
};

/// How one step of a trial runs its regions.
const Way = enum { alone, team, mixture };
const way_count = std.enums.values(Way).len;

/// Steps before the first trial, and steps in a round.
const steps_untimed = 2;
const steps_a_round = 4;
/// A choice needs its time under this share of the other's.
const better = 0.97;
/// Two times within this factor of each other ask for a second round, where
/// the region is this share of its step.
const clear = 1.2;
const weighty = 0.05;
/// How many steps a region's work is watched over, how far it may move from
/// what it was tried at, and the fewest steps between two trials.
const steps_watched = 16;
const moved = 2.0;
const steps_between = 64;

/// The times of one region under one way.
const Samples = struct {
    values: [64]f32 = undefined,
    count: u32 = 0,

    fn add(samples: *Samples, value: f32) void {
        if (samples.count == samples.values.len) return;
        samples.values[samples.count] = value;
        samples.count += 1;
    }

    /// The mean of the middle half, zero of none.
    fn middle(samples: Samples) f32 {
        if (samples.count == 0) return 0;
        var sorted = samples.values;
        std.mem.sortUnstable(f32, sorted[0..samples.count], {}, std.sort.asc(f32));
        const cut = samples.count / 4;
        var sum: f32 = 0;
        for (sorted[cut .. samples.count - cut]) |value| sum += value;
        return sum / @as(f32, @floatFromInt(samples.count - 2 * cut));
    }
};

/// The time and the work of a region since its last sample.
const Open = struct { nanoseconds: i96 = 0, work: u64 = 0 };

/// Work counted over some steps: units, and the samples they came in.
const Counted = struct {
    work: u64 = 0,
    samples: u64 = 0,

    fn mean(counted: Counted) f64 {
        return @as(f64, @floatFromInt(counted.work)) / @as(f64, @floatFromInt(@max(counted.samples, 1)));
    }
};

// ---- tests ----

/// A clock that moves only when it is told to.
const Told = struct {
    nanoseconds: i96 = 0,
    looks: u32 = 0,

    fn now(told: ?*anyopaque, _: std.Io.Clock) std.Io.Timestamp {
        const clock: *Told = @ptrCast(@alignCast(told.?));
        clock.looks += 1;
        return .{ .nanoseconds = clock.nanoseconds };
    }
};

/// A region's cost in nanoseconds on one worker and on the team.
const Cost = [2]i96;

/// Runs `count` steps of three iterations each, whose regions take `costs`
/// (a thousandth of it per unit of the solve), `together` more where the
/// ways of assembly and solve differ.
fn play(trial: *Trial, told: *Told, count: u32, costs: [region_count]Cost, work: u64, together: i96) void {
    for (0..count) |_| {
        trial.step();
        for (0..3) |_| {
            for ([_]Region{ .evaluation, .assembly, .solve }) |region| {
                const at = @backingInt(region);
                const workers = trial.begin(region).workerCount();
                told.nanoseconds += costs[at][if (workers > 1) 1 else 0];
                if (region == .solve and trial.now[@backingInt(Region.assembly)] != trial.now[at]) told.nanoseconds += together;
                trial.end(region, if (region == .solve) 1000 else work);
            }
            trial.iteration();
        }
        const workers = trial.begin(.step_control).workerCount();
        told.nanoseconds += costs[@backingInt(Region.step_control)][if (workers > 1) 1 else 0];
        trial.end(.step_control, 0);
    }
}

const testing = std.testing;

test "each region keeps the way that took it less, and then no clock is read" {
    // Oracle: KR6's numbers applied by hand to costs that are given: clear ones end after
    // 2 untimed steps and one round of 4, close ones after a second round; a mixture gets a round more.
    var told: Told = .{};
    var vtable = testing.io.vtable.*;
    vtable.now = Told.now;
    const io: std.Io = .{ .userdata = &told, .vtable = &vtable };
    var team: Pool = try .init(testing.allocator, testing.io, 2);
    defer team.deinit(testing.allocator);
    const Case = struct { costs: [region_count]Cost, solve: bool = true, together: i96 = 0, chosen: Regions, kept: ?bool, step: u32 };
    const cases = [_]Case{
        .{ .costs = .{ .{ 1000, 600 }, .{ 500, 300 }, .{ 800, 500 }, .{ 200, 100 } }, .chosen = @splat(true), .kept = null, .step = 7 },
        .{ .costs = .{ .{ 1000, 1500 }, .{ 500, 900 }, .{ 800, 1200 }, .{ 200, 400 } }, .chosen = @splat(false), .kept = null, .step = 7 },
        // Within a fifth, so two rounds; within 3%, so one worker.
        .{ .costs = .{ .{ 1000, 990 }, .{ 500, 495 }, .{ 800, 790 }, .{ 200, 199 } }, .chosen = @splat(false), .kept = null, .step = 11 },
        .{ .costs = .{ .{ 1000, 600 }, .{ 500, 900 }, .{ 800, 1200 }, .{ 200, 400 } }, .chosen = .{ true, false, false, false }, .kept = true, .step = 11 },
        // What the mixture leaves in the other core's cache costs more than it saves.
        .{ .costs = .{ .{ 1000, 600 }, .{ 500, 300 }, .{ 800, 1200 }, .{ 200, 100 } }, .together = 900, .chosen = @splat(true), .kept = false, .step = 11 },
        // A solve that nobody shares out is not tried, however it seems.
        .{ .costs = .{ .{ 1000, 1500 }, .{ 500, 900 }, .{ 800, 100 }, .{ 200, 400 } }, .solve = false, .chosen = .{ false, false, true, false }, .kept = null, .step = 7 },
    };
    for (cases) |case| {
        var trial: Trial = .init(io, team, true, .{ .solve = case.solve });
        play(&trial, &told, case.step, case.costs, 0, case.together);
        try testing.expectEqual(1, trial.record.trials);
        try testing.expectEqual(case.step, trial.record.step);
        try testing.expectEqual(case.chosen, trial.record.chosen);
        try testing.expectEqual(case.kept, trial.record.mixture_kept);
        const looks = told.looks;
        play(&trial, &told, 200, case.costs, 0, case.together);
        try testing.expectEqual(looks, told.looks);
        try testing.expectEqual(case.chosen, trial.now);
        try testing.expectEqual(1, trial.record.trials);
    }
}

test "one worker, and a run that does not try, never read a clock" {
    // Oracle: a clock that counts its readers.
    var told: Told = .{};
    var vtable = testing.io.vtable.*;
    vtable.now = Told.now;
    const io: std.Io = .{ .userdata = &told, .vtable = &vtable };
    for ([_]u32{ 1, 2 }, [_]bool{ true, false }) |workers, tries| {
        var team: Pool = try .init(testing.allocator, testing.io, workers);
        defer team.deinit(testing.allocator);
        var trial: Trial = .init(io, team, tries, .{ .solve = true });
        play(&trial, &told, 100, @splat(.{ 10, 5 }), 0, 0);
        try testing.expectEqual(0, told.looks);
        try testing.expectEqual(workers, trial.pool(.solve).workerCount());
        try testing.expectEqual(0, trial.record.trials);
    }
}

test "a new trial waits for the work to move, and twice as long when the last chose as before" {
    // Oracle: KR6 point 5 by hand: the first choice stands from step 7; work three times as
    // much is tried at the first look 64 steps or more after it, then 128 after that choice.
    var told: Told = .{};
    var vtable = testing.io.vtable.*;
    vtable.now = Told.now;
    const io: std.Io = .{ .userdata = &told, .vtable = &vtable };
    var team: Pool = try .init(testing.allocator, testing.io, 2);
    defer team.deinit(testing.allocator);
    var trial: Trial = .init(io, team, true, .{});
    const costs: [region_count]Cost = .{ .{ 1000, 600 }, .{ 500, 300 }, .{ 800, 500 }, .{ 200, 100 } };
    play(&trial, &told, 7, costs, 100, 0);
    play(&trial, &told, 60, costs, 300, 0);
    try testing.expectEqual(1, trial.record.trials);
    play(&trial, &told, 10, costs, 300, 0);
    try testing.expectEqual(2, trial.record.trials);
    const second = trial.record.step;
    play(&trial, &told, 120, costs, 100, 0);
    try testing.expectEqual(second, trial.record.step);
    play(&trial, &told, 20, costs, 100, 0);
    try testing.expectEqual(3, trial.record.trials);
    try testing.expectEqual(@as(Regions, @splat(true)), trial.record.chosen);
}
