//! Suite: the known gaps, in one table. A known gap is a body that is not
//! built, a stub or a missing piece of the incumbent. Each row names its
//! marker, the registered item of build brief 2.5 it belongs to (none for
//! the incumbent's own), the file that will hold the body, the ESpice file
//! or research script to adapt, the error its check fails with while the
//! gap is open, and the check: the test that holds once the body lands,
//! written against its oracle. One test runs every check. A check that
//! fails with its row's error is an expected failure; one that passes is an
//! unexpected pass and one that fails otherwise is a broken check, and both
//! fail the run, naming the marker, until the row is removed or fixed. The
//! names of the expected failures are compared with the table's names,
//! never counted. A second test checks that docs/TESTING.md lists exactly
//! these rows, rendered from the table; on a mismatch it prints the block
//! to paste. Nothing is ever skipped.
//! Cites: build brief 4.10 ("A stubbed body is never a skip"); ESpice
//! `AGENTS.md`, "Testing" (a known failure is a named marker; an unexpected
//! pass fails until the marker goes; name lists are compared, never counts).
//!
//! Contents: the gap table and its two tests.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const plan = @import("plan");
const documents = @import("documents");
const linear = @import("known_gaps/linear.zig");
const operating_point = @import("known_gaps/operating_point.zig");
const time = @import("known_gaps/time.zig");

/// One known gap.
const Gap = struct {
    /// The marker: the gap's name, as docs/TESTING.md and the body's doc comment write it.
    name: []const u8,
    /// The registered item it belongs to, or null for a piece of the incumbent.
    item: ?plan.Item,
    /// The file that will hold the body.
    body: []const u8,
    /// What to adapt: an ESpice file at its branch and commit, or a research script.
    source: []const u8,
    /// The error the check fails with while the gap is open.
    expected: anyerror,
    /// The test that holds once the body lands.
    check: *const fn (Allocator) anyerror!void,
};

/// Every known gap of the tree. Removing a body's stub without removing its
/// row fails the run, and so does a row whose check stops failing.
const gaps = [_]Gap{
    .{ .name = "sparse_lu", .item = null, .body = "`src/solver/linear/sparse_lu.zig`", .source = "ESpice `main` `src/solver/sparse_lu.zig`, `amd.zig` (9578555)", .expected = error.NotPorted, .check = linear.sparseLu },
    .{ .name = "lu_replay", .item = null, .body = "`src/solver/linear/lu_replay.zig`", .source = "ESpice `main` `src/solver/lu_replay.zig` (9578555)", .expected = error.NotPorted, .check = linear.luReplay },
    .{ .name = "planner_linear_solver", .item = null, .body = "`src/run/root.zig` (the dispatch of the sparse LU)", .source = "ESpice `main` `src/solver/sparse_lu.zig`, `lu_replay.zig` (9578555)", .expected = error.LaneFailed, .check = operating_point.plannerLinearSolver },
    .{ .name = "continuation_ladder", .item = null, .body = "`src/analysis/op.zig`", .source = "ESpice `main` `src/solver/converger.zig` (9578555); ngspice `cktop.c`", .expected = error.LaneFailed, .check = operating_point.continuationLadder },
    .{ .name = "deep_chain_cold_start", .item = null, .body = "`src/analysis/op.zig` (the continuation ladder) or `src/device/models/sql.zig` (MOS limiting)", .source = "ngspice `devsup.c` (`DEVfetlim`, `DEVlimvds`), `cktop.c`; ESpice `main` `src/solver/converger.zig` (9578555)", .expected = error.LaneFailed, .check = operating_point.deepChainColdStart },
    .{ .name = "ngspice_grid_policy", .item = null, .body = "`src/solver/integrate/policy.zig`", .source = "ESpice `development` `src/analysis/tran/integrator.zig`, `stepBound` (a5364cd); ngspice `cktterr.c`, `dctran.c`", .expected = error.NotBuilt, .check = time.gridPolicy },
    .{ .name = "nested_dissection", .item = .nested_dissection, .body = "`src/solver/linear/nested_dissection.zig`", .source = "ESpice `development` `src/solver/nd.zig` (a5364cd)", .expected = error.NotBuilt, .check = linear.nestedDissection },
    .{ .name = "step_machine", .item = .step_machine, .body = "`src/solver/integrate/step_machine.zig`", .source = "ESpice `development` `src/analysis/tran/trbdf2.zig` (a5364cd); round 2 `x5_step_machine.py`", .expected = error.NotBuilt, .check = time.stepMachine },
    .{ .name = "adjoint_sampled_noise", .item = .adjoint_sampled_noise, .body = "`src/solver/integrate/adjoint_noise.zig`", .source = "round 1 `e1_noise_mc.py`", .expected = error.NotBuilt, .check = time.adjointNoise },
    .{ .name = "torn_krylov", .item = .torn_krylov, .body = "`src/solver/linear/torn_krylov.zig`", .source = "ESpice `main` `src/solver/gmres.zig`, `bbd.zig` (9578555); round 4 `bigdesigns/run_design.py`", .expected = error.NotBuilt, .check = linear.tornKrylov },
    .{ .name = "bit_equal_bypass", .item = .bit_equal_bypass, .body = "`src/solver/nonlinear/bypass.zig`", .source = "round 3 `prelayout/p1_dedup.py`", .expected = error.NotBuilt, .check = operating_point.bitEqualBypass },
    .{ .name = "wave_order_start", .item = .wave_order_start, .body = "`src/solver/nonlinear/wave_order.zig`", .source = "round 3 `prelayout/p3_op.py`", .expected = error.NotBuilt, .check = operating_point.waveOrderStart },
    .{ .name = "warped_envelope", .item = .warped_envelope, .body = "`src/solver/integrate/warped_envelope.zig`", .source = "round 3 `timescales/s2_envelope.py`", .expected = error.NotBuilt, .check = time.warpedEnvelope },
};

/// The lines that open and close the generated block of docs/TESTING.md.
const block_begin = "<!-- known gaps: generated from the table in tests/known_gaps.zig; edit it there -->";
const block_end = "<!-- end of known gaps -->";

comptime {
    // Markers are unique: a name is the whole identity of a gap.
    for (gaps, 0..) |gap, index| for (gaps[0..index]) |earlier| {
        if (std.mem.eql(u8, gap.name, earlier.name)) @compileError("known gap '" ++ gap.name ++ "' is listed twice");
    };
}

// ---- private ----

/// Fails unless `expected` and `actual` hold the same names in the same
/// order, printing the names only one of them has.
fn expectSameNames(expected: []const []const u8, actual: []const []const u8) !void {
    var same = expected.len == actual.len;
    for (expected) |name| if (!contains(actual, name)) {
        std.debug.print("expected an open gap '{s}'\n", .{name});
        same = false;
    };
    for (actual) |name| if (!contains(expected, name)) {
        std.debug.print("unexpected open gap '{s}'\n", .{name});
        same = false;
    };
    if (same) for (expected, actual) |a, b| if (!std.mem.eql(u8, a, b)) {
        same = false;
    };
    if (!same) return error.GapNamesDiffer;
}

fn contains(names: []const []const u8, name: []const u8) bool {
    for (names) |candidate| if (std.mem.eql(u8, candidate, name)) return true;
    return false;
}

/// The table as docs/TESTING.md lists it: a header and one row per gap.
fn render(writer: *std.Io.Writer) !void {
    try writer.writeAll("| Marker | Registered item (brief 2.5) | Body | To adapt | Fails with |\n");
    try writer.writeAll("|---|---|---|---|---|\n");
    for (gaps) |gap| {
        try writer.print("| `{s}` | ", .{gap.name});
        if (gap.item) |item| {
            try writer.print("{d}, `{s}`", .{ @backingInt(item) + 1, @tagName(item) });
        } else {
            try writer.writeAll("the incumbent's");
        }
        try writer.print(" | {s} | {s} | `{s}` |\n", .{ gap.body, gap.source, @errorName(gap.expected) });
    }
}

test {
    _ = linear;
}

test "every known gap fails as its row says, and the open gaps are exactly the table's" {
    // Oracle: each row's check, which is the test that holds once its body lands. A
    // check that fails with its row's error is an open gap; the names of the open gaps
    // must equal the table's names, so an unexpected pass or a broken check fails the
    // run and is named.
    var open: std.ArrayList([]const u8) = .empty;
    defer open.deinit(testing.allocator);
    for (gaps) |gap| {
        if (gap.check(testing.allocator)) |_| {
            std.debug.print("known gap '{s}' passed: remove its row from tests/known_gaps.zig and its line from docs/TESTING.md\n", .{gap.name});
        } else |failure| {
            if (failure == gap.expected) {
                try open.append(testing.allocator, gap.name);
            } else {
                std.debug.print("known gap '{s}' failed with {s}, not {s}: its check is broken\n", .{ gap.name, @errorName(failure), @errorName(gap.expected) });
            }
        }
    }
    var table: [gaps.len][]const u8 = undefined;
    for (&table, gaps) |*name, gap| name.* = gap.name;
    try expectSameNames(&table, open.items);
}

test "docs/TESTING.md lists exactly the gaps of the table" {
    // Oracle: the table, rendered row by row; the document's generated block must
    // equal it line for line, so a gap added, removed or renamed in one place and not
    // the other fails here, naming the lines.
    const gpa = testing.allocator;
    var rendered: std.Io.Writer.Allocating = .init(gpa);
    defer rendered.deinit();
    try render(&rendered.writer);
    const start = std.mem.indexOf(u8, documents.testing, block_begin) orelse return error.BlockMissing;
    const stop = std.mem.indexOfPos(u8, documents.testing, start, block_end) orelse return error.BlockMissing;
    const listed = documents.testing[start + block_begin.len + 1 .. stop];
    if (!std.mem.eql(u8, rendered.written(), listed)) {
        std.debug.print("docs/TESTING.md's known gaps differ from the table; the block should read:\n{s}\n{s}{s}\n", .{ block_begin, rendered.written(), block_end });
        return error.DocumentStale;
    }
}
