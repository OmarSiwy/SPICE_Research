//! Case: widely separated time scales. An 11-stage ring fed through a slow
//! RC: the ring switches in about 0.2 ns while its supply settles over
//! 1 ms. Known gap: the case needs a transient with step control; it runs
//! the operating point that transient starts from.
//! Cites: build brief 2.5 (win table, widely separated time scales), 4.11.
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
pub const name = "two_time_scales";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Widely separated time scales";

/// The ring's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 11 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .step_control;
/// What that expectation rests on.
pub const evidence = "brief 4.11: an oscillator with a slow envelope, step control; brief 2.2: step " ++
    "bookkeeping is 16-20% of a transient outside the Newton phases (ESpice " ++
    "perf_research README)";

/// The piece the case waits for.
pub const status: registry.case.Status = .{ .gap = "the transient loop with error-based step control (src/solver/integrate/)" };

/// The ring on the slow supply.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages, .supply = .slow_rc });
}

/// The operating point the transient starts from.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
