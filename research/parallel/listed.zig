//! Whether a run made of the values noted (`src/text/netlist/reached.zig`) is the circuit that its deck read whole gives: decks of
//! a Monte Carlo in; a line a deck, out: how many runs were made of the list and how many had to be read whole, how many of the
//! first have the same bits in every number of the circuit, the largest share by which a number differs, and what a run costs both ways.
//!
//! Usage: `run-listed <runs> <deck>...`
//! The oracle is the elaborator: it reads each run's deck from its text and knows nothing of the list.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const linux = std.os.linux;
const advise = @import("advise");
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");

/// Compares every deck and prints a line for it; fails where a run made of the list is another circuit.
pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var arguments = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    defer arguments.deinit();
    _ = arguments.skip();
    const most = try std.fmt.parseInt(usize, arguments.next() orelse return error.Usage, 10);
    var pool = try exec.Pool.init(gpa, init.io, 1);
    defer pool.deinit(gpa);
    const counter = try counterOpened();
    var bad: usize = 0;
    std.debug.print("{s:<34} {s:>5} {s:>5} {s:>5} {s:>5} {s:>9} {s:>9} {s:>9}\n", .{ "deck", "list", "whole", "same", "apart", "largest", "k by list", "k whole" });
    while (arguments.next()) |path| {
        const told = compare(gpa, init.io, &pool, &advise.borrowed.machine, path, most, counter) catch |err| {
            std.debug.print("{s:<34} {t}\n", .{ std.fs.path.stem(path), err });
            continue;
        };
        bad += told.other;
        std.debug.print("{s:<34} {d:>5} {d:>5} {d:>5} {d:>5} {e:>9.1} {d:>9} {d:>9}\n", .{ std.fs.path.stem(path), told.listed, told.whole, told.same, told.apart, told.largest, told.by_list / @max(told.listed, 1) / 1000, told.by_deck / @max(told.listed + told.whole, 1) / 1000 });
    }
    if (bad > 0) return error.AnotherCircuit;
}

// ---- private ----

/// `apart`: runs whose equal cards are cut otherwise; `other`: those with a number off by more than rounding.
const Told = struct { listed: usize = 0, whole: usize = 0, same: usize = 0, apart: usize = 0, other: usize = 0, largest: f64 = 0, by_list: u64 = 0, by_deck: u64 = 0 };

/// More than so many roundings is another value.
const rounding = 1e-11;

fn compare(gpa: std.mem.Allocator, io: std.Io, pool: *exec.Pool, machine: anytype, path: []const u8, most: usize, counter: linux.fd_t) !Told {
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    var deck = try frontend.read(gpa, io, pool, &notes, path);
    defer deck.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const passes = try deck.passes(arena.allocator(), &notes);
    if (passes[0].draw == null) return error.NoMonteCarlo;
    var still = passes[0];
    still.draw.?.run, still.draw.?.is_still = .{ 0, true };
    var reached: frontend.Reached = .{ .noted = .{ .arena = .init(gpa) } };
    defer reached.noted.arena.deinit();
    var noted = try deck.buildNoting(&reached, gpa, pool, &notes, machine, still);
    defer noted.deinit();
    if (!reached.is_whole) for (reached.noted.entries.items) |entry| switch (entry.into) {
        .nothing, .argument, .card, .model, .element => {}, // an element without a spot is told by no line
        else => {
            const cursor = deck.outline.files.at(entry.place orelse continue);
            const text = cursor.text[0..cursor.end];
            const from = if (std.mem.findScalarLast(u8, text[0..cursor.at], '\n')) |line| line + 1 else 0;
            const to = std.mem.findScalarPos(u8, text, cursor.at, '\n') orelse text.len;
            std.debug.print("  {t}: {s} <<{s}>>\n", .{ entry.into, text[from..@min(cursor.at, from + 60)], text[cursor.at..@min(to, cursor.at + 30)] });
            break;
        },
    };
    var told: Told = .{};
    for (passes[0..@min(most, passes.len)]) |pass| {
        const before = read(counter);
        const made = deck.buildFrom(&reached, &noted, gpa, &notes, machine, pass) catch |err| if (err == error.Refused) null else return err;
        const between = read(counter);
        var whole = deck.build(gpa, pool, &notes, machine, pass) catch |err| {
            // What the deck refuses the list may not run.
            if (made != null) return error.ListRunsWhatTheDeckRefuses;
            return err;
        };
        defer whole.deinit();
        told.by_deck += read(counter) - between;
        var listed = made orelse {
            told.whole += 1;
            continue;
        };
        defer listed.deinit();
        told.by_list += between - before;
        told.listed += 1;
        const one, const other = .{ &listed.built.circuit, &whole.built.circuit };
        if (one.batches.len != other.batches.len or one.parts.len != other.parts.len) {
            told.apart += 1;
            continue;
        }
        var largest: f64 = 0;
        var rooms: [2][core.circuit.held_words_max]f64 = undefined;
        for (one.batches, other.batches) |a, b| {
            if (a.kind != b.kind or a.instance_count != b.instance_count) return error.OtherBatches;
            if (a.parts.len != b.parts.len) return error.OtherBatches;
            largest = @max(largest, apartBy(a.card, b.card), apartBy(a.values, b.values));
            for (a.parts, b.parts) |x, y| largest = @max(largest, apartBy(x.words(&rooms[0]), y.words(&rooms[1])));
        }
        // The circuit's own list of them, by which noise and starts go.
        for (one.parts, other.parts) |x, y| largest = @max(largest, apartBy(x.words(&rooms[0]), y.words(&rooms[1])));
        largest = @max(largest, apartBy(one.resistors.siemens, other.resistors.siemens), apartBy(one.grounded_capacitors.farads, other.grounded_capacitors.farads), apartBy(one.coupling_capacitors.farads, other.coupling_capacitors.farads), apartBy(one.voltage_sources.volts, other.voltage_sources.volts), apartBy(one.voltage_sources.parameters, other.voltage_sources.parameters));
        for (listed.built.signals, whole.built.signals) |a, b| if (a.constant != null) {
            largest = @max(largest, apartBy(&.{a.constant.?}, &.{b.constant.?}));
        };
        told.same += @intFromBool(largest == 0);
        told.other += @intFromBool(largest > rounding);
        told.largest = @max(told.largest, largest);
    }
    return told;
}

/// The largest share by which two lists of numbers differ; two that are no numbers are equal.
fn apartBy(one: []const f64, other: []const f64) f64 {
    if (one.len != other.len) return std.math.inf(f64);
    var largest: f64 = 0;
    for (one, other) |a, b| {
        if (@as(u64, @bitCast(a)) == @as(u64, @bitCast(b)) or a == b or (std.math.isNan(a) and std.math.isNan(b))) continue;
        const share = @abs(a - b) / @max(@abs(a), @abs(b));
        largest = @max(largest, if (std.math.isNan(share)) std.math.inf(f64) else share);
    }
    return largest;
}

/// Counts the instructions of this thread in user mode.
fn counterOpened() !linux.fd_t {
    var attributes: linux.perf_event_attr = .{ .type = .HARDWARE, .config = @backingInt(linux.PERF.COUNT.HW.INSTRUCTIONS), .flags = .{ .exclude_kernel = true, .exclude_hv = true } };
    const opened: isize = @bitCast(linux.perf_event_open(&attributes, 0, -1, -1, 0));
    if (opened < 0) return error.NoCounter;
    return @intCast(opened);
}

fn read(counter: linux.fd_t) u64 {
    var value: u64 = 0;
    std.debug.assert(linux.read(counter, std.mem.asBytes(&value), 8) == 8);
    return value;
}
