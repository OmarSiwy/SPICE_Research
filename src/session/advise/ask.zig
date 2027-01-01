//! How long a session will take here, before it runs, and the way to run it:
//! a caller's session (its own circuit, queries, accuracy and pins), this
//! machine's calibration and the log of earlier runs in; every way the
//! machine could run it, the best first, each with its plan, its range of
//! seconds and what that rests on, out. Nothing is solved. The caller runs
//! the way it likes: the pick's pins and threads are plain values it may change.
//! Cites: docs/DECISIONS.md FC1 to FC8; docs/REQUESTS.md requests 45 and 47.
//!
//! Contents:
//! - `pub const Known = struct`: what is known of the machine and its runs.
//!     - `pub fn measuredHere(known: Known) bool`
//! - `pub const Standing = enum(u8)`: whether an option can be picked.
//!     - `pub fn text(standing: Standing) []const u8`
//! - `pub const Told = struct`: one query of an option.
//! - `pub const Option = struct`: one way to run the session.
//!     - `pub fn onCard(option: *const Option) bool`
//!     - `pub fn simulated(option: *const Option) f64`
//!     - `pub fn basis(option: *const Option) Basis`
//!     - `pub fn unpriced(option: *const Option) forecast.RegionSet`
//! - `pub const Answer = struct`: every way, and what a run will need.
//!     - `pub fn pick(answer: *const Answer) ?*const Option`
//!     - `pub fn best(answer: *const Answer, on_card: bool) ?*const Option`
//!     - `pub fn runnerUp(answer: *const Answer) ?*const Option`
//! - `pub const untried`: whose cards are never taken by themselves.
//! - `pub const card_under`: how much quicker a card must be told to be taken.
//! - `pub fn ask(gpa: Allocator, arena: Allocator, io: std.Io, session: run.Session, known: Known) run.Error!Answer`
//! - `pub fn record(answer: *const Answer, option: *const Option, session: run.Session, known: Known, report: *const run.Report, ledger: *const probe.Ledger, seconds: f64) ?forecast.history.Record`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const calibrate = @import("calibrate");
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const forecast = @import("forecast");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");
const Calibration = @import("calibration.zig").Calibration;
const extents = @import("extent.zig");
const taken_file = @import("taken.zig");
const Basis = forecast.Basis;
const Range = forecast.Range;
const Record = forecast.history.Record;
const published = @import("integrate").published;
const Published = published.Published;

/// What is known of the machine and its runs. The caller owns all of it for
/// as long as it uses the answer.
pub const Known = struct {
    /// This machine's calibration, or another's, whose prices are then borrowed.
    calibration: *const Calibration,
    /// This machine now (`calibrate.hardware.now`).
    hardware: calibrate.hardware.Hardware,
    /// Earlier runs, oldest first (`forecast.history.parse`).
    log: []const Record = &.{},
    /// Whose cards are never picked: null in a test of how a card is.
    untried: ?exec.Backend = untried,

    /// Whether the calibration was taken on this hardware.
    pub fn measuredHere(known: Known) bool {
        return known.calibration.hardware.same(known.hardware);
    }
};

/// Whether an option can be picked. Its order is the order of preference.
pub const Standing = enum(u8) {
    runs,
    /// Its time rests on a model: shown, never picked.
    not_measured,
    /// Another program computes on the card, beside which its price is not true.
    in_use,
    /// A card of a maker on whose cards no image of ours has ever run (`Known.untried`): told of, and taken by name alone.
    untried,

    /// The standing as a clause a person can read; empty for one that runs.
    pub fn text(standing: Standing) []const u8 {
        return switch (standing) {
            .runs => "",
            .not_measured => "its time was not measured, so it is not picked",
            .in_use => "another program is using the card",
            .untried => "nobody has checked a run on an AMD card yet, so it is not picked: evaluate=hip asks for it",
        };
    }
};

/// One query of an option: a row of the session, or what a row needs first.
pub const Told = struct {
    planned: *const run.Planned,
    plan: plan.Plan,
    /// Null for an analysis no forecast covers.
    forecast: ?forecast.Forecast,
    extent: ?forecast.Extent,
};

/// One way to run the session.
pub const Option = struct {
    /// The session's pins and what this option adds: give them to the run.
    pins: plan.Overrides,
    /// The workers the run wakes, and so the pool to give it.
    threads: u32,
    queries: []const Told,
    /// Seconds of the whole run, its set-up included.
    seconds: Range,
    standing: Standing,
    /// The point of each converged step a transient publishes under this
    /// option: the caller's setting (`tran.Params.published`), or what the run
    /// takes where it left it open, as `run.Report.published`. Shown, never chosen here. Null without a transient.
    published: ?Published,
    /// By what a card that nobody asked for is left again: give it to the run. Null for every other way.
    worth: ?exec.Worth = null,

    /// Whether a graphics card runs it.
    pub fn onCard(option: *const Option) bool {
        return option.pins.evaluate != null and option.pins.evaluate != .cpu;
    }

    /// Its middle without the set-up, which a clock timed just now: what is chosen by this is chosen alike every time.
    pub fn simulated(option: *const Option) f64 {
        var seconds: f64 = 0;
        for (option.queries) |told| if (told.forecast) |*one| {
            seconds += one.seconds.middle;
        };
        return seconds;
    }

    /// What the time rests on: the weakest basis among the queries that make
    /// up all but a twentieth of it. The set-up is left out: it was timed just now.
    pub fn basis(option: *const Option) Basis {
        var total: f64 = 0;
        for (option.queries) |told| if (told.forecast) |*one| {
            total += one.seconds.middle;
        };
        var weakest: Basis = .measured;
        for (option.queries) |told| if (told.forecast) |*one| {
            if (one.seconds.middle * 20 > total) weakest = weakest.weaker(one.basis());
        };
        return weakest;
    }

    /// The stages no row prices in some query. Where there is one, `seconds`
    /// leaves it out: its low end is a least time, and it has no middle to go by.
    pub fn unpriced(option: *const Option) forecast.RegionSet {
        var set: forecast.RegionSet = .empty;
        for (option.queries) |told| if (told.forecast) |*one| set.setUnion(one.unpriced());
        return set;
    }
};

/// Every way to run a session, and what a run will need.
pub const Answer = struct {
    /// Every option, the ones that run first, each group by its middle time; empty after a refusal.
    options: []const Option,
    /// Why a run would refuse the session under its pins, or null.
    refusal: ?run.Refusal,
    /// Seconds the planning and the symbolic step took just now; a run repeats them.
    setup_seconds: f64,
    /// The fewest bytes a run holds at its middle count of points: its
    /// matrices, planes and results, counted and not measured.
    bytes: u64,
    /// Whether some query is of an analysis no forecast covers, and so not in any time.
    uncovered: bool,
    /// The noise sources of the devices that the session's noise queries leave out.
    omitted_noise: []const device.Omission,

    /// The option to run: the quickest that runs. Null after a refusal.
    pub fn pick(answer: *const Answer) ?*const Option {
        if (answer.options.len == 0 or answer.options[0].standing != .runs) return null;
        return &answer.options[0];
    }

    /// The quickest that runs and has a price, on the card or off it; null for none.
    pub fn best(answer: *const Answer, on_card: bool) ?*const Option {
        return for (answer.options) |*option| {
            if (option.standing == .runs and option.onCard() == on_card and option.unpriced().count() == 0) break option;
        } else null;
    }

    /// The next best option, runnable or not. Null when there is one way only.
    pub fn runnerUp(answer: *const Answer) ?*const Option {
        return if (answer.options.len > 1) &answer.options[1] else null;
    }
};

/// Whose cards no image of ours has ever run on (docs/research, R3-HIP): whoever has one may calibrate it and ask for it by name, and nothing goes there by itself.
pub const untried: ?exec.Backend = .hip;

/// A card is taken where its time is under this share of the host's: its bits are not the host's, and its price is the coarser.
pub const card_under = 0.8;

/// What every option of one session shares.
const Situation = struct {
    session: run.Session,
    known: Known,
    preview: *const run.Preview,
    extents: []const ?forecast.Extent,
    setup_seconds: f64,
    /// The cores that share a last-level cache with this thread's (`exec.nearOf`).
    near: ?u32,

    /// Whether some query is a transient, whose count of threads is the engine's own rule (DECISIONS KR7).
    fn moves(situation: Situation) bool {
        for (situation.session.queries) |query| if (query.analysis == run.tagOf("tran")) return true;
        return false;
    }

    /// Whether the calibration timed every query's analysis on `threads` threads.
    fn timedAt(situation: Situation, threads: u32) bool {
        for (situation.extents) |extent| if (extent) |kind| {
            if (!situation.known.calibration.stages.measuredAt(kind, threads)) return false;
        };
        return true;
    }

    /// The session under `pins` on a pool of `threads`, whose rows price it: each query placed
    /// again from the features the preview kept, and forecast. Null where the
    /// planner refuses the pins.
    fn option(situation: Situation, arena: Allocator, pins: plan.Overrides, threads: u32) Allocator.Error!?Option {
        const known = situation.known;
        const machine = &known.calibration.machine;
        const here = known.measuredHere();
        const queries = try arena.alloc(Told, situation.preview.rows.len);
        // The set-up was timed once, and a run repeats it: it wanders as any measured price does.
        const band = Basis.measured.band();
        const setup = situation.setup_seconds;
        var seconds: Range = .{ .low = setup / band, .middle = setup, .high = setup * band };
        var standing: Standing = .runs;
        var woken: u32 = 1;
        var point: ?Published = null;
        for (situation.preview.rows, situation.extents, queries) |*row, extent, *told| {
            var own = row.pins;
            own.threads = pins.threads;
            if (row.features.family == .transient) own.window = pins.window;
            const placed = plan.place(machine, &row.features, own) catch return null;
            told.* = .{ .planned = row, .plan = placed, .extent = extent, .forecast = null };
            const where = &told.plan.where;
            woken = @max(woken, placed.workers(threads, if (row.features.family == .transient) situation.near else null, row.features.models));
            if (row.query.analysis == run.tagOf("tran")) {
                const asked = situation.session.parameters.tran[row.query.params].published;
                point = published.publishedBy(asked, where.window, told.plan.what.bypass == .budget) orelse return null;
            }
            // A window nobody asked for is a model of a time: shown, never picked.
            if (where.window > 1 and situation.session.overrides.window == null and where.evaluate == .cpu) standing = .not_measured;
            const kind = extent orelse continue;
            const circuit = extents.fingerprint(situation.session.circuit, kind);
            const habits = forecast.history.habits(known.log, kind, circuit);
            told.forecast = forecast.of(.{
                .extent = kind,
                .plan = &told.plan,
                .threads = threads,
                .window = where.window,
                .features = &row.features,
                .machine = machine,
                .stages = &known.calibration.stages,
                .rows_here = here,
                .habits = habits,
                .pace = forecast.history.pace(known.log, kind, known.hardware.hash(), habits),
                .card = if (here) known.calibration.card else null,
            });
            seconds = seconds.plus(told.forecast.?.seconds);
        }
        return .{ .pins = pins, .threads = woken, .queries = queries, .seconds = seconds, .standing = standing, .published = point };
    }
};

/// Plans `session` as `run.run` would, on `known`'s machine file in place of
/// the session's own, and forecasts every way to run it: the host on one
/// thread and on as many as the calibration timed, of which a transient wakes what the engine's own rule says, unpinned; and a
/// window of steps where the planner would admit one. A pin of the session is
/// kept by every option. The answer lives in `arena`; it costs the set-up of a
/// run. Errors: `run.preview`'s.
pub fn ask(gpa: Allocator, arena: Allocator, io: std.Io, session: run.Session, known: Known) run.Error!Answer {
    const machine = &known.calibration.machine;
    var asked = session;
    asked.machine = machine;
    const started: std.Io.Timestamp = .now(io, .awake);
    const preview = try run.preview(gpa, arena, io, asked);
    const setup_seconds = @as(f64, @floatFromInt(started.durationTo(.now(io, .awake)).nanoseconds)) * 1e-9;
    var answer: Answer = .{ .options = &.{}, .refusal = preview.refusal, .setup_seconds = setup_seconds, .bytes = 0, .uncovered = false, .omitted_noise = &.{} };
    for (try run.omittedNoise(arena, session)) |list| if (list.len > 0) {
        answer.omitted_noise = list;
    };
    if (preview.refusal != null) return answer;
    assert(preview.rows.len >= 1);

    const wanted = try arena.alloc(?forecast.Extent, preview.rows.len);
    for (preview.rows, wanted) |row, *extent| extent.* = try extents.extentOf(gpa, arena, session, row.query);
    const situation: Situation = .{ .session = asked, .known = known, .preview = &preview, .extents = wanted, .setup_seconds = setup_seconds, .near = if (exec.nearHere(io)) |near| near.cores else null };
    var options: std.ArrayList(Option) = .empty;
    // A borrowed calibration may be of a larger machine.
    const cores = @min(if (machine.host.cores) |count| count.value else 1, known.hardware.cores);
    // A card by name leaves its host every core: what they do beside it has no price of its own.
    if (session.overrides.threads orelse if ((session.overrides.evaluate orelse .cpu) != .cpu) cores else null) |pin| {
        if (try situation.option(arena, asked.overrides, pin)) |made| try options.append(arena, made);
    } else for ([_]u32{ 1, cores }, 0..) |threads, index| {
        if (index > 0 and (cores == 1 or !situation.timedAt(threads))) continue;
        var pins = asked.overrides;
        if (index == 0 or !situation.moves()) pins.threads = threads;
        // A row that says one thread is the cheapest makes both ways one.
        if (try situation.option(arena, pins, threads)) |made| if (index == 0 or made.threads > 1) try options.append(arena, made);
    }
    // The preview placed these pins.
    assert(options.items.len >= 1);
    if (session.overrides.window == null) for (options.items[0].queries) |*told| {
        // The planner's own rule admits a window here, and waits for its proof on real cores.
        if (told.plan.reasonOf(.window) != .oracle_pending) continue;
        var pins = asked.overrides;
        pins.threads = cores;
        pins.window = plan.windowWidth(cores);
        if (try situation.option(arena, pins, cores)) |made| try options.append(arena, made);
        break;
    };
    std.mem.sort(Option, options.items, {}, better);
    // Its matrix may be one that the host factors: the features behind a held factor are another preview's. One that a card does not know is refused there.
    if (known.calibration.card) |card| if (known.measuredHere() and situation.moves() and std.meta.eql(session.overrides, plan.Overrides{ .steady = session.overrides.steady })) {
        asked.overrides.evaluate, asked.overrides.linear, asked.otherwise = .{ card.backend, .held_factor, session.overrides };
        const planned = try run.preview(gpa, arena, io, asked);
        if (planned.refusal == null) {
            var beside = situation;
            beside.preview, beside.session = .{ &planned, asked };
            if (try beside.option(arena, asked.overrides, cores)) |made| {
                const host = &options.items[0];
                var on_card = made;
                for (made.queries, host.queries) |here, there| if (here.plan.where.evaluate != .cpu) {
                    if (there.forecast) |*told| on_card.worth = card.worth(&here.planned.features, here.plan.where.window, &here.forecast.?, told);
                };
                const taken = host.standing != .runs or made.simulated() < card_under * host.simulated();
                // Only of a card that would be taken is it worth the question.
                if (card.backend == known.untried) on_card.standing = .untried else if (taken and exec.inUse(card.backend)) on_card.standing = .in_use;
                try options.insert(arena, @intFromBool(!taken or on_card.standing != .runs), on_card);
            }
        }
    };
    answer.options = options.items;
    for (wanted) |extent| answer.uncovered = answer.uncovered or extent == null;
    answer.bytes = bytesOf(&answer.options[0]);
    return answer;
}

/// The log record of a run of `option` that `report` and `ledger` describe
/// and that took `seconds`, the spine's call alone: append it to the log
/// (`forecast.history.write`). Null for a session of several queries, whose
/// time no one query can be charged with, for an analysis no forecast
/// covers, for a run that did not complete, where nothing was priced, and
/// for a window of steps, whose rounds are not the loop's.
pub fn record(answer: *const Answer, option: *const Option, session: run.Session, known: Known, report: *const run.Report, ledger: *const probe.Ledger, seconds: f64) ?Record {
    assert(seconds > 0);
    if (session.queries.len != 1 or report.statuses[0] != .complete) return null;
    var priced: f64 = 0;
    var main: taken_file.Taken = undefined;
    var start: u64 = 0;
    var waking: f64 = 0;
    for (option.queries, 0..) |*told, row| {
        const extent = told.extent orelse return null;
        if (told.plan.where.window > 1) return null;
        const one = &(told.forecast orelse return null);
        // What the query needs first is not in the report: without a ledger, its middle stands.
        const iterations: u64 = if (row == 0) report.iterations[0] else @intFromFloat(one.rounds.iterations.middle);
        const took = taken_file.roundsOf(extent, session.circuit, if (told.plan.what.bypass == .budget) &told.planned.features else null, ledger, .from(row), if (row == 0) report.steps[0] else .{}, iterations);
        if (row == 0) main = took;
        if (row > 0 and extent == .op and probe.enabled) start = took.iterations;
        priced += one.pricedAt(took.steps, took.iterations, took.awake);
        waking += one.waking(took.steps, took.iterations);
    }
    if (!(priced > 0)) return null;
    const features = &option.queries[0].planned.features;
    const setup = taken_file.setUp(ledger, @intCast(option.queries.len)) orelse answer.setup_seconds;
    const extent = option.queries[0].extent.?;
    return .{
        .kind = extent,
        .circuit = extents.fingerprint(session.circuit, extent),
        .hardware = known.hardware.hash(),
        .threads = option.threads,
        .unknowns = features.unknowns,
        .devices = @intCast(forecast.sizeOf(.evaluate, features)),
        .least = forecast.least(extent),
        .steps = main.steps,
        .iterations = main.iterations,
        .start_iterations = start,
        .awake = main.awake orelse 0,
        .priced_seconds = priced,
        .waking_seconds = waking,
        // The set-up a preview timed may exceed the run's own; a run simulates at least a little.
        .simulated_seconds = @max(seconds - setup, seconds / 20),
        .taken_seconds = seconds,
        .told_seconds = option.seconds,
    };
}

// ---- private ----

/// Options that run before those that do not, then the quicker by its middle, without the set-up that all of them have and a clock has timed.
fn better(_: void, a: Option, b: Option) bool {
    if (a.standing != b.standing) return @backingInt(a.standing) < @backingInt(b.standing);
    return a.simulated() * priceOfThreads(a) < b.simulated() * priceOfThreads(b);
}

/// A second thread must earn its core: more than one costs a twentieth.
fn priceOfThreads(option: Option) f64 {
    return if (option.threads > 1) 1.05 else 1;
}

/// The bytes a run of `option` holds, in doubles: per query two copies of its factor
/// and four of its matrix, thirty planes of unknowns, every staged output,
/// and two copies of its results. Counted from the tables of
/// docs/ARCHITECTURE.md section 4, not measured.
fn bytesOf(option: *const Option) u64 {
    var doubles: f64 = 0;
    for (option.queries) |told| {
        const features = &told.planned.features;
        const unknowns: f64 = @floatFromInt(features.unknowns);
        const staged: f64 = @floatFromInt(forecast.sizeOf(.assemble, features));
        const matrices = 2 * @as(f64, @floatFromInt(features.factor_nonzeros)) + 4 * @as(f64, @floatFromInt(features.jacobian_nonzeros));
        const points = if (told.forecast) |one| one.rounds.steps.middle else 1;
        const parts: f64 = if (told.extent) |extent| (if (extent == .ac) 2 else 1) else 1;
        doubles += matrices + 30 * unknowns + staged + 2 * parts * points * (unknowns + 1);
    }
    return @intFromFloat(doubles * @sizeOf(f64));
}
