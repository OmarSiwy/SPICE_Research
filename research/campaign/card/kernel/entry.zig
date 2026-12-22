//! BSIM4 as one straight line: one thread a transistor on a card, a plain loop on the host. The same body for both, so
//! that their bits can be compared. Columns: `stride` values of each quantity, one after another.
const builtin = @import("builtin");
const K = @import("kernel_folded");
const inputs = 5 + K.latches.len;
const made = K.currents.len + K.conductances.len + K.charges.len + K.capacitances.len;

inline fn one(table: *const [K.constant_count]f64, in: [*]const f64, out: [*]f64, stride: u32, i: usize) void {
    var from: [inputs][*]const f64 = undefined;
    var to: [made][*]f64 = undefined;
    for (&from, 0..) |*p, c| p.* = in + c * @as(usize, stride);
    for (&to, 0..) |*p, c| p.* = out + c * @as(usize, stride);
    @call(.always_inline, K.Kernel(1).transient, .{ table, &from, &to, i });
}

inline fn thread() u32 {
    const tid = asm ("mov.u32 %[r], %%tid.x;" : [r] "=r" (-> u32));
    const block = asm ("mov.u32 %[r], %%ctaid.x;" : [r] "=r" (-> u32));
    const wide = asm ("mov.u32 %[r], %%ntid.x;" : [r] "=r" (-> u32));
    return block * wide + tid;
}
fn card(table: *const [K.constant_count]f64, in: [*]const f64, out: [*]f64, stride: u32, count: u32) callconv(.nvptx_kernel) void {
    const i = thread();
    if (i < count) one(table, in, out, stride, i);
}
/// A launch that does nothing else: what every kernel pays.
fn small(x: [*]f64, y: [*]const f64, count: u32) callconv(.nvptx_kernel) void {
    const i = thread();
    if (i < count) x[i] = @mulAdd(f64, 0.5, y[i], x[i]);
}
fn host(table: *const [K.constant_count]f64, in: [*]const f64, out: [*]f64, stride: u32, count: u32) callconv(.c) void {
    for (0..count) |i| one(table, in, out, stride, i);
}
fn shape(which: u32) callconv(.c) u32 { return switch (which) { 0 => inputs, 1 => made, else => K.constant_count }; }
comptime {
    if (builtin.cpu.arch == .nvptx64) {
        @export(&card, .{ .name = "bsim4_transient" });
        @export(&small, .{ .name = "small" });
    } else {
        @export(&host, .{ .name = "bsim4_host" });
        @export(&shape, .{ .name = "bsim4_shape" });
    }
}
