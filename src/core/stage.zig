//! Lab.
const std = @import("std");
pub const names = [_][]const u8{ "layout", "system", "minimum degree", "dissected", "lanes plan", "held structure", "held trial and cut", "fill: means", "fill: copies", "fill: pull", "fill: branches", "factor: nodes", "factor: around", "layoutFor", "choose, all" };
pub var ticks: [names.len]u64 = @splat(0);
pub inline fn now() u64 {
    var hi: u32 = undefined;
    var lo: u32 = undefined;
    asm volatile ("rdtsc"
        : [lo] "={eax}" (lo),
          [hi] "={edx}" (hi),
    );
    return (@as(u64, hi) << 32) | lo;
}
pub fn add(index: usize, from: u64) u64 {
    const t = now();
    ticks[index] += t - from;
    return t;
}
pub fn report() void {
    for (names, ticks) |name, t| std.debug.print("stage {s}: {d} Mticks\n", .{ name, t / 1000 });
}
