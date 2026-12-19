//! Case: periodic steady state. An 11-stage ring on an ideal supply, an
//! autonomous oscillator. Known gap: the case needs shooting or harmonic
//! balance; it runs the operating point a shooting run starts from.
//! Cites: build brief 2.5 (win table, periodic and RF), 4.11;
//! circuit-sim-by-hand `complexity/01-cpu-and-gpu-complexity.md` 1.4.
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
pub const name = "periodic_steady_state";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Periodic and RF";

/// The ring's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 11 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .solve;
/// What that expectation rests on.
pub const evidence = "circuit-sim-by-hand complexity/01 section 1.4 (A08): matrix-free shooting costs, per " ++
    "Krylov iteration, a period of triangular solves over the stored factors; round-3 " ++
    "timescales report 3.2: 4 shooting-Newton iterations and 4-11 GMRES iterations per " ++
    "solve. Argued from counts, not timed";

/// The piece the case waits for.
pub const status: registry.case.Status = .{ .gap = "periodic steady state: shooting and harmonic balance (src/solver/steady/) on the transient loop" };

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// The operating point a shooting run starts from.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
