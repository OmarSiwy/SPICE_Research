//! Known-gap check of the production models: the BSIM4 inverter whose
//! cards switch on the drain-source and body resistance modes. Its
//! unknowns are ngspice's through OSDI (17), and the core's residual at
//! ngspice's solution vanishes at every internal row, but no rung of the
//! continuation ladder reaches it. The check is the test that holds once
//! it does: the circuit against ngspice, both oracles; while it does not,
//! it fails with `error.LaneFailed`.
//! Cites: `../fixtures/models/generate.py` (`bsim4_inverter_modes`).
//!
//! Contents:
//! - `pub fn resistanceModes(gpa: Allocator) anyerror!void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const circuits = @import("../fixtures/models/circuits.zig");

/// Oracle: ngspice 45.2, through OSDI and with its own BSIM4, per circuit
/// of `circuits.gaps`, within the fixture's tolerance.
pub fn resistanceModes(gpa: Allocator) anyerror!void {
    var pool: exec.Pool = try .init(gpa, std.testing.io, 1);
    defer pool.deinit(gpa);
    for (circuits.gaps) |name| {
        for ([_][]const u8{ "osdi", "builtin" }) |oracle| try circuits.expectOperatingPoint(gpa, &pool, circuits.exampleNamed(name, oracle));
    }
}
