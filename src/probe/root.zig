//! The `probe` module: the closed set of regions the spine reports, the
//! per-worker ledger of calls, items and nanoseconds, and the scope a spine
//! opens around one stage. Imports `core`. Re-exports only.
//! Cites: build brief 4.11; docs/ARCHITECTURE.md section 3.
//!
//! Contents:
//! - `pub const enabled`: whether this build records regions.
//! - `pub const Region`, `pub const region_count`
//! - `pub const Ledger`, `pub const Totals`
//! - `pub const Scope`, `pub const begin`, `pub const end`
//! - namespace `ledgers`: both ledger types, for tests of either.

const region = @import("region.zig");
const scope = @import("scope.zig");

/// Both ledger types: `Recorded` (probe on) and `Absent` (probe off).
pub const ledgers = @import("ledger.zig");

pub const enabled = scope.enabled;
pub const Region = region.Region;
pub const region_count = region.region_count;
pub const Ledger = scope.Ledger;
pub const Totals = ledgers.Totals;
pub const Scope = scope.Scope;
pub const begin = scope.begin;
pub const end = scope.end;

// ---- tests ----

test {
    _ = region;
    _ = ledgers;
    _ = scope;
}

pub var pieces: [12]u64 = @splat(0);
pub var last: u64 = 0;
pub inline fn tick(comptime piece: ?usize) void {
    var low: u32 = undefined;
    var high: u32 = undefined;
    asm volatile ("rdtsc"
        : [low] "={eax}" (low),
          [high] "={edx}" (high),
    );
    const now = @as(u64, high) << 32 | low;
    if (piece) |at| pieces[at] += now - last;
    last = now;
}
