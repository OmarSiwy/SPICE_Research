//! Suite: the guide to the netlist language (docs/frontend/). Every deck on
//! its pages (a fenced block marked `spice`) is read and run, and every
//! number the page prints after it is what the run gives, so that a page
//! cannot teach what no longer works.
//!
//! Contents:
//! - `Unpinned.prepare(_: Unpinned, _: *run.Session) void`: leaves every choice to the planner.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const documents = @import("documents");
const device = @import("device");
const exec = @import("exec");
const frontend = @import("frontend");
const output = @import("output");
const plan = @import("plan");
const run = @import("run");

const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };

/// Pins nothing.
const Unpinned = struct {
    pub fn prepare(_: Unpinned, _: *run.Session) void {}
};

/// A deck of a page and the block of text that follows it, empty where none does before the next deck.
const Example = struct { deck: []const u8, prints: []const u8 };

/// Goes through the examples of one page.
const Examples = struct {
    page: []const u8,

    fn next(examples: *Examples) ?Example {
        const opens = "```spice\n";
        const start = std.mem.find(u8, examples.page, opens) orelse return null;
        const deck = examples.page[start + opens.len ..];
        const end = std.mem.find(u8, deck, "```").?;
        const rest = deck[end + 3 ..];
        const until = std.mem.find(u8, rest, opens) orelse rest.len;
        const after = "```text\n";
        const prints = if (std.mem.find(u8, rest[0..until], after)) |at| text: {
            const block = rest[at + after.len ..];
            break :text block[0..std.mem.find(u8, block, "```").?];
        } else "";
        examples.page = rest;
        return .{ .deck = deck[0..end], .prints = prints };
    }
};

// ---- private ----

/// Whether one of `values` is what the page prints: it prints seven digits or fewer.
fn isAmong(values: []const f64, printed: f64) bool {
    for (values) |value| {
        if (value == printed or std.math.approxEqRel(f64, value, printed, 2e-4)) return true;
    }
    return false;
}

/// Runs `example` and compares each number it prints; returns how many there were.
fn check(gpa: Allocator, example: Example) !u32 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{d}: {t}: {s}\n", .{ note.line, note.code, note.text });
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "guide.sp", example.deck);
    defer deck.deinit();
    const cards = try deck.measures(arena.allocator(), &notes, .{});
    var memory: run.Memory = .init(gpa, testing.io);
    defer memory.deinit();
    const told = try deck.simulate(&memory, arena.allocator(), testing.io, &pool, &notes, &machine, Unpinned{});
    try testing.expectEqual(@as(usize, 0), notes.rows.items.len);
    for (told.statuses) |status| try testing.expectEqual(.complete, status);

    var compared: u32 = 0;
    var lines = std.mem.tokenizeScalar(u8, example.prints, '\n');
    while (lines.next()) |line| {
        var words = std.mem.tokenizeAny(u8, line, " =");
        const name = words.next() orelse continue;
        const printed = std.fmt.parseFloat(f64, words.next() orelse continue) catch continue;
        errdefer std.debug.print("the page: {s}\n", .{line});
        const is_measured = std.mem.findScalar(u8, line, '=') != null;
        var found: std.ArrayList(f64) = .empty;
        for (told.fits) |fit| for (fit.card.parameters, fit.at) |parameter, value| {
            if (std.mem.eql(u8, parameter.spelled, name)) try found.append(arena.allocator(), value);
        };
        for (told.causes) |of| if (of.spread) |spread| {
            if (std.mem.eql(u8, name, "mean")) try found.append(arena.allocator(), spread.mean);
            if (std.mem.eql(u8, name, "sigma")) try found.append(arena.allocator(), spread.sigma);
        };
        for (told.results) |result| {
            if (is_measured) {
                const values = try arena.allocator().alloc(f64, cards.len);
                for ([_][]const u8{ "Transient", "AC", "DC", "Noise" }, [_]@FieldType(core.Measure, "analysis"){ .tran, .ac, .dc, .noise }) |plot, analysis| {
                    if (!std.mem.startsWith(u8, result.plotname, plot)) continue;
                    output.measureValues(cards, analysis, result, values);
                    for (cards, values) |card, value| if (card.analysis == analysis and std.mem.eql(u8, card.name, name)) try found.append(arena.allocator(), value);
                }
            } else if (std.mem.startsWith(u8, result.plotname, frontend.Answers.scatter_plot)) {
                // Its first number on the page is the mean.
                for (result.varnames[1..], 1..) |column, at| if (std.mem.eql(u8, column, name)) try found.append(arena.allocator(), frontend.Spread.of(result, at).mean);
            } else if (result.npoints == 1) for (result.varnames, 0..) |column, at| {
                if (std.mem.eql(u8, column, name)) try found.append(arena.allocator(), result.data[if (result.is_complex) 2 * at else at]);
            };
        }
        try testing.expect(found.items.len > 0);
        try testing.expect(isAmong(found.items, printed));
        compared += 1;
    }
    return compared;
}

/// Whether `line` is a card about printing, which this reader leaves out by design, or an end, whose name says nothing.
fn isPrinting(line: []const u8) bool {
    for ([_][]const u8{ ".print", ".plot", ".probe", ".end" }) |card| {
        if (std.ascii.startsWithIgnoreCase(line, card)) return true;
    }
    return false;
}

/// Whether reading `text` as far as its circuit and its measurements said anything; `runs`: and running it.
fn isTold(gpa: Allocator, pool: *exec.Pool, text: []const u8, runs: bool) !bool {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    readAll(gpa, arena.allocator(), pool, &notes, text, runs) catch |err| switch (err) {
        error.Refused => return true,
        else => return err,
    };
    return notes.rows.items.len > 0;
}

fn readAll(gpa: Allocator, arena: Allocator, pool: *exec.Pool, notes: *frontend.Notes, text: []const u8, runs: bool) !void {
    var deck = try frontend.readText(gpa, testing.io, pool, notes, "guide.sp", text);
    defer deck.deinit();
    if (runs) {
        var memory: run.Memory = .init(gpa, testing.io);
        defer memory.deinit();
        _ = try deck.simulate(&memory, arena, testing.io, pool, notes, &machine, Unpinned{});
        return;
    }
    const passes = try deck.passes(arena, notes);
    var job = try deck.build(gpa, pool, notes, &machine, passes[0]);
    defer job.deinit();
    _ = try deck.measures(arena, notes, .{});
}

// ---- tests ----

test "every deck of the guide runs, and prints what its page says" {
    // Oracle: the pages, whose numbers come from closed forms where one is named beside
    // them, and were compared with ngspice 47's when they were written.
    var decks: u32 = 0;
    var numbers: u32 = 0;
    var left_out = false;
    for (documents.guide) |page| {
        var examples: Examples = .{ .page = page[1] };
        while (examples.next()) |example| : (decks += 1) {
            // The page says that a plain build leaves out the model of a B.
            if (!@hasField(device.Kind, "bsource") and std.mem.find(u8, example.deck, "\nb") != null) {
                left_out = true;
                continue;
            }
            errdefer std.debug.print("{s}: {s}\n", .{ page[0], example.deck });
            numbers += try check(testing.allocator, example);
        }
    }
    try testing.expect(decks >= 15);
    try testing.expect(numbers >= 60);
    if (left_out) return error.SkipZigTest;
}

test "a word too many is never swallowed, wherever it stands" {
    // Oracle: a word no deck defines, behind every word of every card of the guide's decks: the reader refuses the deck
    // or says something. A value that ended at a brace, and the rest of it gone without a word, was how this began. A
    // lone bracket or sign may be read over, but the reading comes to its end.
    // Thousands of decks: the test allocator would take four fifths of the time.
    const gpa = std.heap.smp_allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var swallowed: u32 = 0;
    var tried: u32 = 0;
    for (documents.guide) |page| {
        var examples: Examples = .{ .page = page[1] };
        while (examples.next()) |example| {
            // A deck that has something to say as it is says nothing of the word.
            if (try isTold(gpa, &pool, example.deck, false)) continue;
            var start = 1 + (std.mem.findScalar(u8, example.deck, '\n') orelse continue);
            while (std.mem.findScalarPos(u8, example.deck, start, '\n')) |end| : (start = end + 1) {
                const line = example.deck[start..end];
                if (line.len == 0 or line[0] == '*' or isPrinting(line)) continue;
                // The deck's `.step` gives it other values, and nobody reads this one.
                if (std.mem.eql(u8, line, ".param rload=1k")) continue;
                // A node too many before a source's own moves its ground to where its value stands, and
                // `v1 zz9 in 0 pulse(..)` is right: a source from zz9 to in that rests at 0.
                var words: u32 = 0;
                for (1..line.len + 1) |at| {
                    if (at < line.len and line[at] != ' ' or line[at - 1] == ' ') continue;
                    words += 1;
                    if (words < 3 and std.mem.findScalar(u8, "vViI", line[0]) != null) continue;
                    for ([_][]const u8{ " zz9", " {zz9}", " {", " )", " =", " '", " ," }, 0..) |junk, kind| {
                        const text = try std.mem.concat(gpa, u8, &.{ example.deck[0 .. start + at], junk, example.deck[start + at ..] });
                        defer gpa.free(text);
                        tried += 1;
                        if (try isTold(gpa, &pool, text, kind < 2 and std.ascii.startsWithIgnoreCase(line, ".save")) or kind > 1) continue;
                        swallowed += 1;
                        std.debug.print("{s}: swallowed: {s}{s}{s}\n", .{ page[0], line[0..at], junk, line[at..] });
                    }
                }
            }
        }
    }
    try testing.expect(tried > 3000);
    try testing.expectEqual(0, swallowed);
}
