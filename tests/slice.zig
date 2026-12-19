//! Suite: the slice, the DC operating point of the shared example through
//! the whole spine (scheduler, planner, analysis, technique, solvers and
//! kernels), against the research collection's numbers and against
//! certificates that use none of the code under test.
//! Cites: build brief 4.10 (the oracle table) and build order step 5;
//! circuit-sim-by-hand `00-shared-example.md` sections 3, 4 and 5 through
//! `fixtures/operating_points.zon` and `fixtures/devices.zon`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const plan = @import("plan");
const run = @import("run");
const op = @import("analyses").Module(.op);
const shared_example = @import("shared_example.zig");
const Circuit = core.circuit.Circuit;

/// The collection's operating points, from `fixtures/generate.py`.
const fixture: Fixture = @import("fixtures/operating_points.zon");

const Fixture = struct {
    source: []const u8,
    models_sha256: []const u8,
    variants: []const struct {
        variant: shared_example.Variant,
        nodes: []const struct { name: []const u8, volts: f64 },
        inductor_current: ?f64,
    },
};

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// SPICE's defaults, and a tight set whose bound sees an error of a few nanovolts.
const tight: core.Accuracy = .{ .reltol = 1e-9, .vntol = 1e-12, .abstol = 1e-15 };

test "the operating point of the shared example and of each variant matches the collection" {
    // Oracle: `fixtures/operating_points.zon`, generated from the collection's models.py
    // (`dcop`), s04_ac.py (feedback) and s05_hb.py (diode bench), each solved to 1e-13.
    // Bound: a lane is accepted when its last step moved every unknown by at most
    // reltol |x| + vntol, and Newton's step past that point is smaller still, so each node
    // lies within that of the collection's value; checked at the defaults and at `tight`.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    for (fixture.variants) |expected| for ([_]core.Accuracy{ .{}, tight }) |accuracy| {
        var circuit = try shared_example.build(gpa, expected.variant);
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var ledger: probe.Ledger = try .init(gpa, 2, 1);
        defer ledger.deinit(gpa);
        const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{
            .circuit = &circuit,
            .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }},
            .parameters = .{ .op = &.{.{}} },
            .accuracy = accuracy,
            .machine = &machine,
            .overrides = .{ .linear = .dense_lu },
        });
        try testing.expectEqual(@as(?run.Refusal, null), report.refusals[0]);
        try testing.expectEqual(.complete, report.statuses[0]);
        const result = report.results[0];
        for (expected.nodes) |node| {
            const got = valueOf(result, node.name);
            try testing.expectApproxEqAbs(node.volts, got, accuracy.reltol * @abs(node.volts) + accuracy.vntol);
        }
    };
}

/// The value of the node named `name` in an operating-point result.
fn valueOf(result: core.Result, name: []const u8) f64 {
    var buffer: [32]u8 = undefined;
    const label = std.fmt.bufPrint(&buffer, "v({s})", .{name}) catch unreachable;
    for (result.varnames, result.data) |varname, value| if (std.mem.eql(u8, varname, label)) return value;
    unreachable;
}
