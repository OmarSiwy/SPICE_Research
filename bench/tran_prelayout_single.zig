//! Case: the pre-layout single circuit in time. A ring of 333
//! resistor-load inverters (999 device instances, 335 unknowns: near the
//! round-4 oracle's 1k-transistor pre-layout size in instances) from the
//! kicked state (every output at a logic level but one) on ngspice's step
//! control, over a window in which the edge passes about 100 stages; at
//! this core's hand-written models. The 25-stage ring is too small to
//! time in transient: its step's work is near the probe's own clock reads.
//! Cites: build brief 2.2 (round-4 oracle split), 2.5 (win table,
//! pre-layout single), 4.11.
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
pub const name = "tran_prelayout_single";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Pre-layout, single circuit";

/// The ring's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 333 };

/// Its queries are transients.
pub const analysis = .tran;

/// The region the research says binds.
pub const expected_binding: probe.Region = .evaluate;
/// What that expectation rests on.
pub const evidence = "brief 2.2 (round-4 oracle: ngspice 45.2, KLU, one BSIM4 card): device evaluation is " ++
    "83-88% of the pre-layout transient at 1k transistors and 77-81% at 10k; brief 4.11: " ++
    "pre-layout single, evaluate";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The window, in seconds.
pub const end: f64 = 20e-9;
/// ngspice's print step, in seconds; it is also the longest step.
pub const print_step: f64 = 10e-12;

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// One transient from the kicked ring.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params {
    const start = try circuits.kicked(arena, .{ .stages = at.stages }, circuits.supply_volts);
    return arena.dupe(tran.Params, &.{.{ .end = end, .print_step = print_step, .start = .{ .initial = start } }});
}
