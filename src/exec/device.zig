//! The GPU vocabulary of a kernel file: the few names a hand-written GPU
//! entry needs, under this module's own names so that no kernel file names
//! Gompute. The same file compiles for the host, where an entry is an
//! ordinary function that is never called, and for a GPU target, where it is
//! exported.
//! Cites: Gompute `src/root.zig` and `src/device.zig` at abd75e4 (the six
//! polarity switches); docs/ARCHITECTURE.md section 6.1.
//!
//! Contents:
//! - `pub const is_device: bool`: whether this compilation targets a GPU.
//! - `pub const entry_callconv`: the calling convention of a GPU entry.
//! - `pub const block_size: u32`: threads per block of every launch.
//! - `pub fn Global(comptime T: type) type`: a column pointer as an entry receives it.
//! - `pub inline fn globalIndex() usize`: the element this GPU thread works on.
//! - `pub fn exportKernel(comptime K: type) void`: exports `K.entry` as `K.name`.

const std = @import("std");
const g = @import("gompute");

/// Whether this compilation targets a GPU.
pub const is_device: bool = g.is_device;

/// The calling convention of a GPU entry: the kernel convention on a GPU
/// target, the default one on the host.
pub const entry_callconv: std.lang.CallingConvention = g.kernel_callconv;

/// Threads per block of every launch. One constant, because the index a
/// kernel thread computes and the grid its launch asks for must agree.
pub const block_size: u32 = 256;

/// A pointer to a column of `T` in device memory, as a GPU entry receives it.
pub fn Global(comptime T: type) type {
    return g.GlobalPtr(T);
}

/// The element this GPU thread works on. An entry compares it with its
/// `count` parameter, because the last block may run past the range.
/// A compile error in a host compilation.
pub inline fn globalIndex() usize {
    return g.globalIdX(block_size);
}

/// Exports `K.entry` under `K.name` in a GPU compilation, for `EntryLaunch` to
/// load. Does nothing on the host. Call it once per kernel from the kernel
/// root.
pub fn exportKernel(comptime K: type) void {
    if (is_device) g.exportRaw(K.name, &K.entry);
}
