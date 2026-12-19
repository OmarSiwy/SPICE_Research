//! Suite: the slice, the DC operating point of the shared example through
//! the whole spine (scheduler, planner, analysis, technique, solvers and
//! kernels), against the research collection's numbers and against
//! certificates that use none of the code under test: an independent KCL
//! residual, the scaled residual of every linear solve, and three
//! metamorphic relations.
//! Cites: build brief 4.10 (the oracle table) and build order step 5;
//! circuit-sim-by-hand `00-shared-example.md` sections 2 to 5 through
//! `fixtures/operating_points.zon` and `fixtures/devices.zon`.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const device = @import("device");
const solver = @import("solver");
const assembly = @import("assembly");
const registry = @import("registry");
const plan = @import("plan");
const run = @import("run");
const op = @import("analyses").Module(.op);
const technique = @import("techniques").Module(.charge_flux_mna);
const shared_example = @import("shared_example.zig");
const sparse_lu = solver.linear.sparse_lu;
const Circuit = core.circuit.Circuit;
const NodeId = core.circuit.NodeId;
const ground = core.circuit.ground;
const Nodes = shared_example.Nodes;

/// The collection's operating points, from `fixtures/generate.py`.
const fixture: Fixture = @import("fixtures/operating_points.zon");
/// `f`, `q`, `G` and `C` of the collection at its operating point.
const planes_fixture: PlanesFixture = @import("fixtures/devices.zon");

const Fixture = struct {
    source: []const u8,
    models_sha256: []const u8,
    variants: []const struct {
        variant: shared_example.Variant,
        nodes: []const struct { name: []const u8, volts: f64 },
        inductor_current: ?f64,
    },
};

/// The part of `fixtures/devices.zon` this suite reads.
const PlanesFixture = struct {
    source: []const u8,
    models_sha256: []const u8,
    cases: []const struct { kind: device.Kind, label: []const u8, card: []const f64, inputs: []const f64, outputs: []const f64, noise: []const f64 },
    circuit: struct { x: [4]f64, f: [4]f64, q: [4]f64, g: [16]f64, c: [16]f64 },
};

/// A host with no card: every plan runs on the CPU.
const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };

/// One lane, session row 0, at parameter row 0: how a test drives `op.Batch` alone.
const one_lane: registry.analysis.Lanes = .{ .rows = &.{.from(0)}, .queries = &.{.{ .analysis = 0, .params = 0 }} };

/// SPICE's defaults, and a tight set whose bound sees an error of a few nanovolts.
const tight: core.Accuracy = .{ .reltol = 1e-9, .vntol = 1e-12, .abstol = 1e-15 };

/// The device layout, technique system and symbolic factor of one
/// circuit, and the operating-point context over them: what the spine
/// builds in its symbolic step, built here to drive `op.Batch` directly.
const Topology = struct {
    layout: assembly.Layout,
    system: technique.System,
    symbolic: sparse_lu.Symbolic,
    ledger: probe.Ledger,

    fn init(gpa: Allocator, circuit: *const Circuit) !Topology {
        var layout: assembly.Layout = try .init(gpa, circuit);
        errdefer layout.deinit(gpa);
        var system = try technique.unknowns(gpa, circuit, layout);
        errdefer system.deinit();
        var symbolic: sparse_lu.Symbolic = try .init(gpa, system.conductance.pattern, .minimum_degree);
        errdefer symbolic.deinit(gpa);
        return .{ .layout = layout, .system = system, .symbolic = symbolic, .ledger = try .init(gpa, 1, 1) };
    }

    fn deinit(topology: *Topology, gpa: Allocator) void {
        topology.ledger.deinit(gpa);
        topology.symbolic.deinit(gpa);
        topology.system.deinit();
        topology.layout.deinit(gpa);
    }

    fn context(topology: *Topology, circuit: *const Circuit, accuracy: core.Accuracy, pool: *exec.Pool) op.Context(technique) {
        return .{
            .circuit = circuit,
            .layout = topology.layout,
            .system = &topology.system,
            .linear = .{ .sparse_lu = &topology.symbolic },
            .accuracy = accuracy,
            .pool = pool,
            .width = .w1,
            .site = .{ .io = testing.io, .ledger = &topology.ledger, .worker = 0, .query = .from(0) },
        };
    }
};

/// How a test builds its own copy of the shared example.
const Variation = struct {
    /// Create the five nodes in reverse order, so every node is another unknown.
    reverse_nodes: bool = false,
    /// Add the elements in reverse order, so every slot sums in another order.
    reverse_elements: bool = false,
    /// Multiply every current the circuit carries at a given bias by this.
    scale: f64 = 1,
};

// ---- private ----

/// Runs one operating point of `circuit` through the spine on `pool`,
/// under the planner's default linear solver or `linear` pinned, and
/// returns its result, which lives in `arena`.
fn operatingPoint(gpa: Allocator, arena: Allocator, circuit: *const Circuit, accuracy: core.Accuracy, pool: *exec.Pool, linear: ?plan.Linear) !core.Result {
    var ledger: probe.Ledger = try .init(gpa, pool.workerCount(), 1);
    defer ledger.deinit(gpa);
    const report = try run.run(gpa, arena, testing.io, pool, &ledger, .{
        .circuit = circuit,
        .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }},
        .parameters = .{ .op = &.{.{}} },
        .accuracy = accuracy,
        .machine = &machine,
        .overrides = .{ .linear = linear },
    });
    try testing.expectEqual(@as(?run.Refusal, null), report.refusals[0]);
    try testing.expectEqual(linear orelse .sparse_lu, report.plans[0].what.linear);
    try testing.expectEqual(.complete, report.statuses[0]);
    return report.results[0];
}

/// The value of the variable labelled `label` in an operating-point result.
fn valueOf(result: core.Result, label: []const u8) f64 {
    for (result.varnames, result.data) |varname, value| if (std.mem.eql(u8, varname, label)) return value;
    unreachable;
}

/// The voltage of the node named `name`.
fn voltageOf(result: core.Result, name: []const u8) f64 {
    var buffer: [32]u8 = undefined;
    return valueOf(result, std.fmt.bufPrint(&buffer, "v({s})", .{name}) catch unreachable);
}

/// The inductor's current: the result's one internal unknown.
fn inductorCurrent(result: core.Result) f64 {
    for (result.varnames, result.data) |varname, value| if (std.mem.startsWith(u8, varname, "i(batch")) return value;
    unreachable;
}

/// The unknowns of the collection's reduced system, `[v_d, v_e, v_o, i_L]`.
fn reduced(circuit: *const Circuit) [4]u32 {
    for (circuit.batches) |batch| {
        if (device.kindOf(batch) == .lrs) return .{ Nodes.d.index(), Nodes.e.index(), Nodes.out.index(), batch.internal(0, 0).index() };
    }
    unreachable;
}

/// Entry (`row`, `column`) of a matrix plane of one lane, zero off the pattern.
fn entry(pattern: core.pattern.Pattern, values: []const f64, row: u32, column: u32) f64 {
    for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        if (pattern.row_of[slot].index() == row) return values[slot];
    }
    return 0;
}

/// Solves the reference circuit to convergence through `op.Batch`, lane by
/// lane at width 1, and calls `check(batch, iteration)` after every iteration.
fn solveStepping(gpa: Allocator, accuracy: core.Accuracy, check: anytype) !void {
    var circuit = try shared_example.build(gpa, .reference);
    defer circuit.deinit();
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var topology: Topology = try .init(gpa, &circuit);
    defer topology.deinit(gpa);
    const context = topology.context(&circuit, accuracy, &pool);
    var batch: op.Batch(technique) = try .init(gpa, context, 1);
    defer batch.deinit(gpa);
    batch.prepare(context, one_lane, &.{.{}});
    batch.stampStepSize(context);
    const options: solver.nonlinear.newton.Options = .of(accuracy, accuracy.itl1);
    var iteration: u16 = 0;
    while (batch.state.running()) : (iteration += 1) {
        try batch.iterate(gpa, context, iteration, options);
        try check.after(&circuit, &topology, &batch, &pool);
    }
    try testing.expectEqual(solver.nonlinear.newton.Verdict.converged, batch.state.verdicts[0]);
}

/// The shared example of section 1 built as `variation` says: the same
/// circuit, with its nodes or elements in another order, or every current
/// scaled by `variation.scale` (each conductance, transconductance and
/// saturation current times it, each resistance and inductance over it), which
/// leaves every node voltage where it was.
fn buildVaried(gpa: Allocator, variation: Variation) !Circuit {
    var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 5, .name_bytes = 16, .voltage_sources = 2, .batches = 6 });
    errdefer b.deinit();
    const names = [5][]const u8{ "vdd", "g", "d", "e", "out" };
    var nodes: [5]NodeId = undefined;
    for (0..5) |at| {
        const index = if (variation.reverse_nodes) 4 - at else at;
        nodes[index] = b.node(names[index]);
    }
    const vdd, const g, const d, const e, const out = nodes;
    const k = variation.scale;
    const rd = try device.card(&b, .rt, .{ .tc1 = 1e-3 }, 1);
    const m1 = try device.card(&b, .sql, .{ .vth = 0.5, .lambda = 0.05, .gamma = 2.0 / 3.0 }, 1);
    const q1 = try device.card(&b, .em1, .{ .bf = 100, .br = 2 }, 1);
    const r = try device.card(&b, .rt, .{}, 2);
    const l1 = try device.card(&b, .lrs, .{}, 1);
    const c1 = try device.card(&b, .cnl, .{ .a = 0.1 }, 1);
    for (0..8) |at| {
        switch (if (variation.reverse_elements) 7 - at else at) {
            0 => b.voltageSource(vdd, ground, 5.0),
            1 => rd.instance(&b, .{ vdd, d }, .{ .r0 = 4e3 / k }),
            2 => m1.instance(&b, .{ d, g, ground }, .{ .k = 2e-3 * k }),
            3 => q1.instance(&b, .{ vdd, d, e }, .{ .is = 1e-14 * k }),
            4 => r.instance(&b, .{ if (variation.reverse_elements) out else e, ground }, .{ .r0 = 1e3 / k }),
            5 => l1.instance(&b, .{ e, out }, .{ .l = 1e-3 / k, .rs = 10 / k }),
            6 => r.instance(&b, .{ if (variation.reverse_elements) e else out, ground }, .{ .r0 = 1e3 / k }),
            7 => {
                c1.instance(&b, .{ out, ground }, .{ .c0 = 100e-9 * k });
                b.voltageSource(g, ground, 1.0);
            },
            else => unreachable,
        }
    }
    return b.finish();
}

test "the operating point of the shared example and of each variant matches the collection" {
    // Oracle: `fixtures/operating_points.zon`, generated from the collection's models.py
    // (`dcop`), s04_ac.py (feedback) and s05_hb.py (diode bench), each solved to 1e-13.
    // Bound: a lane is accepted when its last step moved every unknown by at most
    // reltol |x| + vntol (abstol for the inductor current), and Newton's step past that
    // point is smaller still, so each unknown lies within that of the collection's value;
    // checked at the defaults and at `tight`.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    for (fixture.variants) |expected| for ([_]core.Accuracy{ .{}, tight }) |accuracy| {
        var circuit = try shared_example.build(gpa, expected.variant);
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const result = try operatingPoint(gpa, arena.allocator(), &circuit, accuracy, &pool, null);
        for (expected.nodes) |node| {
            try testing.expectApproxEqAbs(node.volts, voltageOf(result, node.name), accuracy.reltol * @abs(node.volts) + accuracy.vntol);
        }
        if (expected.inductor_current) |current| {
            try testing.expectApproxEqAbs(current, inductorCurrent(result), accuracy.reltol * @abs(current) + accuracy.abstol);
        }
    };
}

test "G and C at the operating point match section 4" {
    // Oracle: `fixtures/devices.zon`, `G` and `Cm` of the collection's models.py at its
    // operating point. Ours are assembled at our own operating point, solved at `tight`:
    // an entry moves with the bias by at most its relative slope, under |dv| / V_T (the
    // exponential's) = 4e-9 / 0.0259 here, so the tolerance is 1e-6 relative with a floor
    // for the structural zeros.
    const gpa = testing.allocator;
    const Check = struct {
        fn after(circuit: *const Circuit, topology: *Topology, batch: *op.Batch(technique), pool: *exec.Pool) !void {
            if (batch.state.verdicts[0] != .converged) return;
            technique.capacitance(&topology.system, batch.stage, &batch.planes, pool, .w1);
            const block = reduced(circuit);
            for (block, 0..) |row, r| for (block, 0..) |column, c| {
                const g = entry(topology.system.conductance.pattern, batch.planes.jacobian, row, column);
                const capacitance = entry(topology.system.capacitance.pattern, batch.planes.capacitance, row, column);
                const want_g = planes_fixture.circuit.g[r * 4 + c];
                const want_c = planes_fixture.circuit.c[r * 4 + c];
                try testing.expectApproxEqAbs(want_g, g, 1e-6 * @abs(want_g) + 1e-15);
                try testing.expectApproxEqAbs(want_c, capacitance, 1e-6 * @abs(want_c) + 1e-21);
            };
        }
    };
    try solveStepping(gpa, tight, Check);
}

test "an independent KCL residual at the solution is within what the acceptance test allows" {
    // Oracle: the circuit's equations of section 3, written here from the model equations
    // of section 2 with `@exp`, at the published unknowns: no device kernel, staging cell,
    // pull map or plane. Bound: the accepted point is the one the last step was taken
    // from, so its residual is the last step times `J`, each |dx_j| at most
    // reltol |x_j| + vntol (or abstol): |f_i| <= sum_j |G_ij| tol_j, with the collection's
    // `G`, plus a rounding floor of 1e-16 A.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    for ([_]core.Accuracy{ .{}, tight }) |accuracy| {
        var circuit = try shared_example.build(gpa, .reference);
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const result = try operatingPoint(gpa, arena.allocator(), &circuit, accuracy, &pool, null);
        const x = [4]f64{ voltageOf(result, "d"), voltageOf(result, "e"), voltageOf(result, "out"), inductorCurrent(result) };
        const vdd = voltageOf(result, "vdd");
        const vin = voltageOf(result, "g");
        const vt = 1.380649e-23 * 300.0 / 1.602176634e-19;
        const vov = vin - 0.5;
        const drain = 0.5 * 2e-3 * vov * vov * (1 + 0.05 * x[0]);
        const forward = 1e-14 * (@exp((x[0] - x[1]) / vt) - 1);
        const reverse = 1e-14 * (@exp((x[0] - vdd) / vt) - 1);
        const collector = forward - reverse * (1 + 1.0 / 2.0);
        const base = forward / 100 + reverse / 2;
        const residual = [4]f64{
            (x[0] - vdd) / 4e3 + drain + base,
            x[1] / 1e3 - (collector + base) + x[3],
            -x[3] + x[2] / 1e3,
            -(x[1] - x[2]) + 10 * x[3],
        };
        try testing.expect(x[0] - vin >= vov); // M1 is in saturation, as section 4 says.
        for (residual, 0..) |row, r| {
            var bound: f64 = 1e-16;
            for (x, 0..) |value, c| {
                const floor = if (c == 3) accuracy.abstol else accuracy.vntol;
                bound += @abs(planes_fixture.circuit.g[r * 4 + c]) * (accuracy.reltol * @abs(value) + floor);
            }
            try testing.expect(@abs(row) <= bound);
        }
        try testing.expectApproxEqAbs(@as(f64, 5), vdd, accuracy.reltol * 5 + accuracy.vntol);
        try testing.expectApproxEqAbs(@as(f64, 1), vin, accuracy.reltol + accuracy.vntol);
    }
}

test "the scaled residual of every linear solve, recomputed from J, is within the backward-error bound" {
    // Oracle: J dx + r recomputed after every Newton iteration with a plain loop over the
    // Jacobian's slots, which uses no factor, against the backward-error bound of
    // Gaussian elimination (Higham, Accuracy and Stability, theorem 9.3: |dJ| <=
    // gamma_3n |L||U|) with threshold pivoting's |l| <= 1/pivrel, ||L|| <= 1 + (n - 1) /
    // pivrel and ||U|| <= n growth max|J|: ||J dx + r|| <= 3 n eps ||L|| ||U|| ||dx||.
    const gpa = testing.allocator;
    const Check = struct {
        var solves: u32 = 0;
        fn after(circuit: *const Circuit, topology: *Topology, batch: *op.Batch(technique), pool: *exec.Pool) !void {
            _ = pool;
            const pattern = topology.system.conductance.pattern;
            const n = circuit.unknown_count;
            var residual_norm: f64 = 0;
            var largest: f64 = 0;
            var step_norm: f64 = 0;
            for (0..n) |row| {
                var sum = batch.planes.residual[row];
                for (0..n) |column| {
                    const value = entry(pattern, batch.planes.jacobian, @intCast(row), @intCast(column));
                    sum += value * batch.step[column];
                    largest = @max(largest, @abs(value));
                }
                residual_norm = @max(residual_norm, @abs(sum));
                step_norm = @max(step_norm, @abs(batch.step[row]));
            }
            const growth = @max(batch.numeric.growth()[0], 1);
            const size: f64 = @floatFromInt(n);
            const lower_norm = 1 + (size - 1) / tight.pivrel;
            try testing.expect(!batch.numeric.singular()[0]);
            try testing.expect(residual_norm <= 3 * size * std.math.floatEps(f64) * lower_norm * size * growth * largest * step_norm);
            solves += 1;
        }
    };
    try solveStepping(gpa, tight, Check);
    try testing.expect(Check.solves >= 3);
}

test "the planner's default, sparse LU with replay, gives dense LU's operating point within the solve tolerance" {
    // Oracle: the same operating points under dense LU, pinned. Each run is accepted
    // within reltol |x| + vntol of the true point (abstol on a current), so the two agree
    // within twice that, for the shared example and each variant, at the defaults and at
    // `tight`.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 2);
    defer pool.deinit(gpa);
    for (fixture.variants) |expected| for ([_]core.Accuracy{ .{}, tight }) |accuracy| {
        var circuit = try shared_example.build(gpa, expected.variant);
        defer circuit.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const sparse = try operatingPoint(gpa, arena.allocator(), &circuit, accuracy, &pool, null);
        const dense = try operatingPoint(gpa, arena.allocator(), &circuit, accuracy, &pool, .dense_lu);
        for (dense.varnames, dense.data, sparse.data) |name, want, got| {
            const floor = if (name[0] == 'v') accuracy.vntol else accuracy.abstol;
            try testing.expectApproxEqAbs(want, got, 2 * (accuracy.reltol * @abs(want) + floor));
        }
    };
}

test "metamorphic: renamed nodes, reordered elements and currents scaled by k leave the answer within the solve tolerance" {
    // Oracle: the reference circuit's own operating point. Renumbering the nodes and
    // reordering the elements change no equation, only the order of sums and of pivots;
    // scaling every current by k = 3 (resistances over k, transconductance and
    // saturation currents times k) leaves every node voltage where it was and multiplies
    // every current by k. Bound: both runs were accepted within reltol |x| + vntol of the
    // true point (abstol on a current), so they agree within twice that, at `tight`.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var reference = try buildVaried(gpa, .{});
    defer reference.deinit();
    const want = try operatingPoint(gpa, arena.allocator(), &reference, tight, &pool, null);
    for ([_]Variation{ .{ .reverse_nodes = true }, .{ .reverse_elements = true }, .{ .scale = 3 } }) |variation| {
        var varied = try buildVaried(gpa, variation);
        defer varied.deinit();
        const got = try operatingPoint(gpa, arena.allocator(), &varied, tight, &pool, null);
        for ([_][]const u8{ "vdd", "g", "d", "e", "out" }) |node| {
            const v = voltageOf(want, node);
            try testing.expectApproxEqAbs(v, voltageOf(got, node), 2 * (tight.reltol * @abs(v) + tight.vntol));
        }
        const current = inductorCurrent(want) * variation.scale;
        try testing.expectApproxEqAbs(current, inductorCurrent(got), 2 * (tight.reltol * @abs(current) + tight.abstol));
    }
}
