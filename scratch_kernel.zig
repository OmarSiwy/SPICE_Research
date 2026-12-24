//! Scratch only: one kernel, so that the build has an image.
const device = @import("exec").device;
const Only = struct {
    pub const name = "only";
    pub fn entry(x: device.Global(f64), count: u64) callconv(device.entry_callconv) void {
        if (device.globalIndex() < count) x[device.globalIndex()] = 1;
    }
};
comptime {
    if (device.is_device) device.exportKernel(Only);
}
