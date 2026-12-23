//! Case: periodic steady state. An 11-stage ring on an ideal supply, an
//! autonomous oscillator, solved by shooting (the planner's default for a
//! periodic batch): the period an unknown, the phase pinned where the first
//! stage's output crosses half the supply, after a warm-up of the plain flow
//! from the kicked ring. Each shooting iteration integrates one period with
//! one sensitivity column per unknown on its factors.
//! Cites: build brief 2.5 (win table, periodic and RF), 4.11;
//! circuit-sim-by-hand `analyses/08-shooting-pss-and-oscillators.md` section
//! 3 and `complexity/01-cpu-and-gpu-complexity.md` 1.4.
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub const period_guess`: the ring's period as the transient shows it.
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const pss.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const pss = @import("analyses").Module(.pss);

/// The name `bench -- <name>` selects.
pub const name = "periodic_steady_state";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Periodic and RF";

/// The ring's stage count.
pub const Size = struct { stages: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 11 };

/// Its queries are periodic steady states.
pub const analysis = .pss;

/// The region the research says binds.
pub const expected_binding: probe.Region = .solve;
/// What that expectation rests on.
pub const evidence = "circuit-sim-by-hand complexity/01 section 1.4 (A08): direct shooting carries N_s " ++
    "sensitivity right-hand sides through every step, a period of triangular solves per state, " ++
    "O(T_p N_s z_LU); round-3 timescales report 3.2: 4 shooting-Newton iterations";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The 11-stage ring's period, in seconds, read off its transient (2 x 11
/// stage delays of about 0.2 ns): a guess the shooting refines.
pub const period_guess: f64 = 4.4e-9;

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// One periodic steady state of the kicked ring, its first output's crossing of half the supply at t = 0.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const pss.Params {
    const start = try circuits.kicked(arena, .{ .stages = at.stages }, circuits.supply_volts);
    // The ring's nodes are `vdd`, then each stage's output: the first output is unknown 1.
    return arena.dupe(pss.Params, &.{.{
        .period = period_guess,
        .steps = 200,
        .start = .{ .initial = start },
        .settle = 10,
        .oscillator = .{ .entry = .from(1), .level = circuits.supply_volts / 2 },
    }});
}
