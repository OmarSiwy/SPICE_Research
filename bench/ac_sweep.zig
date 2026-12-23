//! Case: an AC sweep. The thin post-layout ring (stages joined by RC
//! wires) linearised at its operating point, its response to a ripple on
//! the supply from 1 MHz to 100 GHz at 20 points per decade: 101 frequency
//! lanes of one complex factor, on the pattern and order of the operating
//! point. Hand-written models: a BSIM4 amplifier replaces the ring once
//! the production models are on the branch (docs/BENCH.md section 13).
//! Cites: build brief 2.5 (win table, pre-layout sweeps: AC lanes lose on a
//! card because the host binds), 4.11; circuit-sim-by-hand
//! `analyses/04-ac-polezero-sparameters.md` section 6 (a whole sweep is N_f
//! complex numeric factors on the DC pattern).
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const ac.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const ac = @import("analyses").Module(.ac);

/// The name `bench -- <name>` selects.
pub const name = "ac_sweep";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Pre-layout sweeps";

/// The ring's stage count, the RC segments of each wire and the points per decade.
pub const Size = struct { stages: u32, segments: u32, per_decade: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 101, .segments = 10, .per_decade = 20 };

/// Its query is one AC sweep.
pub const analysis = .ac;

/// The region the research says binds.
pub const expected_binding: probe.Region = .factor;
/// What that expectation rests on.
pub const evidence = "circuit-sim-by-hand analyses/04 section 6: a sweep costs N_f complex LUs on the DC " ++
    "pattern plus one solve each, and the linearisation is done once; brief 2.5: AC lanes are " ++
    "bound on the host. Argued, not measured";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The ring with RC wires.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages, .segments = at.segments });
}

/// One sweep of the supply's ripple, at the operating point of the ring as built.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const ac.Params {
    return arena.dupe(ac.Params, &.{.{ .source = .from(circuits.ring_supply), .sweep = .{ .scale = .decade, .points = at.per_decade, .start = 1e6, .stop = 1e11 } }});
}
