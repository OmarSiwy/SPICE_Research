//! Suite: the spine around the slice. Lanes of a sweep against each run
//! alone, one worker against several, the result through the output layer
//! and back, the plan the slice runs under, the technique's declarations
//! against the collection's matrix. The continuation ladder has a suite of
//! its own, `tests/continuation.zig`; the registered items' known gaps are
//! rows of `tests/known_gaps.zig`.
//! Cites: build brief 4.5, 4.8 to 4.10 and build order step 5;
//! circuit-sim-by-hand `README.md` (the analysis-by-formulation matrix) and
//! `analyses/*.md` (each analysis's requirement box); RFC 4180 section 2;
//! ngspice 44 manual section 17.5 (the raw file).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const probe = @import("probe");
const output = @import("output");
const sched = @import("sched");
const plan = @import("plan");
const run = @import("run");
const op = @import("analyses").Module(.op);
const sens = @import("analyses").Module(.sens);
const technique = @import("technique");
const shared_example = @import("shared_example.zig");
const isBare = @import("fixtures/models/circuits.zig").isBare;
const Circuit = core.circuit.Circuit;

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// One row of the collection's matrix for one analysis: the requirement
/// codes its file's box names that a formulation answers for, and the mark
/// the matrix gives charge/flux MNA.
const MatrixRow = struct {
    analysis: []const u8,
    requires: []const core.requirements.Code,
    mark: enum { native, extra_work, impractical },
};

// ---- private ----

/// Runs `queries` on the reference circuit with `pool` and returns the report.
fn runQueries(gpa: Allocator, arena: Allocator, pool: *exec.Pool, circuit: *const Circuit, queries: []const core.Query, points: []const op.Params, overrides: plan.Overrides, destination: output.Selection) !run.Report {
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), @intCast(queries.len));
    defer ledger.deinit(gpa);
    return run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = circuit,
        .queries = queries,
        .parameters = .{ .op = points },
        .machine = &machine,
        .overrides = overrides,
        .destination = destination,
    });
}

/// A sweep of the input source over `count` points from 0.8 V, one query each.
fn sweep(comptime count: usize) struct { queries: [count]core.Query, points: [count]op.Params } {
    var value: @TypeOf(sweep(count)) = undefined;
    for (&value.queries, &value.points, 0..) |*query, *point, index| {
        query.* = .{ .analysis = run.tagOf("op"), .params = @intCast(index) };
        // The input source is the circuit's second voltage source (VDD is the first).
        point.* = .{ .source = .from(1), .volts = 0.8 + 0.07 * @as(f64, @floatFromInt(index)) };
    }
    return value;
}

/// Device evaluations of the first `query_count` queries of `ledger`, zero with the probe off.
fn evaluations(ledger: probe.Ledger, query_count: usize) u64 {
    var items: u64 = 0;
    for (0..query_count) |query| items += ledger.totals(.from(query), .evaluate).items;
    return items;
}

fn expectSameBits(expected: []const f64, actual: []const f64) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |e, a| try testing.expectEqual(@as(u64, @bitCast(e)), @as(u64, @bitCast(a)));
}

test "each lane of a sweep equals its own run alone, and one worker equals several, bitwise" {
    // Oracle: each sweep point run as a batch of one lane at width 1 on one worker; the
    // sweep as one lane batch at width 4 on one worker and on three, and at width 2,
    // must reproduce every lane's unknowns and iteration count bit for bit, under the
    // planner's default (sparse LU, each lane on its own pivots) and under dense LU.
    const gpa = testing.allocator;
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    const points = comptime sweep(7);
    var single: exec.Pool = try .init(gpa, testing.io, 1);
    defer single.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for ([_]?plan.Linear{ null, .dense_lu }) |linear| {
        var alone: [7]core.Result = undefined;
        var alone_iterations: [7]u16 = undefined;
        for (&alone, &alone_iterations, 0..) |*result, *iterations, index| {
            const one = [_]core.Query{.{ .analysis = run.tagOf("op"), .params = @intCast(index) }};
            const report = try runQueries(gpa, arena.allocator(), &single, &circuit, &one, &points.points, .{ .linear = linear, .lane_width = .w1 }, .{});
            try testing.expectEqual(sched.Status.complete, report.statuses[0]);
            result.* = report.results[0];
            iterations.* = report.iterations[0];
        }
        // The sweep reaches the triode region, where Newton takes another path.
        try testing.expect(alone_iterations[0] != alone_iterations[6] or alone[0].data[2] != alone[6].data[2]);
        for ([_]u32{ 1, 3 }) |workers| for ([_]exec.Width{ .w4, .w2 }) |width| {
            var pool: exec.Pool = try .init(gpa, testing.io, workers);
            defer pool.deinit(gpa);
            const report = try runQueries(gpa, arena.allocator(), &pool, &circuit, &points.queries, &points.points, .{ .linear = linear, .lane_width = width }, .{});
            for (report.results, report.statuses, report.iterations, alone, alone_iterations) |result, status, iterations, want, want_iterations| {
                try testing.expectEqual(sched.Status.complete, status);
                try testing.expectEqual(want_iterations, iterations);
                try expectSameBits(want.data, result.data);
            }
        };
    }
}

test "the result is written as CSV and as a raw file through the output layer and read back" {
    // Oracle: readers written here from RFC 4180 (CSV) and the ngspice manual section
    // 17.5 (a raw header, then `Binary:` and native-endian f64), sharing no code with the
    // writers; the report's own table, field by field and bit for bit.
    const gpa = testing.allocator;
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const queries = [_]core.Query{.{ .analysis = run.tagOf("op"), .params = 0 }};
    const points = [_]op.Params{.{}};
    for ([_]output.Format{ .csv, .binary }) |format| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const path = try arena.allocator().print(".zig-cache/tmp/{s}/op", .{tmp.sub_path});
        const report = try runQueries(gpa, arena.allocator(), &pool, &circuit, &queries, &points, .{}, .{ .format = format, .path = path });
        const result = report.results[0];
        try testing.expectEqual(@as(usize, 8), result.varnames.len);
        const bytes = try tmp.dir.readFileAlloc(testing.io, "op", gpa, .unlimited);
        defer gpa.free(bytes);
        var names: [8][]const u8 = undefined;
        var values: [8]f64 = undefined;
        switch (format) {
            .csv => {
                var lines = std.mem.splitScalar(u8, bytes, '\n');
                var header = std.mem.splitScalar(u8, lines.next().?, ',');
                for (&names) |*name| name.* = header.next().?;
                try testing.expectEqual(@as(?[]const u8, null), header.next());
                var row = std.mem.splitScalar(u8, lines.next().?, ',');
                for (&values) |*value| value.* = try std.fmt.parseFloat(f64, row.next().?);
                try testing.expectEqualStrings("", lines.next().?);
            },
            .binary => {
                const marker = "Binary:\n";
                const body = std.mem.indexOf(u8, bytes, marker).? + marker.len;
                try testing.expect(std.mem.indexOf(u8, bytes, "Plotname: Operating Point\n") != null);
                try testing.expect(std.mem.indexOf(u8, bytes, "No. Variables: 8\nNo. Points: 1\n") != null);
                var lines = std.mem.splitScalar(u8, bytes[std.mem.indexOf(u8, bytes, "Variables:\n").? + "Variables:\n".len .. body], '\n');
                for (&names, 0..) |*name, index| {
                    var fields = std.mem.tokenizeScalar(u8, lines.next().?, '\t');
                    try testing.expectEqual(index, try std.fmt.parseInt(usize, fields.next().?, 10));
                    name.* = fields.next().?;
                    const kind = fields.next().?;
                    try testing.expectEqualStrings(if (name.*[0] == 'v') "voltage" else "current", kind);
                }
                try testing.expectEqual(body + 8 * @sizeOf(f64), bytes.len);
                for (&values, 0..) |*value, index| value.* = @bitCast(std.mem.readInt(u64, bytes[body + 8 * index ..][0..8], .native));
            },
            else => unreachable,
        }
        for (result.varnames, names) |want, got| try testing.expectEqualStrings(want, got);
        try expectSameBits(result.data, &values);
    }
}

test "a run on sixteen workers whose plan says four wakes four, with the same bytes; a pin overrides it" {
    // Oracle: the words of the pool itself: `entered` of a member is the last run a block of
    // its was taken in, by it or in its place, so a worker no run ever counted still has 0.
    // The rows are written so that four threads are the cheapest: 100 us alone, 25 on four,
    // 50 on sixteen. The bytes are those of a pool of one.
    const gpa = testing.allocator;
    const count = 16 * exec.chunk_len;
    var circuit = built: {
        var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .voltage_sources = 1, .batches = 1 });
        errdefer builder.deinit();
        const a = builder.node("a");
        const b = builder.node("b");
        builder.voltageSource(a, core.circuit.ground, 1);
        const batch = try device.card(&builder, .rt, .{}, count);
        for (0..count) |index| batch.instance(&builder, if (index % 2 == 0) .{ a, b } else .{ b, core.circuit.ground }, .{ .r0 = 1e3 });
        break :built try builder.finish();
    };
    defer circuit.deinit();
    const four: plan.machine.Machine = .{ .host = .{
        .name = "four of sixteen",
        .cores = .{ .value = 16, .evidence = .measured },
        .models = &.{.{
            .kernel = "rt",
            .evaluate = &.{.{ .size = count, .microseconds = 100, .evidence = .measured }},
            .scaling = &.{ .{ .threads = 4, .gain = 4, .evidence = .measured }, .{ .threads = 16, .gain = 2, .evidence = .measured } },
        }},
    } };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var expected: ?[]const f64 = null;
    for ([_]struct { pool: u32, pin: ?u32, woken: u32 }{
        .{ .pool = 1, .pin = null, .woken = 1 },
        .{ .pool = 16, .pin = null, .woken = 4 },
        .{ .pool = 16, .pin = 16, .woken = 16 },
        .{ .pool = 16, .pin = 2, .woken = 2 },
        .{ .pool = 3, .pin = null, .woken = 3 },
    }) |case| {
        var pool: exec.Pool = try .init(gpa, testing.io, case.pool);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, case.pool, 1);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }},
            .parameters = .{ .op = &.{.{}} },
            .machine = &four,
            .overrides = .{ .threads = case.pin },
        });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        try testing.expectEqual(case.pin orelse 4, report.plans[0].?.where.threads);
        for (pool.shared.members[1..], 1..) |*member, worker| {
            try testing.expectEqual(worker < case.woken, member.entered.load(.seq_cst) != 0);
        }
        if (expected) |bytes| try expectSameBits(bytes, report.results[0].data) else expected = report.results[0].data;
    }
}

test "the plan printed for the slice names technique, solvers, backend, lane width and threads, each with a reason" {
    // Oracle: the lines written by hand from the plan's rules: charge/flux MNA and Newton
    // are the reference path; sparse LU with replay is too, exact class, since a circuit
    // with no linear parasitics does not admit the torn-Krylov solver;
    // a card's kernels know transients alone; no measured row sets the width or the threads, so the build's defaults stand; no row prices the devices, and
    // the width's reason says that a default does.
    const gpa = testing.allocator;
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const report = try runQueries(gpa, arena.allocator(), &pool, &circuit, &.{.{ .analysis = run.tagOf("op"), .params = 0 }}, &.{.{}}, .{}, .{});
    var buffer: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try report.plans[0].?.print(&writer);
    const text = writer.buffered();
    const expected_lines = [_][]const u8{
        "technique      charge_flux_mna              exact      the reference path\n",
        "nonlinear      newton_limiting              exact      the reference path\n",
        "linear         sparse_lu                    exact      the features do not admit the alternative\n",
        "initialiser    continuation                 exact      the features do not admit the alternative\n",
        "evaluate       cpu                          exact      a graphics card has no kernels for it\n",
        "threads        1                            exact      no measured row; the build's default\n",
        "exact      the binding model has no row; a fallback price and the build's default\n",
    };
    for (expected_lines) |line| {
        if (std.mem.indexOf(u8, text, line) == null) {
            std.debug.print("missing line:\n{s}in plan:\n{s}", .{ line, text });
            return error.TestExpectedEqual;
        }
    }
    const width_line = try std.fmt.bufPrint(buffer[text.len..], "lane_width     {t}", .{exec.width_suggested});
    try testing.expect(std.mem.indexOf(u8, text, width_line) != null);
    try testing.expect(std.mem.indexOf(u8, text, "no measured row; the build's default\n") != null);
}

test "a pin that nothing can meet refuses its batch, and the rows it stood for publish NaN" {
    // Oracle: build brief 4.9 ("the user can pin any field") with the rule that nothing is a
    // silent fallback: no plan has no threads, so a pin of none refuses the operating point,
    // naming the field, and its lanes fail; the AC row that needs it is refused alike and never
    // runs. A row no batch wrote publishes NaN in every unknown.
    const gpa = testing.allocator;
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var ledger: probe.Ledger = try .init(gpa, 1, 2);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &.{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("ac"), .params = 0 } },
        .parameters = .{ .op = &.{.{}}, .ac = &.{.{ .drives = &.{.{ .source = .from(1) }}, .sweep = .{ .points = 2, .start = 1e3, .stop = 1e4 } }} },
        .machine = &machine,
        .overrides = .{ .threads = 0 },
    });
    try testing.expectEqualSlices(sched.Status, &.{ .failed, .cancelled }, report.statuses);
    for (report.refusals) |refusal| try testing.expectEqual(run.Refusal{ .pin = .{ .field = .threads, .cause = error.PinUnavailable } }, refusal.?);
    for (report.results) |result| for (result.data) |value| try testing.expect(std.math.isNan(value));
}

test "an accuracy option outside its range stops the run before anything runs" {
    // Oracle: the accuracy set's own validation (`core.accuracy.invalidOption`), the one
    // check of a user's options at the edge: a reltol of 2 is no tolerance.
    const gpa = testing.allocator;
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, 1);
    defer ledger.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    try testing.expectError(error.InvalidAccuracy, run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
        .circuit = &circuit,
        .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }},
        .parameters = .{ .op = &.{.{}} },
        .accuracy = .{ .reltol = 2 },
        .machine = &machine,
    }));
}

test "charge/flux MNA provides what every analysis the matrix marks native needs from a formulation" {
    // Oracle: the collection's README matrix, column f/q MNA, typed here as data with
    // each analysis's requirement box (analyses/01 to 13), kept to the codes a
    // formulation answers for (R1, R2, R4, R10, R11; R3 and R7 are the devices', R5, R6,
    // R8 and R9 the solvers'). Real-time audio (X) and ideal switches (E) are marked for
    // reasons outside the R-code vocabulary (fixed-step DK matrices, smoothing), so no
    // declaration can reproduce them; they must at least not be native.
    const rows = [_]MatrixRow{
        .{ .analysis = "DC operating point", .requires = &.{.analytic_jacobians}, .mark = .native },
        .{ .analysis = "Transient", .requires = &.{ .fq_split, .analytic_jacobians, .index_one }, .mark = .native },
        .{ .analysis = "AC, .TF", .requires = &.{ .fq_split, .analytic_jacobians, .ports }, .mark = .native },
        .{ .analysis = "Pole-zero", .requires = &.{ .fq_split, .analytic_jacobians }, .mark = .native },
        .{ .analysis = "Noise", .requires = &.{ .fq_split, .analytic_jacobians }, .mark = .native },
        .{ .analysis = "Sensitivity", .requires = &.{.analytic_jacobians}, .mark = .native },
        .{ .analysis = "Loop gain", .requires = &.{ .fq_split, .analytic_jacobians }, .mark = .native },
        .{ .analysis = "Volterra distortion", .requires = &.{.analytic_jacobians}, .mark = .native },
        .{ .analysis = "Harmonic balance", .requires = &.{ .fq_split, .analytic_jacobians }, .mark = .native },
        .{ .analysis = "Shooting PSS", .requires = &.{ .fq_split, .analytic_jacobians, .index_one }, .mark = .native },
        .{ .analysis = "PAC, PNOISE", .requires = &.{ .fq_split, .analytic_jacobians }, .mark = .native },
        .{ .analysis = "MPDE / envelope", .requires = &.{ .fq_split, .analytic_jacobians }, .mark = .native },
        .{ .analysis = "Monte Carlo", .requires = &.{}, .mark = .native },
        .{ .analysis = "Intrusive PCE", .requires = &.{.analytic_jacobians}, .mark = .native },
        .{ .analysis = "MOR (projection)", .requires = &.{ .fq_split, .analytic_jacobians, .ports }, .mark = .native },
    };
    const outside = [_]MatrixRow{
        .{ .analysis = "Real-time audio", .requires = &.{}, .mark = .impractical },
        .{ .analysis = "Ideal switches", .requires = &.{}, .mark = .extra_work },
    };
    const formulation_scope: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians, .index_one, .partitioning, .ports });
    try testing.expect(technique.provides.subsetOf(formulation_scope));
    for (rows) |row| {
        const required: core.requirements.Set = .initMany(row.requires);
        const native = core.requirements.missing(required, technique.provides).count() == 0;
        try testing.expectEqual(row.mark == .native, native);
    }
    for (outside) |row| try testing.expect(row.mark != .native);
    // Each declared code is needed by some native row: nothing is claimed for nothing.
    var used: core.requirements.Set = .empty;
    for (rows) |row| used.setUnion(.initMany(row.requires));
    try testing.expect(technique.provides.subsetOf(used));
}

test "the symbolic step is taken once for the circuit, however many analyses, batches and workers there are" {
    // Oracle: a session of one operating point, which has one batch. An operating point at two supplies, a sweep over the second and a
    // transient on the first are four batches in two waves; the probe counts the same symbolic regions, and none with the probe off.
    const gpa = testing.allocator;
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const alone = [_]core.Query{.{ .analysis = run.tagOf("op"), .params = 0 }};
    const many = [_]core.Query{ alone[0], .{ .analysis = run.tagOf("op"), .params = 1 }, .{ .analysis = run.tagOf("dc"), .params = 0 }, .{ .analysis = run.tagOf("tran"), .params = 0 } };
    var once: ?u64 = null;
    for ([_]struct { []const core.Query, u32 }{ .{ &alone, 1 }, .{ &many, 1 }, .{ &many, 3 } }) |case| {
        const queries, const workers = case;
        var pool: exec.Pool = try .init(gpa, testing.io, workers);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, workers, run.rows_per_query * many.len);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = queries,
            .parameters = .{ .op = &.{ .{}, .{ .source = .from(1), .volts = 0.8 } }, .dc = &.{.{ .swept = .{ .source = .from(1) }, .start = 0, .stop = 1, .step = 0.5 }}, .tran = &.{.{ .end = 1e-6, .print_step = 1e-7 }} },
            .machine = &machine,
        });
        for (report.statuses) |status| try testing.expectEqual(sched.Status.complete, status);
        var calls: u64 = 0;
        for (0..run.rows_per_query * many.len) |row| calls += ledger.totals(.from(row), .symbolic).calls;
        if (once) |wanted| try testing.expectEqual(wanted, calls) else once = calls;
    }
    if (probe.enabled) try testing.expect(once.? > 0);
}

test "a row whose prerequisite failed is cancelled: it evaluates nothing and publishes no point" {
    // Oracle: the scheduler's own rule (`sched.Status.cancelled`: the lane never ran). One
    // Newton iteration and no stepping leave the operating point unconverged, so the
    // transient on it must not run: its table is empty under its own names, and the
    // session's evaluations are the failed operating point's alone, counted by the probe
    // against a session that asks for nothing else.
    const gpa = testing.allocator;
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const sessions = [_][]const core.Query{
        &.{.{ .analysis = run.tagOf("op"), .params = 0 }},
        &.{ .{ .analysis = run.tagOf("op"), .params = 0 }, .{ .analysis = run.tagOf("tran"), .params = 0 } },
    };
    var evaluated: [sessions.len]u64 = undefined;
    var planned: ?plan.Plan = undefined;
    for (sessions, &evaluated) |queries, *items| {
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = queries,
            .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 1e-6, .print_step = 1e-7 }} },
            .accuracy = .{ .itl1 = 1, .gminsteps = 0, .srcsteps = 0 },
            .machine = &machine,
        });
        try testing.expectEqual(sched.Status.failed, report.statuses[0]);
        items.* = evaluations(ledger, 2);
        if (queries.len == 1) continue;
        try testing.expectEqual(sched.Status.cancelled, report.statuses[1]);
        try testing.expectEqualStrings("Transient Analysis", report.results[1].plotname);
        try testing.expectEqual(@as(usize, 0), report.results[1].npoints);
        try testing.expectEqual(circuit.unknown_count + 1, report.results[1].varnames.len);
        planned = report.plans[1];
    }
    try testing.expectEqual(evaluated[0], evaluated[1]);
    try testing.expectEqual(@as(?plan.Plan, null), planned);
}

test "what walks no path is refused Meyer's gate charge with its model's name, a card without an oxide and the other analyses are not" {
    // Oracle: DECISIONS M6: such a charge is a sum along a transient's path, which a balance of
    // harmonics and an alternating sensitivity do not walk, and shooting does; `mos1load.c` has
    // none where `tox` is not given.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const size = [_]device.Parameter{ .{ .name = "w", .value = 1e-5 }, .{ .name = "l", .value = 1e-6 } };
    const thick = [_]device.Parameter{.{ .name = "tox", .value = 1e-7 }};
    // With a body effect, overlaps and junctions its kernel `mos1_oxide` takes it, whose name is not the model's.
    const whole = thick ++ [_]device.Parameter{ .{ .name = "nsub", .value = 1e16 }, .{ .name = "cgso", .value = 2e-10 }, .{ .name = "cgdo", .value = 2e-10 }, .{ .name = "cj", .value = 3e-4 }, .{ .name = "cjsw", .value = 2e-10 } };
    for ([_][]const device.Parameter{ &thick, &whole, &.{} }) |oxide| {
        const card = try device.prepare(gpa, .mos1, oxide, &size);
        defer gpa.free(card);
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 2, .batches = 1 });
        const drain = b.node("d");
        const gate = b.node("g");
        b.voltageSource(drain, core.circuit.ground, 1);
        b.voltageSource(gate, core.circuit.ground, 2);
        const transistor = try device.productionCard(&b, .mos1, card, 1);
        try transistor.instance(&b, &.{ drain, gate, core.circuit.ground, core.circuit.ground }, &.{});
        var circuit = try b.finish();
        defer circuit.deinit();
        inline for (.{ "op", "sens", "sens", "ac", "noise", "tran", "pss", "pss" }, .{ 0, 0, 1, 0, 0, 0, 0, 1 }) |name, row| {
            var ledger: probe.Ledger = try .init(gpa, 1, 2);
            defer ledger.deinit(gpa);
            const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
                .circuit = &circuit,
                .queries = &.{.{ .analysis = run.tagOf(name), .params = row }},
                .parameters = .{
                    .op = &.{.{}},
                    .sens = &.{ .{ .output = .from(2) }, .{ .output = .from(2), .alternating = .{ .source = .from(1), .sweep = .{ .points = 2, .start = 1e3, .stop = 1e4 } } } },
                    .ac = &.{.{ .drives = &.{.{ .source = .from(1) }}, .sweep = .{ .points = 2, .start = 1e3, .stop = 1e4 } }},
                    .noise = &.{.{ .output = .from(0), .sweep = .{ .points = 2, .start = 1e3, .stop = 1e4 } }},
                    .tran = &.{.{ .end = 1e-9, .print_step = 1e-10 }},
                    .pss = &.{ .{ .period = 1e-9 }, .{ .period = 1e-9 } },
                },
                .overrides = .{ .steady = if (std.mem.eql(u8, name, "pss") and row == 1) .harmonic_balance else null },
                .machine = &machine,
            });
            errdefer std.debug.print("{s}, row {d}, {d} parameters of an oxide\n", .{ name, row, oxide.len });
            const refused = oxide.len > 0 and row == 1;
            try testing.expectEqual(if (refused) run.Refusal{ .charge = .mos1 } else null, report.refusals[0]);
            if (refused) try testing.expectEqual(sched.Status.failed, report.statuses[0]);
        }
    }
}

test "every analysis that was refused publishes its columns and no point, and the output layer takes it" {
    // Oracle: a table of no rows is a legal table (RFC 4180 has a header and then its
    // records), so the run writes every refused row and returns. A pin of no
    // threads refuses each of these and the row it needs, which nothing can meet.
    const gpa = testing.allocator;
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_unknown: core.UnknownId = .from(4);
    const parameters: run.Parameters = .{
        .op = &.{.{}},
        .tf = &.{.{ .output = output_unknown, .source = .from(1) }},
        .sens = &.{.{ .output = output_unknown }},
        .noise = &.{.{ .output = output_unknown, .sweep = .{ .points = 2, .start = 1e3, .stop = 1e4 } }},
        .sp = &.{.{ .ports = .{ .from(0), .from(1) }, .sweep = .{ .points = 2, .start = 1e3, .stop = 1e4 } }},
        .ac = &.{.{ .drives = &.{.{ .source = .from(1) }}, .sweep = .{ .points = 2, .start = 1e3, .stop = 1e4 } }},
        .pz = &.{.{ .output = output_unknown, .source = .from(1) }},
        .pss = &.{.{ .period = 1e-6 }},
    };
    inline for (.{ "tf", "sens", "noise", "sp", "ac", "pz", "pss" }) |name| {
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf(name), .params = 0 }},
            .parameters = parameters,
            .machine = &machine,
            .overrides = .{ .threads = 0 },
            .destination = .{ .format = .binary, .path = try arena.allocator().print(".zig-cache/tmp/{s}/{s}", .{ tmp.sub_path, name }) },
        });
        try testing.expectEqual(run.Refusal{ .pin = .{ .field = .threads, .cause = error.PinUnavailable } }, report.refusals[0].?);
        try testing.expectEqual(sched.Status.cancelled, report.statuses[0]);
        try testing.expectEqual(@as(usize, 0), report.results[0].npoints);
        try testing.expectEqual(@as(usize, 0), report.results[0].data.len);
        try testing.expect(report.results[0].varnames.len >= 1);
    }
}

test "an AC sensitivity evaluates the circuit at two moved points per exact parameter, and once and for all at four per unknown of a device" {
    // Oracle: the count by hand. Beyond a DC sensitivity's work, the AC one evaluates every
    // instance at the operating point, at x +- h dx/dp for each exact parameter, the
    // reference circuit's two sources: five points; and at the four points of
    // `changed.offsets` for each of the 3 unknowns of the square law, the 3 of the
    // transistor and the 2 of the capacitor, one device each, however many fields ask.
    if (!probe.enabled) return;
    const gpa = testing.allocator;
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const output_unknown: core.UnknownId = .from(4);
    const rows = [_]sens.Params{
        .{ .output = output_unknown },
        .{ .output = output_unknown, .alternating = .{ .source = .from(1), .sweep = .{ .points = 2, .start = 1e3, .stop = 1e4 } } },
    };
    var evaluated: [rows.len]u64 = undefined;
    for (&evaluated, 0..) |*items, row| {
        var ledger: probe.Ledger = try .init(gpa, 1, 2);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("sens"), .params = @intCast(row) }},
            .parameters = .{ .op = &.{.{}}, .sens = &rows },
            .machine = &machine,
        });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
        items.* = evaluations(ledger, 2);
    }
    var instances: u64 = 0;
    for (circuit.batches) |batch| instances += batch.instance_count;
    try testing.expectEqual(5 * instances + 4 * (3 + 3 + 2), evaluated[1] - evaluated[0]);
}

test "every model that sums a charge along the path is known, by itself and by its kernels, and a card without the charge is not refused" {
    // Oracle: the state a compiler generates (`Layout.state_count`; another than VerA may need none for a model, which then sums nothing), model by model, and for each kind of it ngspice 47's settled transient at 1 GHz against
    // harmonic balance, which holds what a device remembers: 0.1127 V at a MESFET's gate for 0.1279, 0.0943 at a HEMT's for 0.0698, 0.1010 at a level 2
    // JFET's for 0.0534; HICUM, VBIC, BSIM4, BSIM3 and the JFET of level 1 the same in both to five digits (docs/DECISIONS.md M20).
    const summing = [_][]const u8{ "asmesd", "asmesd_dio", "hfet1", "hfet2", "jfet2", "mes", "mesa", "mextram_t", "mos1", "mos2", "mos3", "mos6", "mos9" };
    for (std.enums.values(device.Kind)) |kind| {
        const model = @tagName(device.modelOfKernel(kind));
        errdefer std.debug.print("{t}, a kernel or the model {s}\n", .{ kind, model });
        const known = for (summing) |name| {
            if (std.mem.eql(u8, name, model)) break true;
        } else false;
        try testing.expectEqual(known and (!isBare(model) or device.layoutOf(kind).state_count > 0), device.sumsCharge(kind));
    }
    const gpa = testing.allocator;
    for ([_][]const u8{ "mes", "mes", "jfet2", "jfet2", "mesa", "hfet1", "hfet2", "jfet" }, [_]f64{ 1e-12, 0, 1e-12, 0, 0, 0, 0, 1e-12 }, [_]bool{ true, false, true, false, true, true, true, false }) |name, farads, of_path| {
        const kind = std.meta.stringToEnum(device.Kind, name) orelse continue;
        const card = try device.prepare(gpa, kind, if (farads == 0) &.{} else &.{.{ .name = "cgs", .value = farads }}, &.{});
        defer gpa.free(card);
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 2, .batches = 1 });
        const drain = b.node("d");
        const gate = b.node("g");
        b.voltageSource(drain, core.circuit.ground, 1);
        b.voltageSource(gate, core.circuit.ground, -1);
        const transistor = try device.productionCard(&b, kind, card, 1);
        try transistor.instance(&b, &.{ drain, gate, core.circuit.ground }, &.{});
        var circuit = try b.finish();
        defer circuit.deinit();
        errdefer std.debug.print("{s} with {e} F\n", .{ name, farads });
        try testing.expectEqual(of_path, try device.chargeOfPath(gpa, circuit.batches[0]));
    }
}
