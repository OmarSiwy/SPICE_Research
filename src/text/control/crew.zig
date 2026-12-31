//! The workers of a deck's runs that go side by side: the deck in; per worker a view of it, a memory that stays warm and its threads, out.
//! A search calls for them two or three times a generation, and to make them anew each time took a third of its time on sixteen threads.
//! Cites: docs/DECISIONS.md NL27 and KR18.
//!
//! Contents:
//! - `pub const Worker = struct`: what one keeps from run to run.
//! - `pub const Crew = struct`: the workers.
//!     - `pub fn deinit(crew: *Crew) void`
//!     - `pub fn first(crew: *Crew, deck: *const Deck, io: std.Io, count: u32, threads: u32) Allocator.Error![]const *Worker`

const std = @import("std");
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const run = @import("run");
const Deck = @import("../root.zig").Deck;
const Template = @import("../reader/template.zig").Template;

/// What a worker keeps from group to group. The deck is a view of the one all read, with a list of bodies of its own.
pub const Worker = struct { deck: Deck, memory: run.Memory, pool: exec.Pool, scratch: std.heap.ArenaAllocator };

/// The workers of runs that go side by side, each made when it is first wanted. It stays where it is, and the deck outlives it.
pub const Crew = struct {
    system: Allocator,
    workers: std.ArrayList(*Worker) = .empty,

    /// Frees them; none may be running.
    pub fn deinit(crew: *Crew) void {
        for (crew.workers.items) |worker| {
            worker.scratch.deinit();
            worker.memory.deinit();
            worker.pool.deinit(crew.system);
            worker.deck.deinit();
            crew.system.destroy(worker);
        }
        crew.workers.deinit(crew.system);
    }

    /// The first `count` workers for `deck`, each with `threads` threads.
    pub fn first(crew: *Crew, deck: *const Deck, io: std.Io, count: u32, threads: u32) Allocator.Error![]const *Worker {
        const system = crew.system;
        while (crew.workers.items.len < count) {
            try crew.workers.ensureUnusedCapacity(system, 1);
            const worker = try system.create(Worker);
            errdefer system.destroy(worker);
            var own: std.heap.ArenaAllocator = .init(system);
            errdefer own.deinit();
            const templates = try own.allocator().create(std.ArrayList(?*const Template));
            templates.* = try deck.templates.clone(own.allocator());
            // Bodies with conditions are read as calls want them, and each worker adds its own.
            const outline = try deck.outline.copied(own.allocator());
            const pool = exec.Pool.init(system, io, threads) catch return error.OutOfMemory;
            worker.* = .{ .deck = .{ .arena = own, .outline = outline, .templates = templates, .io = io, .shown_from = deck.shown_from }, .memory = .init(system, io), .pool = pool, .scratch = .init(system) };
            crew.workers.appendAssumeCapacity(worker);
        }
        for (crew.workers.items[0..count]) |worker| if (worker.pool.workerCount() != threads) {
            const pool = exec.Pool.init(system, io, threads) catch return error.OutOfMemory;
            worker.pool.deinit(system);
            worker.pool = pool;
        };
        return crew.workers.items[0..count];
    }
};
