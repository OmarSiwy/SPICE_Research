//! Case: mixed-signal. A ripple counter of two toggling master-slave
//! flip-flops of NOR gates, each output into an RC that clocks the next: the
//! analog twin of a clocked flip-flop into an RC. Known gap: the case needs
//! a digital device model whose events drive the analog transient; it runs
//! the operating point that transient starts from.
//! Cites: build brief 2.2 (why events are slow), 4.7, 4.10 (the flip-flop
//! against its analog twin), 4.11.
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
pub const name = "mixed_signal_counter";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Mixed-signal";

/// The counter's flip-flop count.
pub const Size = struct { flip_flops: u32 };
/// The size the bench runs.
pub const size: Size = .{ .flip_flops = 2 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .events;
/// What that expectation rests on.
pub const evidence = "brief 2.2 (ESpice's own answer): events are slow because of locating the event, the " ++
    "integrator restart after it (order 1, the next step cut to a tenth) and one global " ++
    "timestep; brief 4.11: mixed-signal, a clocked flip-flop into an RC, events";

/// The piece the case waits for.
pub const status: registry.case.Status = .{ .gap = "a digital device model whose events drive the analog transient (the loop and its located events exist)" };

/// The counter, clock low.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.counter(gpa, .{ .flip_flops = at.flip_flops });
}

/// The operating point the transient starts from.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
