//! The `kernel` module: element functions generic over the lane family, each
//! with its width-1 GPU entry. This root is compiled once for the host and
//! once per GPU target; on a GPU target the block below exports every entry.
//! Imports `core`, `exec` and `device`. Re-exports only.
//! Cites: build brief 4.1 and 4.3; docs/ARCHITECTURE.md section 6.1.
//!
//! Contents:
//! - `pub const exponential`: the sample kernel the execution layer is tested on.
//! - `pub const evaluate`: the batched evaluation kernel of a device, `Evaluate(D, mode)`.
//! - `pub const gather`: an unknown plane to one column per device unknown.
//! - `pub const reduce`: the pull-style, fixed-order slot reduce.
//! - `pub const limit`: junction limiting, `Limit(D)` and `Shift(D)`.

const device = @import("exec").device;

/// The sample kernel: a junction-shaped exponential, two columns in, one out.
pub const exponential = @import("exponential.zig");
/// The evaluation kernel of a device: unknown and instance columns in, staged outputs out.
pub const evaluate = @import("evaluate/root.zig");
/// The gather: an unknown plane and an entry tape in, one value column out.
pub const gather = @import("gather.zig");
/// The slot reduce: staged cells and a pull map in, one summed plane out.
pub const reduce = @import("reduce.zig");
/// Junction limiting: the point a device is evaluated at, and its currents carried back to the iterate.
pub const limit = @import("limit.zig");

comptime {
    device.exportKernel(exponential);
    // The device kernels are named only in a GPU compilation: the codegen
    // probe of `build.zig` builds this root with `core` and `exec` alone
    // (docs/REQUESTS.md, request 12), and a host build exports nothing.
    if (device.is_device) {
        for (evaluate.kernels) |K| device.exportKernel(K);
        device.exportKernel(gather);
        device.exportKernel(reduce);
        for (limit.kernels) |K| device.exportKernel(K);
    }
}

// ---- tests ----

test {
    _ = evaluate;
    _ = gather;
    _ = reduce;
    _ = limit;
}
