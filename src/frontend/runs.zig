//! The passes of a deck, run: the steps of a `.step` and the runs of an `.mc` in, the plots and tables they come to out.
//! They go in groups (`groups.zig`), side by side, as many at once as there are workers and as fit in half the free memory, each with
//! an equal part of the workers. The first shows what a group takes. Where its circuit was built before and says that others fit beside
//! it, a worker each begin with it and stand on nobody (KR19); else it goes alone. What a group says and finds stands in a slot of its own,
//! and the slots are put together in the deck's order: so the bytes hang on no number of workers (docs/DECISIONS.md NL27).
//! One job leaves its pattern and tables to all others of its shape (KR14), and to the runs of a Monte Carlo the point they start at (KR15).
//!
//! Contents:
//! - `pub const Setting = struct`: what the groups of a deck run with.
//! - `pub const Told = struct`: what a group did that the next ones have to know.
//! - `pub fn aheadIn(memory: *run.Memory, passes: []const Pass) Allocator`: where the first job of `passes` may be built before they run.
//! - `pub fn all(deck: *Deck, setting: Setting, notes: *Notes, setup: anytype, passes: []const Pass, answers: *Answers) Error!Told`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const plan = @import("plan");
const run = @import("run");
const groups_module = @import("groups.zig");
const periodic = @import("periodic.zig");
const hidden = @import("place.zig").hidden;
const settle = @import("settle.zig");
const starts = @import("starts.zig");
const Answers = @import("answers.zig").Answers;
const Asked = groups_module.Asked;
const Crew = @import("crew.zig").Crew;
const Worker = @import("crew.zig").Worker;
const Deck = @import("root.zig").Deck;
const Job = @import("root.zig").Job;
const nominal_jobs = @import("nominal.zig");
const Nominal = nominal_jobs.Nominal;
const Notes = @import("notes.zig").Notes;
const Pass = @import("passes.zig").Pass;

/// `arena` keeps the answers. It and the system behind `memory` are asked by several workers at once.
pub const Setting = struct {
    memory: *run.Memory,
    arena: Allocator,
    io: std.Io,
    pool: *exec.Pool,
    machine: *const plan.machine.Machine,
    /// What a group of the same deck did before: then none goes ahead of the others to show it.
    seen: ?Told = null,
    /// The job that others stand on, where the caller has more groups of the deck to run than these; else `all` sees to one.
    nominal: ?*Nominal = null,
    /// Whether these passes go before all others and the first of them that runs becomes the nominal one.
    leads: bool = false,
    /// Whether the deck is read whole also for a run that is made of what was noted: so that it says of each step what it has to say.
    is_whole: bool = true,
    /// Whether a group is a part of a step, of which nothing is asked before all its parts are there.
    is_cut: bool = false,
    /// The workers that go from one call to the next, where the caller has several; and how many runs it has at a time in all of them, for
    /// each gets an equal part of the threads and not more because some wait for others.
    crew: ?*Crew = null,
    at_a_time: u32 = 0,
};

/// What a group did that the next ones have to know: the random numbers drawn, whether a card ran any of it, and its bytes.
pub const Told = struct { drawn: u64 = 0, on_card: bool = false, taken: u64 = 0 };

const Error = Notes.Error || run.Error;

/// What one group came to.
const Slot = struct {
    answers: Answers = undefined,
    notes: Notes,
    drawn: u64 = 0,
    failure: ?Error = null,

    /// Puts what it holds behind what the groups before it gave.
    fn give(slot: *const Slot, notes: *Notes, answers: *Answers, told: *Told) Error!void {
        try notes.take(&slot.notes);
        if (slot.failure) |failure| return failure;
        try answers.take(slot.answers);
        told.drawn += slot.drawn;
    }
};

/// What `Deck.ahead` is built in: a run's own memory, which its pages are warm in, or the system behind it where others will
/// stand on that job, for the second run takes the first one's memory again.
pub fn aheadIn(memory: *run.Memory, passes: []const Pass) Allocator {
    return if (passes.len > 1) memory.system else memory.allocator();
}

/// Runs `passes` and puts what they come to into `answers`. Returns what they all drew. Errors: the first
/// group's, in the deck's order, that failed, with what was said up to there in `notes`.
pub fn all(deck: *Deck, setting: Setting, notes: *Notes, setup: anytype, passes: []const Pass, answers: *Answers) Error!Told {
    const groups = try groups_module.of(setting.arena, passes);
    const system = setting.memory.system;
    const nominals, const nominal_of = try nominal_jobs.ofGroups(system, setting.arena, groups);
    defer {
        for (0..nominals.len) |back| nominals[nominals.len - 1 - back].deinit();
        system.free(nominals);
    }
    var within = setting;
    if (setting.nominal == null) {
        within.nominal = &nominals[0];
        if (passes[0].draw != null) try nominals[0].stand(deck, &setting, setup) else within.leads = passes.len > 1;
    }
    if (groups.len == 1) return group(deck, within, notes, setup, passes, answers);
    within.is_cut = groups_module.isCut(passes);
    var asked: ?Asked = if (within.is_cut) try .read(deck, system, setting.arena, notes, passes[0]) else null;
    defer if (asked) |*own| own.deinit();

    const threads = setting.pool.workerCount();
    // What one run is best given, where the caller knows: the other workers are for the runs beside it.
    const knows = @hasField(@TypeOf(setup), "alone");
    const alone: u32 = if (knows) @min(setup.alone, threads) else threads;
    const slots = try system.alloc(Slot, groups.len);
    defer system.free(slots);
    for (slots) |*slot| slot.* = .{ .notes = .init(system) };
    defer for (slots) |*slot| slot.notes.deinit();
    var passing: Crew = .{ .system = system };
    defer passing.deinit();
    const crew = setting.crew orelse &passing;
    const free = if (freeBytes(setting.io)) |bytes| bytes / 2 else std.math.maxInt(u64);
    var context: Side(@TypeOf(setup)) = .{ .setting = within, .setup = setup, .answers = answers, .groups = groups, .slots = slots, .workers = &.{}, .nominals = nominals, .nominal_of = nominal_of };
    var told = setting.seen orelse told: {
        // A caller who does not say what one run is best given may have it run on a card, which serves one at a time.
        const first: u32 = if (knows and passes[0].draw == null and deck.ahead != null) @intCast(std.math.clamp(free / mayTake(&deck.ahead.?), 1, @min(threads, groups.len))) else 1;
        var few = setting.pool.first(alone);
        context.setting.pool = &few;
        context.setting.leads = within.leads or setting.nominal != null;
        context.groups = groups[0..first];
        context.deck = deck;
        if (first > 1) {
            context.workers = try crew.first(deck, setting.io, first, @min(alone, @max(1, threads / first)));
            context.setting.pool = &context.workers[0].pool;
            var side = setting.pool.first(first);
            side.run(first, &context, Side(@TypeOf(setup)).early);
        } else context.early(0, 0);
        for (slots[0..first]) |*slot| try slot.give(notes, answers, &context.told);
        break :told context.told;
    };
    const others = groups[if (setting.seen == null) context.groups.len else 0..];

    const wanted: u32 = @intCast(@max(1, @min(threads, others.len)));
    const fits: u32 = @intCast(std.math.clamp(free / @max(told.taken, 1), 1, wanted));
    // A card serves one run at a time.
    const at_once = if (told.on_card) 1 else fits;
    if (fits < wanted) try notes.warn(&deck.outline.files, .ignored, deck.outline.scopes.items[0].place, "{d} runs at once for {d}: one takes {d} MB, and half of the free memory is {d}", .{ fits, wanted, told.taken >> 20, free >> 20 });

    const workers = if (others.len == 0) &.{} else try crew.first(deck, setting.io, at_once, @min(alone, @max(1, threads / @max(at_once, setting.at_a_time))));
    within.leads = false;
    context.setting, context.groups, context.slots, context.workers = .{ within, others, slots[groups.len - others.len ..], workers };
    var side = setting.pool.first(at_once);
    if (nominals.len > 1) side.run(@intCast(nominals.len - 1), &context, Side(@TypeOf(setup)).stand);
    if (context.lacked.load(.monotonic)) return error.OutOfMemory;
    if (others.len > 0) side.run(at_once, &context, Side(@TypeOf(setup)).share);
    for (context.slots) |*slot| try slot.give(notes, answers, &told);
    if (asked) |*own| try own.tell(deck, notes, answers);
    return told;
}

// ---- private ----

/// The groups that go side by side.
fn Side(comptime Setup: type) type {
    return struct {
        setting: Setting,
        setup: Setup,
        /// Of the groups before, read alone.
        answers: *const Answers,
        groups: []const []const Pass,
        slots: []Slot,
        workers: []const *Worker,
        /// Of a Monte Carlo one a step, and which is whose, from the deck's first group on; else the one that the setting has.
        nominals: []Nominal,
        nominal_of: []const u32,
        lacked: std.atomic.Value(bool) = .init(false),
        /// The first of the groups that nobody has taken.
        next: std.atomic.Value(u32) = .init(0),
        /// The first group that failed so far: nobody asks for one behind it.
        failed: std.atomic.Value(u32) = .init(std.math.maxInt(u32)),
        /// Of the groups that begin: the deck itself, whose first job may be built, for the first of them, and what that one tells.
        deck: *Deck = undefined,
        told: Told = .{},

        const Self = @This();

        /// One of the groups that nobody went before: the first, which others will stand on, or one that stands on nobody.
        fn early(side: *Self, row: u32, _: u32) void {
            const slot = &side.slots[row];
            (if (row == 0) side.lead(slot) else side.fill(slot, side.workers[row], null, true, side.groups[row])) catch |failure| {
                slot.failure = failure;
            };
        }

        fn lead(side: *Self, slot: *Slot) Error!void {
            const memory = side.setting.memory;
            var scratch: std.heap.ArenaAllocator = .init(memory.system);
            defer scratch.deinit();
            var answers = try side.answers.fresh(scratch.allocator());
            side.told = try group(side.deck, side.setting, &slot.notes, side.setup, side.groups[0], &answers);
            slot.answers = try answers.settled(side.setting.arena, &.{});
            side.told.taken = scratch.queryCapacity();
            for (memory.blocks[0..memory.block_count]) |block| side.told.taken += block.len;
            // Where this group was the nominal one its job lies elsewhere, and every other has one of its size.
            if (side.setting.leads) side.told.taken += side.setting.nominal.?.bytes();
        }

        /// One worker's: the next group that nobody has, until there is none. In equal parts, dealt out before, all waited for the part with the
        /// longest runs (KR20).
        fn share(side: *Self, _: u32, which: u32) void {
            for (0..side.groups.len + 1) |_| {
                const row = side.next.fetchAdd(1, .monotonic);
                if (row >= side.groups.len) return;
                side.one(row, which);
            }
        }

        fn one(side: *Self, row: u32, which: u32) void {
            if (row > side.failed.load(.monotonic)) return;
            const slot = &side.slots[row];
            const at = row + (side.nominal_of.len - side.groups.len);
            side.fill(slot, side.workers[which], side.nominal_of[at], at == 0 or side.nominal_of[at] != side.nominal_of[at - 1], side.groups[row]) catch |failure| {
                slot.failure = failure;
                _ = side.failed.fetchMin(row, .monotonic);
            };
        }

        /// The nominal job of a step behind the first. Nothing but memory ends the deck here: what else fails, fails in its runs and is told there.
        fn stand(side: *Self, row: u32, which: u32) void {
            const worker = side.workers[which];
            const own = side.of(worker, row + 1);
            own.nominal.?.stand(&worker.deck, &own, side.setup) catch |failure| {
                if (failure == error.OutOfMemory) side.lacked.store(true, .monotonic);
            };
        }

        /// What `worker` runs with, for a group of nominal job `nominal`, or of none.
        fn of(side: *Self, worker: *Worker, nominal: ?u32) Setting {
            var own = side.setting;
            own.memory, own.pool = .{ &worker.memory, &worker.pool };
            if (nominal) |which| {
                if (side.nominals.len > 1) own.nominal = &side.nominals[which];
            } else own.nominal, own.leads = .{ null, false };
            return own;
        }

        fn fill(side: *Self, slot: *Slot, worker: *Worker, nominal: ?u32, is_whole: bool, passes: []const Pass) Error!void {
            defer _ = worker.scratch.reset(.retain_capacity);
            var own = side.of(worker, nominal);
            own.is_whole = is_whole;
            var answers = try side.answers.fresh(worker.scratch.allocator());
            slot.drawn = (try group(&worker.deck, own, &slot.notes, side.setup, passes, &answers)).drawn;
            slot.answers = try answers.settled(side.setting.arena, side.answers.tables.items);
        }
    };
}

/// The bytes that a run of `job` may take, which has not run: four times what it is made of and what it writes if a transient takes the longest
/// step all the way, and every other analysis a thousand rows.
fn mayTake(job: *const Job) u64 {
    const session = &job.session;
    const every: f64 = @floatFromInt(@sizeOf(f64) * job.built.circuit.unknown_count);
    var written = 1e3 * every * @as(f64, @floatFromInt(session.queries.len));
    for (session.parameters.tran) |row| written += row.end / (if (row.step_max > 0) row.step_max else @min(row.print_step, row.end / 50)) * (if (row.kept.len > 0) @as(f64, @floatFromInt(@sizeOf(f64) * (row.kept.len + 1))) else every);
    // A run whose steps are no numbers beside its end is refused and takes nothing.
    const wave: u64 = if (written < 1e15) @intFromFloat(written) else 0;
    return 4 * (job.arena.queryCapacity() + job.built.circuit.arena.queryCapacity() + wave);
}

/// The bytes a program can have before others are pushed out; null where the system does not say.
fn freeBytes(io: std.Io) ?u64 {
    var buffer: [4096]u8 = undefined;
    const text = std.Io.Dir.cwd().readFile(io, "/proc/meminfo", &buffer) catch return null;
    const at = std.mem.find(u8, text, "MemAvailable:") orelse return null;
    var words = std.mem.tokenizeScalar(u8, text[at + "MemAvailable:".len ..], ' ');
    return 1024 * (std.fmt.parseInt(u64, words.next() orelse return null, 10) catch return null);
}

/// Runs the passes of one step or run. Of a point of a search what the deck measures is kept and nothing else; one that is
/// refused, by a model or by an analysis, has measured nothing.
fn group(deck: *Deck, setting: Setting, notes: *Notes, setup: anytype, passes: []const Pass, answers: *Answers) Error!Told {
    const trial = passes[0].trial orelse return inTurn(deck, setting, notes, setup, passes, answers);
    defer answers.rows.clearRetainingCapacity();
    @memset(trial.into, std.math.nan(f64));
    return inTurn(deck, setting, notes, setup, passes, answers) catch |err| if (err == error.Refused) .{} else err;
}

/// Runs the passes of one step or run, one after the other.
fn inTurn(deck: *Deck, setting: Setting, notes: *Notes, setup: anytype, passes: []const Pass, answers: *Answers) Error!Told {
    var told: Told = .{};
    var asked: Asked = if (setting.is_cut) .{ .way = .init(setting.memory.system) } else try .read(deck, setting.memory.system, setting.arena, notes, passes[0]);
    defer asked.deinit();
    for (passes) |whole| {
        defer setting.memory.settle();
        var part = whole.part;
        while (true) {
            var pass = whole;
            pass.part = part;
            const leading = if (setting.leads and !setting.nominal.?.kept.serves()) setting.nominal else null;
            // One that others stand on outlives the memory of this run.
            // A run of a Monte Carlo is made of what was noted whichever it is, so that its bytes are the same alone.
            const made = if (setting.nominal) |nominal| try nominal.given(deck, setting.memory.allocator(), &setting, pass) else null;
            var job = (if (setting.is_whole) null else made) orelse deck.ahead orelse try deck.build(if (leading != null) setting.memory.system else setting.memory.allocator(), setting.pool, notes, setting.machine, pass);
            deck.ahead = null;
            if (made != null and setting.is_whole) {
                job.deinit();
                job = made.?;
            }
            if (leading != null) std.debug.assert(job.arena.child_allocator.ptr != @as(*anyopaque, @ptrCast(setting.memory)));
            job.session.machine = setting.machine;
            // However this ends: what was left borrows the job.
            defer if (leading != null and leading.?.kept.serves()) {
                leading.?.job = job;
            } else job.deinit();
            told.drawn += job.drawn;
            if (part == .all and job.built.parted) {
                part = .resting;
                continue;
            }
            if (job.session.queries.len != 0) told.on_card = try solve(deck, setting, notes, setup, &job, answers) or told.on_card;
            if (part != .resting) break;
            part = .moving;
        }
    }
    if (passes[0].trial) |trial| {
        try answers.read(asked.measured, trial.into);
        const stands = try answers.rowsRead(setting.arena, asked.measured, trial.into, trial.rows, trial.reads);
        if (trial.stands) |is| is.* = stands;
    }
    if (passes[0].draw != null) try answers.gather(passes[passes.len - 1], asked.measured);
    try asked.tell(deck, notes, answers);
    return told;
}

/// Runs the session of `job`; whether a card did any of it.
fn solve(deck: *const Deck, setting: Setting, notes: *Notes, setup: anytype, job: *Job, answers: *Answers) Error!bool {
    const gpa = setting.memory.allocator();
    // How a card's periods are found is the card's to say.
    const steady = job.session.overrides.steady;
    setup.prepare(&job.session);
    job.session.overrides.steady = steady;
    if (try periodic.findStarts(gpa, job.arena.allocator(), setting.io, setting.pool, &job.session, job.initial, &answers.folded)) |still| {
        const card = deck.outline.controls.items[job.asks[still].control].card;
        return notes.refuse(&deck.outline.files, .value, card, "the node this card names does not swing: let go from rest it stays there, or it takes far longer than the frequency given says", .{});
    }
    const tried = if (job.session.parameters.pac.len + job.session.parameters.pnoise.len == 0) &.{} else try settle.settle(gpa, setting.io, setting.pool, deck, job, &answers.folded);
    // The report's own tables go with the pass: `add` copies what stays.
    var passing: std.heap.ArenaAllocator = .init(gpa);
    defer passing.deinit();
    if (job.pass.step == 0) try saySilent(deck, notes, job, try run.omittedNoise(passing.allocator(), job.session));
    const session = if (setting.nominal) |nominal| nominal.placed(job, setting.leads) else job.session;
    const report = try run.run(gpa, passing.allocator(), setting.io, setting.pool, null, session);
    try sayHeld(deck, notes, job, &report);
    try saySteps(deck, notes, job, &report);
    try sayDelay(deck, notes, job, &report);
    try answers.add(job, &report);
    const looped = try sayLoop(deck, notes, job, &report);
    try sayRough(deck, notes, job, &report, looped);
    try sayStrayed(deck, notes, job, &report);
    try settle.tell(deck, notes, job, tried, &report);
    try sayUnsolved(deck, notes, job, &report);
    try sayRootless(deck, notes, job, &report);
    try sayStopped(deck, notes, job, &report);
    try sayShort(deck, notes, job, &report);
    if (report.adrift.len != 0) try sayAdrift(deck, notes, job, report.adrift, report.adrift_by_path);
    if (report.undecided.cells > 0) try sayUndecided(deck, notes, job, report.undecided.cells, report.undecided.node, report.forsaken != null);
    if (report.forsaken) |node| try notes.warn(&deck.outline.files, .unsettled, deck.outline.controls.items[job.asks[0].control].card, "a .nodeset gave way, at {s} first: it says where to look, and this circuit was found in no such state; an .ic holds a node until a transient begins", .{job.built.circuit.nodeName(.from(node.index()))});
    return for (report.plans) |planned| {
        if (planned) |known| if (known.where.evaluate != .cpu) break true;
    } else false;
}

/// Names, per card about noise, the kinds of it that its analysis leaves out.
fn saySilent(deck: *const Deck, notes: *Notes, job: *const Job, silent: []const []const device.Omission) Allocator.Error!void {
    for (silent, job.asks) |omissions, asked| {
        if (omissions.len == 0) continue;
        const arena = notes.arena.allocator();
        var named: std.ArrayList(u8) = .empty;
        for (omissions, 0..) |one, at| {
            for (omissions[0..at]) |known| {
                if (std.mem.eql(u8, known.model, one.model) and std.mem.eql(u8, known.source, one.source)) break;
            } else try named.print(arena, "{s} {s} of {s}", .{ if (named.items.len > 0) "," else "", one.source, one.model });
        }
        try notes.warn(&deck.outline.files, .ignored, deck.outline.controls.items[asked.control].card, "this noise has no part of{s}, where a model's card gives any: the true noise is larger", .{named.items});
    }
}

/// Refuses the deck where its `.ic` has a node at volts that it cannot have.
fn sayHeld(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Error!void {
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
fn sayDelay(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void {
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
fn saySteps(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Error!void {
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

/// Names a coil that has no current of its own at rest, where an analysis of `job` failed: the likely reason, and one a
/// user can mend.
fn sayLoop(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!bool {
    for (report.statuses) |status| {
        if (status != .complete) break;
    } else return false;
    const loop = try starts.loopOf(notes.arena.allocator(), job.built) orelse return false;
    const card = deck.outline.controls.items[job.asks[0].control].card;
    if (loop.source) |source| {
        try notes.warn(&deck.outline.files, .unsettled, card, "{s} lies straight across {s}: at rest a coil is a wire, and nothing limits the current. Give it its resistance in series, or start a transient with 'uic'", .{ loop.coil, source });
    } else try notes.warn(&deck.outline.files, .unsettled, card, "{s} closes a loop of coils and sources alone: at rest a coil is a wire, and nothing says how the current divides. Give it its resistance in series, or start a transient with 'uic'", .{loop.coil});
    return true;
}

/// Says of a `.hb` that found no period how many harmonics to ask for: too few for sharp edges is the likely reason. What
/// was cancelled says what it waited for: a period, or the operating point it starts from. An operating point that is not found
/// says where its climb gave up, unless a loop has been told, which is why (`looped`).
fn sayRough(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report, looped: bool) Allocator.Error!void {
    const files = &deck.outline.files;
    for (report.statuses, report.refusals, report.waited, report.continuation, job.asks) |status, refusal, waited, climb, asked| {
        if (refusal != null) continue;
        const control = deck.outline.controls.items[asked.control];
        if (status == .failed and asked.shape == .harmonics) {
            const given = asked.shape.harmonics;
            const solved = periodic.solvedWith(given);
            const more = @min(solved, periodic.harmonics_max);
            if (more > given)
                try notes.warn(files, .unsettled, control.card, "no period was found with {d} harmonics, for which it is solved with {d}: sharp edges need more, so ask for {d}, or for a '.pss'", .{ given, solved, more })
            else
                try notes.warn(files, .unsettled, control.card, "no period was found with {d} harmonics, the most there are: ask for a '.pss'", .{given});
        }
        if (status == .failed and !looped and (control.kind == .op or control.kind == .dc)) try notes.warn(files, .unsettled, control.card, "no operating point was found{s}", .{try missedAt(notes.arena.allocator(), job, climb.unbalanced)});
        const needed = waited orelse continue;
        if (needed.query.analysis == comptime run.tagOf("op")) {
            if (!looped) try notes.warn(files, .unsettled, control.card, "it starts from the circuit at rest, and no operating point was found{s}{s}", .{ try missedAt(notes.arena.allocator(), job, needed.unbalanced), if (control.kind == .tran) ". With 'uic' on this card it starts without one, from the volts of the .ic cards and 0 V elsewhere" else "" });
        } else if (needed.query.analysis == comptime run.tagOf("pss")) switch (control.kind) {
            .pac, .pnoise => try notes.warn(files, .unsettled, control.card, "the period this is about was not found, with up to {d} harmonics, the most there are", .{periodic.harmonics_max}),
            else => try notes.warn(files, .unsettled, control.card, "the period of the '.hb' this stands on was not found", .{}),
        };
    }
}

/// Where a climb that found no operating point gave up, for the end of a sentence; empty where every row balances there.
fn missedAt(arena: Allocator, job: *const Job, unbalanced: anytype) Allocator.Error![]const u8 {
    const missing = unbalanced orelse return "";
    if (missing.unknown >= job.built.circuit.nodeCount()) return ": the last point tried does not balance inside a device or at a source";
    const name = job.built.circuit.nodeName(.from(missing.unknown));
    if (!std.math.isFinite(missing.amount)) return std.fmt.allocPrint(arena, ": the last point tried has no number at {s}", .{name});
    return std.fmt.allocPrint(arena, ": at the last point tried {e:.2} A at {s} have nowhere to go", .{ @abs(missing.amount), name });
}

/// Says of a small signal or a noise about a period at which frequency it ended before its sweep did, and of the noise of a transient at which moment.
fn sayUnsolved(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void {
    for (report.statuses, report.refusals, report.results, job.session.queries, job.asks) |status, refusal, result, query, asked| {
        if (status != .failed or refusal != null) continue;
        const control = deck.outline.controls.items[asked.control];
        const sweep, const rows = switch (control.kind) {
            .pac, .hbac => .{ job.session.parameters.pac[query.params].sweep, 2 * @as(usize, asked.shape.sidebands.count) + 1 },
            .pnoise, .hbnoise => .{ job.session.parameters.pnoise[query.params].sweep, 1 },
            .trannoise => {
                const moment = job.session.parameters.tnoise[query.params].instants[result.npoints];
                try notes.warn(&deck.outline.files, .unsettled, control.card, "at {e} s this noise has no number: a node that no capacitance holds hears every frequency, and then there is no bound (its capacitance to ground helps)", .{moment});
                continue;
            },
            else => continue,
        };
        const hertz = sweep.frequency(@intCast(result.npoints / rows));
        try notes.warn(&deck.outline.files, .unsettled, control.card, "at {e} Hz the solve that holds every sideband at once does not end: the answer stops before it", .{hertz});
    }
}

/// Says of a period that its own transient does not keep how far it is off and where, and of what is about it that it is about such a one (DECISIONS P15).
fn sayStrayed(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void {
    for (report.strayed, report.statuses, job.asks) |found, status, asked| {
        const strayed = found orelse continue;
        const control = deck.outline.controls.items[asked.control];
        if (status != .complete) continue;
        if (strayed.unsolved) try notes.once(&deck.outline.files, .unsettled, control.card, "this period could not be compared with one run in time from its own start: a step of that run is not solved");
        const arena = notes.arena.allocator();
        if (strayed.push.growth > 0) try notes.once(&deck.outline.files, .unsettled, control.card, try pushOf(arena, job, strayed.push, control.kind == .hb or control.kind == .pss));
        if (strayed.push.partly) try notes.once(&deck.outline.files, .unsettled, control.card, "equal parts of this circuit were run as one, and whether a small push would part them was not looked at in every way: '.option fold=0' runs them all, and looks");
        if (strayed.share < @TypeOf(strayed).told) continue;
        const place = try placeOf(arena, job, strayed.unknown);
        const percent = 100 * strayed.share;
        // Not more harmonics: a period told at 32 was further off at 64, and silent.
        const text = if (asked.shape == .harmonics)
            try arena.print("run once more in time from its own start, this period is not kept: {s} is off by {d:.1}% of its swing, and a slow node may be by more. {d} harmonics are too few here: ask for a '.pss' of 1024 steps", .{ place, percent, asked.shape.harmonics })
        else
            try arena.print("this is about a period that is not kept when it is run once more in time: {s} is off by {d:.1}% of its swing", .{ place, percent });
        try notes.once(&deck.outline.files, .unsettled, control.card, text);
    }
}

/// What an unknown is called to the user.
fn placeOf(arena: Allocator, job: *const Job, unknown: core.UnknownId) Allocator.Error![]const u8 {
    const at = unknown.index();
    const nodes = job.built.circuit.nodeCount();
    const sources = job.built.names.sources;
    if (at < nodes and job.built.circuit.nodeName(.from(at))[0] != hidden) return arena.print("v({s})", .{job.built.circuit.nodeName(.from(at))});
    return if (at >= nodes and at - nodes < sources.len) arena.print("i({s})", .{sources[at - nodes].name}) else "a node inside a device";
}

/// What is said of a period that solves its equations and does not last: which nodes a push moves, by what factor in a period, and, where the
/// period itself was `asked` for and not a small signal about it, what to do (DECISIONS P25).
fn pushOf(arena: Allocator, job: *const Job, push: anytype, asked: bool) Allocator.Error![]const u8 {
    const who = if (push.moved[0] == .none) "it" else if (push.moved[1] == .none) try placeOf(arena, job, push.moved[0]) else try arena.print("{s} against {s}", .{ try placeOf(arena, job, push.moved[0]), try placeOf(arena, job, push.moved[1]) });
    const parts = if (push.apart) ", in one of equal parts against the others," else "";
    // Past a million nobody asks how many.
    const factor = if (push.growth > @log(1e6)) "over a million" else if (push.growth > @log(10.0)) try arena.print("{d:.0}", .{@exp(push.growth)}) else try arena.print("{d:.3}", .{@exp(push.growth)});
    const turned = if (push.doubles) ", turned over each time" else "";
    if (!asked) return arena.print("this is about a period that solves the equations and that no circuit keeps: a small push of {s}{s} grows {s} times in a period{s}", .{ who, parts, factor, turned });
    const instead = if (push.doubles) "What lasts may be two periods long: ask for half the tone, or run a '.tran' that starts beside it" else "Run a '.tran' that starts beside it, by an '.ic' or a pulse of current, to see where it goes";
    return arena.print("this period solves the equations, and no circuit keeps it: a small push of {s}{s} grows {s} times in a period{s}. {s}", .{ who, parts, factor, turned, instead });
}

/// Says of a pole-zero what its search says against its own answer, and of one that has none of what it was asked that this is its answer.
fn sayRootless(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void {
    for (report.statuses, report.results, job.asks) |status, result, asked| {
        const control = deck.outline.controls.items[asked.control];
        if (control.kind != .pz) continue;
        // It stands in the plot's name, a bracket each, behind how many were asked for.
        const plain = "Pole-Zero Analysis (";
        var said = std.mem.splitSequence(u8, if (std.mem.startsWith(u8, result.plotname, plain)) result.plotname[plain.len .. result.plotname.len - 1] else "", ") (");
        while (said.next()) |part| {
            if (part.len == 0 or std.mem.find(u8, part, " nearest ") != null) continue;
            if (asked.without.len > 0 and std.mem.find(u8, part, if (asked.without[0] == 'z') " zeros " else " poles ") != null) continue;
            try notes.warn(&deck.outline.files, .unsettled, control.card, "{s}", .{part});
        }
        if (status != .complete) continue;
        const has_any = result.npoints > 0 and for (result.varnames) |name| {
            if (asked.without.len == 0 or !std.mem.startsWith(u8, name, asked.without)) break true;
        } else false;
        if (has_any) continue;
        const none = if (asked.without.len == 0) "no poles and no zeros" else if (std.mem.eql(u8, asked.without, "pole(")) "no zeros" else "no poles";
        try notes.warn(&deck.outline.files, .unsettled, control.card, "there are {s}: the answer has no point", .{none});
    }
}

/// Says of a transient that gave up on its way where it stands, how little its last steps brought where that was the reason, and which
/// node still moved most in the last two: there is where to look.
fn sayStopped(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void {
    for (report.statuses, report.refusals, report.results, report.steps, job.asks) |status, refusal, result, steps, asked| {
        const control = deck.outline.controls.items[asked.control];
        const columns = result.varnames.len;
        if (control.kind != .tran or status != .failed or refusal != null) continue;
        if (result.npoints < 2) {
            try notes.warn(&deck.outline.files, .unsettled, control.card, "its first step is not solved, however short: the circuit may not say what some node or current is there", .{});
            continue;
        }
        const arena = notes.arena.allocator();
        const last = result.npoints - 1;
        const time = result.data[last * columns];
        const moved = if (steps.moved) |node| try std.fmt.allocPrint(arena, "v({s})", .{std.mem.trimStart(u8, job.built.circuit.nodeName(.from(node.index())), &.{hidden})}) else null;
        // What the clock looks at (docs/DECISIONS.md SC19), read off the answer's own times.
        const way = if (last > 10_000) time - result.data[(last - 10_000) * columns] else time;
        const crept = if (way < 1e-6 * time) try std.fmt.allocPrint(arena, ", for the last 10,000 steps together advanced only {e:.1} s", .{way}) else "";
        const where = if (steps.restless) |place| blk: {
            // Two levels at most of one switch, and the node of its own that carries its control has its name.
            const name = std.mem.trimStart(u8, job.built.circuit.nodeName(job.built.turns[place].node), &.{hidden});
            break :blk try std.fmt.allocPrint(arena, ". {s} turns there without rest, each turn undone by the very next step: either neither position is an answer (a wider vh helps, or a small capacitor to ground at what it senses), or it switches faster than this run resolves (a shorter run or a smaller longest step helps)", .{name});
        } else if (steps.unresolved.places > 0) try std.fmt.allocPrint(arena, ". {s} still moved most. A shorter run or a smaller longest step typed on this card helps, for something is faster than this one resolves", .{moved orelse "nothing"}) else if (moved) |name| try std.fmt.allocPrint(arena, ". {s} still moved most: {s}a current or a charge may jump there, or no capacitance hold it (a small capacitor to ground helps; '.options cshunt=1e-17' puts one at every node)", .{ name, if (job.built.turns.len > 0) "there may be a switch that undoes itself (a wider vh helps), " else "" }) else "";
        const of = if (job.pass.label.len > 0) try std.fmt.allocPrint(arena, " in the run with {s}", .{job.pass.label}) else "";
        try notes.warn(&deck.outline.files, .unsettled, control.card, "time step too small at {e:.6} s{s}{s}{s}", .{ time, of, crept, where });
    }
}

/// Says of a transient that something in it was shorter than its steps could be: when first, which source has a corner there, and how often.
fn sayShort(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void {
    for (report.steps, report.results, job.asks) |steps, result, asked| {
        const short = steps.unresolved;
        if (short.places == 0) continue;
        const arena = notes.arena.allocator();
        const at = if (try cornerNear(arena, job, short.first, result.data[(result.npoints - 1) * result.varnames.len])) |name| try std.fmt.allocPrint(arena, ", where {s} has an edge", .{name}) else "";
        const often = if (short.places > 1) try std.fmt.allocPrint(arena, " So it was {d} times.", .{short.places}) else "";
        try notes.warn(&deck.outline.files, .unsettled, deck.outline.controls.items[asked.control].card, "at {e:.6} s{s}, something is faster than this run's shortest step, {e:.0} s, resolves: it was walked over, and what follows may be wrong.{s} A shorter run, a smaller longest step typed on this card or a slower edge helps", .{ short.first, at, short.shortest, often });
    }
}

/// The source whose edge begins or ends nearest to `time`, within a billionth of the run to `end`; null for none.
fn cornerNear(arena: Allocator, job: *const Job, time: f64, end: f64) Allocator.Error!?[]const u8 {
    const waveform = core.circuit.waveform;
    const sources = job.built.circuit.voltage_sources;
    var nearest = 1e-9 * end;
    var found: ?[]const u8 = null;
    for (sources.shapes, sources.parameter_starts[0..sources.shapes.len], 0..) |shape, start, row| {
        const corners = try arena.alloc(f64, waveform.breakpoints(shape, sources.parameters[start..], end, null));
        _ = waveform.breakpoints(shape, sources.parameters[start..], end, corners);
        for (corners) |corner| if (@abs(corner - time) <= nearest) {
            nearest = @abs(corner - time);
            found = job.built.names.sources[row].name;
        };
    }
    return found;
}

/// Names the first of `nodes`, which no DC current reaches, and says what their level is worth, and that of `by_path` whose charge has a path.
fn sayAdrift(deck: *const Deck, notes: *Notes, job: *const Job, nodes: []const core.UnknownId, by_path: ?core.UnknownId) Allocator.Error!void {
    const arena = notes.arena.allocator();
    var named: std.ArrayList(u8) = .empty;
    for (nodes[0..@min(nodes.len, 8)]) |node| try named.print(arena, " {s}", .{job.built.circuit.nodeName(.from(node.index()))});
    if (nodes.len > 8) try named.print(arena, " and {d} more", .{nodes.len - 8});
    const order = if (by_path) |node| try std.fmt.allocPrint(arena, " (at {s} that can depend on the order in which the sources come on)", .{job.built.circuit.nodeName(.from(node.index()))}) else "";
    try notes.warn(&deck.outline.files, .unsettled, deck.outline.controls.items[job.asks[0].control].card, "no DC current reaches{s}: such a node stands where its capacitors divide the voltage when all start without charge{s}, and an operating point fails where it has none", .{ named.items, order });
}

/// Says that an operating point has cells between two states, and how a user chooses: not by what the deck has, where a nodeset `gave_way`.
fn sayUndecided(deck: *const Deck, notes: *Notes, job: *const Job, cells: u32, node: u32, gave_way: bool) Allocator.Error!void {
    const name = if (node < job.built.circuit.nodeCount()) job.built.circuit.nodeName(.from(node)) else "inside a device";
    try notes.warn(&deck.outline.files, .unsettled, deck.outline.controls.items[job.asks[0].control].card, "cells of this operating point balanced between two states: {d} (first: {s}); a transient from here may fall either way; give {s} to choose", .{ cells, name, if (gave_way) "an .ic" else "a .nodeset or .ic" });
}

// ---- tests ----

test mayTake {
    // Oracle: by hand. A transient of 1 ms in steps of 1 ns writes a million rows of the three unknowns of a divider, 24 MB, and four times
    // that is asked for; its own few kilobytes are under a megabyte. One of 1 us takes less than that.
    const gpa = std.testing.allocator;
    var notes: Notes = .init(gpa);
    defer notes.deinit();
    var pool: exec.Pool = try .init(gpa, std.testing.io, 1);
    defer pool.deinit(gpa);
    inline for (.{ "1m", "1u" }, .{ 96_000_000, 0 }) |end, written| {
        var deck = try @import("root.zig").readText(gpa, std.testing.io, &pool, &notes, "deck", "divider\nv1 a 0 1\nr1 a b 1k\nr2 b 0 1k\n.tran 1n " ++ end ++ "\n");
        defer deck.deinit();
        var job = try deck.build(gpa, &pool, &notes, &.{ .host = .{ .name = "fixture" } }, .{});
        defer job.deinit();
        const taken = mayTake(&job);
        try std.testing.expect(taken >= written and taken < written + 1_000_000);
    }
}
