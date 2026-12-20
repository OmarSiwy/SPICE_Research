//! Known-gap check of the production models: the PSP103 circuits whose
//! operating point ngspice reaches only through dynamic gmin stepping. The
//! check is the test that will hold once the continuation ladder lands:
//! each circuit against ngspice through OSDI, within the fixture's
//! tolerance; while the ladder is missing it fails with `error.LaneFailed`.
//! Cites: `../fixtures/models/generate.py`; ngspice `cktop.c` (dynamic gmin
//! stepping, which its log reports on both decks).
//!
//! Contents:
//! - `pub fn productionColdStart(gpa: Allocator) anyerror!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const circuits = @import("../fixtures/models/circuits.zig");

/// Oracle: ngspice 45.2 loading psp103.va through OSDI, per circuit of
/// `circuits.gaps`, within the fixture's tolerance.
pub fn productionColdStart(gpa: Allocator) anyerror!void {
    var pool: exec.Pool = try .init(gpa, std.testing.io, 1);
    defer pool.deinit(gpa);
    for (circuits.gaps) |name| try circuits.expectOperatingPoint(gpa, &pool, circuits.exampleNamed(name, "osdi"));
}
