//! What the suite `tests/window.zig` checks a window of time steps with: a
//! circuit's session without the spine, and the certificate of a transient
//! from its published points alone.
//! Cites: ngspice `niconv.c`, `cktterr.c` and `dctran.c` through
//! `solver.integrate`; docs/DECISIONS.md TW2 and TW10.
//!
//! Contents:
//! - `pub const Bench = struct`: the parts of a session.
//!     - `pub fn init(gpa: Allocator, io: std.Io, circuit: *const Circuit) !Bench`
//!     - `pub fn deinit(bench: *Bench, gpa: Allocator) void`
//!     - `pub fn context(bench: *Bench, circuit: *const Circuit) tran.Context(technique)`
//! - `pub const Certificate = struct`: what the certificate found.
//! - `pub fn laneOf(params: tran.Params) clock.Lane`
//! - `pub const Checks = enum`: whether each step is checked, or only measured.
//! - `pub fn certify(gpa: Allocator, io: std.Io, circuit: *const Circuit, params: tran.Params, data: []const f64, checks: Checks) !Certificate`

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const probe = @import("probe");
const solver = @import("solver");
const assembly = @import("assembly");
const events = @import("events");
const technique = @import("techniques").Module(.charge_flux_mna);
const tran = @import("analyses").Module(.tran);
const Circuit = core.circuit.Circuit;
const newton = solver.nonlinear.newton;
const clock = solver.integrate.clock;
const Past = solver.integrate.past.Past;

/// The parts of a session the certificate and the bare window run on.
pub const Bench = struct {
    pool: exec.Pool,
    ledger: probe.Ledger,
    layout: assembly.Layout,
    system: technique.System,
    symbolic: solver.linear.sparse_lu.Symbolic,

    pub fn init(gpa: Allocator, io: std.Io, circuit: *const Circuit) !Bench {
        var bench: Bench = undefined;
        bench.pool = try .init(gpa, io, 1);
        errdefer bench.pool.deinit(gpa);
        bench.ledger = try .init(gpa, 1, 1);
        errdefer bench.ledger.deinit(gpa);
        bench.layout = try .init(gpa, circuit);
        errdefer bench.layout.deinit(gpa);
        bench.system = try technique.unknowns(gpa, circuit, bench.layout);
        errdefer bench.system.deinit();
        bench.symbolic = try .init(gpa, bench.system.conductance.pattern, .minimum_degree);
        return bench;
    }

    pub fn deinit(bench: *Bench, gpa: Allocator) void {
        bench.symbolic.deinit(gpa);
        bench.system.deinit();
        bench.layout.deinit(gpa);
        bench.ledger.deinit(gpa);
        bench.pool.deinit(gpa);
    }

    pub fn context(bench: *Bench, circuit: *const Circuit) tran.Context(technique) {
        return .{
            .circuit = circuit,
            .layout = bench.layout,
            .system = &bench.system,
            .linear = .{ .member = .{ .sparse_lu = .{ .symbolic = &bench.symbolic } } },
            .accuracy = .{},
            .pool = &bench.pool,
            .width = .w4,
            .site = .{ .io = bench.pool.io, .ledger = &bench.ledger, .worker = 0, .query = .from(0) },
        };
    }
};

/// Whether `certify` checks each step by ngspice's rules, or only measures.
pub const Checks = enum { each_step, distance_only };

/// What the certificate found.
pub const Certificate = struct {
    /// Steps that end before the clock's own proposal.
    cut: u32,
    /// The largest distance in volts of a published voltage from the same
    /// grid solved to convergence, with its unknown and time.
    added: f64,
    unknown: u32 = 0,
    time: f64 = 0,
    /// The root mean square of those distances, over the voltages and, by
    /// step, over time.
    rms: f64 = 0,
};

/// One circuit's Newton system at one step, built by the loop's own pieces.
const System = struct {
    bench: *Bench,
    circuit: *const Circuit,
    stage: assembly.Stage,
    planes: technique.Planes,
    numeric: solver.linear.direct.Numeric,
    jacobian_step: []f64,
    volts: []f64,
    /// The offset with every source at zero.
    base: []const f64,

    /// Planes from `own`, the factor from `gpa`, for the caller to free.
    fn init(gpa: Allocator, own: Allocator, bench: *Bench, circuit: *const Circuit) !System {
        var system: System = .{
            .bench = bench,
            .circuit = circuit,
            .stage = try .init(own, circuit, bench.layout, 1, .none),
            .planes = try .init(own, &bench.system, 1),
            .numeric = undefined,
            .jacobian_step = try own.alloc(f64, bench.system.conductance.pattern.slotCount()),
            .volts = try own.alloc(f64, circuit.voltage_sources.volts.len),
            .base = undefined,
        };
        const zeros = try own.alloc(f64, circuit.unknown_count + 1);
        @memset(zeros, 0);
        @memset(system.volts, 0);
        const site = bench.context(circuit).site;
        assembly.linearize(.step_size, circuit, bench.layout, &system.stage, zeros, &bench.pool, .w4, site);
        technique.stampLinear(&bench.system, circuit, system.stage, &system.planes, system.volts, &bench.pool, .w4, site);
        system.base = try own.dupe(f64, system.planes.offset);
        system.numeric = try .init(gpa, bench.context(circuit).linear, 1);
        return system;
    }

    /// The devices at `x`, unlimited.
    fn evaluate(system: *System, x: []const f64) void {
        const bench = system.bench;
        assembly.seedLimits(system.circuit, bench.layout, &system.stage, x, &bench.pool);
        assembly.linearize(.iteration, system.circuit, bench.layout, &system.stage, x, &bench.pool, .w4, bench.context(system.circuit).site);
    }

    /// The step that ends at `at` with `weight` on its new charges.
    fn standAt(system: *System, at: f64, weight: []const f64) void {
        const bench = system.bench;
        const sources = system.circuit.voltage_sources;
        technique.stampCompanion(&bench.system, &system.planes, weight, system.jacobian_step, &bench.pool, .w4);
        core.circuit.waveform.valuesAt(sources.shapes, sources.parameter_starts, sources.parameters, &.{at}, &.{std.math.maxInt(u32)}, &.{0}, system.volts);
        technique.stampSources(&bench.system, &system.planes, system.base, system.volts);
    }

    /// One Newton iteration at `x` against the past `history` holds: its update into `dx`.
    fn iterate(system: *System, gpa: Allocator, x: []const f64, weight: []const f64, history: []const f64, dx: []f64) !void {
        const bench = system.bench;
        const context = bench.context(system.circuit);
        system.evaluate(x);
        technique.assembleTransient(&bench.system, system.stage, &system.planes, x[0..dx.len], .{ .weights = weight, .jacobian_step = system.jacobian_step, .history = history }, &bench.pool, .w4, context.site);
        _ = try solver.linear.direct.factor(context.linear, &system.numeric, .{ .jacobian = system.planes.jacobian, .jacobian_step = system.jacobian_step, .weights = weight }, .{}, gpa, &bench.pool, .w4);
        for (dx, system.planes.residual) |*entry, residual| entry.* = -residual;
        try solver.linear.direct.solve(context.linear, &system.numeric, dx, gpa, &bench.pool, .w4);
    }
};

/// How far, as a share of a step, its end may stand from the certificate's
/// own proposal, whose bounds come from the published charges.
const bound_slack = 0.02;
/// The most iterations a step may take to converge fully.
const converge_max = 40;
/// Volts under which a further update is rounding, and under which one
/// that stops falling is.
const converged_volts = 1e-11;
const rounding_volts = 1e-9;

/// The lane of a transient that takes ngspice's grid.
pub fn laneOf(params: tran.Params) clock.Lane {
    return .{ .end = params.end, .print_step = params.print_step, .grid = .of(solver.integrate.policy.stepMax(params.step_max, params.print_step, params.end)), .kind = .ngspice, .method = params.method, .corner = params.corner() };
}

/// Solves the grid of `data` (time, then the unknowns) again, every step to
/// convergence from its own past, and measures the distance; under
/// `.each_step` also checks each point as `every accepted step` says.
pub fn certify(gpa: Allocator, io: std.Io, circuit: *const Circuit, params: tran.Params, data: []const f64, checks: Checks) !Certificate {
    const n: usize = circuit.unknown_count;
    var bench: Bench = try .init(gpa, io, circuit);
    defer bench.deinit(gpa);
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const own = memory.allocator();
    var system: System = try .init(gpa, own, &bench, circuit);
    defer system.numeric.deinit(gpa);
    const pool = &bench.pool;
    var rows: Past = try .init(own, @intCast(n), 1);
    var exact: Past = try .init(own, @intCast(n), 1);
    var bounding: assembly.StepCharges = try .init(own, circuit, bench.layout, 1);
    var state: newton.State = try .init(own, 1, 2);
    const x = try own.alloc(f64, n + 1);
    const dx = try own.alloc(f64, n);
    const history = try own.alloc(f64, n);
    const lane = laneOf(params);
    var starts: [2]u32 = undefined;
    const breakpoints = try events.breakpoints.gather(own, circuit, &.{.{ .end = lane.end, .merge = lane.grid.merge, .corner = lane.corner }}, &starts);

    x[n] = 0;
    @memcpy(x[0..n], data[1..][0..n]);
    system.evaluate(x);
    technique.charges(&bench.system, system.stage, &system.planes, x[0..n], dx, pool, .w4);
    rows.start(dx);
    exact.start(dx);
    bounding.start(circuit, system.stage, x, pool, .w4);

    var grid: clock.State = .init(lane, breakpoints[0]);
    var found: Certificate = .{ .cut = 0, .added = 0 };
    const points = data.len / (n + 1);
    for (1..points) |point| {
        const at = data[point * (n + 1)];
        const published = data[point * (n + 1) + 1 ..][0..n];
        @memcpy(x[0..n], published);
        var attempt, var weights = clock.propose(lane, breakpoints[0..starts[1]], grid);
        if (attempt.target != at) {
            // The run judged its step before the last update, the certificate after it.
            if (checks == .each_step) try testing.expect(at < attempt.target + bound_slack * attempt.step);
            found.cut += @intFromBool(at < attempt.target - bound_slack * attempt.step);
            grid.proposed = at - grid.time;
            attempt, weights = clock.propose(lane, breakpoints[0..starts[1]], grid);
            try testing.expectApproxEqRel(at, attempt.target, 1e-14);
            attempt.target = at;
        }
        const weight = [1]f64{weights.current};
        const columns: [4][]const f64 = .{ &.{weights.previous}, &.{weights.before}, &.{weights.slope}, &.{0} };
        system.standAt(at, &weight);

        solver.integrate.companion.history(pool, .w4, columns, rows.reads(), history);
        try system.iterate(gpa, x, &weight, history, dx);
        state.verdicts[0] = .active;
        state.iterations[0] = 1;
        state.limited[0] = false;
        newton.accept(&state, x[0..n], dx, bench.system.voltage, .of(.{}), pool, .w4);
        if (checks == .each_step) try testing.expectEqual(newton.Verdict.converged, state.verdicts[0]);
        technique.charges(&bench.system, system.stage, &system.planes, x[0..n], rows.at[0], pool, .w4);
        rows.rate(&weight, history, pool, .w4);
        bounding.measure(circuit, system.stage, x, columns, &weight, pool, .w4);
        var bound: [2][1]f64 = undefined;
        for (&bound, [_]u8{ attempt.order, 2 }) |*out, order| solver.integrate.policy.bounds(lane.method, &.{order}, .{
            .charges = .{ bounding.past.at[0], bounding.past.at[1], bounding.past.at[2], bounding.past.at[3] },
            .rates = bounding.past.rates,
            .steps = .{ &.{attempt.step}, &.{attempt.taken}, &.{attempt.taken_before} },
            .lane_count = 1,
        }, .{}, out, pool, .w4);
        grid, const result = clock.verdict(lane, breakpoints[0..starts[1]], attempt, .{ .converged = true, .bound = if (checks == .each_step) bound[0][0] else @max(bound[0][0], 0.91 * attempt.step), .promoted = bound[1][0] });
        try testing.expectEqual(clock.Result.accepted, result);
        rows.accept(&.{true});
        bounding.past.accept(&.{true});

        solver.integrate.companion.history(pool, .w4, columns, exact.reads(), history);
        var least = std.math.inf(f64);
        for (0..converge_max) |_| {
            try system.iterate(gpa, x, &weight, history, dx);
            var furthest: f64 = 0;
            for (dx, bench.system.voltage) |step, is_voltage| if (is_voltage) {
                furthest = @max(furthest, @abs(step));
            };
            // Or once it no longer falls: the rounding of `w Q` at a step of femtoseconds.
            if (furthest < converged_volts or (furthest < rounding_volts and furthest > least / 2)) break;
            least = @min(least, furthest);
            for (x[0..n], dx) |*value, step| value.* += step;
        } else return error.StepDidNotConverge;
        technique.charges(&bench.system, system.stage, &system.planes, x[0..n], exact.at[0], pool, .w4);
        exact.rate(&weight, history, pool, .w4);
        exact.accept(&.{true});
        var squares: f64 = 0;
        var voltages: f64 = 0;
        for (published, x[0..n], bench.system.voltage, 0..) |value, want, is_voltage, unknown| if (is_voltage) {
            const apart = @abs(value - want);
            squares += apart * apart;
            voltages += 1;
            if (apart > found.added) {
                found.added = apart;
                found.unknown = @intCast(unknown);
                found.time = at;
            }
        };
        found.rms += attempt.step * squares / voltages;
    }
    try testing.expectEqual(clock.Status.done, grid.status);
    found.rms = @sqrt(found.rms / params.end);
    return found;
}
