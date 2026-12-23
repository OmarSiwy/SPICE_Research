//! Suite: the transient sweep's calls and items under one worker and
//! three, on a quarter of its points, two vectors a worker, since a Debug
//! build takes 28 s for them all (`zig build bench` checks every case whole).
//! Cites: build brief 4.11 ("Counts are deterministic and are tests").
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const exec = @import("exec");
const probe = @import("probe");
const cases = @import("cases");
const runCase = @import("../fixtures/bench_case.zig").runCase;

test "the transient sweep's calls and items are identical for 1 and 3 workers" {
    // Oracle: the run on a pool of one worker; a second run on 3 workers must give the
    // same calls and items in every region and the same iterations per lane. Time is
    // never compared. The suite runs with the probe in only.
    comptime std.debug.assert(probe.enabled);
    const gpa = testing.allocator;
    const Case = struct {
        const whole = cases.Module(.tran_prelayout_sweep);
        pub const analysis = whole.analysis;
        pub const Size = whole.Size;
        pub const size: Size = .{ .stages = whole.size.stages, .points = whole.size.points / 4 };
        pub const build = whole.build;
        pub const points = whole.points;
    };
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var reference = try runCase(Case, gpa, &single);
    defer reference.arena.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 3);
    defer pool.deinit(gpa);
    var again = try runCase(Case, gpa, &pool);
    defer again.arena.deinit();
    try testing.expectEqualDeep(reference.counts, again.counts);
    try testing.expectEqualSlices(u16, reference.iterations, again.iterations);
}
