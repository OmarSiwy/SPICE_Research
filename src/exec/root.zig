//! The `exec` module: the only code that names Gompute. Backends and what
//! this machine offers, the deterministic thread pool, the CPU run of a
//! kernel body at SIMD width, the typed GPU launch with its device columns,
//! the GPU vocabulary of kernel files, and the device-safe math. Imports
//! `core` and `gompute`. Re-exports only.
//! Cites: build brief 3 (toolchain item 6) and 4.3; docs/ARCHITECTURE.md
//! sections 2 and 6.1.
//!
//! Contents:
//! - namespaces: `device` (the GPU vocabulary), `math` (device-safe libm), `group` (kernels whose threads work together)
//! - backends (`backend.zig`): `Backend`, `Error`, `Capability`, `capability`, `Description`, `describe`
//! - the team (`pool.zig`): `Pool`, `Block`, `blockOf`; its point-to-point flags (`flag.zig`): `Flag`, `line_pair`
//! - the CPU run (`run.zig`): `chunk_len`, `Width`, `width_suggested`, `HostArgs`, `map`, `mapRange`
//! - the GPU launch (`launch.zig`): `DeviceColumn`, `DeviceArgs`, `EntryLaunch`, `Launch`
//! - a queue of group kernels, on a card or the host (`queue.zig`): `Queue`

const backend = @import("backend.zig");
const pool = @import("pool.zig");
const flag = @import("flag.zig");
const run = @import("run.zig");
const launch = @import("launch.zig");
const queue = @import("queue.zig");

/// The names a hand-written GPU entry needs.
pub const device = @import("device.zig");
/// Kernels whose threads work in groups, and their run on the host.
pub const group = @import("group.zig");
/// Transcendental functions that give the same bits on the CPU at every
/// lane width, on a GPU and at comptime. Each takes a scalar or a vector.
pub const math = @import("gompute").math;

pub const Backend = backend.Backend;
pub const Error = backend.Error;
pub const Capability = backend.Capability;
pub const capability = backend.capability;
pub const Description = backend.Description;
pub const describe = backend.describe;

pub const Pool = pool.Pool;
pub const Block = pool.Block;
pub const blockOf = pool.blockOf;

pub const Flag = flag.Flag;
pub const line_pair = flag.line_pair;

pub const chunk_len = run.chunk_len;
pub const Width = run.Width;
pub const width_suggested = run.width_suggested;
pub const HostArgs = run.HostArgs;
pub const map = run.map;
pub const mapRange = run.mapRange;

pub const DeviceColumn = launch.DeviceColumn;
pub const DeviceArgs = launch.DeviceArgs;
pub const EntryLaunch = launch.EntryLaunch;
pub const Launch = launch.Launch;

pub const Queue = queue.Queue;

// ---- tests ----

test {
    _ = backend;
    _ = pool;
    _ = flag;
    _ = run;
}
