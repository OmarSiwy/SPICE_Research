//! Suite: the bench around the spine. The registered cases in; their
//! counts under one worker and several, their outcomes, the registry
//! against the files of `bench/`, and the probe-off build against its own
//! machine code out. The suite runs in either probe configuration and
//! checks what holds in each: `zig build test` builds it with the probe
//! out, `zig build test -Dprobe=true` with it in.
//! Cites: build brief 4.10 ("Thread nondeterminism", "A non-conforming
//! analysis file"), 4.11 ("Counts are deterministic and are tests",
//! "Built with the probe off, every call site compiles to nothing"); the
//! bench builder's brief, the tests of item 5.
//!
//! Contents: tests only.

const std = @import("std");
const builtin = @import("builtin");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const sched = @import("sched");
const run = @import("run");
const cases = @import("cases");
const bottleneck = @import("bottleneck");

/// The cases whose operating points this suite runs. The others are too
/// large for a Debug build to factor quickly (`postlayout_thick_dc`,
/// `prelayout_single_large`: hundreds of millions of pairs per factor);
/// `zig build bench` runs them.
const small = [_]cases.Tag{
    .ensemble_op,
    .mixed_signal_counter,
    .noise_one_instant,
    .periodic_steady_state,
    .postlayout_thin_dc,
    .prelayout_single_small,
    .prelayout_sweep,
    .two_time_scales,
};

// ---- private ----

/// Whether `image` holds the name `ledger.Recorded`, which the compiler
/// gives the recording ledger's type and functions. The two halves are
/// separate literals, each ending in a zero byte, so the search's own
/// strings never spell the name.
fn holdsLedger(image: []const u8) bool {
    var from: usize = 0;
    while (std.mem.findPos(u8, image, from, "Recorded")) |found| : (from = found + 1) {
        if (found >= "ledger.".len and std.mem.eql(u8, image[found - "ledger.".len .. found], "ledger.")) return true;
    }
    return false;
}

/// One run of `Case` on `pool`: the report and the counts of every region,
/// summed over queries and workers here, without the runner's code.
fn runCase(comptime Case: type, gpa: Allocator, pool: *exec.Pool) !struct { counts: bottleneck.Counts, statuses: []sched.Status, iterations: []u16, arena: std.heap.ArenaAllocator } {
    var circuit = try Case.build(gpa, Case.size);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const session = try bottleneck.session(Case, arena.allocator(), &circuit, &bottleneck.machine);
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), @intCast(session.queries.len));
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, pool, &ledger, session);
    var counts: bottleneck.Counts = .{};
    for (0..session.queries.len) |query| for (std.enums.values(probe.Region), 0..) |region, at| {
        counts.calls[at] += ledger.totals(.from(query), region).calls;
        counts.items[at] += ledger.totals(.from(query), region).items;
    };
    return .{ .counts = counts, .statuses = report.statuses, .iterations = report.iterations, .arena = arena };
}

test "calls and items are identical for 1 and N workers and across repeats; with the probe out, all zero" {
    // Oracle: the first run of each case on a pool of one worker. With the probe in,
    // every later run (two repeats each on 1, 2 and 3 workers) must give the same
    // calls and items in every region; with it out, the ledger holds no bytes and
    // every count is zero. Time is never compared.
    const gpa = testing.allocator;
    inline for (.{ cases.Tag.prelayout_sweep, cases.Tag.mixed_signal_counter, cases.Tag.ensemble_op }) |tag| {
        const Case = cases.Module(tag);
        var single: exec.Pool = try .init(gpa, testing.io, 1);
        defer single.deinit(gpa);
        var reference = try runCase(Case, gpa, &single);
        defer reference.arena.deinit();
        const zero: bottleneck.Counts = .{};
        if (probe.enabled) {
            try testing.expect(reference.counts.calls[@backingInt(probe.Region.factor)] >= 1);
        } else {
            try testing.expectEqualDeep(zero, reference.counts);
        }
        for ([_]u32{ 1, 2, 3 }) |workers| {
            var pool: exec.Pool = try .init(gpa, testing.io, workers);
            defer pool.deinit(gpa);
            for (0..2) |_| {
                var again = try runCase(Case, gpa, &pool);
                defer again.arena.deinit();
                try testing.expectEqualDeep(reference.counts, again.counts);
                try testing.expectEqualSlices(u16, reference.iterations, again.iterations);
            }
        }
    }
}

test "the operating points the bench runs complete, at the sizes it runs them" {
    // Oracle: each lane's own status from the spine; the list of cases is `small`
    // above, compared by name with the registry so a renamed case fails here.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    inline for (small) |tag| {
        var outcome = try runCase(cases.Module(tag), gpa, &pool);
        defer outcome.arena.deinit();
        for (outcome.statuses) |status| try testing.expectEqual(sched.Status.complete, status);
    }
}

test "known gap: the deep chain's cold operating point fails at its second iteration" {
    // Oracle: the lane's status and iteration count from the spine. Newton from zero
    // puts every stage of the 200-stage chain in saturation at once; the Jacobian of
    // that iterate is a lower bidiagonal with gain 15 per stage (condition 2.3e17 at 12
    // stages, worked in numpy). Sparse LU keeps each diagonal under pivrel, but the gain
    // compounds through the supply's fill to the last step of minimum degree's order,
    // whose pivot is 2.4e-235, so its fresh factor calls the iterate singular too (dense
    // LU's partial-pivoting pivots fell as 15^-k). MOS limiting (ngspice's fetlim,
    // limvds) and the continuation ladder are not built (docs/REQUESTS.md, request 15).
    // When either lands and the point converges, this test fails until its marker is
    // removed.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var outcome = try runCase(cases.Module(.cold_op_deep_chain), gpa, &pool);
    defer outcome.arena.deinit();
    try testing.expectEqual(sched.Status.failed, outcome.statuses[0]);
    try testing.expectEqual(@as(u16, 1), outcome.iterations[0]);
}

test "every file in bench/ is a registered case and nothing else is" {
    // Oracle: the directory listed at run time (the suite runs from the repository
    // root), against the registry generated at build time. A case file the build did
    // not pick up, or an entry with no file, fails here. With `pickup.py` (the
    // registry's own nested build) this proves a new file needs no build.zig edit.
    const gpa = testing.allocator;
    var directory = try std.Io.Dir.cwd().openDir(testing.io, "bench", .{ .iterate = true });
    defer directory.close(testing.io);
    var names: std.ArrayList([]const u8) = .empty;
    defer {
        for (names.items) |name| gpa.free(name);
        names.deinit(gpa);
    }
    var listing = directory.iterate();
    while (try listing.next(testing.io)) |file| {
        if (file.kind != .file or !std.mem.endsWith(u8, file.name, ".zig")) continue;
        try names.append(gpa, try gpa.dupe(u8, file.name[0 .. file.name.len - ".zig".len]));
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lessThan);
    try testing.expectEqual(names.items.len, cases.entries.len);
    for (names.items, cases.entries) |name, entry| try testing.expectEqualStrings(name, entry.name);
}

test "with the probe out the bench refuses and this binary's spine holds no ledger; with it in, it holds one" {
    // Oracle: the refusal table of the runner, and the bytes of the executable this
    // test runs in (/proc/self/exe), which links the spine the tests above call. The
    // probe-off half extends the foundation's zero-cost check (tests/probe_off.zig,
    // `gen_probe_off`) from one call site to the whole spine: no type or function of
    // the recording ledger is compiled in. The probe-in half is the control that shows
    // the search finds the ledger when it is there.
    const gpa = testing.allocator;
    const image = try std.Io.Dir.cwd().readFileAlloc(testing.io, "/proc/self/exe", gpa, .limited(1 << 30));
    defer gpa.free(image);
    const recorded = holdsLedger(image);
    if (probe.enabled) {
        try testing.expect(recorded);
        try testing.expectEqual(@as(?bottleneck.Refusal, if (builtin.mode == .debug) .debug_build else null), bottleneck.refusal(probe.enabled, builtin.mode));
    } else {
        try testing.expect(!recorded);
        try testing.expectEqual(@as(?bottleneck.Refusal, .probe_off), bottleneck.refusal(probe.enabled, builtin.mode));
        try testing.expectEqual(@as(usize, 0), @sizeOf(probe.Ledger));
    }
}
