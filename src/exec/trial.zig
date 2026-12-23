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
/// control of the step, with its history. The matrix's factor has the
/// solve's workers: it is timed for the sake of the whole step, not tried.
pub const Region = enum(u8) { evaluation, assembly, factor, solve, step_control };
pub const region_count = std.enums.values(Region).len;
/// A way for every region: true wakes the whole team, false one worker.
pub const Regions = [region_count]bool;

/// What was tried and chosen; all zero where nothing was.
pub const Record = struct {
    /// Trials that came to a choice, and the step at which the last did.
    trials: u32 = 0,
    step: u32 = 0,
    /// Nanoseconds a sample took in the last trial, by region: an iteration
    /// (of evaluation and the solve: a thousand of their units of work), of
    /// step control a step; zero without a sample.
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
    /// The way of a round's first step.
    lead: Way = .team,
    /// The first step after the solve's workers changed: its solve is not timed.
    changed: bool = false,
    began: std.Io.Timestamp = undefined,
    open: [region_count]Open = @splat(.{}),
    samples: [way_count][region_count]Samples = @splat(@splat(.{})),
    /// The work of the trial, and of the steps watched since.
    tried: [way_count][region_count]Counted = @splat(@splat(.{})),
    watched: [region_count]Counted = @splat(.{}),
    /// What the regions chose for themselves, and the uniform way it is up against.
    mixture: Regions = @splat(true),
    uniform: Way = .team,
    /// Steps from the last choice to the earliest next trial.
    pause: u32 = steps_watched,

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
    /// what it did, in proportion to what it should cost, for evaluation and
    /// the solve; no other region's is read.
    pub fn end(trial: *Trial, region: Region, work: u64) void {
        if (!trial.trying) return;
        const open = &trial.open[@backingInt(region)];
        open.work += work;
        if (trial.timing()) open.nanoseconds += trial.began.durationTo(.now(trial.io, .awake)).nanoseconds;
    }

    /// One iteration is done: a sample of every region but step control.
    pub fn iteration(trial: *Trial) void {
        if (!trial.trying) return;
        for ([_]Region{ .evaluation, .assembly, .factor, .solve }) |region| trial.sample(region);
    }

    /// A step begins, so the one before is done: its sample of step control,
    /// and the workers of each region for this one.
    pub fn step(trial: *Trial) void {
        if (!trial.trying) return;
        if (trial.steps > 0) trial.sample(.step_control);
        trial.steps += 1;
        trial.into += 1;
        switch (trial.phase) {
            .untimed => if (trial.into > steps_untimed) trial.start(),
            .rounds => if (trial.into > trial.length()) trial.judged(),
            .final => if (trial.into > steps_of_mixture) trial.compared(),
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
        return switch (region) {
            .evaluation, .assembly, .step_control => true,
            .solve => trial.options.solve,
            .factor => false,
        };
    }

    /// The steps of a round: one each way, and one more where a change of the solve's workers costs a step.
    fn length(trial: *const Trial) u32 {
        return if (trial.options.solve) 3 else 2;
    }

    /// How the regions run under `way`.
    fn regionsOf(trial: *const Trial, way: Way) Regions {
        var regions: Regions = undefined;
        for (&regions, trial.mixture, std.enums.values(Region)) |*team, mixed, region| team.* = !trial.tries(region) or switch (way) {
            .alone => false,
            .team => true,
            .mixture => mixed,
        };
        regions[@backingInt(Region.factor)] = regions[@backingInt(Region.solve)];
        return regions;
    }

    /// Starts `phase` with the step that begins now as its first.
    fn enter(trial: *Trial, phase: Phase) void {
        trial.phase = phase;
        trial.into = 1;
        trial.samples = @splat(@splat(.{}));
        trial.open = @splat(.{});
        if (phase == .settled) trial.watched = @splat(.{});
    }

    /// Starts a trial, from the uniform way that is nearest to how the regions run now.
    fn start(trial: *Trial) void {
        trial.lead = if (std.mem.allEqual(bool, &trial.now, true)) .team else .alone;
        trial.rounds = 1;
        trial.tried = @splat(@splat(.{}));
        trial.enter(.rounds);
    }

    /// Sets the way of the step that begins, the `into`th of its round.
    fn turn(trial: *Trial) void {
        const first = trial.into == 1;
        trial.way = if (trial.phase == .rounds)
            (if (first) trial.lead else other(trial.lead))
        else if (trial.options.solve)
            (if (trial.into <= 2) .mixture else trial.uniform)
        else
            (if (first or trial.into == steps_of_mixture) .mixture else trial.uniform);
        const before = trial.now[@backingInt(Region.solve)];
        trial.now = trial.regionsOf(trial.way);
        trial.changed = before != trial.now[@backingInt(Region.solve)];
    }

    fn other(way: Way) Way {
        return if (way == .team) .alone else .team;
    }

    /// Closes a sample of `region`: its time under the way of this step, its work in the phase's count.
    fn sample(trial: *Trial, region: Region) void {
        const at = @backingInt(region);
        const open = trial.open[at];
        trial.open[at] = .{};
        const counted = if (trial.timing()) &trial.tried[@backingInt(trial.way)][at] else &trial.watched[at];
        counted.work += open.work;
        counted.samples += 1;
        if (!trial.timing() or (region == .solve and trial.changed)) return;
        const units = unitsOf(region, .{ .work = open.work, .samples = 1 });
        if (units == 0) return;
        trial.samples[@backingInt(trial.way)][at].add(.{ .time = @floatCast(@as(f64, @floatFromInt(open.nanoseconds)) / units), .units = @floatCast(units) });
    }

    /// What the time of `region` is taken over: thousands of its work where that varies, else its samples.
    fn unitsOf(region: Region, counted: Counted) f64 {
        return switch (region) {
            .evaluation, .solve => @as(f64, @floatFromInt(counted.work)) / 1000,
            .assembly, .factor, .step_control => @floatFromInt(counted.samples),
        };
    }

    /// The work of `region` in the whole trial.
    fn triedAt(trial: *const Trial, region: Region) Counted {
        var sum: Counted = .{};
        for (trial.tried) |way| {
            sum.work += way[@backingInt(region)].work;
            sum.samples += way[@backingInt(region)].samples;
        }
        return sum;
    }

    /// What `region` takes of a mean step of the trial under `way`, in nanoseconds; zero without a sample.
    fn share(trial: *const Trial, way: Way, region: Region) f64 {
        // A solve whose work is shared out holds its factor, and makes one in few steps: chance would say in whose.
        if (region == .factor and trial.options.solve) return 0;
        const units = unitsOf(region, trial.triedAt(region));
        return trial.samples[@backingInt(way)][@backingInt(region)].middle() * units / @as(f64, @floatFromInt(@max(trial.triedAt(.step_control).samples, 1)));
    }

    /// The mean step under `way`.
    fn whole(trial: *const Trial, way: Way) f64 {
        var sum: f64 = 0;
        for (std.enums.values(Region)) |region| sum += trial.share(way, region);
        return sum;
    }

    /// Whether the rounds so far leave no doubt (KR6 point 4).
    fn isClear(trial: *const Trial, alone: f64, team: f64) bool {
        const at = @backingInt(Region.evaluation);
        const one_work, const all_work = .{ trial.tried[@backingInt(Way.alone)][at].mean(), trial.tried[@backingInt(Way.team)][at].mean() };
        if (one_work > alike * all_work or all_work > alike * one_work) return false;
        var each = true;
        var one_way = true;
        for (std.enums.values(Region)) |region| {
            const one, const all = .{ trial.share(.alone, region), trial.share(.team, region) };
            if (!trial.tries(region) or one == 0 or all == 0 or one < weighty * alone) continue;
            each = each and (one > clear * all or all > clear * one);
            one_way = one_way and (all < one) == (team < alone);
        }
        return each or (one_way and (alone > clear * team or team > clear * alone));
    }

    /// After a round: another while the choice is in doubt, or each region's choice.
    fn judged(trial: *Trial) void {
        const alone, const team = .{ trial.whole(.alone), trial.whole(.team) };
        if (trial.rounds < rounds_most and !trial.isClear(alone, team)) {
            trial.rounds += 1;
            trial.lead = other(trial.lead);
            trial.into = 1;
            return;
        }
        for (&trial.mixture, std.enums.values(Region)) |*mixed, region| {
            const one, const all = .{ trial.share(.alone, region), trial.share(.team, region) };
            // Without a time there is no reason to leave the team asleep.
            mixed.* = one == 0 or all < better * one;
        }
        for (&trial.record.alone, &trial.record.team, 0..) |*one, *all, at| {
            one.* = trial.samples[@backingInt(Way.alone)][at].middle();
            all.* = trial.samples[@backingInt(Way.team)][at].middle();
        }
        trial.uniform = if (team < better * alone) .team else .alone;
        const mixture = trial.regionsOf(.mixture);
        for ([_]Way{ .alone, .team }) |way| {
            if (std.mem.eql(bool, &mixture, &trial.regionsOf(way))) return trial.settle(trial.uniform, null);
        }
        trial.enter(.final);
    }

    /// After the round of the mixture against the better uniform way.
    fn compared(trial: *Trial) void {
        const kept = trial.whole(.mixture) < better_mixed * trial.whole(trial.uniform);
        trial.settle(if (kept) .mixture else trial.uniform, kept);
    }

    /// Ends the trial with `way`; the next one waits twice as long as this one did.
    fn settle(trial: *Trial, way: Way, mixture_kept: ?bool) void {
        if (trial.record.trials > 0) trial.pause *|= 2;
        trial.record.trials += 1;
        trial.record.step = trial.steps;
        trial.record.mixture_kept = mixture_kept;
        trial.now = trial.regionsOf(way);
        trial.record.chosen = trial.now;
        trial.enter(.settled);
    }

    /// After every `steps_watched` steps of a settled choice: a new trial
    /// where a region was left to one worker and there is more to do than when it was tried.
    fn look(trial: *Trial) void {
        defer trial.watched = @splat(.{});
        if (trial.into < trial.pause or std.mem.allEqual(bool, &trial.now, true)) return;
        for ([_]Region{ .evaluation, .solve }) |region| {
            if (trial.watched[@backingInt(region)].mean() > alike * trial.triedAt(region).mean()) return trial.start();
        }
    }
};

/// How one step of a trial runs its regions.
const Way = enum { alone, team, mixture };
const way_count = std.enums.values(Way).len;

/// Steps before the first trial, the most rounds of one, and the steps of
/// the round that judges a mixture.
const steps_untimed = 2;
const rounds_most = 4;
const steps_of_mixture = 4;
/// The team needs its time under this share of one worker's; a mixture, under
/// that share of the better uniform way's.
const better = 0.98;
const better_mixed = 0.97;
/// Two times this factor apart are clear, for a region of this share of its
/// step or more; two ways whose work was further apart than `alike` are not,
/// and that much more work than a choice was tried at asks for a new trial.
const clear = 1.2;
const weighty = 0.05;
const alike = 1.25;
/// How many steps the work is watched over, also the fewest from the first
/// choice to the next trial.
const steps_watched = 8;

/// The time of a sample over its units of work, and those units.
const Sample = struct {
    time: f32,
    units: f32,

    fn quicker(_: void, a: Sample, b: Sample) bool {
        return a.time < b.time;
    }
};

/// The samples of one region under one way.
const Samples = struct {
    values: [64]Sample = undefined,
    count: u32 = 0,

    fn add(samples: *Samples, sample: Sample) void {
        if (samples.count == samples.values.len) return;
        samples.values[samples.count] = sample;
        samples.count += 1;
    }

    /// The time under and over which half of the units lie, the lower of two; zero of none.
    fn middle(samples: Samples) f32 {
        var sorted = samples.values;
        std.mem.sortUnstable(Sample, sorted[0..samples.count], {}, Sample.quicker);
        var units: f32 = 0;
        for (sorted[0..samples.count]) |sample| units += sample.units;
        var below: f32 = 0;
        for (sorted[0..samples.count]) |sample| {
            below += sample.units;
            if (2 * below >= units) return sample.time;
        }
        return 0;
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
/// (the solve's of a thousand units), the factor `apart` more where the team
/// made the matrix and one worker reads it. Each evaluation is of `work` devices.
fn play(trial: *Trial, told: *Told, count: u32, costs: [region_count]Cost, work: u64, apart: i96) void {
    for (0..count) |_| {
        trial.step();
        for (0..3) |_| {
            for ([_]Region{ .evaluation, .assembly, .factor, .solve }) |region| {
                const at = @backingInt(region);
                const workers = trial.begin(region).workerCount();
                told.nanoseconds += costs[at][if (workers > 1) 1 else 0];
                if (region == .factor and trial.now[@backingInt(Region.assembly)] and !(trial.options.solve and trial.now[at])) told.nanoseconds += apart;
                trial.end(region, switch (region) {
                    .evaluation => work,
                    .solve => 1000,
                    else => 0,
                });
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
    // Oracle: KR6's numbers applied by hand to costs that are given. Two steps untimed, then
    // rounds of three (two without a solve to try): one where the costs are clear, four where
    // they are close; a mixture gets four steps more. The choice falls as the next step begins.
    var told: Told = .{};
    var vtable = testing.io.vtable.*;
    vtable.now = Told.now;
    const io: std.Io = .{ .userdata = &told, .vtable = &vtable };
    var team: Pool = try .init(testing.allocator, testing.io, 2);
    defer team.deinit(testing.allocator);
    const factor: Cost = .{ 100, 100 };
    const Case = struct { costs: [region_count]Cost, solve: bool = true, apart: i96 = 0, chosen: Regions, kept: ?bool, step: u32 };
    const cases = [_]Case{
        .{ .costs = .{ .{ 1000, 600 }, .{ 500, 300 }, factor, .{ 800, 500 }, .{ 200, 100 } }, .chosen = @splat(true), .kept = null, .step = 6 },
        .{ .costs = .{ .{ 1000, 1500 }, .{ 500, 900 }, factor, .{ 800, 1200 }, .{ 200, 400 } }, .chosen = @splat(false), .kept = null, .step = 6 },
        // One region is close, but all point one way and the whole step is clear.
        .{ .costs = .{ .{ 1000, 600 }, .{ 500, 450 }, factor, .{ 800, 500 }, .{ 200, 100 } }, .chosen = @splat(true), .kept = null, .step = 6 },
        // Within a fifth, so four rounds; within 2%, so one worker.
        .{ .costs = .{ .{ 1000, 990 }, .{ 500, 495 }, factor, .{ 800, 790 }, .{ 200, 199 } }, .chosen = @splat(false), .kept = null, .step = 15 },
        .{ .costs = .{ .{ 1000, 600 }, .{ 500, 900 }, factor, .{ 800, 1200 }, .{ 200, 400 } }, .chosen = .{ true, false, false, false, false }, .kept = true, .step = 10 },
        // Without a solve to try: a mixture that pays, and one whose factor reads the matrix
        // from the other core and costs more there than the mixture saves.
        .{ .costs = .{ .{ 1000, 1500 }, .{ 500, 300 }, .{ 100, 100 }, .{ 800, 800 }, .{ 200, 400 } }, .solve = false, .chosen = .{ false, true, true, true, false }, .kept = true, .step = 9 },
        .{ .costs = .{ .{ 1000, 1500 }, .{ 500, 300 }, .{ 100, 100 }, .{ 800, 800 }, .{ 200, 400 } }, .solve = false, .apart = 900, .chosen = .{ false, false, true, true, false }, .kept = false, .step = 9 },
        // Every region gains on the team and the step does not: its factor pays for them.
        .{ .costs = .{ .{ 1000, 800 }, .{ 500, 400 }, .{ 100, 100 }, .{ 800, 800 }, .{ 200, 160 } }, .solve = false, .apart = 900, .chosen = .{ false, false, true, true, false }, .kept = null, .step = 5 },
        // Held, the factor made in a step says nothing of its way.
        .{ .costs = .{ .{ 1000, 800 }, .{ 500, 400 }, .{ 100, 9000 }, .{ 800, 640 }, .{ 200, 160 } }, .chosen = @splat(true), .kept = null, .step = 6 },
        // A solve that nobody shares out is not tried, however it seems.
        .{ .costs = .{ .{ 1000, 1500 }, .{ 500, 900 }, factor, .{ 800, 100 }, .{ 200, 400 } }, .solve = false, .chosen = .{ false, false, true, true, false }, .kept = null, .step = 5 },
    };
    for (cases) |case| {
        var trial: Trial = .init(io, team, true, .{ .solve = case.solve });
        play(&trial, &told, case.step - 1, case.costs, 1000, case.apart);
        try testing.expectEqual(0, trial.record.trials);
        play(&trial, &told, 1, case.costs, 1000, case.apart);
        try testing.expectEqual(1, trial.record.trials);
        try testing.expectEqual(case.step, trial.record.step);
        try testing.expectEqual(case.chosen, trial.record.chosen);
        try testing.expectEqual(case.kept, trial.record.mixture_kept);
        const looks = told.looks;
        play(&trial, &told, 200, case.costs, 1000, case.apart);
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

test "more work brings a new trial to a region on one worker, each no sooner than twice the wait before" {
    // Oracle: KR6 point 6 by hand. Trials of two steps; the first choice falls at step 5, so the
    // 8th step of it, 12, may start the next, chosen at 14; the 16th of that is 29, chosen at 31.
    var told: Told = .{};
    var vtable = testing.io.vtable.*;
    vtable.now = Told.now;
    const io: std.Io = .{ .userdata = &told, .vtable = &vtable };
    var team: Pool = try .init(testing.allocator, testing.io, 2);
    defer team.deinit(testing.allocator);
    var trial: Trial = .init(io, team, true, .{});
    const dear: [region_count]Cost = .{ .{ 1000, 1500 }, .{ 500, 900 }, .{ 100, 100 }, .{ 800, 800 }, .{ 200, 400 } };
    const cheap: [region_count]Cost = .{ .{ 9000, 5000 }, .{ 500, 300 }, .{ 100, 100 }, .{ 800, 800 }, .{ 200, 100 } };
    const Stretch = struct { steps: u32, costs: *const [region_count]Cost, work: u64, trials: u32, step: u32 };
    for ([_]Stretch{
        .{ .steps = 5, .costs = &dear, .work = 100, .trials = 1, .step = 5 },
        .{ .steps = 8, .costs = &dear, .work = 300, .trials = 1, .step = 5 },
        .{ .steps = 1, .costs = &dear, .work = 300, .trials = 2, .step = 14 },
        .{ .steps = 16, .costs = &dear, .work = 900, .trials = 2, .step = 14 },
        .{ .steps = 1, .costs = &dear, .work = 900, .trials = 3, .step = 31 },
        // Less work asks for nothing.
        .{ .steps = 200, .costs = &dear, .work = 10, .trials = 3, .step = 31 },
        // The next look, at the 208th step since, finds more work and the team; then none is needed.
        .{ .steps = 10, .costs = &cheap, .work = 9000, .trials = 4, .step = 240 },
        .{ .steps = 300, .costs = &cheap, .work = 90000, .trials = 4, .step = 240 },
    }) |stretch| {
        play(&trial, &told, stretch.steps, stretch.costs.*, stretch.work, 0);
        try testing.expectEqual(stretch.trials, trial.record.trials);
        try testing.expectEqual(stretch.step, trial.record.step);
    }
    try testing.expectEqual(@as(Regions, @splat(true)), trial.record.chosen);
}

test "iterations of unlike work are compared by the work, and one interruption decides nothing" {
    // Oracle: a team that always takes 0.6 of one worker's time for the same work, whatever
    // the iterations of its steps are; plain middles would say 100 against 540 here.
    var one: Samples = .{};
    var all: Samples = .{};
    for ([_]f32{ 0.1, 0.1, 1 }) |units| one.add(.{ .time = 1000, .units = units });
    for ([_]f32{ 0.9, 0.9, 0.1 }) |units| all.add(.{ .time = 600, .units = units });
    try testing.expectEqual(1000, one.middle());
    all.add(.{ .time = 1_000_000, .units = 0.9 });
    try testing.expectEqual(600, all.middle());
    try testing.expectEqual(0, (Samples{}).middle());
}
