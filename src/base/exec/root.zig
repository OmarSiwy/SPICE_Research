//! The `exec` module: the only code that names Gompute. Backends and what
//! this machine offers, the deterministic thread pool, the CPU run of a
//! kernel body at SIMD width, the typed GPU launch with its device columns,
//! the GPU vocabulary of kernel files, and the device-safe math. Imports
//! `core` and `gompute`. Re-exports only.
//! Cites: build brief 3 (toolchain item 6) and 4.3; docs/ARCHITECTURE.md
//! sections 2 and 6.1.
//!
//! Contents:
//! - namespaces: `device` (the GPU vocabulary), `math` (device-safe libm)
//! - backends (`backend.zig`): `Backend`, `Error`, `Capability`, `capability`, `cardName`, `inUse`
//! - the team (`pool.zig`): `Pool`, `Block`, `blockOf`; its point-to-point flags (`flag.zig`): `Flag`, `line_pair`, `coresAllowed`, `nearHere`
//! - the CPU run (`run.zig`): `chunk_len`, `Width`, `width_suggested`, `HostArgs`, `map`, `mapRange`, `copy`
//! - a queue of group kernels, on a card or the host (`queue.zig`): `Queue`, `Fault`, `Room`, `host_room`
//! - whether a card is worth its run (`worth.zig`): `Worth`, `Counted`

const backend = @import("backend.zig");
const pool = @import("pool.zig");
const flag = @import("flag.zig");
const run = @import("run.zig");
const queue = @import("queue.zig");
const worth = @import("worth.zig");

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
pub const cardName = backend.cardName;
pub const inUse = backend.inUse;

pub const Pool = pool.Pool;
pub const Block = pool.Block;
pub const blockOf = pool.blockOf;

pub const Flag = flag.Flag;
pub const line_pair = flag.line_pair;
pub const coresAllowed = flag.coresAllowed;
pub const nearHere = flag.nearHere;

pub const chunk_len = run.chunk_len;
pub const Width = run.Width;
pub const width_suggested = run.width_suggested;
pub const HostArgs = run.HostArgs;
pub const map = run.map;
pub const copy = run.copy;
pub const mapRange = run.mapRange;

pub const Queue = queue.Queue;
pub const Fault = queue.Fault;
pub const Worth = worth.Worth;
pub const Counted = worth.Counted;
pub const Room = queue.Room;
pub const host_room = &queue.host_room;
// ---- tests ----

test {
    _ = worth;
    _ = backend;
    _ = pool;
    _ = flag;
    _ = run;
}
