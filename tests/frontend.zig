//! Suite: the netlist reader. WIP.
const std = @import("std");
const testing = std.testing;
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");

const machine: plan.machine.Machine = .{ .host = .{ .name = "fixture" } };

test "a divider runs from its netlist" {
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var notes: frontend.Notes = .init(gpa);
    defer notes.deinit();
    errdefer for (notes.rows.items) |note| std.debug.print("{s}:{d}: {s}\n", .{ note.path, note.line, note.text });
    var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "divider.sp",
        \\divider
        \\.param r=1k
        \\.subckt half in out k=1
        \\r1 in out {r*k}
        \\r2 out 0 {r}
        \\.ends
        \\Vin in 0 dc 2
        \\x1 in mid half
        \\x2 in low half k=3
        \\l1 mid tail 1n
        \\r9 tail 0 1meg
        \\.op
        \\.end
    );
    defer deck.deinit();
    var job = try deck.build(gpa, &pool, &notes, &machine);
    defer job.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, job.session);
    try job.rename(arena.allocator(), report.results);
    for (report.results[0].varnames, report.results[0].data) |name, value| std.debug.print("{s} {d}\n", .{ name, value });
}
