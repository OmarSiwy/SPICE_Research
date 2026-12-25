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
    const cards = try deck.measures(arena.allocator(), &notes);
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
        for (told.results) |result| {
            if (is_measured) {
                const values = try arena.allocator().alloc(f64, cards.len);
                for ([_][]const u8{ "Transient", "AC", "DC" }, [_]@FieldType(core.Measure, "analysis"){ .tran, .ac, .dc }) |plot, analysis| {
                    if (!std.mem.startsWith(u8, result.plotname, plot)) continue;
                    output.measureValues(cards, analysis, result, values);
                    for (cards, values) |card, value| if (card.analysis == analysis and std.mem.eql(u8, card.name, name)) try found.append(arena.allocator(), value);
                }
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
