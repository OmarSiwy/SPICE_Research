//! Case: widely separated time scales. A 101-stage ring fed through a slow
//! RC: the ring switches in about 0.2 ns while its rail droops with a time
//! constant of 1 ms. A transient from the kicked state (every output at a
//! logic level but one, the rail charged to the supply) over `end`: the
//! ring's edges set every step, the envelope moves by a part in 1e5. (It
//! had 11 stages while it ran only the operating point; in transient a
//! step's work on 14 unknowns is near the probe's own clock reads.)
//! Cites: build brief 2.5 (win table, widely separated time scales), 4.11.
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub const end`, `pub const print_step`: the window and ngspice's print step.
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const tran = @import("analyses").Module(.tran);

/// The name `bench -- <name>` selects.
pub const name = "two_time_scales";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Widely separated time scales";

/// The ring's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 101 };

/// Its queries are transients.
pub const analysis = .tran;

/// The region the research says binds.
pub const expected_binding: probe.Region = .step_control;
/// What that expectation rests on.
pub const evidence = "brief 4.11: an oscillator with a slow envelope, step control; brief 2.2: step " ++
    "bookkeeping is 16-20% of a transient outside the Newton phases (ESpice " ++
    "perf_research README)";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The window, in seconds: about half a period of the ring.
pub const end: f64 = 20e-9;
/// ngspice's print step, in seconds; it is also the longest step.
pub const print_step: f64 = 10e-12;

/// The ring on the slow supply.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages, .supply = .slow_rc });
}

/// One transient from the kicked ring with its rail charged.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params {
    const start = try circuits.kicked(arena, .{ .stages = at.stages, .supply = .slow_rc }, circuits.supply_volts);
    return arena.dupe(tran.Params, &.{.{ .end = end, .print_step = print_step, .start = .{ .initial = start } }});
}
