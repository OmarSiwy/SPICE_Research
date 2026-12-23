//! Lab only, never for main: cycles a stage of replay, summed over a run.
const std = @import("std");
pub const Stage = enum { gather, test_, take, limit, kernel, keep, carry, blocks, rows, place };
pub var cycles: [10]u64 = @splat(0);
pub var ranges: u64 = 0;
pub var tested: u64 = 0;
pub var woken: u64 = 0;
pub var lanes: u64 = 0;
pub var packs: u64 = 0;
pub var empty: u64 = 0;
pub inline fn now() u64 {
    var low: u32 = undefined;
    var high: u32 = undefined;
    asm volatile ("rdtsc"
        : [low] "={eax}" (low),
          [high] "={edx}" (high),
    );
    return @as(u64, high) << 32 | low;
}
pub inline fn add(stage: Stage, from: u64) void {
    cycles[@backingInt(stage)] += now() - from;
}
pub fn print() void {
    if (ranges == 0) return;
    for (std.enums.values(Stage)) |stage| std.debug.print("stage {t} {d}\n", .{ stage, cycles[@backingInt(stage)] });
    std.debug.print("counts ranges {d} empty {d} tested {d} woken {d} lanes {d} packs {d}\n", .{ ranges, empty, tested, woken, lanes, packs });
}
