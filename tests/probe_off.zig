//! Suite: the probe compiled out. The same spine code as `probe_counts.zig`
//! in; no bytes, no allocation and no record out.
//! Cites: build brief 4.11 ("Built with the probe off, every call site
//! compiles to nothing"); the assembly half of the proof is the
//! `gen_probe_off` pair in `tests/codegen.zig`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const probe = @import("probe");

comptime {
    std.debug.assert(!probe.enabled);
    std.debug.assert(@sizeOf(probe.Scope) == 0);
    std.debug.assert(@sizeOf(probe.Ledger) == 0);
}

test "with the probe off a spine allocates nothing and records nothing" {
    // Oracle: std.testing.failing_allocator, which fails any allocation, and the zero
    // totals of a ledger that holds no bytes.
    var ledger: probe.Ledger = try .init(testing.failing_allocator, 4, 9);
    defer ledger.deinit(testing.failing_allocator);
    const scope = probe.begin(testing.io, &ledger);
    probe.end(scope, testing.io, &ledger, 3, .from(8), .evaluate, 1000);
    try testing.expectEqual(probe.Totals{}, ledger.totals(.from(8), .evaluate));
}
