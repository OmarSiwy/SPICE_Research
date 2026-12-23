//! Case: noise at one instant. An 11-stage ring, whose crossing jitter is
//! noise sampled at one instant of a transient. Known gap: the
//! analysis is built (`tnoise`, docs/DECISIONS.md TN1), but the bench hands a
//! case the parameters of one analysis and this one needs its transient's
//! too; until it does the case runs plain noise at the operating point the transient starts from, the
//! output of stage 0 from 1 MHz to 100 GHz at 10 points per decade: one
//! complex factor and one transposed solve per frequency, the stages A6
//! repeats per step.
//! Cites: build brief 2.5 (win table, noise at one instant; register item
//! 3), 4.11; circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`
//! section 7 (noise costs N_f complex LUs and transposed solves).
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const noise.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const noise = @import("analyses").Module(.noise);

/// The name `bench -- <name>` selects.
pub const name = "noise_one_instant";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Noise at one instant";

/// The ring's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 11 };

/// Its query is plain noise at the operating point, A6's stages at one instant.
pub const analysis = .noise;

/// The region the research says binds.
pub const expected_binding: probe.Region = .solve;
/// What that expectation rests on.
pub const evidence = "brief 2.5 (register item 3): A6 adjoint sampled noise; RESEARCH-challengers-v2 A6 and " ++
    "circuit-sim-by-hand complexity/01 section 1.4 (A05, transient adjoint): one forward " ++
    "run, then one backward sweep of transposed solves, O(T_s z_LU)";

/// The piece the case waits for.
pub const status: registry.case.Status = .{ .gap = "`tnoise` (DECISIONS TN1) needs its transient's parameters beside its own, and the bench hands a case one table; plain noise at the operating point runs in its place" };

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// Noise at the output of stage 0 (node 1: the ideal supply's ring names
/// `vdd` first, then each stage's output), at the operating point the
/// transient starts from.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const noise.Params {
    _ = at;
    return arena.dupe(noise.Params, &.{.{ .output = .from(1), .sweep = .{ .scale = .decade, .points = 10, .start = 1e6, .stop = 1e11 } }});
}
