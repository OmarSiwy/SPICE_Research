//! The scope of steps and events. The circuit is cut into partitions, each
//! with its own step bound, and every event names the partition it belongs
//! to, so a multirate solver (S1, a hook) can let an event clip only its own
//! partition's step; a single-rate run has one partition, `whole`. An event
//! on a lane's trajectory is recorded with what a backward sweep needs to
//! carry its adjoint across the jump there (A6): the accepted step it ends,
//! the instance whose discrete state changed, and the crossing that located
//! it, whose gradient the jump's matrix needs.
//! Cites: build brief 4.7 ("events carry a partition scope and each
//! partition a step bound") and 2.5 (A6 "with event records that carry what
//! a jump needs"); round 3 `audit/AUDIT.md` 5.1 (A6 "needs jump matrices at events").
//!
//! Contents:
//! - `pub const Partition`: a handle to one partition; `pub const whole: Partition`.
//! - `pub const Bound = struct`: one partition's row: its step bound.
//! - `pub const Partitions`: the table of partitions.
//! - `pub const StepId`: one accepted step of a lane's trajectory.
//! - `pub const EventId`: one event of a lane's trajectory.
//! - `pub const Event = struct`: one located or landed event.
//! - `pub const Events`: the table of events.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");

/// One partition of the circuit.
pub const Partition = core.Handle("partition");

/// The one partition of a single-rate run.
pub const whole: Partition = .from(0);

/// One partition's row.
pub const Bound = struct {
    /// The longest step its unknowns may take, in seconds.
    step_max: f64,
};

/// The partitions of one run, each with its bound.
pub const Partitions = core.Table(Bound, Partition);

/// One accepted step of a lane's trajectory, in order of time.
pub const StepId = core.Handle("step");

/// One event of a lane's trajectory, in order of time.
pub const EventId = core.Handle("event");

/// One event on a lane's trajectory.
pub const Event = struct {
    /// When it happened, in seconds.
    time: f64,
    /// The crossing's threshold on `entry`: the event is where `x[entry]`
    /// reaches it, so the crossing function's gradient is the unit row of `entry`.
    threshold: f64,
    /// The accepted step that ends at the event; a backward sweep applies
    /// the jump between this step and the next.
    step: StepId,
    /// The unknown whose crossing located the event, or `none` for an event
    /// known in advance.
    entry: core.UnknownId,
    /// The device instance whose discrete state the event changes, as its
    /// row in its batch.
    instance: u32,
    /// The partition whose step the event clips.
    partition: Partition,
};

/// The events of one lane's trajectory.
pub const Events = core.Table(Event, EventId);

comptime {
    // Two times, four 32-bit handles: an event is 32 bytes.
    assert(@sizeOf(Event) == 32);
    assert(@sizeOf(Bound) == @sizeOf(f64));
}

// ---- tests ----

test "an event table holds what it was sized for and names its rows" {
    // Oracle: the rows appended, read back column by column.
    const gpa = std.testing.allocator;
    var events: Events = try .init(gpa, 2);
    defer events.deinit(gpa);
    const first = events.append(.{ .time = 1e-9, .threshold = 0.6, .step = .from(3), .entry = .from(4), .instance = 1, .partition = whole });
    _ = events.append(.{ .time = 2e-9, .threshold = 0.6, .step = .from(7), .entry = .none, .instance = 0, .partition = whole });
    try std.testing.expectEqual(@as(u32, 0), first.index());
    try std.testing.expectEqualSlices(f64, &.{ 1e-9, 2e-9 }, events.column(.time));
    try std.testing.expectEqual(core.UnknownId.none, events.column(.entry)[1]);
}
