//! The spine of a session: a circuit and a query table in, one result per
//! query out, written through the output layer. In order, each stage one
//! region: the accuracy options validated, then the requests, their
//! schedule and the session's per-row tables (`schedule`); per sparsity
//! pattern, the technique's system and the linear solver's symbolic part
//! (`symbolic`); per lane batch, the features and `place` (`plan`), then
//! the analysis, whose own spine opens `schedule` (its lanes gathered),
//! `stamp_linear`, `evaluate`, `assemble`, `factor`, `solve`, `converge`
//! and `output` (its results written into the session's rows) once per
//! batch each time it runs them; and at the end the results named and
//! published (`output`). Choices that pick which work happens (the
//! technique, the linear solver, the analysis, and the refusal of a plan
//! that names a body this spine does not run) are made here, once per
//! batch; the stages below are straight loops. The caller owns every
//! allocation: scratch comes from `gpa` and is freed before `run` returns;
//! the report lives in `arena`.
//! Cites: build brief 4.5, 4.8, 4.9, 4.11 and build order step 5;
//! docs/ARCHITECTURE.md sections 3, 13 and 14.
//!
//! Contents:
//! - `pub const Parameters`: one parameter table per analysis, by name.
//! - `pub const Session = struct`: what one run is asked.
//! - `pub const Refusal = union(enum)`: why a lane batch did not run.
//! - `pub const Unmet = struct`: what a cancelled query waited for.
//! - `pub const Report = struct`: what one run returns, per query.
//! - `pub const Evaluations`: what evaluated the devices.
//! - `pub const Planned = struct`, `pub const Preview = struct`: a session's queries as a run would plan them.
//! - `pub const Memory`: the allocator to give runs that follow each other: it keeps its blocks between them.
//! - `pub const Error`: why a run stopped.
//! - `pub const rows_per_query`: how many rows a ledger holds for each query.
//! - `pub const writeCurrent`: says which element an unknown that is a current belongs to.
//! - `pub fn omittedNoise(arena: Allocator, session: Session) Allocator.Error![]const []const device.Omission`: per query, the noise sources it leaves out.
//! - `pub fn tagOf(comptime name: []const u8) u16`: the analysis tag a query names.
//! - `pub fn run(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, ledger: *probe.Ledger, session: Session) Error!Report`
//! - `pub fn preview(gpa: Allocator, arena: Allocator, io: std.Io, session: Session) Error!Preview`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const device = @import("device");
const solver = @import("solver");
const assembly = @import("assembly");
const output = @import("output");
const registry = @import("registry");
const techniques = @import("techniques");
const analyses = @import("analyses");
const sched = @import("sched");
const operating_point = @import("operating_point");
const small_signal = @import("small_signal");
const plan = @import("plan");
const features = @import("features.zig");
const admission = @import("admission.zig");
const Topology = @import("topology.zig").Topology;
const names = @import("names.zig").names;
const Planning = @import("planning.zig").Planning;
const request = @import("request.zig").request;
const sparse_lu = solver.linear.sparse_lu;
const dense_lu = solver.linear.dense_lu;
const direct = solver.linear.direct;
const publishing = solver.integrate.published;
const torn_krylov = solver.linear.torn_krylov;
const solve_forms = sparse_lu.solve_forms;
const Circuit = core.circuit.Circuit;

pub const Evaluations = @import("evaluations.zig").Evaluations;
pub const writeCurrent = @import("names.zig").writeCurrent;
pub const Memory = @import("memory.zig").Memory;
pub const Refusal = @import("refusal.zig").Refusal;
pub const Unmet = @import("refusal.zig").Unmet;
pub const Planned = @import("planning.zig").Planned;
pub const Preview = @import("planning.zig").Preview;

/// One parameter table per analysis, the field named as the analysis is:
/// `.{ .op = &points }`; a table not named is empty. A query's `params` is
/// a row of its analysis's table.
pub const Parameters = @import("parameters.zig").Parameters;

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

/// What one run returns, one entry per query in query order. Lives in the
/// caller's arena.
pub const Report = struct {
    results: []core.Result,
    statuses: []sched.Status,
    /// Newton iterations each query's lane ran, over every rung of the
    /// continuation ladder, saturated at 65,535.
    iterations: []u16,
    /// How each query's operating point was reached: the rung it converged
    /// on and the iterations each rung took.
    continuation: []solver.nonlinear.continuation.Record,
    /// What each transient query's time loop did; zero counts elsewhere.
    steps: []registry.analysis.Steps,
    /// What N2's solves did for each query's lane batch; zero where it did not run.
    krylov: []registry.analysis.Krylov,
    /// The unknown whose pivot each query's factors, or those of the
    /// operating point or transient it stands on, took under `pivtol`, where
    /// ngspice warns of a small pivot; null for none. The matrix had digits
    /// all the same, or the query would have failed (DECISIONS K26).
    small_pivots: []?core.UnknownId,
    /// Per query how far the period it found, or is about, is from its own transient (DECISIONS P15); null where none was run.
    strayed: []?registry.analysis.Strayed,
    /// The current that kept the session's transients from a held factor its matrix is
    /// large enough for: it cannot be taken out of it (DECISIONS HF13), and `writeCurrent` names its element. Null for none.
    held_refused: ?core.UnknownId,
    /// The nodes no DC current reaches, ascending, where a query's operating
    /// point needed them: they stand where their charge puts them, having
    /// started without any, or nowhere, and the query failed (DECISIONS C13).
    adrift: []const core.UnknownId,
    /// The cells of the first operating point that has some between two states: Newton's point is
    /// right and time would not hold it, so a transient falls either way (DECISIONS C15).
    undecided: solver.nonlinear.undecided.Undecided,
    /// The times of the events each transient query settled.
    events: [][]const f64,
    /// The point of its converged steps each transient published
    /// (`tran.Params.published`); null where none was planned.
    published: []?publishing.Published,
    /// The plan of each query's lane batch, or null for a query that was
    /// never planned: cancelled, or refused before its plan.
    plans: []?plan.Plan,
    /// Why each query's batch did not run, or that of what it waited for and was cancelled with; or null.
    refusals: []?Refusal,
    /// Per query that was cancelled the one it waited for that failed, which may be none of the session's; null for every other.
    waited: []?Unmet,
    /// The noise sources of the devices that each noise query leaves out:
    /// not empty, its densities are too small wherever those matter (NO1).
    omitted_noise: []const []const device.Omission,
    /// The instances of each device kind and so the path that evaluated them.
    evaluations: Evaluations,
};

/// Why a run stopped before any result was written: memory, a dependency
/// cycle, the output layer's, or `InvalidAccuracy`, an option of
/// `Session.accuracy` outside its range (`core.accuracy.invalidOption`
/// names it).
pub const Error = Allocator.Error || sched.Error || output.Session.Error || error{InvalidAccuracy};

/// The rows a run records at most for each query of its session, itself and
/// what it stands on: a ledger given to `run` holds this many a query.
pub const rows_per_query: u32 = 1 + registry.analysis.Prerequisites.max;

/// The analyses of the registry, counted.
const analysis_count = std.enums.values(analyses.Tag).len;

/// Device-scope requirement codes: what each device model gives (R3 its
/// smoothness, R7 its noise sources), checked against the circuit's devices
/// and not between analysis, technique and solver. The models declare no
/// codes yet, so nothing checks these (docs/REQUESTS.md, request 13).
const device_scope: core.requirements.Set = .initMany(&.{ .smoothness, .noise_definitions });

comptime {
    // An unmet requirement between an analysis, its technique and the
    // default linear solver is a compile error naming the codes. Dense LU,
    // which only a pin chooses, solves neither `A^T` nor a complex `A`: a
    // pin of it under an analysis that needs either is refused per batch
    // (`unmet`).
    for (std.enums.values(analyses.Tag)) |tag| {
        const A = analyses.Module(tag);
        const T = techniques.Module(analyses.entries[@backingInt(tag)].default_technique);
        const required = A.requires.differenceWith(device_scope);
        core.requirements.assertMet(A.name ++ " on " ++ T.name ++ " with sparse LU", required, T.provides.unionWith(sparse_lu.provides));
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
    /// Row `r`'s unknowns at `solutions[r * n ..][0..n]`; NaN until its batch writes them.
    solutions: []f64,
    /// Whether row `r` met its analysis's acceptance test.
    converged: []bool,
    /// Iterations row `r` ran.
    iterations: []u16,
    /// How row `r`'s operating point was reached.
    continuation: []solver.nonlinear.continuation.Record,
    /// Row `r`'s waveform, when its analysis publishes one; freed with the spine.
    waveforms: []registry.analysis.Waveform,
    /// What row `r`'s time loop did.
    steps: []registry.analysis.Steps,
    /// What N2's solves did for row `r`'s batch.
    krylov: []registry.analysis.Krylov,
    small_pivots: []?core.UnknownId,
    strayed: []?registry.analysis.Strayed,
    remembered: []f64,
    /// The schedule the run follows; its prerequisite lists reach the analyses.
    schedule: ?*const sched.Schedule = null,
    published: []?publishing.Published,
    plans: []?plan.Plan,
    refusals: []?Refusal,
    /// One pool of one worker per worker of the run's pool: what a batch
    /// that runs beside others gives its kernels.
    solo: []exec.Pool,
    /// Set in a preview, which records each row's plan in place of running it.
    planning: ?Planning = null,
    topology: ?Topology = null,
    structurally_singular: bool = false,
    out_of_memory: bool = false,

    fn deinit(spine: *Spine, gpa: Allocator) void {
        if (spine.topology) |*topology| topology.deinit(gpa);
        for (spine.solo) |*solo| solo.deinit(gpa);
        for (spine.waveforms) |*row| {
            row.points.deinit(gpa);
            row.events.deinit(gpa);
        }
    }

    /// The symbolic step of the pattern: the device layout, the technique's
    /// system, the sparse LU's symbolic step under minimum degree, under
    /// nested dissection too where its counts repay it or the ordering is
    /// pinned, and, when pinned, the dense factor's shape, as one `symbolic`
    /// region with the Jacobian's slots as items; the entries of a held factor, and in a second
    /// region what they leave to build (`Topology.extend`); then, where N2 is torn
    /// but not pinned, its trial solve (DECISIONS OR4). The evaluations and
    /// assemblies of both are their own regions.
    fn symbolic(spine: *Spine, pattern: sched.PatternId, worker: u32, whole_pool: ?*exec.Pool) void {
        assert(pattern == sched.PatternId.from(0));
        assert(spine.topology == null);
        const scope = probe.begin(spine.io);
        spine.topology = Topology.init(spine.gpa, whole_pool orelse &spine.solo[worker], spine.session) catch |err| switch (err) {
            error.StructurallySingular => {
                spine.structurally_singular = true;
                return;
            },
            error.OutOfMemory => {
                spine.out_of_memory = true;
                return;
            },
        };
        const topology = &spine.topology.?;
        topology.hold(spine.gpa, spine.session) catch {
            spine.out_of_memory = true;
        };
        const slots = topology.system.conductance.pattern.slotCount();
        probe.end(scope, spine.io, spine.ledger, worker, .from(0), .symbolic, slots);
        const trying: assembly.Site = .{ .io = spine.io, .ledger = spine.ledger, .worker = worker, .query = .from(0) };
        if (topology.held) |*held| held.entries = admission.heldEntries(spine.gpa, spine.session.circuit, topology.layout, &topology.system, &held.structure, if (held.currents) |*taken| taken else if (topology.tied) |*tied| tied else null, whole_pool orelse &spine.solo[worker], trying) catch blk: {
            spine.out_of_memory = true;
            break :blk null;
        };
        const extended = probe.begin(spine.io);
        topology.extend(spine.gpa, spine.session) catch |err| switch (err) {
            error.StructurallySingular => spine.structurally_singular = true,
            error.OutOfMemory => spine.out_of_memory = true,
        };
        probe.end(extended, spine.io, spine.ledger, worker, .from(0), .symbolic, 0);
        const torn = if (topology.torn) |*built| built else return;
        if (spine.session.overrides.linear == .torn_krylov) return;
        topology.trial = admission.trial(spine.gpa, spine.session.circuit, topology.layout, &topology.system, torn, spine.session.accuracy, whole_pool orelse &spine.solo[worker], trying) catch blk: {
            spine.out_of_memory = true;
            break :blk null;
        };
    }

    /// One lane batch: the lanes a failed prerequisite did not cancel run
    /// together, and each gets its outcome. A batch with none left does nothing.
    fn batch(spine: *Spine, view: sched.Batch, lane_outcomes: []sched.Status, worker: u32, whole_pool: ?*exec.Pool) void {
        assert(view.lanes.len == lane_outcomes.len);
        const live = spine.gpa.alloc(core.QueryId, view.lanes.len) catch return spine.settle(view, lane_outcomes, .out_of_memory);
        defer spine.gpa.free(live);
        var count: usize = 0;
        for (view.lanes, lane_outcomes) |lane, status| {
            live[count] = lane;
            count += @intFromBool(status != .cancelled);
        }
        if (count == 0) return;
        var running = view;
        running.lanes = live[0..count];
        spine.settle(view, lane_outcomes, spine.runLanes(running, worker, whole_pool));
    }

    /// Runs the lanes of `view`: their features and plan, then their
    /// analysis on the technique and linear solver the plan names. Returns
    /// why they did not run, or null.
    fn runLanes(spine: *Spine, view: sched.Batch, worker: u32, whole_pool: ?*exec.Pool) ?Refusal {
        assert(view.lanes.len >= 1);
        assert(view.pattern == sched.PatternId.from(0));
        const first = view.lanes[0];
        const topology = if (spine.topology) |*built| built else return if (spine.structurally_singular) .structurally_singular else .out_of_memory;
        switch (@as(analyses.Tag, @fromBackingInt(view.analysis))) {
            inline else => |tag| {
                const A = analyses.Module(tag);
                const technique = comptime @field(techniques.Tag, @tagName(plan.Technique.charge_flux_mna));
                const Context = A.Context(techniques.Module(technique));
                const chooses_start = comptime @hasField(Context, "initialiser");
                const planned = probe.begin(spine.io);
                const models = spine.gpa.alloc(plan.ModelCount, spine.session.circuit.batches.len) catch return .out_of_memory;
                defer spine.gpa.free(models);
                const rows = @field(spine.session.parameters, A.name);
                // Of every row the session has, so that no row's point depends on how its rows are cut into batches.
                const replay_bar: plan.ReplayBar = if (@hasField(A.Params, "published")) for (rows) |row| {
                    const bar = features.replayBarOf(row);
                    if (bar != .none) break bar;
                } else .none else .none;
                // What N2 measured is told only where it has the codes the analysis needs: the planner then takes the direct path.
                const trial = if (comptime unmet(A, torn_krylov.provides)) null else topology.trial;
                const problem = features.of(spine.session.circuit, topology.factored(), topology.sparse.counts, if (topology.dissected) |*dissected| dissected.counts else null, trial, .{
                    .family = @field(plan.Family, @tagName(A.family)),
                    .newton_iterations = A.iterations_estimate,
                    .lanes = view.population,
                    .samples = if (A.family == .operating_point) view.population else 1,
                    .sweep = @hasDecl(A, "sweeps"),
                    .rows_in_lanes = topology.lanes != null,
                    .lane_operations = if (topology.lanes) |*laid| laid.counts.operations else 0,
                    .held_entries = if (topology.held) |*held| held.entries else null,
                    .on_card = A.family == .transient and view.population == 1 and replay_bar == .none and topology.fitsCard(spine.session.circuit),
                    .fixed_nodes = topology.fixed_nodes,
                    .chooses_start = chooses_start,
                    .replay_bar = replay_bar,
                }, models);
                var overrides = features.pinsFor(spine.session.overrides, problem.family, chooses_start);
                // A row that asks for ngspice's point has its steps one at a time, unless the session pins otherwise.
                if (@hasField(A.Params, "published")) for (view.lanes) |lane| {
                    if (rows[spine.row_queries[lane.index()].params].published == .linearised and overrides.window == null) overrides.window = 1;
                };
                const placing = plan.place(spine.session.machine, &problem, spine.session.contract, overrides);
                probe.end(planned, spine.io, spine.ledger, worker, first, .plan, view.lanes.len);
                const placed = placing catch |cause| {
                    const field = plan.refusal(spine.session.machine, &problem, spine.session.contract, overrides).?.field;
                    return .{ .pin = .{ .field = field, .cause = cause } };
                };
                for (view.lanes) |lane| spine.plans[lane.index()] = placed;
                if (spine.planning) |planning| planning.record(view.lanes, spine.row_queries, placed, problem, overrides) catch return .out_of_memory;
                const widths = spine.gpa.alloc(exec.Width, models.len) catch return .out_of_memory;
                defer spine.gpa.free(widths);
                plan.modelWidths(&placed, spine.session.machine, models, widths);
                var layout = topology.layout;
                layout.widths = widths;
                if (@hasField(A.Params, "published")) for (view.lanes) |lane| {
                    const asked = rows[spine.row_queries[lane.index()].params].published;
                    spine.published[lane.index()] = publishing.publishedBy(asked, placed.where.window, placed.what.bypass == .budget) orelse return .{ .published = asked.? };
                };
                // A derivative by a parameter that cannot move is refused by name.
                if (@hasField(A.Params, "devices")) for (view.lanes) |lane| {
                    const fault = small_signal.changed.faultOf(spine.gpa, spine.session.circuit, rows[spine.row_queries[lane.index()].params].devices) catch return .out_of_memory;
                    if (fault) |found| return .{ .parameter = found };
                };
                // So is a transient whose steps cannot be numbers.
                if (@hasField(A.Params, "step_max")) for (view.lanes) |lane| {
                    const row = rows[spine.row_queries[lane.index()].params];
                    const longest, const line = assembly.longestStep(spine.session.circuit, row);
                    if (!solver.integrate.policy.isSteppable(longest, row.end)) return .{ .steps = .{ .longest = longest, .end = row.end, .line = line } };
                };
                // So is a node to be held at other volts than a source gives it.
                if (@hasField(A.Params, "held")) for (view.lanes) |lane| switch (operating_point.held.of(spine.gpa, .{ .circuit = spine.session.circuit, .system = &topology.system }, rows[spine.row_queries[lane.index()].params]) catch return .out_of_memory) {
                    .clash => |clash| return .{ .held = clash },
                    .free => |free| spine.gpa.free(free),
                };
                // So is what walks no path where a charge is only given along one: a periodic analysis, and an alternating
                // sensitivity, which moves a device from a point it remembers.
                const strays = if (@hasField(A.Params, "alternating")) for (view.lanes) |lane| {
                    if (rows[spine.row_queries[lane.index()].params].alternating != null) break true;
                } else false else A.family == .periodic;
                if (Refusal.ofPath(spine.gpa, spine.session.circuit, .{ .strays = strays, .sweeps = @hasDecl(A, "sweeps"), .drops_positions = @hasDecl(A, "drops_positions"), .delays = strays or std.mem.eql(u8, A.name, "pz") or std.mem.eql(u8, A.name, "tnoise") }) catch return .out_of_memory) |why| return why;
                // Ifs up: a card where none opens, or a linear solver without the codes the
                // analysis needs, is refused; then the plan picks the linear solver.
                if (placed.where.evaluate != .cpu and !exec.capability(placed.where.evaluate).available()) return .{ .pin = .{ .field = .evaluate, .cause = error.PinUnavailable } };
                if (placed.what.linear == .dense_lu and unmet(A, dense_lu.provides)) return .{ .not_built = .linear };
                if (placed.what.linear == .torn_krylov and unmet(A, torn_krylov.provides)) return .{ .not_built = .linear };
                if (placed.what.linear == .held_factor and unmet(A, solver.linear.held.provides)) return .{ .not_built = .linear };
                // N2 is torn where the session pins it or its trial ran; a plan that chose it otherwise is refused.
                if (placed.what.linear == .torn_krylov and topology.torn == null) return .{ .not_built = .linear };
                const ordered: usize = if (placed.where.ordering == .nested_dissection) 1 else 0;
                const form_schedule = &topology.schedules[ordered];
                // A rounding-class form runs where its schedule was built: under a pin.
                if (placed.where.solve_form != .replay and form_schedule.* == null) return .{ .not_built = .solve_form };
                const exact: solver.linear.exact.Exact = .{
                    .symbolic = switch (placed.where.ordering) {
                        .minimum_degree, .independent_sets => &topology.sparse,
                        .nested_dissection => &topology.dissected.?,
                    },
                    .form = @enumFromInt(@intFromEnum(placed.where.solve_form)),
                    .schedule = if (form_schedule.*) |*built| built else null,
                    .lanes = if (placed.where.ordering == .independent_sets) &topology.lanes.? else null,
                };
                const member: direct.Member = switch (placed.what.linear) {
                    .sparse_lu => .{ .sparse_lu = exact },
                    .dense_lu => .{ .dense_lu = &topology.dense.? },
                    .torn_krylov => .{ .torn_krylov = .{ .symbolic = &topology.torn.?, .precision = placed.where.preconditioner } },
                    // A pinned one holds whatever it costs; a chosen one leaves a length of step that comes out dearer.
                    .held_factor => .{ .held_factor = .{ .structure = &topology.held.?.structure, .taken = if (topology.held.?.currents) |*taken| taken else null, .exact = exact, .price = if (placed.reasonOf(.linear) == .pinned) null else admission.heldPrice(&problem) } },
                };
                assert(placed.what.technique == .charge_flux_mna);
                // The caller's pool is the most a run may use; the plan says how much of it this batch wakes.
                var team = if (whole_pool) |whole| whole.first(placed.workers(whole.workerCount())) else spine.solo[worker];
                // A transient of up to 8,000 transistors meets too often to leave one last-level cache, where the pool's
                // helpers then follow the caller (DECISIONS KR8).
                if (A.family == .transient and placed.reasonOf(.threads) == .unmeasured_default and placed.where.window == 1) if (team.near()) |cores| {
                    var transistors: u64 = 0;
                    for (models) |model| transistors += model.instances;
                    if (transistors <= 8_000) team = team.first(@min(cores, team.workerCount()));
                };
                var context: Context = .{
                    .circuit = spine.session.circuit,
                    .layout = layout,
                    .system = &topology.system,
                    .linear = .{ .member = member, .split = if (topology.system.reduced) |*reduced| &reduced.split else null, .tied = if (topology.tied) |*tied| tied else null },
                    .accuracy = spine.session.accuracy,
                    .pool = &team,
                    .width = placed.where.lane_width,
                    .site = .{ .io = spine.io, .ledger = spine.ledger, .worker = worker, .query = first },
                };
                if (@hasField(@TypeOf(context), "window")) context.window, context.backend = .{ placed.where.window, placed.where.evaluate };
                // A periodic steady state runs the solver the plan names.
                if (@hasField(@TypeOf(context), "steady")) context.steady = switch (placed.what.steady) {
                    .none => unreachable, // a periodic plan always names one
                    inline else => |steady| @field(@FieldType(@TypeOf(context), "steady"), @tagName(steady)),
                };
                // Bypass (op, dc, tran) and B4's shared factor (op, dc) run where a context carries them.
                if (placed.what.bypass != .none and !@hasField(@TypeOf(context), "bypass")) return .{ .not_built = .bypass };
                if (placed.what.estimator == .multilevel and !@hasField(@TypeOf(context), "estimator")) return .{ .not_built = .estimator };
                inline for (.{ "bypass", "initialiser", "estimator", "sweep" }) |name| if (@hasField(@TypeOf(context), name)) {
                    @field(context, name) = switch (@field(placed.what, name)) { inline else => |choice| @field(@FieldType(@TypeOf(context), name), @tagName(choice)) };
                };
                if (spine.planning != null) return null;
                const schedule = spine.schedule.?;
                const lanes: registry.analysis.Lanes = .{
                    .rows = view.lanes,
                    .queries = spine.row_queries,
                    .prerequisite_starts = schedule.prerequisite_starts,
                    .prerequisites = schedule.prerequisites,
                };
                const outcome: registry.analysis.Outcome = .{
                    .values = spine.solutions,
                    .converged = spine.converged,
                    .iterations = spine.iterations,
                    .continuation = spine.continuation,
                    .waveforms = spine.waveforms,
                    .steps = spine.steps,
                    .krylov = spine.krylov,
                    .small_pivots = spine.small_pivots,
                    .strayed = spine.strayed,
                    .remembered = spine.remembered,
                };
                // A number a caller names may be more than the core has room for, which a release would not notice.
                if (@hasDecl(A, "excess")) if (A.excess(context, lanes, rows, outcome)) |found| return .{ .excess = found };
                A.run(technique, spine.gpa, context, lanes, rows, outcome) catch return .out_of_memory;
                // Every transient publishes its start, but one that a card did not run.
                if (@hasField(@TypeOf(context), "backend") and spine.waveforms[first.index()].points.items.len == 0) return .{ .card = spine.waveforms[first.index()].lacked };
                return null;
            },
        }
    }

    /// Gives every pending lane of a batch its outcome: failed for the
    /// reason `why`, or whether it converged when the batch ran.
    fn settle(spine: *Spine, view: sched.Batch, lane_outcomes: []sched.Status, why: ?Refusal) void {
        assert(view.lanes.len == lane_outcomes.len);
        if (why) |reason| if (reason == .out_of_memory) {
            spine.out_of_memory = true;
        };
        for (view.lanes, lane_outcomes) |lane, *status| {
            if (status.* == .cancelled) continue;
            assert(status.* == .pending);
            spine.refusals[lane.index()] = why;
            // A preview takes every query it plans as solved, so those that need it are planned too.
            if (spine.planning) |planning| planning.refuse(lane, why);
            status.* = if (why == null and (spine.converged[lane.index()] or spine.planning != null)) .complete else .failed;
        }
    }
};

/// Per query of `session`, the noise sources of its circuit's devices that it
/// leaves out: none for an analysis that reads no noise. `run` reports them,
/// and a front end can ask before it runs. Lives in `arena`.
pub fn omittedNoise(arena: Allocator, session: Session) Allocator.Error![]const []const device.Omission {
    const lists = try arena.alloc([]const device.Omission, session.queries.len);
    for (lists, session.queries) |*list, query| list.* = switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        // What an analysis that reads noise carries, it declares.
        inline else => |tag| if (comptime analyses.Module(tag).requires.contains(.noise_definitions))
            try device.omittedNoise(arena, session.circuit, analyses.Module(tag).carried_noise)
        else
            &.{},
    };
    return lists;
}

/// The analysis tag of the analysis file named `name`, for `core.Query.analysis`.
pub fn tagOf(comptime name: []const u8) u16 {
    return @backingInt(@field(analyses.Tag, name));
}

/// Runs every query of `session` on the pool and writes its results to
/// `session.destination`. Lanes of one analysis on the circuit form lane
/// batches; each batch is planned on its own, from its features, the
/// machine file, the contract and the pins. Regions are charged to
/// `ledger`, which must hold the pool's workers and the session's queries.
/// The pool is the most a run may use: a batch wakes as many of its workers
/// as its plan names (`plan.Plan.workers`), and a pin of `threads` overrides that.
/// The bytes of every result do not depend on the pool's worker count.
/// `gpa` must be safe to call from the pool's workers. Errors: memory, a
/// dependency cycle, and the output layer's; a lane batch that fails on its
/// own is reported in `Report.refusals` and does not stop the run.
/// Asserts that every query names an analysis and a row of its table.
pub fn run(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, ledger: *probe.Ledger, session: Session) Error!Report {
    // The `output` region opens inside `session` and closes here, after its
    // scratch is freed: the session's teardown is the end of its output stage.
    const ran = try runSession(gpa, arena, io, pool, ledger, session, null);
    const bytes = @as(u64, session.queries.len) * session.circuit.unknown_count * @sizeOf(f64);
    probe.end(ran.published, io, ledger, 0, .from(0), .output, bytes);
    return ran.report;
}

/// Plans every query of `session` as `run` would and solves none: the same
/// schedule, symbolic step, features and refusals, at the cost of a run's
/// set-up. The rows and their model lists live in `arena`. Errors: `run`'s, but
/// the output layer's. Asserts what `run` asserts.
pub fn preview(gpa: Allocator, arena: Allocator, io: std.Io, session: Session) Error!Preview {
    const planning: Planning = try .init(gpa, arena, session.queries.len * (1 + registry.analysis.Prerequisites.max));
    defer planning.deinit(gpa);
    var pool = exec.Pool.init(gpa, io, 1) catch return error.OutOfMemory;
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, 1, @intCast(planning.rows.len));
    defer ledger.deinit(gpa);
    _ = try runSession(gpa, arena, io, &pool, &ledger, session, planning);
    return planning.finish();
}

// ---- private ----

/// `run` and `preview`: the accuracy options validated, then every stage of the session, with the
/// `output` region left open for `run` to close once the scratch is freed.
fn runSession(gpa: Allocator, arena: Allocator, io: std.Io, pool: *exec.Pool, ledger: *probe.Ledger, session: Session, planning: ?Planning) Error!struct { report: Report, published: probe.Scope } {
    if (core.accuracy.invalidOption(session.accuracy) != null) return error.InvalidAccuracy;
    const query_count = session.queries.len;
    const n: usize = session.circuit.unknown_count;
    assert(n >= 1);

    const scheduled = probe.begin(io);
    var requests: sched.Requests = try .init(gpa, .{
        .queries_max = @intCast(query_count * rows_per_query),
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

    const row_count = schedule.queryCount();
    var remembered: usize = 0;
    for (session.circuit.batches) |batch| remembered += if (device.holdsPosition(batch)) @as(usize, assembly.stateCount(batch)) * batch.instance_count else 0;
    // The rows' planes live and die together, also when one of them is refused.
    var planes: std.heap.ArenaAllocator = .init(gpa);
    defer planes.deinit();
    const held = planes.allocator();
    const solo = try held.alloc(exec.Pool, pool.workerCount());
    var spine: Spine = .{
        .planning = planning,
        .session = session,
        .row_queries = requests.rows.column(.query),
        .io = io,
        .ledger = ledger,
        .gpa = gpa,
        .solutions = try arena.alloc(f64, row_count * n),
        .converged = try held.alloc(bool, row_count),
        .iterations = try held.alloc(u16, row_count),
        .continuation = try held.alloc(solver.nonlinear.continuation.Record, row_count),
        .waveforms = try held.alloc(registry.analysis.Waveform, row_count),
        .steps = try held.alloc(registry.analysis.Steps, row_count),
        .krylov = try held.alloc(registry.analysis.Krylov, row_count),
        .small_pivots = try held.alloc(?core.UnknownId, row_count),
        .strayed = try held.alloc(?registry.analysis.Strayed, row_count),
        .remembered = try held.alloc(f64, row_count * remembered),
        .published = try held.alloc(?publishing.Published, row_count),
        .plans = try held.alloc(?plan.Plan, row_count),
        .refusals = try held.alloc(?Refusal, row_count),
        .solo = solo[0..0],
    };
    defer spine.deinit(gpa);
    // A row no batch writes (a refused batch's) publishes NaN, never memory nothing wrote.
    @memset(spine.solutions, std.math.nan(f64));
    @memset(spine.converged, false);
    @memset(spine.iterations, 0);
    inline for (.{ spine.continuation, spine.waveforms, spine.steps, spine.krylov }) |rows_of| @memset(rows_of, .{});
    spine.schedule = &schedule;
    @memset(spine.published, null);
    @memset(spine.small_pivots, null);
    @memset(spine.strayed, null);
    @memset(spine.remembered, std.math.nan(f64));
    @memset(spine.plans, null);
    @memset(spine.refusals, null);
    for (solo, 1..) |*one, built| {
        one.* = exec.Pool.init(gpa, io, 1) catch return error.OutOfMemory;
        spine.solo = solo[0..built];
    }
    const outcomes = try gpa.alloc(sched.Status, row_count);
    defer gpa.free(outcomes);
    probe.end(scheduled, io, ledger, 0, .from(0), .schedule, requests.queryCount());

    sched.run(&schedule, pool, outcomes, &spine, Spine.symbolic, Spine.batch);
    if (spine.out_of_memory) return error.OutOfMemory;

    const published = probe.begin(io);
    const varnames = try names(arena, session.circuit);
    var report: Report = .{
        .results = try arena.alloc(core.Result, query_count),
        .statuses = try arena.alloc(sched.Status, query_count),
        .iterations = try arena.alloc(u16, query_count),
        .continuation = try arena.alloc(solver.nonlinear.continuation.Record, query_count),
        .steps = try arena.alloc(registry.analysis.Steps, query_count),
        .krylov = try arena.alloc(registry.analysis.Krylov, query_count),
        .small_pivots = try arena.alloc(?core.UnknownId, query_count),
        .strayed = try arena.alloc(?registry.analysis.Strayed, query_count),
        .held_refused = if (spine.topology) |*topology| topology.held_refused else null,
        .adrift = try operating_point.adrift.told(arena, session.circuit, pool, .{ .io = io, .ledger = ledger, .worker = 0, .query = .from(0) }, spine.continuation, spine.structurally_singular),
        .undecided = for (spine.continuation) |record| (if (record.undecided.cells > 0) break record.undecided) else .{},
        .events = try arena.alloc([]const f64, query_count),
        .published = try arena.alloc(?publishing.Published, query_count),
        .plans = try arena.alloc(?plan.Plan, query_count),
        .refusals = try arena.alloc(?Refusal, query_count),
        .waited = try arena.alloc(?Unmet, query_count),
        .omitted_noise = try omittedNoise(arena, session),
        .evaluations = .of(session.circuit),
    };
    const failed = try held.alloc(?Unmet, row_count);
    for (failed, spine.row_queries, 0..) |*one, query, row| one.* = if (outcomes[schedule.laneOf(.from(@intCast(row)))] == .failed) .{ .query = query, .unbalanced = spine.continuation[row].unbalanced } else null;
    for (rows, 0..) |row, query| {
        const lane = schedule.laneOf(row);
        report.statuses[query] = outcomes[lane];
        report.iterations[query] = spine.iterations[row.index()];
        report.continuation[query] = spine.continuation[row.index()];
        report.steps[query] = spine.steps[row.index()];
        report.krylov[query] = spine.krylov[row.index()];
        report.small_pivots[query] = schedule.inherited(spine.small_pivots, row);
        report.strayed[query] = schedule.inherited(spine.strayed, row);
        report.events[query] = try arena.dupe(f64, spine.waveforms[row.index()].events.items);
        report.published[query] = spine.published[row.index()];
        report.plans[query] = spine.plans[row.index()];
        report.refusals[query] = schedule.inherited(spine.refusals, row);
        report.waited[query] = if (outcomes[lane] == .cancelled) schedule.inherited(failed, row) else null;
        const points = spine.waveforms[row.index()].points.items;
        // An analysis that publishes its own shape (a sweep's scale, complex
        // values, a table of its own columns) names its columns; the
        // operating point publishes the unknowns. A row that
        // did not run has no points; an operating point's are then NaN.
        report.results[query] = switch (@as(analyses.Tag, @fromBackingInt(session.queries[query].analysis))) {
            inline else => |tag| if (@hasDecl(analyses.Module(tag), "publish"))
                try analyses.Module(tag).publish(arena, session.circuit, @field(session.parameters, @tagName(tag))[session.queries[query].params], points, varnames)
            else
                null,
        } orelse .{
            .plotname = "Operating Point",
            .varnames = varnames[1..],
            .is_complex = false,
            .npoints = 1,
            .data = spine.solutions[row.index() * n ..][0..n],
        };
    }
    if (planning == null) try publish(gpa, io, session, report.results);
    return .{ .report = report, .published = published };
}

/// Whether analysis `A` on its default technique needs a code that the
/// linear solver providing `provides` lacks.
fn unmet(comptime A: type, provides: core.requirements.Set) bool {
    const T = techniques.Module(analyses.entries[@backingInt(@field(analyses.Tag, A.name))].default_technique);
    const required = A.requires.differenceWith(device_scope);
    return !required.subsetOf(T.provides.unionWith(provides));
}

/// Writes every result through the output layer, in query order, when the
/// session names a destination. The caller times it inside `output`.
fn publish(gpa: Allocator, io: std.Io, session: Session, results: []const core.Result) output.Session.Error!void {
    if (session.destination.path == null) return;
    assert(results.len == session.queries.len);
    var writer: output.Session = try .init(gpa, session.destination);
    defer writer.deinit();
    for (results) |result| {
        assert(result.data.len == result.npoints * result.varnames.len);
        try writer.publish(io, .{ .title = session.title, .result = result });
    }
    try writer.finish(io);
}

// ---- tests ----

test {
    _ = @import("memory.zig");
    _ = admission;
    _ = @import("evaluations.zig");
    _ = @import("topology.zig");
}
