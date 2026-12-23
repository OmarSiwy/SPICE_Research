//! Case: post-layout at DC with BSIM4 on extracted supply meshes, the
//! structure N2 is registered for. 24 rows of 24 BSIM4 inverters (1,152
//! transistors), every pull-up and pull-down on a point of its own RC mesh
//! (24 by 24 each), a four-segment RC wire into every stage after the
//! first, each wire coupled to the next row's at every segment; at its DC
//! operating point, every input low. Run it with `linear=torn_krylov` to
//! time N2 against the direct solve (docs/BENCH.md section 16).
//! Cites: build brief 2.5 (item 5; "Post-layout: what real structure
//! changed"), 4.11; decision 6.12 (N2's kill test as a gain in time).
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
const cards = @import("bench_cards");

/// The name `bench -- <name>` selects.
pub const name = "postlayout_bsim4_mesh_dc";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Post-layout, single run";

/// The grid's rows and stages and the RC segments of each wire.
pub const Size = struct { rows: u32, stages: u32, segments: u32 };
/// The size the bench runs.
pub const size: Size = .{ .rows = 24, .stages = 24, .segments = 4 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .evaluate;
/// What that expectation rests on.
pub const evidence = "brief 2.2 (round-4 oracle: ngspice 45.2 with KLU): with BSIM4 device evaluation stays the " ++
    "largest share; brief 2.5: on real post-layout structure the factor grows with the meshes";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The grid, every input at 0 V.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.cmosGrid(gpa, .bsim4va, .{ .rows = at.rows, .stages = at.stages, .segments = at.segments, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
}

/// One operating point: the circuit as built.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
