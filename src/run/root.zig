//! The spine of a session: a circuit and a query table in, one result per
//! query out, written through the output layer. In order, each stage one
//! region: the requests and their schedule (`schedule`); per sparsity
//! pattern, the technique's system and the linear solver's symbolic part
//! (`symbolic`); per lane batch, the features and `place` (`plan`), then
//! the analysis, whose own spine opens `stamp_linear`, `evaluate`,
//! `assemble`, `factor`, `solve` and `converge` once per batch each time it
//! runs them; and at the end the results (`output`). Choices that pick
//! which work happens (the technique, the linear solver, the analysis) are
//! made here, once per batch; the stages below are straight loops. The
//! caller owns every allocation: scratch comes from `gpa` and is freed
//! before `run` returns; the report lives in `arena`.
//! Cites: build brief 4.5, 4.8, 4.9, 4.11 and build order step 5;
//! docs/ARCHITECTURE.md sections 3, 13 and 14.
//!
//! Contents:
//! - `pub const Parameters`: one parameter table per analysis, by name.
//! - `pub const Session = struct`: what one run is asked.
//! - `pub const Refusal = union(enum)`: why a lane batch did not run.
//! - `pub const Report = struct`: what one run returns, per query.
//! - `pub const Error`: why a run stopped.
//! - `pub fn tagOf(comptime name: []const u8) u16`: the analysis tag a query names.
//! - `pub fn run(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, ledger: *probe.Ledger, session: Session) Error!Report`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const solver = @import("solver");
const assembly = @import("assembly");
const output = @import("output");
const registry = @import("registry");
const techniques = @import("techniques");
const analyses = @import("analyses");
const sched = @import("sched");
const plan = @import("plan");
const features = @import("features.zig");
const sparse_lu = solver.linear.sparse_lu;
const dense_lu = solver.linear.dense_lu;
const direct = solver.linear.direct;
const Circuit = core.circuit.Circuit;

/// One parameter table per analysis, the field named as the analysis is:
/// `.{ .op = &points }`. A query's `params` is a row of its analysis's table.
pub const Parameters = @Struct(.auto, null, &analysisNames(), &parameterTables(), &@splat(.{}));

/// What one run is asked.
pub const Session = struct {
    circuit: *const Circuit,
    /// One row per query; `analysis` is `tagOf(name)`.
    queries: []const core.Query,
    parameters: Parameters,
    accuracy: core.Accuracy = .{},
    machine: *const plan.machine.Machine,
    contract: plan.Contract = .{},
    overrides: plan.Overrides = .{},
    /// Where the results are written, in query order; a null path writes none.
    destination: output.Selection = .{},
    /// The title of every plot written.
    title: []const u8 = "circuit-core",
};

/// Why a lane batch did not run. Its lanes are `failed`.
pub const Refusal = union(enum) {
    /// `place` refused a pin.
    pin: plan.Refusal,
    /// The plan chose, for this field, something not built yet (the plan
    /// holds which): the torn-Krylov solver, or nested dissection.
    not_built: plan.Field,
    /// The circuit's matrix has no zero-free diagonal: it is singular
    /// whatever its values, and no factor exists.
    structurally_singular,
    /// Memory ran out inside the batch.
    out_of_memory,
};

/// What one run returns, one entry per query in query order. Lives in the
/// caller's arena.
pub const Report = struct {
    results: []core.Result,
    statuses: []sched.Status,
    /// Newton iterations each query's lane ran.
    iterations: []u16,
    /// The plan of each query's lane batch.
    plans: []plan.Plan,
    /// Why each query's batch did not run, or null.
    refusals: []?Refusal,
};

/// Why a run stopped before any result was written.
pub const Error = Allocator.Error || sched.Error || output.Session.Error;

/// The analyses of the registry, counted.
const analysis_count = std.enums.values(analyses.Tag).len;

/// Device-scope requirement codes: what each device model gives (R3 its
/// smoothness, R7 its noise sources), checked against the circuit's devices
/// and not between analysis, technique and solver. The models declare no
/// codes yet, so nothing checks these (docs/REQUESTS.md, request 13).
const device_scope: core.requirements.Set = .initMany(&.{ .smoothness, .noise_definitions });

comptime {
    // An unmet requirement between an analysis, its technique and a linear
    // solver the spine runs is a compile error naming the codes.
    for (std.enums.values(analyses.Tag)) |tag| {
        const A = analyses.Module(tag);
        const T = techniques.Module(analyses.entries[@backingInt(tag)].default_technique);
        const required = A.requires.differenceWith(device_scope);
        core.requirements.assertMet(A.name ++ " on " ++ T.name ++ " with sparse LU", required, T.provides.unionWith(sparse_lu.provides));
        core.requirements.assertMet(A.name ++ " on " ++ T.name ++ " with dense LU", required, T.provides.unionWith(dense_lu.provides));
    }
}

/// The state `sched.run` hands back to the spine for each step: the
/// session, the topology built by the symbolic step, and the per-row
/// tables batches write. A batch writes only its own rows.
const Spine = struct {
    session: Session,
    /// The query of each row of the schedule.
    row_queries: []const core.Query,
    io: std.Io,
    ledger: *probe.Ledger,
    gpa: Allocator,
    /// Row `r`'s unknowns at `solutions[r * n ..][0..n]`.
    solutions: []f64,
    varnames: []const []const u8,
    iterations: []u16,
    plans: []plan.Plan,
    refusals: []?Refusal,
    /// One pool of one worker per worker of the run's pool: what a batch
    /// that runs beside others gives its kernels.
    solo: []exec.Pool,
    topology: ?Topology = null,
    structurally_singular: bool = false,
    out_of_memory: bool = false,

    /// What the symbolic step builds once for the circuit's one pattern:
    /// the device layout, the technique's system, the sparse LU's symbolic
    /// step (whose counts the planner prices), and the dense LU's shape
    /// when the session pins it on a system small enough for it.
    const Topology = struct {
        layout: assembly.Layout,
        system: techniques.Module(.charge_flux_mna).System,
        sparse: sparse_lu.Symbolic,
        dense: ?dense_lu.Symbolic,
    };

    fn deinit(spine: *Spine, gpa: Allocator) void {
        if (spine.topology) |*topology| {
            if (topology.dense) |*dense| dense.deinit(gpa);
            topology.sparse.deinit(gpa);
            topology.system.deinit();
            topology.layout.deinit(gpa);
        }
        for (spine.solo) |*solo| solo.deinit(gpa);
        gpa.free(spine.solo);
        gpa.free(spine.iterations);
        gpa.free(spine.plans);
        gpa.free(spine.refusals);
    }

    /// The symbolic step of the pattern: the device layout, the technique's
    /// system, the sparse LU's symbolic step under minimum degree and, when
    /// pinned, the dense factor's shape, as one `symbolic` region with the
    /// Jacobian's slots as items.
    fn symbolic(spine: *Spine, pattern: sched.PatternId, worker: u32, whole_pool: ?*exec.Pool) void {
        _ = whole_pool;
        assert(pattern == sched.PatternId.from(0));
        assert(spine.topology == null);
        const scope = probe.begin(spine.io);
        spine.topology = build(spine.gpa, spine.session) catch |err| switch (err) {
            error.StructurallySingular => {
                spine.structurally_singular = true;
                return;
            },
            error.OutOfMemory => {
                spine.out_of_memory = true;
                return;
            },
        };
        const slots = spine.topology.?.system.conductance.pattern.slotCount();
        probe.end(scope, spine.io, spine.ledger, worker, .from(0), .symbolic, slots);
    }

    fn build(gpa: Allocator, session: Session) sparse_lu.Error!Topology {
        const circuit = session.circuit;
        var layout: assembly.Layout = try .init(gpa, circuit);
        errdefer layout.deinit(gpa);
        var system = try techniques.Module(.charge_flux_mna).unknowns(gpa, circuit, layout);
        errdefer system.deinit();
        const pattern = system.conductance.pattern;
        var sparse: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
        errdefer sparse.deinit(gpa);
        const dense_pinned = session.overrides.linear == .dense_lu and pattern.unknownCount() <= dense_lu.unknowns_max;
        const dense: ?dense_lu.Symbolic = if (dense_pinned) try .init(gpa, pattern) else null;
        return .{ .layout = layout, .system = system, .sparse = sparse, .dense = dense };
    }

    /// One lane batch: its features and plan, then its analysis on the
    /// technique and linear solver the plan names.
    fn batch(spine: *Spine, view: sched.Batch, lane_outcomes: []sched.Status, worker: u32, whole_pool: ?*exec.Pool) void {
        assert(view.lanes.len == lane_outcomes.len);
        assert(view.pattern == sched.PatternId.from(0));
        const kernels_pool = whole_pool orelse &spine.solo[worker];
        const first = view.lanes[0];
        const topology = if (spine.topology) |*built| built else return refuse(spine, view, lane_outcomes, if (spine.structurally_singular) .structurally_singular else .out_of_memory);
        switch (@as(analyses.Tag, @fromBackingInt(view.analysis))) {
            inline else => |tag| {
                const A = analyses.Module(tag);
                const planned = probe.begin(spine.io);
                const models = spine.gpa.alloc(plan.ModelCount, spine.session.circuit.batches.len) catch
                    return refuse(spine, view, lane_outcomes, .out_of_memory);
                defer spine.gpa.free(models);
                const problem = features.of(spine.session.circuit, topology.system.conductance.pattern.slotCount(), topology.sparse.counts, .{
                    .family = @field(plan.Family, @tagName(A.family)),
                    .newton_iterations = A.iterations_estimate,
                    .lanes = view.population,
                }, models);
                const placed = plan.place(spine.session.machine, &problem, spine.session.contract, spine.session.overrides) catch |cause| {
                    const field = plan.refusal(spine.session.machine, &problem, spine.session.contract, spine.session.overrides).?.field;
                    return refuse(spine, view, lane_outcomes, .{ .pin = .{ .field = field, .cause = cause } });
                };
                probe.end(planned, spine.io, spine.ledger, worker, first, .plan, view.lanes.len);
                for (view.lanes) |lane| spine.plans[lane.index()] = placed;
                // Ifs up: the plan picks the linear solver and the ordering of its symbolic step.
                const linear: direct.Symbolic = switch (placed.what.linear) {
                    .sparse_lu => .{ .sparse_lu = &topology.sparse },
                    .dense_lu => .{ .dense_lu = &topology.dense.? },
                    .torn_krylov => return refuse(spine, view, lane_outcomes, .{ .not_built = .linear }),
                };
                if (placed.where.ordering != .minimum_degree) return refuse(spine, view, lane_outcomes, .{ .not_built = .ordering });
                const technique = comptime @field(techniques.Tag, @tagName(plan.Technique.charge_flux_mna));
                assert(placed.what.technique == .charge_flux_mna);
                const context: A.Context(techniques.Module(technique)) = .{
                    .circuit = spine.session.circuit,
                    .layout = topology.layout,
                    .system = &topology.system,
                    .linear = linear,
                    .accuracy = spine.session.accuracy,
                    .pool = kernels_pool,
                    .width = placed.where.lane_width,
                    .site = .{ .io = spine.io, .ledger = spine.ledger, .worker = worker, .query = first },
                };
                runAnalysis(A, technique, spine, view, lane_outcomes, context) catch return refuse(spine, view, lane_outcomes, .out_of_memory);
            },
        }
    }

    /// Runs analysis `A` on the batch and writes each lane's row.
    fn runAnalysis(comptime A: type, comptime technique: techniques.Tag, spine: *Spine, view: sched.Batch, lane_outcomes: []sched.Status, context: anytype) Allocator.Error!void {
        const gpa = spine.gpa;
        const n: usize = spine.session.circuit.unknown_count;
        const lanes = view.lanes.len;
        const table = @field(spine.session.parameters, A.name);
        assert(lanes == lane_outcomes.len);
        assert(lanes >= 1);
        const params = try gpa.alloc(A.Params, lanes);
        defer gpa.free(params);
        for (params, view.lanes) |*row, lane| row.* = table[spine.row_queries[lane.index()].params];
        const solutions = try gpa.alloc(f64, lanes * n);
        defer gpa.free(solutions);
        const verdicts = try gpa.alloc(solver.nonlinear.newton.Verdict, lanes);
        defer gpa.free(verdicts);
        const iterations = try gpa.alloc(u16, lanes);
        defer gpa.free(iterations);
        try A.run(technique, gpa, context, params, .{ .solutions = solutions, .verdicts = verdicts, .iterations = iterations });
        for (view.lanes, lane_outcomes, verdicts, iterations, 0..) |lane, *outcome, verdict, count, at| {
            if (outcome.* == .cancelled) continue;
            @memcpy(spine.solutions[lane.index() * n ..][0..n], solutions[at * n ..][0..n]);
            spine.iterations[lane.index()] = count;
            outcome.* = if (verdict == .converged) .complete else .failed;
        }
    }

    /// Fails every pending lane of the batch and records why.
    fn refuse(spine: *Spine, view: sched.Batch, lane_outcomes: []sched.Status, why: Refusal) void {
        assert(view.lanes.len == lane_outcomes.len);
        if (why == .out_of_memory) spine.out_of_memory = true;
        for (view.lanes, lane_outcomes) |lane, *outcome| {
            spine.refusals[lane.index()] = why;
            if (outcome.* == .pending) outcome.* = .failed;
        }
    }
};

/// The analysis tag of the analysis file named `name`, for `core.Query.analysis`.
pub fn tagOf(comptime name: []const u8) u16 {
    return @backingInt(@field(analyses.Tag, name));
}

/// Runs every query of `session` on the pool and writes its results to
/// `session.destination`. Lanes of one analysis on the circuit form lane
/// batches; each batch is planned on its own, from its features, the
/// machine file, the contract and the pins. Regions are charged to
/// `ledger`, which must hold the pool's workers and the session's queries.
/// The bytes of every result do not depend on the pool's worker count.
/// `gpa` must be safe to call from the pool's workers. Errors: memory, a
/// dependency cycle, and the output layer's; a lane batch that fails on its
/// own is reported in `Report.refusals` and does not stop the run.
/// Asserts that every query names an analysis and a row of its table.
pub fn run(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, ledger: *probe.Ledger, session: Session) Error!Report {
    const query_count = session.queries.len;
    const n: usize = session.circuit.unknown_count;
    assert(n >= 1);

    const scheduled = probe.begin(io);
    var requests: sched.Requests = try .init(gpa, .{
        .queries_max = @intCast(query_count * (1 + registry.analysis.Prerequisites.max)),
        .edges_max = @intCast(query_count * registry.analysis.Prerequisites.max),
    });
    defer requests.deinit(gpa);
    const rows = try gpa.alloc(core.QueryId, query_count);
    defer gpa.free(rows);
    for (session.queries, rows) |query, *row| row.* = request(&requests, session, query);
    var forms: [analysis_count]bool = undefined;
    inline for (comptime std.enums.values(analyses.Tag), 0..) |tag, index| forms[index] = analyses.Module(tag).forms_lane_batches;
    var schedule: sched.Schedule = try .build(gpa, &requests, .{ .forms_lane_batches = &forms });
    defer schedule.deinit();
    probe.end(scheduled, io, ledger, 0, .from(0), .schedule, requests.queryCount());

    const row_count = schedule.queryCount();
    var spine: Spine = .{
        .session = session,
        .row_queries = requests.rows.column(.query),
        .io = io,
        .ledger = ledger,
        .gpa = gpa,
        .solutions = try arena.alloc(f64, row_count * n),
        .varnames = try names(arena, session.circuit),
        .iterations = try gpa.alloc(u16, row_count),
        .plans = try gpa.alloc(plan.Plan, row_count),
        .refusals = try gpa.alloc(?Refusal, row_count),
        .solo = try gpa.alloc(exec.Pool, pool.workerCount()),
    };
    defer spine.deinit(gpa);
    @memset(spine.iterations, 0);
    @memset(spine.refusals, null);
    for (spine.solo, 0..) |*solo, built| {
        errdefer for (spine.solo[0..built]) |*earlier| earlier.deinit(gpa);
        solo.* = exec.Pool.init(gpa, io, 1) catch return error.OutOfMemory;
    }
    const outcomes = try gpa.alloc(sched.Status, row_count);
    defer gpa.free(outcomes);
    sched.run(&schedule, pool, outcomes, &spine, Spine.symbolic, Spine.batch);
    if (spine.out_of_memory) return error.OutOfMemory;

    var report: Report = .{
        .results = try arena.alloc(core.Result, query_count),
        .statuses = try arena.alloc(sched.Status, query_count),
        .iterations = try arena.alloc(u16, query_count),
        .plans = try arena.alloc(plan.Plan, query_count),
        .refusals = try arena.alloc(?Refusal, query_count),
    };
    for (rows, 0..) |row, query| {
        const lane = schedule.laneOf(row);
        report.statuses[query] = outcomes[lane];
        report.iterations[query] = spine.iterations[row.index()];
        report.plans[query] = spine.plans[row.index()];
        report.refusals[query] = spine.refusals[row.index()];
        report.results[query] = .{
            .plotname = "Operating Point",
            .varnames = spine.varnames,
            .is_complex = false,
            .npoints = 1,
            .data = spine.solutions[row.index() * n ..][0..n],
        };
    }
    try publish(gpa, io, ledger, session, report.results);
    return report;
}

// ---- private ----

/// The names of the analyses, in tag order.
fn analysisNames() [analysis_count][]const u8 {
    var list: [analysis_count][]const u8 = undefined;
    for (std.enums.values(analyses.Tag), &list) |tag, *name| name.* = @tagName(tag);
    return list;
}

/// Each analysis's parameter table type, in tag order.
fn parameterTables() [analysis_count]type {
    var list: [analysis_count]type = undefined;
    for (std.enums.values(analyses.Tag), &list) |tag, *table| table.* = []const analyses.Module(tag).Params;
    return list;
}

/// Requests `query` and, before it, everything its analysis says it needs
/// first; returns its row.
fn request(requests: *sched.Requests, session: Session, query: core.Query) core.QueryId {
    assert(query.analysis < analysis_count);
    switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| {
            const A = analyses.Module(tag);
            const table = @field(session.parameters, @tagName(tag));
            assert(query.params < table.len);
            const params = table[query.params];
            const row = requests.request(.{ .query = query, .pattern = .from(0), .work = A.evaluations(params, session.circuit) });
            const needs = A.depends(params);
            for (needs.analyses[0..needs.count], needs.params[0..needs.count]) |needed, needed_params| {
                const prerequisite = request(requests, session, .{ .analysis = tagByName(needed), .params = needed_params });
                requests.depend(prerequisite, row);
            }
            return row;
        },
    }
}

/// The tag of the analysis named `name`.
/// Asserts that an analysis has that name.
fn tagByName(name: []const u8) u16 {
    for (std.enums.values(analyses.Tag)) |tag| if (std.mem.eql(u8, @tagName(tag), name)) return @backingInt(tag);
    unreachable;
}

/// The variable names of the unknowns, as the output layer types them: a
/// node voltage `v(name)`, a source's branch current `i(v<k>)`, a device's
/// internal unknown `i(<model>.<batch>.<instance>.<unknown>)`.
fn names(arena: Allocator, circuit: *const Circuit) Allocator.Error![]const []const u8 {
    const list = try arena.alloc([]const u8, circuit.unknown_count);
    for (0..circuit.nodeCount()) |node| list[node] = try std.fmt.allocPrint(arena, "v({s})", .{circuit.nodeName(.from(node))});
    for (0..circuit.voltage_sources.volts.len) |k| {
        list[circuit.voltage_sources.first_branch.index() + k] = try std.fmt.allocPrint(arena, "i(v{d})", .{k});
    }
    var named: usize = circuit.nodeCount() + circuit.voltage_sources.volts.len;
    for (circuit.batches, 0..) |batch, batch_index| for (0..batch.internal_count) |internal| for (0..batch.instance_count) |instance| {
        const unknown = batch.internal(@intCast(internal), @intCast(instance));
        list[unknown.index()] = try std.fmt.allocPrint(arena, "i(batch{d}.{d}.{d})", .{ batch_index, instance, internal });
        named += 1;
    };
    // Nodes, branches and internal unknowns are every unknown, once.
    assert(named == list.len);
    return list;
}

/// Writes every result through the output layer, in query order, as one
/// `output` region with the samples' bytes as items.
fn publish(gpa: Allocator, io: std.Io, ledger: *probe.Ledger, session: Session, results: []const core.Result) output.Session.Error!void {
    if (session.destination.path == null) return;
    assert(results.len == session.queries.len);
    const scope = probe.begin(io);
    var writer: output.Session = try .init(gpa, session.destination);
    defer writer.deinit();
    var bytes: u64 = 0;
    for (results) |result| {
        assert(result.data.len == result.npoints * result.varnames.len);
        try writer.publish(io, .{ .title = session.title, .result = result });
        bytes += result.data.len * @sizeOf(f64);
    }
    try writer.finish(io);
    probe.end(scope, io, ledger, 0, .from(0), .output, bytes);
}
