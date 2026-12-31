#!/usr/bin/env python3
"""Puts time stamps into a copy of the core's source, for setup.sh: python3 stamp.py <root of the copy>. Never on a worktree."""
import os, sys

root = sys.argv[1]
STAMPS = '''const stamps = struct {
    extern var split_ticks: [16]u64;
    inline fn tick() u64 {
        var low: u32 = undefined;
        var high: u32 = undefined;
        asm volatile ("rdtsc"
            : [low] "={eax}" (low),
              [high] "={edx}" (high),
        );
        return @as(u64, high) << 32 | low;
    }
    inline fn since(slot: usize, last: *u64) void {
        const now = tick();
        split_ticks[slot] += now - last.*;
        last.* = now;
    }
};
'''
STD = 'const std = @import("std");\n'


def edit(path, *pairs, own=STAMPS):
    path = os.path.join(root, path)
    text = open(path).read()
    text = text.replace(STD, STD + own, 1)
    for anchor, after, *before in pairs:            # `after` goes behind the anchor, `before` in front of it
        assert text.count(anchor) == 1, (path, anchor, text.count(anchor))
        text = text.replace(anchor, (before[0] if before else "") + anchor + after)
    open(path, "w").write(text)


since = lambda k, indent=8: " " * indent + f"stamps.since({k}, &last);\n"
edit("src/base/core/pattern.zig", own="/// Ticks of the symbolic step's parts (research/campaign/last/stamp.py).\npub export var split_ticks: [16]u64 = @splat(0);\n")
edit("src/session/run/topology.zig",
     ("        var layout: assembly.Layout = try .init(gpa, session.circuit);\n", since(0), "        var last = stamps.tick();\n        defer stamps.since(9, &last);\n"),
     ("        errdefer system.deinit();\n", since(1)),
     ("        const pattern = factoredOf(&system);\n", since(2)),
     ("        errdefer sparse.deinit(gpa);\n", since(3)),
     ("        errdefer if (dissected) |*made| made.deinit(gpa);\n", since(4)),
     ("        try topology.hold(gpa, session);\n", since(8), "        var last = stamps.tick();\n"))
edit("src/session/run/root.zig",
     ("        if (topology.held) |*held| held.entries = admission.heldEntries(", "", "        var last = stamps.tick();\n        defer stamps.since(15, &last);\n"))
edit("src/solver/linear/sparse_lu/symbolic.zig",
     ("    try transversal.match(gpa, column_starts, rows, row_of_column);\n", since(5, 4), "    var last = stamps.tick();\n"),
     ("    // The same fill, with each subtree", "", since(6, 4) + "    defer stamps.since(7, &last);\n"))
path = "src/device/technique/charge_flux_mna.zig"
edit(path,
     ("    var g_list = try contributed.of(gpa, circuit, layout, .g);\n", "", "    var last = stamps.tick();\n"),
     ("    const g_count = g_list.rows.len;\n", since(10, 4)),
     ("    defer gpa.free(both.slots);\n", since(11, 4)),
     ("    const jacobian = try jacobianPull(", "", since(12, 4)),
     ("    var f_list = try contributed.of(gpa, circuit, layout, .f);\n", "", since(13, 4)),
     ("    const charge_pulls = try rowPulls(memory, gpa, n, q_list);\n", since(14, 4)))
edit("research/vs-ngspice/driver.zig",
     ("        const report = try run.run(gpa, runs_arena.allocator(), io, &pool, &ledger, session);\n",
      '        std.debug.print("split {d} {any}\\n", .{ stamps.tick() - ticks, stamps.split_ticks });\n',
      "        stamps.split_ticks = @splat(0);\n        const ticks = stamps.tick();\n"))
