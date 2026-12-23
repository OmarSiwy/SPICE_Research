//! Case: noise at one instant. An 11-stage ring, whose crossing jitter is
//! noise sampled at one instant of a transient: a transient from the kicked
//! state, then the noise of stage 0's output at its end (`tnoise`), one
//! backward sweep whose every interval is taken whole and in halves.
//! Cites: build brief 2.5 (win table, noise at one instant; register item
//! 3), 4.11; docs/DECISIONS.md TN1.
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn transient(arena: Allocator, at: Size) Allocator.Error!tran.Params`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tnoise.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const circuits = @import("circuits");
const tran = @import("analyses").Module(.tran);
const tnoise = @import("analyses").Module(.tnoise);

/// The name `bench -- <name>` selects.
pub const name = "noise_one_instant";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Noise at one instant";

/// The ring's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 11 };

/// Its query is the noise of a transient at an instant.
pub const analysis = .tnoise;

/// The region the research says binds.
pub const expected_binding: probe.Region = .solve;
/// What that expectation rests on.
pub const evidence = "brief 2.5 (register item 3): A6 adjoint sampled noise; RESEARCH-challengers-v2 A6 and " ++
    "circuit-sim-by-hand complexity/01 section 1.4 (A05, transient adjoint): one forward " ++
    "run, then one backward sweep of transposed solves, O(T_s z_LU)";

/// The run, in seconds: some three edges of the ring.
const end: f64 = 1e-9;

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// The run whose noise is asked for, from the kicked ring.
pub fn transient(arena: Allocator, at: Size) Allocator.Error!tran.Params {
    return .{ .end = end, .print_step = end / 100, .start = .{ .initial = try circuits.kicked(arena, .{ .stages = at.stages }, circuits.supply_volts) } };
}

/// The noise at the output of stage 0 (node 1: the ideal supply's ring names
/// `vdd` first, then each stage's output) as the run ends.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tnoise.Params {
    _ = at;
    return arena.dupe(tnoise.Params, &.{.{ .output = .from(1), .instants = &.{end} }});
}
