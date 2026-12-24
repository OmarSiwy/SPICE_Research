//! The forecast of one query: its plan, its features, what it asks, the
//! machine and the machine's stage rows, and the log's habits in; how long
//! it will take as a range of seconds, stage by stage, with what each number
//! rests on, out. Pure: no clock, no file, no allocation, so the same inputs
//! give the same forecast. The set-up is not in it: a caller that has
//! planned the query has just timed it.
//! Cites: docs/DECISIONS.md FC1 to FC6, FC10, FC14; `plan.cost` (the prices of the
//! models, the pairs and the cards).
//!
//! Contents:
//! - `pub const Asked = struct`: everything a forecast reads.
//! - `pub const Term = struct`: one stage of the time.
//!     - `pub fn seconds(term: Term) f64`
//! - `pub const Forecast = struct`: the range, its rounds and its terms.
//!     - `pub fn basis(forecast: *const Forecast) Basis`
//!     - `pub fn unpriced(forecast: *const Forecast) RegionSet`
//!     - `pub fn pricedAt(forecast: *const Forecast, steps: u64, iterations: u64, awake: ?f64) f64`
//!     - `pub fn pricedStages(forecast: *const Forecast, steps: u64, iterations: u64, awake: ?f64) [stages_file.run_regions.len]f64`
//!     - `pub fn waking(forecast: *const Forecast, steps: u64, iterations: u64) f64`
//! - `pub const RegionSet`: a set of stages.
//! - `pub fn of(asked: Asked) Forecast`
//! - `pub fn cardMeasured(card: *const Card, features: *const Features) bool`

const std = @import("std");
const assert = std.debug.assert;
const plan = @import("plan");
const probe = @import("probe");
const rounds_file = @import("rounds.zig");
const stages_file = @import("stages.zig");
const Pace = @import("history.zig").Pace;
const Range = rounds_file.Range;
const Rounds = rounds_file.Rounds;
const Basis = stages_file.Basis;
const Count = stages_file.Count;
const Price = stages_file.Price;
const Region = probe.Region;
const Features = plan.Features;
const Card = plan.machine.Card;

/// Everything a forecast reads.
pub const Asked = struct {
    extent: rounds_file.Extent,
    plan: *const plan.Plan,
    /// The threads the run will have: its pool's workers.
    threads: u32,
    /// Consecutive steps of a transient iterated together, one a worker; 1
    /// for the loop. Past 1 the time is a model (docs/DECISIONS.md FC10).
    window: u32 = 1,
    features: *const Features,
    machine: *const plan.machine.Machine,
    stages: *const stages_file.Stages,
    /// Whether the rows were measured on the machine that will run it.
    rows_here: bool,
    habits: rounds_file.Habits,
    /// Where runs here landed around their middle; null when too few are recorded.
    pace: ?Pace = null,
};

/// One stage of the time.
pub const Term = struct {
    region: Region,
    count: Count,
    /// How often it runs.
    rounds: Range,
    /// One round of it; null when no row prices the stage here.
    price: ?Price,

    /// Its middle time.
    pub fn seconds(term: Term) f64 {
        const known = term.price orelse return 0;
        return term.rounds.middle * known.nanoseconds * 1e-9;
    }
};

/// A set of stages.
pub const RegionSet = std.EnumSet(Region);

/// How long one query will take, without its set-up.
pub const Forecast = struct {
    seconds: Range,
    rounds: Rounds,
    terms: [stages_file.run_regions.len]Term,
    /// What its rounds rest on.
    habits: rounds_file.Habits,
    /// Where the log's runs landed around their middle; null without them.
    pace: ?Pace,

    /// What the time rests on: the weakest basis among the stages that
    /// make up all but a twentieth of it.
    pub fn basis(forecast: *const Forecast) Basis {
        var total: f64 = 0;
        for (forecast.terms) |term| total += term.seconds();
        var weakest: Basis = .measured;
        for ([_]Basis{ .stretched, .borrowed, .modelled, .assumed }) |candidate| {
            var share: f64 = 0;
            for (forecast.terms) |term| if (term.price) |known| if (@backingInt(known.basis) >= @backingInt(candidate)) {
                share += term.seconds();
            };
            if (share > total / 20) weakest = candidate;
        }
        return weakest;
    }

    /// The stages no row prices: the range does not count them.
    pub fn unpriced(forecast: *const Forecast) RegionSet {
        var set: RegionSet = .empty;
        for (forecast.terms) |term| if (term.price == null) set.insert(term.region);
        return set;
    }

    /// The seconds these prices give `steps` and `iterations` with the share
    /// `awake` of the transistors evaluated, null for the share told, without
    /// the pace: what a finished run's record holds its time against.
    pub fn pricedAt(forecast: *const Forecast, steps: u64, iterations: u64, awake: ?f64) f64 {
        var sum: f64 = 0;
        for (forecast.pricedStages(steps, iterations, awake)) |seconds| sum += seconds;
        return sum;
    }

    /// The seconds that `pricedAt` gains from none awake to all.
    pub fn waking(forecast: *const Forecast, steps: u64, iterations: u64) f64 {
        return forecast.pricedAt(steps, iterations, 1) - forecast.pricedAt(steps, iterations, 0);
    }

    /// `pricedAt` stage by stage, in the order of `terms`; 0 for one without a price.
    pub fn pricedStages(forecast: *const Forecast, steps: u64, iterations: u64, awake: ?f64) [stages_file.run_regions.len]f64 {
        const share = awake orelse forecast.habits.awake.middle;
        assert(share >= 0 and share <= 1);
        const taken: Rounds = .{ .steps = .exactly(@floatFromInt(steps)), .iterations = .exactly(@floatFromInt(iterations)) };
        var seconds: [stages_file.run_regions.len]f64 = undefined;
        for (forecast.terms, &seconds) |term, *each| each.* = if (term.price) |known| countIn(taken, term.count).middle * at(known, forecast.habits, share) * 1e-9 else 0;
        return seconds;
    }
};

/// Forecasts one query. Where runs here have shown a pace, the range is
/// where they landed around the middle; without one it is the product of
/// two worst cases, the rounds and each stage's price within its basis's band.
/// Asserts at least one thread, and a window over one step on a transient only.
pub fn of(asked: Asked) Forecast {
    assert(asked.threads >= 1);
    assert(asked.window >= 1);
    if (asked.window > 1) return ofWindow(asked);
    const taken = rounds_file.of(asked.extent, asked.habits);
    var forecast: Forecast = .{ .seconds = .exactly(0), .rounds = taken, .terms = undefined, .habits = asked.habits, .pace = asked.pace };
    for (stages_file.run_regions, &forecast.terms) |region, *term| {
        const count = stages_file.countOf(asked.extent, region);
        term.* = .{ .region = region, .count = count, .rounds = countIn(taken, count), .price = priceOf(asked, region) };
        const known = term.price orelse continue;
        const band = known.basis.band();
        const each = known.nanoseconds * 1e-9;
        const awake = asked.habits.awake;
        const rounds = if (asked.pace != null) Range.exactly(term.rounds.middle) else term.rounds;
        forecast.seconds = forecast.seconds.plus(rounds.times(if (asked.pace) |pace| pace.ratio.times(.exactly(each)) else .{ .low = 1e-9 * at(known, asked.habits, awake.low) / band, .middle = each, .high = 1e-9 * at(known, asked.habits, awake.high) * band }));
    }
    assert(forecast.seconds.low <= forecast.seconds.high);
    return forecast;
}

/// Whether every row that prices this circuit's evaluation on `card` was
/// measured on a card, over the whole pass, the fixed costs included. A card that is not
/// measured never wins a pick, whatever its estimate (docs/DECISIONS.md FC6).
pub fn cardMeasured(card: *const Card, features: *const Features) bool {
    for ([_]?plan.machine.Known(f64){ card.evaluate_fixed_microseconds, card.driver_start_milliseconds, card.bus_gigabytes_per_second }) |known| {
        if (!byMeasurement((known orelse return false).evidence)) return false;
    }
    for (features.models) |*model| {
        // A price of the kernel alone is a least time, and one from another size is stretched.
        const price = plan.cost.cardModelPrice(card, model, model.instances) orelse return false;
        if (price.covers != .pass or price.basis != .measured) return false;
        for (card.models) |row| if (std.mem.eql(u8, row.kernel, model.kernel)) {
            for (row.evaluate) |time| if (!byMeasurement(time.evidence)) return false;
        };
    }
    return true;
}

// ---- private ----

/// The nanoseconds of `price`, told at the middle share of `habits`, with the share `awake` evaluated.
fn at(price: Price, habits: rounds_file.Habits, awake: f64) f64 {
    return @max(0, price.nanoseconds + (awake - habits.awake.middle) * price.waking);
}

/// The price at the share `asked` is told, between `asleep`, the
/// nanoseconds of a round with no transistor awake, and `all`, its price with every one.
fn atShare(asked: Asked, all: Price, asleep: f64) Price {
    const waking = @max(0, all.nanoseconds - asleep);
    return .{ .nanoseconds = asleep + asked.habits.awake.middle * waking, .basis = all.basis, .waking = waking };
}

/// The size of an evaluation that takes `bare` nanoseconds as a pass on one thread.
fn passSize(bare: f64) u64 {
    return @intFromFloat(@max(1, bare));
}

/// Whether the plan lets transistors sleep between evaluations.
fn replays(asked: Asked) bool {
    return asked.extent == .tran and asked.plan.what.bypass == .budget;
}

fn byMeasurement(evidence: plan.machine.Evidence) bool {
    return switch (evidence) {
        .measured, .measured_on_card => true,
        .espice_measured, .espice_model, .published, .argued => false,
    };
}

/// A transient whose steps are iterated a window at a time: in each round a
/// worker evaluates, assembles, factors and solves the steps it owns, at one
/// thread's prices, while the sweep walks behind; what a step costs once is paid
/// step by step. The rounds are measured counts and the prices the loop's, but
/// no window's time was ever taken on real cores, so every term is `modelled`.
fn ofWindow(asked: Asked) Forecast {
    assert(asked.extent == .tran);
    var loop = asked;
    loop.window = 1;
    loop.threads = 1;
    loop.pace = null;
    var forecast = of(loop);
    const owned: Range = .exactly(@floatFromInt(@divCeil(asked.window, asked.threads)));
    const rounds = rounds_file.inWindow(forecast.rounds.iterations, asked.window);
    forecast.seconds = .exactly(0);
    for (&forecast.terms) |*term| {
        if (term.count == .iteration or term.count == .pass) term.rounds = rounds.times(owned);
        const known = term.price orelse continue;
        term.price = .{ .nanoseconds = known.nanoseconds, .basis = known.basis.weaker(.modelled) };
        const band = term.price.?.basis.band();
        const each: Range = .{ .low = known.nanoseconds * 1e-9 / band, .middle = known.nanoseconds * 1e-9, .high = known.nanoseconds * 1e-9 * band };
        forecast.seconds = forecast.seconds.plus(term.rounds.times(each));
    }
    return forecast;
}

/// The planner's basis of a model's price, in the forecast's terms: a price
/// that is not of this very kernel is a guess, whatever row it came from.
fn basisOf(basis: plan.Basis) Basis {
    return switch (basis) {
        .measured => .measured,
        .nearest_row => .stretched,
        .model_row, .class_default => .assumed,
    };
}

/// How often something that repeats with `count` runs in `taken`.
fn countIn(taken: Rounds, count: Count) Range {
    return switch (count) {
        .once => .exactly(1),
        .step => taken.steps,
        .iteration => taken.iterations,
        .pass => taken.iterations.plus(taken.steps),
    };
}

/// One round of `region`, or null when no row prices it.
fn priceOf(asked: Asked, region: Region) ?Price {
    const found = (if (region == .evaluate) evaluationOf(asked) else stageOf(asked, region)) orelse return null;
    if (asked.rows_here) return found;
    return .{ .nanoseconds = found.nanoseconds, .basis = found.basis.weaker(.borrowed), .waking = found.waking };
}

/// A stage of the host from its row, what its wires add, and what the
/// linear solver the plan names does beyond the row's thin factors: a direct
/// factor's pairs at the pair price, or, for the torn solver, which factors next
/// to nothing, the 2g + 4 passes over the factor's entries that its g Krylov
/// steps cost each solve (the planner's own rule for it).
fn stageOf(asked: Asked, region: Region) ?Price {
    const ordered = underOrdering(asked);
    const features = &ordered;
    const host = &asked.machine.host;
    const wires = stages_file.wiresOf(region, features);
    const each_wire = asked.stages.wire(asked.extent, region, asked.threads);
    // Wires nobody timed are priced as nodes with a device, which is too much.
    const size = stages_file.sizeOf(region, features) + if (each_wire == null) wires else 0;
    var found = asked.stages.price(asked.extent, region, asked.threads, .whole, size) orelse return null;
    if (replays(asked)) if (asked.stages.price(asked.extent, region, asked.threads, .none, size)) |asleep| {
        found = atShare(asked, asked.stages.price(asked.extent, region, asked.threads, .all, size) orelse found, asleep.nanoseconds);
    };
    if (each_wire) |nanoseconds| found.nanoseconds += nanoseconds * @as(f64, @floatFromInt(wires));
    if (asked.plan.what.linear == .held_factor) if (features.held_entries) |entries| {
        // The linear part is the held factor's own, by the prices it was chosen by.
        const solve = plan.holding.directionsNanoseconds(features, entries);
        switch (region) {
            .solve => return .{ .nanoseconds = solve, .basis = .borrowed },
            .factor => return .{ .nanoseconds = 0, .basis = .borrowed },
            else => {},
        }
    };
    const torn = asked.plan.what.linear == .torn_krylov;
    const beyond = switch (region) {
        .factor => if (torn) return found else 1e3 * (plan.cost.hostPairs(host, features, asked.threads) orelse return null),
        .solve => if (!torn) return found else krylov: {
            const steps = features.krylov_iterations orelse return null;
            const pass = 1e3 * (plan.cost.hostSolve(host, features) orelse return null);
            break :krylov pass * @as(f64, @floatFromInt(2 * steps + 4));
        },
        else => return found,
    };
    // Where the pairs bind, the price is the pair's, whatever the entries.
    if (beyond > found.nanoseconds) found.basis = .measured;
    found.nanoseconds += beyond;
    return found;
}

/// The features with the factor the plan's ordering gives: the counts beside
/// them are minimum degree's.
fn underOrdering(asked: Asked) Features {
    if (asked.plan.where.ordering == .nested_dissection) if (asked.features.dissected) |factor| return asked.features.withFactor(factor);
    return asked.features.*;
}

/// The device evaluation: on the host the bare pass of the machine file
/// times what a run of this kind makes of it; on a card the planner's own
/// estimate of the pass, its launch and its transfer.
fn evaluationOf(asked: Asked) ?Price {
    const features = asked.features;
    if (features.models.len == 0) return .{ .nanoseconds = 0, .basis = .measured };
    if (asked.plan.where.evaluate == .cpu) {
        const host = &asked.machine.host;
        const basis = basisOf(plan.cost.evaluateBasis(host, features));
        const bare = 1e3 * plan.cost.hostEvaluate(host, features, 1);
        const whole = asked.stages.price(asked.extent, .evaluate, asked.threads, .whole, passSize(bare)) orelse return null;
        if (!replays(asked)) return .{ .nanoseconds = whole.nanoseconds, .basis = basis.weaker(whole.basis) };
        // Batches that cannot replay are evaluated whole beside those that do, by their share of the work.
        var sleepers: u64 = 0;
        var sleeping: f64 = 0;
        for (features.models, 0..) |model, index| if (model.replays) {
            var alone = features.*;
            alone.models = features.models[index..][0..1];
            sleepers += model.instances;
            sleeping += 1e3 * plan.cost.hostEvaluate(host, &alone, 1);
        };
        const learning = asked.stages.price(asked.extent, .evaluate, asked.threads, .all, passSize(bare)) orelse whole;
        var asleep = whole.nanoseconds * (1 - sleeping / bare);
        const all: Price = .{ .nanoseconds = asleep + learning.nanoseconds * sleeping / bare, .basis = basis.weaker(whole.basis) };
        if (sleepers > 0) if (asked.stages.price(asked.extent, .evaluate, asked.threads, .none, sleepers)) |price| {
            asleep += price.nanoseconds;
        };
        return atShare(asked, all, asleep);
    }
    const passes: f64 = @floatFromInt(@max(features.passes(), 1));
    var sum = asked.plan.estimate(.evaluate) orelse return null;
    for ([_]Region{ .launch_sync, .transfer }) |region| sum += asked.plan.estimate(region) orelse return null;
    const card = &asked.machine.cards[asked.plan.where.card.?];
    return .{ .nanoseconds = sum / passes, .basis = if (cardMeasured(card, features)) .measured else .assumed };
}

// ---- tests ----

const testing = std.testing;
const TimeRow = plan.machine.TimeRow;

/// A host whose one model evaluates 100 instances in 10 us and whose factor costs 1 ns a pair.
const machine_fixture: plan.machine.Machine = .{ .host = .{
    .name = "fixture host",
    .factor = .{ .nanoseconds_per_pair = .{ .value = 1, .evidence = .measured } },
    .models = &.{.{ .kernel = "device", .evaluate = &.{.{ .size = 100, .microseconds = 10, .evidence = .measured }} }},
} };

const features_fixture: Features = .{
    .family = .transient,
    .unknowns = 50,
    .devices = 100,
    .jacobian_nonzeros = 200,
    .factor_nonzeros = 300,
    .newton_iterations = 300,
    .factor_pairs = 1_000,
    .critical_path_depth = 10,
    .widest_front = 4,
    .models = &.{.{ .kernel = "device", .instances = 100, .outputs = 8 }},
};

/// Rows for a transient on one thread: a run's evaluation takes twice the
/// bare pass, the assembly 5 us, the factor 3, the solve 2 and the step control 4.
const stages_fixture: stages_file.Stages = .{
    .rows = &.{
        .{ .kind = .tran, .region = .evaluate, .threads = 1, .rows = &.{timeRow(10_000, 20)} },
        .{ .kind = .tran, .region = .assemble, .threads = 1, .rows = &.{timeRow(1000, 5)} },
        .{ .kind = .tran, .region = .factor, .threads = 1, .rows = &.{timeRow(300, 3)} },
        .{ .kind = .tran, .region = .solve, .threads = 1, .rows = &.{timeRow(300, 2)} },
        .{ .kind = .tran, .region = .step_control, .threads = 1, .rows = &.{timeRow(50, 4)} },
    },
};

fn timeRow(size: u64, microseconds: f64) TimeRow {
    return .{ .size = size, .microseconds = microseconds, .evidence = .measured };
}

/// A plan of `features_fixture` on the fixture host, and the fixture asked of a
/// fixed grid of 100 steps at 2 iterations each.
fn askedOf(placed: *const plan.Plan) Asked {
    return .{
        .extent = .{ .tran = .{ .end = 10, .print_step = 0.1, .step_max = 0.1, .corners = &.{10}, .adaptive = false } },
        .plan = placed,
        .threads = 1,
        .features = &features_fixture,
        .machine = &machine_fixture,
        .stages = &stages_fixture,
        .rows_here = true,
        .habits = .{ .steps = .exactly(1), .iterations = .exactly(2), .runs = 1, .same_circuit = true },
    };
}

test "a forecast is rounds times prices, and names what it could not price" {
    // Oracle: hand arithmetic. 100 steps of 2 iterations are 200 evaluations of 20 us, 300 passes
    // of 5 us, 200 iterations of 3 + 1 us (1,000 pairs at 1 ns) and 2 us, and 100 steps of 4 us:
    // 4,000 + 1,500 + 800 + 400 + 400 = 7,100 us, within 1.3 either way for measured rows.
    const placed = try plan.place(&machine_fixture, &features_fixture, .{}, .{});
    const told = of(askedOf(&placed));
    try testing.expectApproxEqRel(@as(f64, 7_100e-6), told.seconds.middle, 1e-9);
    try testing.expectApproxEqRel(@as(f64, 7_100e-6 / 1.3), told.seconds.low, 1e-9);
    try testing.expectApproxEqRel(@as(f64, 9_230e-6), told.seconds.high, 1e-9);
    try testing.expectEqual(Basis.measured, told.basis());
    try testing.expect(told.unpriced().contains(.output));
    try testing.expect(!told.unpriced().contains(.factor));
    // A run of 110 steps and 230 iterations is 230 x 26 + 340 x 5 + 110 x 4 = 8,120 us.
    try testing.expectApproxEqRel(@as(f64, 8_120e-6), told.pricedAt(110, 230, 1), 1e-9);
}

test "the factor priced is the one the plan's ordering and solver make" {
    // Oracle: hand arithmetic. The fixture's factor is 3 us of entries and 1,000 pairs, 4 us; under
    // nested dissection it has 300 entries and 400 pairs, 3.4 us. The torn solver factors no pairs, 3 us, and its
    // solve of 2 us makes 2 x 5 + 4 = 14 passes over 300 entries at 1 ns more, 6.2 us.
    var features = features_fixture;
    features.dissected = .{ .nonzeros = 300, .pairs = 400, .depth = 5, .widest_front = 4, .wide_front_share = 0 };
    features.krylov_iterations = 5;
    var placed = try plan.place(&machine_fixture, &features_fixture, .{}, .{});
    var asked = askedOf(&placed);
    asked.features = &features;
    try testing.expectApproxEqRel(@as(f64, 4_000), priceOf(asked, .factor).?.nanoseconds, 1e-12);
    placed.where.ordering = .nested_dissection;
    try testing.expectApproxEqRel(@as(f64, 3_400), priceOf(asked, .factor).?.nanoseconds, 1e-12);
    placed.where.ordering = .minimum_degree;
    placed.what.linear = .torn_krylov;
    try testing.expectApproxEqRel(@as(f64, 3_000), priceOf(asked, .factor).?.nanoseconds, 1e-12);
    try testing.expectApproxEqRel(@as(f64, 6_200), priceOf(asked, .solve).?.nanoseconds, 1e-12);
}

test "a wire's node costs what one was timed at, not what a device's node does" {
    // Oracle: hand arithmetic. 100 devices on 600 unknowns: 100 nodes at the row's 4 us, and 500
    // wires at 2 ns, 5 us. With no wire timed, 600 nodes at the row's rate, 24 us from 100.
    var features = features_fixture;
    features.unknowns = 600;
    var stages = stages_fixture;
    const step_row = [_]stages_file.Row{.{ .kind = .tran, .region = .step_control, .threads = 1, .rows = &.{timeRow(100, 4)} }};
    stages.rows = &step_row;
    const placed = try plan.place(&machine_fixture, &features_fixture, .{}, .{});
    var asked = askedOf(&placed);
    asked.features = &features;
    asked.stages = &stages;
    try testing.expectApproxEqRel(@as(f64, 24_000), priceOf(asked, .step_control).?.nanoseconds, 1e-12);
    stages.wires = &.{.{ .kind = .tran, .region = .step_control, .threads = 1, .nanoseconds = 2 }};
    try testing.expectApproxEqRel(@as(f64, 5_000), priceOf(asked, .step_control).?.nanoseconds, 1e-12);
}

test "a replayed run is priced by the share of its transistors that is awake" {
    // Oracle: hand arithmetic. 80 of the 100 devices replay. A run takes 20 us for the 10 of
    // a bare pass, and 30 under replay: 4 for the 20 that do not, for the 80 24 awake and 1 asleep: 5 us to 28, and 9.6 at 0.2
    // awake. The assembly is 5 us awake or 1, so 1.8. 200 x 9.6 + 300 x 1.8 + 1,600 for the others
    // is 4,060 us; from none awake, 200 x 5 + 300 x 1 + 1,600 = 2,900 us over 1.3, to all awake,
    // 200 x 28 + 300 x 5 + 1,600 = 8,700 us by 1.3. Waking all is 200 x 23 + 300 x 4 = 5,800 us.
    var features = features_fixture;
    features.models = &.{ .{ .kernel = "device", .instances = 80, .outputs = 8, .replays = true }, .{ .kernel = "device", .instances = 20, .outputs = 8 } };
    var machine = machine_fixture;
    machine.host.models = &.{.{ .kernel = "device", .evaluate = &.{ .{ .size = 1, .microseconds = 0.1, .evidence = .measured }, .{ .size = 100, .microseconds = 10, .evidence = .measured } } }};
    var stages = stages_fixture;
    stages.rows = stages_fixture.rows ++ &[_]stages_file.Row{
        .{ .kind = .tran, .region = .assemble, .threads = 1, .awake = .none, .rows = &.{timeRow(1000, 1)} },
        .{ .kind = .tran, .region = .evaluate, .threads = 1, .awake = .none, .rows = &.{timeRow(80, 1)} },
        .{ .kind = .tran, .region = .evaluate, .threads = 1, .awake = .all, .rows = &.{timeRow(10_000, 30)} },
    };
    var placed = try plan.place(&machine, &features_fixture, .{}, .{});
    placed.what.bypass = .budget;
    var asked = askedOf(&placed);
    asked.features = &features;
    asked.machine = &machine;
    asked.stages = &stages;
    asked.habits.awake = .{ .low = 0, .middle = 0.2, .high = 1 };
    const told = of(asked);
    try testing.expectApproxEqRel(@as(f64, 4_060e-6), told.seconds.middle, 1e-9);
    try testing.expectApproxEqRel(@as(f64, 2_900e-6 / 1.3), told.seconds.low, 1e-9);
    try testing.expectApproxEqRel(@as(f64, 8_700e-6 * 1.3), told.seconds.high, 1e-9);
    try testing.expectApproxEqRel(@as(f64, 5_800e-6), told.waking(100, 200), 1e-9);
    try testing.expectApproxEqRel(@as(f64, 2_900e-6 + 0.5 * 5_800e-6), told.pricedAt(100, 200, 0.5), 1e-9);
}

test "borrowed rows say so and widen the range; a pace replaces the band" {
    // Oracle: by hand on the 7,100 us above: 3 times either way for another machine's rows;
    // with a pace of 1 to 2 around 1.5, 7,100 to 14,200 around 10,650.
    const placed = try plan.place(&machine_fixture, &features_fixture, .{}, .{});
    var asked = askedOf(&placed);
    asked.rows_here = false;
    const borrowed = of(asked);
    try testing.expectEqual(Basis.borrowed, borrowed.basis());
    try testing.expectApproxEqRel(@as(f64, 21_300e-6), borrowed.seconds.high, 1e-9);
    asked.pace = .{ .ratio = .{ .low = 1, .middle = 1.5, .high = 2 }, .runs = 5 };
    const paced = of(asked);
    try testing.expectApproxEqRel(@as(f64, 7_100e-6), paced.seconds.low, 1e-9);
    try testing.expectApproxEqRel(@as(f64, 10_650e-6), paced.seconds.middle, 1e-9);
    try testing.expectApproxEqRel(@as(f64, 14_200e-6), paced.seconds.high, 1e-9);
}

test "a kernel nobody measured is priced, and its price is called assumed" {
    // Oracle: the planner's own rule (`cost.modelPrice`): a kernel without a row takes a default,
    // which the forecast must not show as measured.
    var features = features_fixture;
    features.models = &.{.{ .kernel = "unmeasured", .instances = 100, .outputs = 8 }};
    const placed = try plan.place(&machine_fixture, &features, .{}, .{});
    var asked = askedOf(&placed);
    asked.features = &features;
    const told = of(asked);
    try testing.expect(!told.unpriced().contains(.evaluate));
    try testing.expectEqual(Basis.assumed, told.terms[0].price.?.basis);
}

test "without rows of this machine or any other nothing is priced, and the forecast says so" {
    // Oracle: the rule that a price nobody measured is absent.
    const placed = try plan.place(&machine_fixture, &features_fixture, .{}, .{});
    var asked = askedOf(&placed);
    asked.stages = &.{};
    const told = of(asked);
    try testing.expectEqual(@as(usize, stages_file.run_regions.len), told.unpriced().count());
    try testing.expectEqual(Range.exactly(0), told.seconds);
}

test "a window's time is a model of its rounds on the workers that own its steps, and says so" {
    // Oracle: hand arithmetic on the 9,100 us loop above. 200 iterations in a window of 4 are
    // 200 / 3.44 = 58.14 rounds of 20 + 5 + 4 + 2 = 31 us, 1,802.3 us, and 100 steps of 4 us:
    // 2,202.3 us with a worker a step; with two workers each owns two, 4,004.7 us.
    const placed = try plan.place(&machine_fixture, &features_fixture, .{}, .{});
    var asked = askedOf(&placed);
    asked.window = 4;
    asked.threads = 4;
    const told = of(asked);
    try testing.expectApproxEqRel(@as(f64, 2202.3e-6), told.seconds.middle, 1e-4);
    try testing.expectEqual(Basis.modelled, told.basis());
    asked.threads = 2;
    try testing.expectApproxEqRel(@as(f64, 4004.7e-6), of(asked).seconds.middle, 1e-4);
    // Another machine's pace says nothing of a window, nor does the loop's.
    asked.pace = .{ .ratio = .exactly(9), .runs = 5 };
    try testing.expectApproxEqRel(@as(f64, 4004.7e-6), of(asked).seconds.middle, 1e-4);
}

test "a card is measured only when every row it is priced by was" {
    // Oracle: a table of hand-made cards: one published constant, one absent model, one modelled row.
    const fixed: plan.machine.Known(f64) = .{ .value = 40, .evidence = .measured };
    var card: Card = .{
        .name = "fixture card",
        .backend = .cuda,
        .evaluate_fixed_microseconds = fixed,
        .driver_start_milliseconds = fixed,
        .bus_gigabytes_per_second = fixed,
        .models = &.{.{ .kernel = "device", .evaluate = &.{timeRow(100, 50)} }},
    };
    try testing.expect(cardMeasured(&card, &features_fixture));
    card.bus_gigabytes_per_second = .{ .value = 25, .evidence = .published };
    try testing.expect(!cardMeasured(&card, &features_fixture));
    card.bus_gigabytes_per_second = fixed;
    card.models = &.{.{ .kernel = "device", .evaluate = &.{.{ .size = 100, .microseconds = 50, .evidence = .espice_model }} }};
    try testing.expect(!cardMeasured(&card, &features_fixture));
    // A row of the kernel alone is a floor under the pass, never its price.
    card.models = &.{.{ .kernel = "device", .covers = .kernel, .evaluate = &.{timeRow(100, 50)} }};
    try testing.expect(!cardMeasured(&card, &features_fixture));
    card.models = &.{};
    try testing.expect(!cardMeasured(&card, &features_fixture));
}
