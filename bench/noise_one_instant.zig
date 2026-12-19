//! Case: noise at one instant. An 11-stage ring, whose crossing jitter is
//! noise sampled at one instant of a transient. Known gap: the case needs
//! A6 adjoint sampled noise; it runs the operating point the transient
//! starts from.
//! Cites: build brief 2.5 (win table, noise at one instant; register item
//! 3), 4.11.
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const op = @import("analyses").Module(.op);

/// The name `-Dcase` selects.
pub const name = "noise_one_instant";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Noise at one instant";

/// The ring's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 11 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .solve;
/// What that expectation rests on.
pub const evidence = "brief 2.5 (register item 3): A6 adjoint sampled noise; RESEARCH-challengers-v2 A6 and " ++
    "circuit-sim-by-hand complexity/01 section 1.4 (A05, transient adjoint): one forward " ++
    "run, then one backward sweep of transposed solves, O(T_s z_LU)";

/// The piece the case waits for.
pub const status: registry.case.Status = .{ .gap = "A6 adjoint sampled noise: the transient loop, a trajectory store and transposed solves" };

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// The operating point the transient starts from.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
