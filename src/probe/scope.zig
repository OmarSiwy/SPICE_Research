//! The scope: the two calls a spine makes around one stage of one batch.
//! In: the clock at entry and at exit, and the stage's item count. Out: one
//! row added to the calling worker's ledger block. A caller that wants none
//! hands in no ledger, and the clock is not read. With the probe off the
//! scope and the ledger are zero-sized and both calls compile to nothing.
//! Cites: build brief 4.11 ("Only the spine opens and closes a region");
//! the `zig` skill's comptime.md, "Existence".
//!
//! Contents:
//! - `pub const enabled: bool`: whether this build records regions (`-Dprobe`).
//! - `pub const Ledger`: `ledger.Recorded` when enabled, `ledger.Absent` otherwise.
//! - `pub const Scope`: the entry time of one open region; zero-sized when off.
//! - `pub inline fn begin(io: std.Io, ledger: ?*const Ledger) Scope`
//! - `pub inline fn end(scope: Scope, io: std.Io, ledger: ?*Ledger, worker: u32, query: QueryId, region: Region, items: u64) void`

const std = @import("std");
const assert = std.debug.assert;
const QueryId = @import("core").QueryId;
const Region = @import("region.zig").Region;
const ledgers = @import("ledger.zig");

/// Whether this build records regions. Set by `-Dprobe`.
pub const enabled: bool = @import("probe_options").enabled;

/// The ledger type of this build.
pub const Ledger = if (enabled) ledgers.Recorded else ledgers.Absent;

/// One open region: its entry time. Zero-sized when the probe is off.
pub const Scope = if (enabled) struct { started: std.Io.Timestamp } else struct {};

/// Opens a region on the calling worker. Call it once per batch, in the
/// spine, never per element. Without a `ledger` nothing is timed: a clock read twice a region was a sixth of a small netlist's run.
pub inline fn begin(io: std.Io, ledger: ?*const Ledger) Scope {
    if (!enabled) return .{};
    if (ledger == null) return .{ .started = undefined };
    return .{ .started = .now(io, .awake) };
}

/// Closes the region `scope` opened and records it for `query` on `worker`
/// with `items` processed. Only the thread acting as `worker` may call this.
/// `ledger` is the one `begin` had; none records nothing. Asserts that `worker` and `query` are within it.
pub inline fn end(scope: Scope, io: std.Io, ledger: ?*Ledger, worker: u32, query: QueryId, region: Region, items: u64) void {
    if (!enabled) return;
    const rows = ledger orelse return;
    const elapsed = scope.started.durationTo(.now(io, .awake)).nanoseconds;
    assert(elapsed >= 0);
    rows.add(worker, query, region, items, @intCast(elapsed));
}

comptime {
    if (!enabled) assert(@sizeOf(Scope) == 0);
    if (!enabled) assert(@sizeOf(Ledger) == 0);
}
