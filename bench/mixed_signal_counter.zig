//! Case: mixed-signal. A ripple counter of eight toggle flip-flops (the
//! digital primitive with its bridge), each output into an RC that clocks
//! the next, on a 50 MHz pulse clock over 32 clock periods: the flip-flops'
//! bits are committed state, every clock pin's threshold crossing is
//! located on the dense output and cuts the step there, and each output
//! edge is the bridge's RC edge.
//! Cites: build brief 2.2 (why events are slow), 4.7, 4.10 (a clocked
//! flip-flop into an RC), 4.11.
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const tran = @import("analyses").Module(.tran);
const digital = circuits.digital;

/// The name `bench -- <name>` selects.
pub const name = "mixed_signal_counter";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Mixed-signal";

/// The counter's flip-flop count and the clock periods it runs.
pub const Size = struct { flip_flops: u32, periods: u32 };
/// The size the bench runs.
pub const size: Size = .{ .flip_flops = 8, .periods = 32 };

/// Its queries are transients.
pub const analysis = .tran;

/// The region the research says binds.
pub const expected_binding: probe.Region = .events;
/// What that expectation rests on.
pub const evidence = "brief 2.2 (ESpice's own answer): events are slow because of locating the event, the " ++
    "integrator restart after it (order 1, the next step cut to a tenth) and one global " ++
    "timestep; brief 4.11: mixed-signal, a clocked flip-flop into an RC, events";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The counter, its outputs wired through RCs.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return digital.ripple(gpa, .{ .flip_flops = at.flip_flops, .wired = true });
}

/// One transient over the case's clock periods from the operating point,
/// watching every flip-flop's clock pin.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params {
    var circuit = try digital.ripple(arena, .{ .flip_flops = at.flip_flops, .wired = true });
    defer circuit.deinit();
    const watched = try arena.alloc(tran.Crossing, at.flip_flops);
    for (watched, 0..) |*crossing, stage| crossing.* = .{ .node = digital.clockPin(&circuit, @intCast(stage)), .threshold = digital.watch_volts };
    const end = @as(f64, @floatFromInt(at.periods)) * digital.clock_period;
    return arena.dupe(tran.Params, &.{.{ .end = end, .print_step = digital.clock_period / 100, .crossings = watched }});
}
