//! The job that others of a deck stand on: a deck of several runs in; one of them kept, with what it leaves to the others
//! (`run.Kept`), out. No value is in what they share, so a run comes to the same bytes whichever others there are.
//! The runs of a Monte Carlo also start their operating points at one: that of the circuit they spread about, which is no run
//! of the deck. So a run is the same alone, `first=` its number, as among a thousand. Each step has its own, on the first one's pattern.
//! Cites: docs/DECISIONS.md KR14 and KR15.
//!
//! Contents:
//! - `pub const Nominal = struct`: the job and what it left.
//!     - `pub fn deinit(nominal: *Nominal) void`
//!     - `pub fn given(nominal: *const Nominal, deck: *Deck, gpa: Allocator, setting: *const Setting, pass: Pass) Notes.Error!?Job`
//!     - `pub fn stand(nominal: *Nominal, deck: *Deck, setting: *const Setting, setup: anytype) (Notes.Error || run.Error)!void`
//!     - `pub fn placed(nominal: *Nominal, job: *const Job, leads: bool) run.Session`
//!     - `pub fn bytes(nominal: *const Nominal) u64`
//! - `pub fn ofGroups(gpa: Allocator, arena: Allocator, groups: []const []const Pass) Allocator.Error!struct { []Nominal, []const u32 }`

const std = @import("std");
const Allocator = std.mem.Allocator;
const run = @import("run");
const Deck = @import("root.zig").Deck;
const Job = @import("root.zig").Job;
const Notes = @import("reader").notes.Notes;
const Pass = @import("reader").passes.Pass;
const Reached = @import("netlist").reached.Reached;
const Setting = @import("runs.zig").Setting;

/// A job that others stand on, and what it left (`run.Kept`): the first that runs, or for a Monte Carlo the undrawn circuit,
/// solved at rest before its runs. It stays where it is once it has run.
pub const Nominal = struct {
    /// What it is a run of; the values of its steps are those of all that start at its points.
    pass: Pass,
    /// The one whose pattern it stands on, where it has the same; null for the first.
    base: ?*const Nominal = null,
    job: ?Job = null,
    kept: run.Kept,
    /// Of a Monte Carlo's first: which of its values another run changes.
    reached: ?Reached = null,

    /// Frees both. No job that stands on them may be running.
    pub fn deinit(nominal: *Nominal) void {
        nominal.kept.deinit();
        if (nominal.job) |*job| job.deinit();
        if (nominal.reached) |*reached| reached.noted.arena.deinit();
    }

    /// The job of `pass`, made of the one here and the values that its numbers change; null where the deck has to be read whole for
    /// it. What the values have to say was said by a run that was read whole, one a step.
    pub fn given(nominal: *const Nominal, deck: *Deck, gpa: Allocator, setting: *const Setting, pass: Pass) Notes.Error!?Job {
        const own = nominal.base orelse nominal;
        const reached = if (own.reached) |*known| known else return null;
        const job = if (own.job) |*made| made else return null;
        var unheard: Notes = .init(gpa);
        defer unheard.deinit();
        return deck.buildFrom(reached, job, gpa, &unheard, setting.machine, pass) catch |err| if (err == error.Refused) null else err;
    }

    /// Solves the circuit that the runs of the Monte Carlo of `pass` spread about, at rest. What it has to say each of them says,
    /// and one that is refused is no nominal job: they start from nothing.
    pub fn stand(nominal: *Nominal, deck: *Deck, setting: *const Setting, setup: anytype) (Notes.Error || run.Error)!void {
        const system = setting.memory.system;
        var unheard: Notes = .init(system);
        defer unheard.deinit();
        var still = nominal.pass;
        // One circuit for all runs of the seed, whichever this deck begins with.
        still.draw.?.run, still.draw.?.is_still = .{ 0, true };
        var job = try nominal.given(deck, system, setting, still) orelse nominal.readWhole(deck, setting, &unheard, still) catch |err| return if (err == error.Refused) {} else err;
        if (job.built.parted) {
            job.deinit();
            still.part = .resting;
            job = nominal.readWhole(deck, setting, &unheard, still) catch |err| return if (err == error.Refused) {} else err;
        }
        // Only a topology of its own borrows the job.
        defer if (nominal.kept.serves()) {
            nominal.job = job;
        } else job.deinit();
        if (job.session.queries.len == 0) return;
        setup.prepare(&job.session);
        nominal.kept.wants_points = true;
        var session = job.session;
        session.keep = &nominal.kept;
        if (nominal.base) |base| if (base.kept.holds(session)) {
            session.beside = .{ .kept = &base.kept };
        };
        var passing: std.heap.ArenaAllocator = .init(system);
        defer passing.deinit();
        _ = try run.run(system, passing.allocator(), setting.io, setting.pool, null, session);
    }

    /// The session of `job` as it runs: beside the nominal one where that has its shape; with `leads`, and none there yet, as the nominal one.
    pub fn placed(nominal: *Nominal, job: *const Job, leads: bool) run.Session {
        var session = job.session;
        const under = if (nominal.kept.serves()) &nominal.kept else if (nominal.base) |base| &base.kept else {
            if (leads) session.keep = &nominal.kept;
            return session;
        };
        if (!under.holds(session)) return session;
        // One number moved by a part of its sigma leaves the circuit in the state in which it rests, also where it has another.
        const is_move = if (job.pass.draw) |draw| draw.isMove() else false;
        session.beside = .{ .kept = under, .starts = if (!nominal.isAt(job.pass)) &.{} else if (is_move) nominal.kept.rests else nominal.kept.points };
        return session;
    }

    /// The bytes of the job.
    pub fn bytes(nominal: *const Nominal) u64 {
        const job = nominal.job orelse return 0;
        return job.arena.queryCapacity() + job.built.circuit.arena.queryCapacity() + @sizeOf(f64) * job.built.circuit.adopted.len;
    }

    // ---- private ----

    /// The job of `pass`, read whole; the first nominal one notes what moves in it.
    fn readWhole(nominal: *Nominal, deck: *Deck, setting: *const Setting, notes: *Notes, pass: Pass) Notes.Error!Job {
        const system = setting.memory.system;
        if (nominal.base != null) return deck.build(system, setting.pool, notes, setting.machine, pass);
        if (nominal.reached) |*reached| reached.noted.arena.deinit();
        nominal.reached = .{ .noted = .{ .arena = .init(system) } };
        if (pass.draw) |draw| if (draw.names) |names| {
            names.noted = &nominal.reached.?.noted;
        };
        return deck.buildNoting(&nominal.reached.?, system, setting.pool, notes, setting.machine, pass);
    }

    /// Whether `pass` is a run of the same Monte Carlo at the same steps, whose operating points start at this one's. A step may
    /// lie in reach of another state of its circuit, and starts from nothing.
    fn isAt(nominal: *const Nominal, pass: Pass) bool {
        return pass.draw != null and isSameStep(nominal.pass, pass);
    }
};

/// The nominal jobs of `groups`, none run yet, which the caller must free with `gpa` from the last to the first; and in `arena`
/// per group which is its own: one for them all, or of a Monte Carlo one a step.
pub fn ofGroups(gpa: Allocator, arena: Allocator, groups: []const []const Pass) Allocator.Error!struct { []Nominal, []const u32 } {
    const of = try arena.alloc(u32, groups.len);
    of[0] = 0;
    for (of[1..], of[0 .. of.len - 1], groups[1..], groups[0 .. groups.len - 1]) |*own, before, group, last| {
        own.* = before + @intFromBool(group[0].draw != null and !isSameStep(group[0], last[0]));
    }
    const all = try gpa.alloc(Nominal, of[of.len - 1] + 1);
    for (all, 0..) |*nominal, k| nominal.* = .{ .pass = undefined, .base = if (k > 0) &all[0] else null, .kept = .{ .gpa = gpa } };
    for (of, groups) |own, group| all[own].pass = group[0];
    return .{ all, of };
}

// ---- private ----

fn isSameStep(one: Pass, other: Pass) bool {
    if (one.overrides.len != other.overrides.len) return false;
    return for (one.overrides, other.overrides) |a, b| {
        if (!std.meta.eql(a, b)) break false;
    } else true;
}
