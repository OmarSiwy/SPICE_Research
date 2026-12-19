//! The `kernel` module: element functions generic over the lane family, each
//! with its width-1 GPU entry. This root is compiled once for the host and
//! once per GPU target; on a GPU target the block below exports every entry.
//! Imports `core` and `exec`. Re-exports only.
//! Cites: build brief 4.1 and 4.3; docs/ARCHITECTURE.md section 6.1.
//!
//! Contents:
//! - `pub const exponential`: the sample kernel the execution layer is tested on.

const device = @import("exec").device;

/// The sample kernel: a junction-shaped exponential, two columns in, one out.
pub const exponential = @import("exponential.zig");

comptime {
    device.exportKernel(exponential);
}
