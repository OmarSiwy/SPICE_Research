//! A netlist in, a circuit of the core and the session its analysis cards
//! ask for out: a front end like any other. It uses the core's public
//! modules alone, nothing of the core knows it, and it has done its work
//! before the first iteration, so a circuit read here runs as one built by
//! hand does. Another front end takes its place by building a `Circuit` and
//! a `run.Session` its own way (docs/EXTENDING.md, "A front end").
//! The language is ngspice's as ESpice reads it. What the engine cannot run
//! is refused with its file and line, never left out in silence.
//!
//! In stages, each a file: the text to words and cards by bit masks
//! (`index`), the dot cards to a structure (`walk`), a body's elements to
//! columns (`template`), bodies and parameters to values (`elaborate`), the
//! devices' cards on the pool (`cards`), everything into the core's builder
//! (`place`), the analysis cards to a session (`session`).
//! Cites: docs/FRONTEND.md; ESpice `docs/using/reference.md`, `dialects.md`.
//!
//! Contents:
//! - `pub const Notes`, `pub const Note`, `pub const Code`: what is said to the user.
//! - `pub const Error`
//! - `pub const Deck = struct`: a netlist read.
//!     - `pub fn deinit(deck: *Deck) void`
//!     - `pub fn title(deck: *const Deck) []const u8`
//!     - `pub fn build(deck: *Deck, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine) Error!Job`
//! - `pub const Job = struct`: a circuit to run and what to ask of it.
//!     - `pub fn deinit(job: *Job) void`
//!     - `pub fn rename(job: *const Job, arena: Allocator, results: []core.Result) Allocator.Error!void`
//!     - `pub fn write(job: *const Job, gpa: Allocator, io: std.Io, results: []const core.Result, destination: output.Selection) output.Session.Error!void`
//! - `pub fn read(gpa: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, path: []const u8) (Error || Files.Error)!Deck`
//! - `pub fn readText(gpa: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, path: []const u8, text: []const u8) Error!Deck`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const plan = @import("plan");
const output = @import("output");
const run = @import("run");
const elaborate = @import("elaborate.zig");
const expression = @import("expression.zig");
const outlines = @import("outline.zig");
const place = @import("place.zig");
const session = @import("session.zig");
const walk = @import("walk.zig").walk;
const Files = @import("files.zig").Files;
const Template = @import("template.zig").Template;

pub const Notes = @import("notes.zig").Notes;
pub const Note = @import("notes.zig").Note;
pub const Code = @import("notes.zig").Code;

/// `Refused`, and the notes say why; or no memory.
pub const Error = Notes.Error;

/// A netlist read: its text, its words and its structure. Building it reads
/// what the analyses use of it.
pub const Deck = struct {
    /// Of `gpa`; every table and text of the deck lives here.
    arena: std.heap.ArenaAllocator,
    outline: *outlines.Outline,
    /// Per body its elements, once it was called.
    templates: []?*const Template,

    /// Frees the deck. A job built from it lives on.
    pub fn deinit(deck: *Deck) void {
        deck.arena.deinit();
        deck.* = undefined;
    }

    /// The first line of the netlist.
    pub fn title(deck: *const Deck) []const u8 {
        return deck.outline.title;
    }

    /// The circuit of the deck and the session of its analysis cards. The
    /// caller owns the job, which `gpa` holds, and must `deinit` it; `gpa` is
    /// asked by every worker of `pool` at once. The job borrows `machine`.
    pub fn build(deck: *Deck, gpa: Allocator, pool: *exec.Pool, notes: *Notes, machine: *const plan.machine.Machine) Error!Job {
        // What only the way there needs goes when it is over.
        var way: std.heap.ArenaAllocator = .init(gpa);
        defer way.deinit();
        var kept: std.heap.ArenaAllocator = .init(gpa);
        errdefer kept.deinit();
        var frame: expression.Frame = try .init(way.allocator(), deck.outline, 0, null, .unread);
        const evaluator: expression.Evaluator = .{ .outline = deck.outline, .notes = notes, .arena = way.allocator(), .frame = &frame };
        var elaborator: elaborate.Elaborator = .{
            .arena = way.allocator(),
            .kept = kept.allocator(),
            .deck = deck.arena.allocator(),
            .gpa = gpa,
            .pool = pool,
            .outline = deck.outline,
            .templates = deck.templates,
            .evaluator = evaluator,
            .settings = .{},
            .cards = .{ .arena = way.allocator() },
        };
        const asked = try session.options(&elaborator.evaluator);
        elaborator.settings = asked.settings;
        elaborator.evaluator.temperature = asked.settings.temperature;
        try elaborator.run();
        defer elaborator.cards.release(gpa);
        try elaborator.cards.prepare(gpa, pool, &elaborator.evaluator);

        const built = try kept.allocator().create(place.Built);
        built.* = try place.build(gpa, &elaborator);
        errdefer built.circuit.deinit();
        elaborator.evaluator.arena = kept.allocator();
        var asks = try session.session(&elaborator.evaluator, &asked, built, machine);
        asks.title = try kept.allocator().dupe(u8, asks.title);
        return .{ .arena = kept, .built = built, .session = asks };
    }
};

/// A circuit and the session that asks what its deck asks, for `advise.ask`
/// and `run.run`.
pub const Job = struct {
    arena: std.heap.ArenaAllocator,
    built: *place.Built,
    /// Its options, pins and destination are the caller's to change.
    session: run.Session,

    /// Frees the circuit and the session's tables. No report outlives it that borrows them.
    pub fn deinit(job: *Job) void {
        job.built.circuit.deinit();
        job.arena.deinit();
        job.* = undefined;
    }

    /// Gives the currents in `results` the names the deck gives their
    /// sources and coils: `i(v0)`, the core's, becomes `i(vdd)`. The new
    /// lists live in `arena`.
    pub fn rename(job: *const Job, arena: Allocator, results: []core.Result) Allocator.Error!void {
        const circuit = &job.built.circuit;
        // The coils are the last batch, as `place` opened it.
        const batches = circuit.batches.len;
        for (results) |*result| {
            const columns = try arena.dupe([]const u8, result.varnames);
            for (columns) |*column| {
                if (std.mem.cutPrefix(u8, column.*, "i(v")) |rest| {
                    const row = std.fmt.parseInt(u32, std.mem.cutSuffix(u8, rest, ")") orelse continue, 10) catch continue;
                    if (row < job.built.sources.len) column.* = try arena.print("i({s})", .{job.built.sources[row].name});
                } else if (std.mem.cutPrefix(u8, column.*, "i(batch")) |rest| {
                    var parts = std.mem.splitScalar(u8, rest, '.');
                    const batch = std.fmt.parseInt(u32, parts.first(), 10) catch continue;
                    const row = std.fmt.parseInt(u32, parts.next() orelse continue, 10) catch continue;
                    if (batch + 1 == batches and row < job.built.coils.len) column.* = try arena.print("i({s})", .{job.built.coils[row].name});
                }
            }
            result.varnames = columns;
        }
    }

    /// Writes `results`, renamed, under the deck's title, as `run.run` writes
    /// those of a session that names a destination, which knows no names but
    /// the core's.
    pub fn write(job: *const Job, gpa: Allocator, io: std.Io, results: []const core.Result, destination: output.Selection) output.Session.Error!void {
        var writer: output.Session = try .init(gpa, destination);
        defer writer.deinit();
        for (results) |result| try writer.publish(io, .{ .title = job.session.title, .result = result });
        try writer.finish(io);
    }
};

/// Reads the netlist at `path` and every file it includes, on `pool`. The
/// caller owns the deck and must `deinit` it. Errors: `Refused`, the notes
/// say why; the system's where `path` itself cannot be read.
pub fn read(gpa: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, path: []const u8) (Error || Files.Error)!Deck {
    var deck = try begun(gpa);
    errdefer deck.arena.deinit();
    const main = try deck.outline.files.open(deck.arena.allocator(), io, pool, path);
    try finish(&deck, io, pool, notes, main);
    return deck;
}

/// The same for a netlist in memory, known as `path`, from whose folder it
/// includes files. `text` is copied.
pub fn readText(gpa: Allocator, io: std.Io, pool: *exec.Pool, notes: *Notes, path: []const u8, text: []const u8) Error!Deck {
    var deck = try begun(gpa);
    errdefer deck.arena.deinit();
    const main = try deck.outline.files.add(deck.arena.allocator(), pool, path, text);
    try finish(&deck, io, pool, notes, main);
    return deck;
}

// ---- private ----

/// A deck of no file.
fn begun(gpa: Allocator) Allocator.Error!Deck {
    var deck: Deck = .{ .arena = .init(gpa), .outline = undefined, .templates = &.{} };
    errdefer deck.arena.deinit();
    deck.outline = try deck.arena.allocator().create(outlines.Outline);
    deck.outline.* = .{};
    return deck;
}

/// Walks file `main` of `deck` and makes room for what is read of each body.
fn finish(deck: *Deck, io: std.Io, pool: *exec.Pool, notes: *Notes, main: u32) Error!void {
    try walk(deck.outline, deck.arena.allocator(), io, pool, notes, main);
    deck.templates = try deck.arena.allocator().alloc(?*const Template, deck.outline.scopes.items.len);
    @memset(deck.templates, null);
}

// ---- tests ----

test {
    _ = @import("index.zig");
    _ = @import("number.zig");
    _ = @import("names.zig");
    _ = @import("cursor.zig");
    _ = @import("files.zig");
    _ = @import("expression.zig");
    _ = @import("walk.zig");
    _ = @import("template.zig");
    _ = @import("source.zig");
    _ = @import("models.zig");
}
