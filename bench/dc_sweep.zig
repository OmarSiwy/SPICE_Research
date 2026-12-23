//! Case: a DC sweep. The small ring's operating point at 64 supply values
//! from 1.2 V to 2.0 V as one sweep query: its points are the lanes of one
//! operating-point batch, each from zero on the continuation ladder.
//! Cites: build brief 2.5 (win table, pre-layout sweeps), 4.11;
//! circuit-sim-by-hand `analyses/02-dc-sweep-and-transfer-function.md`
//! section 5 (the points of a sweep solved at once as a batch).
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const dc.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const dc = @import("analyses").Module(.dc);

/// The name `bench -- <name>` selects.
pub const name = "dc_sweep";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Pre-layout sweeps";

/// The ring's stage count and the sweep's point count.
pub const Size = struct { stages: u32, points: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 25, .points = 64 };

/// Its query is one sweep.
pub const analysis = .dc;

/// The region the research says binds.
pub const expected_binding: probe.Region = .evaluate;
/// What that expectation rests on.
pub const evidence = "brief 2.5 (pre-layout sweeps: incumbent lanes on the host) and 2.2 (evaluation is 77-88% " ++
    "of ngspice's time on pre-layout circuits); a sweep's points are one lane batch of operating " ++
    "points, the stages of prelayout_sweep in one query. Argued, not measured";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// The supply from 1.2 V to 2.0 V in `at.points` steps, one sweep.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const dc.Params {
    std.debug.assert(at.points >= 2);
    const step = 0.8 / @as(f64, @floatFromInt(at.points - 1));
    return arena.dupe(dc.Params, &.{.{ .swept = .{ .source = .from(circuits.ring_supply) }, .start = 1.2, .stop = 2.0, .step = step }});
}
